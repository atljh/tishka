#!/usr/bin/env python3
"""A live run on a Mac nobody sits at: the real app, real apps, real keys and clicks, and a script in place of the model.

It plays both ends. As the model it answers the app's requests by a scenario, from the very element list the app sends.
As the person at the Mac it presses the hot keys, types into the chat, answers questions and gets in the way.
probes.py and film.py beside it use the same parts.
"""
import base64, collections, http.server, json, os, pathlib, platform, re, shutil, signal, subprocess, sys, threading, time, traceback

if os.environ.get("CI") != "true":
    sys.exit("This takes over the mouse and the keyboard: it runs only on a machine that nobody uses.")

HERE = pathlib.Path(__file__).resolve().parent
OUT = pathlib.Path(os.environ["LIVE_OUT"])
APP = os.environ["LIVE_APP"]
USER = os.environ["LIVE_USER"]
PORT = 48211
BASE = f"http://127.0.0.1:{PORT}"
DOCS = pathlib.Path.home() / "Documents"
LOG = f"{pathlib.Path(sys.argv[0]).stem}.log"
SLOW = float(os.environ.get("LIVE_SLOW", 1))   # how many times as long everything takes: an Intel Mac there needs four times
start = time.time()


def note(*words):
    line = f"{time.time() - start:7.2f}  " + " ".join(str(w) for w in words)
    print(line, flush=True)
    with open(OUT / LOG, "a") as f:
        f.write(line + "\n")


# --- what one step shows ---------------------------------------------------------------------------------------------

class Element:
    def __init__(self, n, role, name, value, x, y, window):
        self.n, self.role, self.name, self.value, self.x, self.y, self.window = n, role, name, value, x, y, window

    def __repr__(self):
        return f"#{self.n} {self.role} {self.name!r} = {self.value!r} @{self.x},{self.y}"


class View:
    """One step as the model reads it."""
    LINE = re.compile(r'^#(\d+) (\w+)(?: ("(?:[^"\\]|\\.)*"))?(?: \(\w+\))?(?: = ("(?:[^"\\]|\\.)*"))? @(-?\d+),(-?\d+)$')

    def read(self, text, picture):
        self.text, self.picture = text, picture
        front = re.search(r"^Front app: (.*)\. Screen: (\d+)x(\d+) pixels\..*$", text, re.M)
        self.front, self.width = front[1], int(front[2])
        self.task = text.split("\n\nYour plan:", 1)[0]
        self.done = text.split("Done so far:\n", 1)[1].split("\n\nFront app:", 1)[0]
        self.elements, window = [], ""
        for line in text.split("Windows and their elements:\n", 1)[1].split("\n"):
            if line.startswith("== "):
                window = line[3:]
            elif m := self.LINE.match(line):
                say = lambda s: json.loads(s) if s else None
                self.elements.append(Element(int(m[1]), m[2], say(m[3]), say(m[4]), int(m[5]), int(m[6]), window))

    @property
    def last(self): return self.done.splitlines()[-1] if self.done else ""

    def find(self, role, *names, last=False):
        called = lambda e: (e.name or (e.value if e.role in ("statictext", "textfield") else "") or "").strip().lower()   # plain text has no name, only a value
        for name in names or [""]:
            fits = [e for e in self.elements if role is None or e.role in role.split("|")]
            hits = [e for e in fits if not name or called(e) == name.lower()] or [e for e in fits if name.lower() in called(e)]
            if hits:
                return hits[-1 if last else 0]
        return None

    def need(self, role, *names, last=False):
        found = self.find(role, *names, last=last)
        if not found:
            raise LookupError(f"no {role} {names} among {len(self.elements)} elements of {self.front}")
        return found


def call(name, **arguments):
    if name not in ("plan", "ask_user", "show_element", "show_area"):
        arguments.setdefault("say", "")
    return name, arguments


def plan(*steps): return call("plan", steps="\n".join(f"{i + 1}. {s}" for i, s in enumerate(steps)))
def press(e, say=""): return call("press_element", element=e.n, say=say)
def type_into(e, text, say="", place="end"): return call("type_into", element=e.n, place=place, text=text, say=say)
def key(keys, times=1): return call("key", keys=keys, repeat=times)
def write(text, say=""): return call("type", text=text, say=say)
def click(x, y, count=1, button="left"): return call("click", x=x, y=y, button=button, count=count, modifiers="")
def show(e, text, last=False): return call("show_element", element=e.n, text=text, last=last)
def wait(seconds): return call("wait", seconds=min(seconds * SLOW, 28))   # he waits for 30 s at most


class Slow:
    """A reply that takes the model its time."""
    def __init__(self, seconds, *calls): self.seconds, self.calls = seconds, list(calls)


def insist(v, *calls, tries=6):
    """The same once more for as long as he reports that it did not go through, as a model would."""
    for n in range(tries):
        yield list(calls)
        if "failed" not in v.last and "look again" not in v.last:
            return
        note("   it did not go through:", v.last[:300])
        yield [wait(1 + n / 10)]   # never the same step twice: four of them are a circle


# --- the model -------------------------------------------------------------------------------------------------------

class Task:
    """What became of one task, for the table."""
    def __init__(self, name=""):
        self.name, self.steps, self.checks, self.began, self.ended = name, 0, 0, None, None
        self.title = f"the scenario {name}"   # what he is told to do, and shows
        self.own = []   # (seconds that were his own, the step before, what that was)


class Model:
    def __init__(self):
        self.lock = threading.RLock()
        self.view, self.task, self.tasks = View(), Task(), []
        self.script = self.running = None
        self.tool, self.words = "use_computer", "That is what I did."
        self.over = threading.Event()
        self.careful, self.checked = lambda action: False, []   # what he asks the script to judge, in his words
        self.said, self.arrivals, self.pages, self.holds, self.caret = [], [], [], [0], [0]
        self.talk, self.heard = [], []   # plain answers of the chat to come: (what he says, after how many seconds); and what it was asked

    def begin(self, name, script, tool="use_computer", words="That is what I did."):
        with self.lock:
            self.script, self.running, self.tool, self.words = script, None, tool, words
            self.task = Task(name)
            self.tasks.append(self.task)
            self.answered, self.scripted, self.reply_was, self.failure, self.result = None, 0, "", None, ""
            self.ring, self.shown = None, ""   # (the step, the element he is told to put a ring round), and the words beside it
            self.person = 0    # when the person did what he was waiting for
            self.over.clear()

    def reply(self, body):
        """What the model says, and how long it takes."""
        names = [t["function"]["name"] for t in body.get("tools", [])]
        messages = body["messages"]
        system = messages[0]["content"] if messages[0]["role"] == "system" else ""
        content = messages[-1]["content"]
        text = content if isinstance(content, str) else "\n\n".join(p["text"] for p in content if p["type"] == "text")
        pictures = [] if isinstance(content, str) else [p["image_url"]["url"] for p in content if p["type"] == "image_url"]
        with self.lock:
            if '"consequential"' in system:
                action = text.split("\n", 1)[0]
                answer = bool(self.careful(action))
                self.task.checks += 1
                self.checked.append(action)
                note("   check:", action, "->", "ask" if answer else "fine")
                return json.dumps({"consequential": answer}), 0
            if '"claim"' in system:
                return json.dumps({"claim": "none", "denied": True}), 0
            if '"shown"' in system:
                return json.dumps({"shown": True}), 0
            if "press_element" in names or "show_element" in names:
                return self.step(text, pictures)
            return self.chat(messages, names)

    def chat(self, messages, names):
        if messages[-1]["role"] == "tool" or not names:
            result = messages[-1]["content"]
            note("   the chat hears:", str(result).replace("\n", " ")[:900])
            self.result, self.task.ended = str(result), time.time()
            self.over.set()
            return self.words, 0
        words = messages[-1]["content"]
        note("   the chat is asked:", (words if isinstance(words, str) else str(words))[-160:].replace("\n", " "))
        if self.talk:
            self.heard.append(str(words))
            return self.talk.pop(0)
        return [(self.tool, {"task": self.task.title})], 0

    def step(self, text, pictures):
        now, task = time.time(), self.task
        self.view.read(text, bool(pictures))
        if self.answered is None:
            if task.began: task.own.append((now - task.began, 0, "Return in the chat"))
        elif now >= self.answered:   # or else he has let that request go
            since = max(self.answered + (0 if "cut short" in self.view.last else self.scripted), self.person)
            task.own.append((now - since - questions.between(since, now), task.steps, self.reply_was))
        task.steps += 1
        for picture in pictures[:1]:
            (OUT / "seen").mkdir(exist_ok=True)
            (OUT / "seen" / f"{re.sub(r'[^0-9A-Za-zА-Яа-я ]+', '-', task.name)[:60]}-{task.steps}.jpg").write_bytes(base64.b64decode(picture.split(",", 1)[1]))
        with open(OUT / "steps.log", "a") as f:
            f.write(f"\n===== {time.time() - start:.2f} {task.name}, step {task.steps}, picture {bool(pictures)}\n{text}\n")
        note(f"   step {task.steps}: {self.view.front}, {len(self.view.elements)} elements{', a picture' if pictures else ''} | {self.view.last[:300]}")
        try:
            if self.running is None:
                self.running = self.script(self.view) if self.script else iter(())
            answer = next(self.running)
        except StopIteration as done:
            answer = done.value or "Done."
        except Exception as error:
            self.failure = f"{type(error).__name__}: {error}"
            note("   SCENARIO FAILED", self.failure)
            answer = "I could not go on."
        seconds = 0
        if isinstance(answer, Slow):
            answer, seconds = answer.calls, answer.seconds
        told = answer if isinstance(answer, str) else "; ".join(f"{n} {json.dumps({k: v for k, v in a.items() if k != 'say'}, ensure_ascii=False)}" for n, a in answer)
        note("   ->", told, f"(after {seconds} s)" if seconds else "")
        if not isinstance(answer, str):
            for name, a in answer:
                if name == "show_element":
                    self.ring, self.shown = (task.steps, next(e for e in self.view.elements if e.n == a["element"])), a["text"]
        self.scripted = 0 if isinstance(answer, str) else sum(a.get("seconds", 0) for _, a in answer)
        self.reply_was, self.answered = told, time.time() + seconds
        return answer, seconds


model = Model()


class Server(http.server.BaseHTTPRequestHandler):
    def send(self, body, kind="application/json", status=200):
        data = body if isinstance(body, bytes) else body.encode()
        self.send_response(status)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        if self.path == "/v1/models":
            return self.send(json.dumps({"object": "list", "data": [{"id": "fast"}, {"id": "strong"}]}))
        if self.path == "/next":
            return self.send(model.arrivals.pop(0) if model.arrivals else "", "text/plain")
        if self.path in ("/page.html", "/second.html", "/order.html", "/place.html", "/many.html", "/other.html", "/late.html"):
            model.pages.append(self.path)
            page = "<title>Second page</title><h1>The second page</h1><p>Forty-two.</p>" if self.path == "/second.html" else (HERE / self.path[1:]).read_text()
            return self.send(page, "text/html; charset=utf-8")
        self.send("", "text/plain", 404)

    def do_POST(self):
        body = self.rfile.read(int(self.headers["Content-Length"]))
        if self.path == "/holds":
            model.holds = max(model.holds, json.loads(body))   # they can overtake each other
            return self.send("", "text/plain")
        if self.path == "/caret":
            model.caret = max(model.caret, json.loads(body))
            return self.send("", "text/plain")
        if self.path == "/said":
            model.said.append(body.decode())
            note("   the page says:", body.decode())
            return self.send("", "text/plain")
        answer, seconds = model.reply(json.loads(body))
        time.sleep(seconds)
        message = {"role": "assistant", "content": answer if isinstance(answer, str) else None}
        if not isinstance(answer, str):
            message["tool_calls"] = [{"id": f"c{i}", "type": "function", "function": {"name": n, "arguments": json.dumps(a)}} for i, (n, a) in enumerate(answer)]
        try:
            self.send(json.dumps({"id": "1", "object": "chat.completion", "choices": [
                {"index": 0, "message": message, "finish_reason": "stop" if isinstance(answer, str) else "tool_calls"}]}))
        except OSError:
            note("   nobody waited for that reply")

    def log_message(self, *_): pass


def serve():
    server = http.server.ThreadingHTTPServer(("127.0.0.1", PORT), Server)
    threading.Thread(target=server.serve_forever, daemon=True).start()


# --- the person ------------------------------------------------------------------------------------------------------

def user(*words, quiet=False, tagged=False):
    env = dict(os.environ, LIVE_TAG="1") if tagged else None
    done = subprocess.run([USER, *map(str, words)], capture_output=True, text=True, timeout=60 * SLOW, env=env)
    if done.returncode and not quiet:
        note("   user", *words, "failed:", done.stderr.strip())
    return done.stdout.removesuffix("\n") if done.returncode == 0 else None


def spot(app, role, name):
    """Where the middle of a control is."""
    found = user("find", app, role, name)
    return found and [int(n) for n in found.split("\t")[0].split(" ")]


def picture(name):
    subprocess.run(["screencapture", "-x", "-C", str(OUT / (name.replace(":", "") + ".png"))], timeout=30 * SLOW)


def until(what, seconds=20):
    end = time.time() + seconds * SLOW
    while time.time() < end:
        if (found := what()):
            return found
        time.sleep(0.1)
    return None


def nap(seconds): time.sleep(seconds * SLOW)


Window = collections.namedtuple("Window", "owner layer frame alpha name")


def windows(owner=""):
    return [Window(*w.split("\t")) for w in (user("windows", owner) or "").splitlines()]


def listed(some): return "\n".join("      " + "  ".join(w) for w in some) or "      none"
# While the button is held down, the window of his menu belongs to "TrustedUIService".
def menus(his=False): return [w for w in windows() if w.layer == "101" and (w.owner in ("Tishka", "TrustedUIService")) == his]


def width(): return int(user("display"))   # in points


def dismiss():
    """An alert of the system's own that this run has brought up: Chrome looks round the local network, and the system says that Python does."""
    up = lambda: windows("UserNotificationCenter")
    for _ in range(3):
        if not up(): return
        said = re.findall(r"AXStaticText/- title=.*? value=(.*?) @", user("tree", "UserNotificationCenter", 12, quiet=True) or "")
        for name in ("Don’t Allow", "Cancel", "OK"):
            if user("find", "UserNotificationCenter", "AXButton", name, quiet=True):
                user("press", "UserNotificationCenter", "AXButton", name)
                if not until(lambda: not up(), 2): user("click", *spot("UserNotificationCenter", "AXButton", name))
                break
        nap(1)
        note("   an alert of the system's:", " | ".join(said), "-> gone" if not up() else "-> still there")


def box(window): return [int(n) for n in re.match(r"(-?\d+),(-?\d+) (\d+)x(\d+)", window.frame).groups()]


OWN = {"Open this menu": 126, "Choose this": 102, "Open the Apple menu": 163, "Choose System Settings": 180, "Choose Appearance": 154, "Choose Dark": 108}


def beside(name, words, menu=False):
    """The words beside a ring are as wide as they are, and stand where they belong, whatever stood there before (Ring.swift,
    `bubble`): right of the drop, or in a menu to the left of it, under the ring."""
    his = [box(w) for w in windows("tishka") if w.layer == "1000"]
    said, drop = [b for b in his if b[3] == 28], [b for b in his if b[2:] == [30, 30]]
    if not check(f"{name}: words and a drop are there", len(said) == len(drop) == 1, his): return
    (x, y, w, _), (dx, dy, _, _) = said[0], drop[0]
    check(f"{name}: the words are as wide as {words!r}", abs(w - OWN.get(words, w)) <= 2, f"{w} pt, {OWN.get(words)} by themselves")
    at = dx - 4 - w if menu else dx + 28
    check(f"{name}: they stand {'left' if menu else 'right'} of the drop", abs(x - at) <= 2 and abs(y - dy - 4) <= (24 if menu else 4), f"{said[0]}, the drop {drop[0]}, expected at x {at}")


def island(): return user("tree", "tishka", 14, quiet=True) or ""
def bar(): return spot("tishka", "AXButton", "Tishka")
def text(): return user("value", "TextEdit") or ""


class Questions:
    """His questions, as they come and go: when, until when, and in what words."""
    def __init__(self): self.all = []

    def follow(self):
        watch = subprocess.Popen([USER, "watch", "tishka"], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
        def read():
            for line in watch.stdout:
                at, what = line.rstrip("\n").split(" ", 1)
                if what.startswith("asks"):
                    self.all.append([float(at), None, what[5:]])
                    note("   HE ASKS:", what[5:])
                elif self.all:
                    self.all[-1][1] = float(at)
        threading.Thread(target=read, daemon=True).start()

    @property
    def up(self): return self.all[-1] if self.all and self.all[-1][1] is None else None

    def since(self, at): return [q for q in self.all if q[0] >= at]
    def between(self, a, b): return sum(max(0, min(b, q[1] or b) - max(a, q[0])) for q in self.all)


questions = Questions()


def answer(yes, by="key", after=1.2):
    """The person's click on Allow or Cancel, or the keys for it, once they have read the question."""
    asked = questions.up
    if not asked:
        return note("   nobody asks anything")
    time.sleep(max(0, asked[0] + after - time.time()))
    for n in range(2):
        if by == "key":
            user("key", "cmd+return" if yes else "cmd+escape")
        elif at := spot("tishka", "AXButton", "Allow" if yes else "Cancel"):
            user("glide", *at, 0.5)
            user("click", *at)
        if until(lambda: asked[1], 3):
            return note(f"   answered {'yes' if yes else 'no'} by {by}, {asked[1] - asked[0]:.1f} s after he asked, press {n + 1}")
        note(f"   press {n + 1} for {'yes' if yes else 'no'} by {by} did nothing")


presses = []          # how often the hot key had to be pressed, each time it was
account = [False]     # the system's account of who has the keyboard has once named Tishka, so it can be believed


def ask(words, pace=0.02, again=True):
    """⌥⇧Space, the words, Return. The moment of the Return. What counts is that a letter gets into the chat's field: the app
    can name that field as the one with the keyboard when it is not."""
    field = lambda: "AXText" in (user("focus", "tishka", quiet=True) or "")
    has = lambda: (user("keyboard", quiet=True) or "").split("\t")[0]
    def takes():
        if has() == "Tishka" and user("value", "tishka", quiet=True): user("key", "cmd+a"); user("key", "delete")   # cut short the last time
        user("type", words[0])
        if until(lambda: (user("value", "tishka", quiet=True) or "").endswith(words[0]), 1.5):
            return True
        note("   a letter did not get into the chat's field; the keyboard is with", user("keyboard", quiet=True), "| in front", user("front"))
        note("   the windows on the screen:\n" + listed(windows()[:14]))
        heard = [l for l in (OUT / "app.log").read_text(errors="replace").splitlines() if l.startswith(("panel", "free", "saw"))][-24:]
        note(f"   what he has heard of it, now {time.time():.2f}:\n" + "\n".join("      " + l[:200] for l in heard))
        picture(f"lost-{len(presses)}-{int(time.time())}")
        user("key", "delete")   # it went into the app in front
        return False
    # Still there from the last time: one writes on, and the hot key would put the chat away.
    if not (field() and (has() == "Tishka" or not account[0]) and takes()):
        for n in range(3):
            before = (user("focus", "tishka", quiet=True), "| the keyboard is with", has(), "| his windows\n" + listed(windows("tishka")))
            began = time.time()
            user("key", "alt+shift+space")
            came = until(field, 3)
            took = time.time() - began
            if came and takes():
                break
            note(f"   press {n + 1} brought no field to type in. Before:", *before)
            note("      after:", user("focus", "tishka", quiet=True), "| the keyboard is with", has(), "| his windows\n" + listed(windows("tishka")))
        else:
            presses.append(4)
            raise RuntimeError("the chat's field never got the keyboard: nothing was typed")   # it would go into the app in front
        note(f"   the chat's field after {took:.2f} s, press {n + 1}")
        presses.append(n + 1)
    if has() == "Tishka" and not account[0]:
        account[0] = True
        note("   the system names Tishka as the one with the keyboard")
    user("type", words[1:], pace)
    time.sleep(0.2)
    if words not in (there := user("value", "tishka", quiet=True) or ""):
        note("   the chat's field does not hold those words:", repr(there))
        if again and windows("UserNotificationCenter"):   # an alert of the system's took the keyboard on the way
            dismiss()
            return ask(words, pace, False)
    return float(user("key", "return"))


results = []


def check(name, ok, detail=""):
    results.append((name, bool(ok), str(detail)))
    note("  ", "PASS" if ok else "FAIL", name, f"({str(detail)[:900]})" if detail != "" else "")
    return ok


def home(): return OUT / f"home-{pathlib.Path(sys.argv[0]).stem}"


def tasks_over():
    """How many tasks have come to their end, by his own log: a task that was stopped sends the model nothing more."""
    log = home() / "tishka.log"
    return re.findall(r"hands: task (\w+) (?:after \d+ steps|in \d+ ms)", log.read_text()) if log.exists() else []


def commands_over():
    """The same of what he does without a model: how each ended, and in how many ms from the moment the words had reached him."""
    log = home() / "tishka.log"
    return re.findall(r"hands: command (\w+) in (\d+) ms", log.read_text()) if log.exists() else []


runs = []   # his processes, the newest last


def here(): return runs[-1].poll() is None


def begin_app():
    home().mkdir(exist_ok=True)
    (home() / "settings.json").write_text(json.dumps({
        "provider": "local", "localURL": f"{BASE}/v1/", "localFast": "fast", "localStrong": "strong", "language": "en"}))
    env = dict(os.environ, TISHKA_HOME=str(home()), CLAUDE_CONFIG_DIR=str(OUT / "claude"))
    app = subprocess.Popen([f"{APP}/Contents/MacOS/tishka"], env=env, stdout=open(OUT / "app.log", "a"), stderr=subprocess.STDOUT)
    runs.append(app)
    def ends():   # with him gone nobody answers and nobody asks: nothing waits for either any longer
        app.wait()
        if questions.up: questions.up[1] = time.time()
        model.over.set()
    threading.Thread(target=ends, daemon=True).start()
    until(lambda: windows("tishka"), 20)
    questions.follow()
    return app


def ready(app=None):
    """The Mac as the next scenario needs it: no menu open, nobody asking, the app in front, the pointer out of the way.
    The chat stays as the last task has left it, because that is how a person finds it."""
    if not here():
        check("he is still there", False, f"gone during {model.task.name!r}, exit code {runs[-1].poll()}: started again")
        begin_app()
        nap(3)
    if menus() or menus(his=True):
        note("   a menu is still open: Esc")
        user("key", "escape")
    dismiss()
    if paste_alert():
        note("   macOS asks about the clipboard, and nobody has answered:", paste_alert())
        picture("clipboard-alert")
        refuse_alert()
    if questions.up:
        answer(False)
    if app:
        subprocess.run(["open", "-a", app])
        if not until(lambda: user("front") == app, 15):
            note(f"   {app} did not come to the front: {user('front')}")
    user("move", width() - 60, 560)
    nap(1.8)   # his rows fold 0.4 s after the pointer has left, and his window is cut to size 0.55 s after that
    his = windows("tishka")
    note("   before it: in front", user("front"), "| the keyboard is with", user("keyboard", quiet=True), "| in his own windows it is in", user("focus", "tishka", quiet=True), "| his windows\n" + listed(his))
    if (more := below_his_card(his)) is not None: strips.append(more)


strips = []


def below_his_card(his):
    """How far his window goes on below the field of the chat (pt), the last thing on his card: 25 to 30 when it ends where the card
    does. On macOS 27 it kept the size it had during the task, and what lies there was under him with nothing to be seen."""
    if (card := next((w for w in his if w.layer == "27"), None)) and (field := spot("tishka", "AXTextField", "Message to Tishka")):
        x, y, w, h = box(card)
        return y + h - int(field[1])


def finish(before, seconds):
    """Waits until one task more than `before` has ended. A question nobody was ready for is answered with yes, and counted."""
    end = time.time() + seconds * SLOW
    while time.time() < end and len(tasks_over()) <= before and here():
        if questions.up and time.time() - questions.up[0] > 6 * SLOW:
            note("   a question that the scenario did not expect")
            picture(f"unexpected-{model.task.name}-{len(questions.all)}")
            answer(True)
        time.sleep(0.2)
    ended = len(tasks_over()) > before
    if not ended and here():
        note("   it did not end; Esc twice")
        picture(f"stuck-{model.task.name}")
        note("   his windows, read:\n" + island()[:3000])
        user("key", "escape", "escape")
        until(lambda: len(tasks_over()) > before, 10)
    model.task.ended = model.task.ended or time.time()
    return ended


def scenario(name, script, words, during=lambda: None, app=None, tool="use_computer", seconds=60, asks=None, stopped=False):
    """- asks: how many questions it should come to. - stopped: the person ends it, so the model hears no more of it."""
    note(f"== {name}")
    ready(app)
    model.begin(name, script, tool)
    before = len(tasks_over())
    try:
        model.task.began = ask(words)
        during()
    except Exception:
        check(f"{name}: the driver did its part", False, traceback.format_exc())
    ended = finish(before, seconds)
    heard = stopped or model.over.wait(10 * SLOW)
    check(f"{name}: ended {'when it was told to' if stopped else 'by itself'}", ended and heard and not model.failure, model.failure or ((tasks_over() or [""])[-1] if here() else "he is gone"))
    if asks is not None:
        came = questions.since(model.task.began or time.time())
        check(f"{name}: {asks} questions", len(came) == asks, [q[2] for q in came])
    picture(name)
    nap(1)


def comes(name, seconds=40):
    """How long an app takes to come: its process, its first window, the front."""
    began, seen = time.time(), {}
    while time.time() - began < seconds * SLOW and "front" not in seen:
        if subprocess.run(["pgrep", "-ix", name], capture_output=True).returncode == 0: seen.setdefault("process", round(time.time() - began, 1))
        if windows(name): seen.setdefault("window", round(time.time() - began, 1))
        if user("front") == name: seen.setdefault("front", round(time.time() - began, 1))
        time.sleep(0.2)
    return seen


def close(name):
    for signal_name in ("-TERM", "-KILL"):
        subprocess.run(["pkill", signal_name, "-ix", name])   # Firefox calls its process "firefox"
        if until(lambda: subprocess.run(["pgrep", "-ix", name], capture_output=True).returncode, 10):
            return


# Chrome is started by its file: started by `open`, it hung for minutes on one of those machines, and the probes with it.
CHROME = ["/Applications/Google Chrome.app/Contents/MacOS/Google Chrome", "--user-data-dir=/tmp/live/chrome", "--no-first-run", "--no-default-browser-check",
          "--use-mock-keychain", "--hide-crash-restore-bubble", "--disable-features=MediaRouter"]
BROWSERS = {   # name: the app, the command for a page
    "Chrome": ("Google Chrome", CHROME),
    "Chrome-without-GPU": ("Google Chrome", [*CHROME, "--disable-gpu"]),
    "Chrome-GPU-inside": ("Google Chrome", [*CHROME, "--in-process-gpu"]),
    "Firefox": ("Firefox", ["/Applications/Firefox.app/Contents/MacOS/firefox", "-no-remote", "-profile", "/tmp/live/firefox"]),
    "Safari": ("Safari", ["open", "-a", "Safari"]),
}


def browse(name, page):
    """Starts a browser with a page in it. The app's name."""
    app, command = BROWSERS[name]
    profile = pathlib.Path("/tmp/live/firefox")
    profile.mkdir(exist_ok=True)
    prefs = {"browser.aboutwelcome.enabled": False, "browser.shell.checkDefaultBrowser": False, "termsofuse.bypassNotification": True,
             "datareporting.policy.dataSubmissionEnabled": False, "accessibility.force_disabled": -1}
    (profile / "user.js").write_text("".join(f"user_pref({json.dumps(k)}, {json.dumps(v)});\n" for k, v in prefs.items()))
    subprocess.Popen([*command, page], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    return app


def table(names):
    note("== the tasks (own: seconds between a reply and the next request, without scripted waits and open questions)")
    note(f"   {'task':<18}{'steps':>6}{'questions':>10}{'checks':>7}{'total s':>9}{'own s a step':>13}{'longest s':>10}  after")
    for task in model.tasks:
        if task.name not in names or not task.own or not task.began: continue
        longest = max(task.own)
        asked = [q for q in questions.all if task.began <= q[0] <= task.ended]
        own = sorted(s for s, step, _ in task.own if step) or [0]
        note(f"   {task.name:<18}{task.steps:>6}{len(asked):>10}{task.checks:>7}{task.ended - task.began:>9.1f}{own[len(own) // 2]:>13.2f}{longest[0]:>10.2f}  {longest[2][:110]}")
    for task in model.tasks:
        note(f"   {task.name}:", ", ".join(f"{s:.2f}" for s, _, _ in task.own))


# --- the scenarios ---------------------------------------------------------------------------------------------------

def textedit(v):
    yield [plan("Open the note", "Write three lines"), call("open", target="~/Documents/live.txt")]
    yield [write("Buy milk\nПозвонить маме\n12 × 7 = 84 ✓")]
    yield [key("cmd+a"), key("cmd+c"), key("Right"), key("cmd+v")]
    return "It is written."


def calculator(v):
    yield [plan("Open Calculator", "Press the keys", "Read the result"), call("open", target="Calculator")]
    yield [press(v.need("button", *names)) for names in (["1", "one"], ["2", "two"], ["multiply", "×"], ["7", "seven"], ["equals", "=", "result"])]
    shown = [e for e in v.elements if "84" in ((e.name or "") + (e.value or ""))]
    return "84" if shown else f"I see no 84: {v.elements}"


def page(v):
    yield [plan("Open the page", "Fill it in", "Send"), call("open", target=f"{BASE}/page.html")]
    for n in range(8):
        if v.find("textfield", "Your name"):
            break
        yield [wait(1 + n / 10)]
    yield [type_into(v.need("textfield", "Your name"), "Ana Petrova")]
    yield [type_into(v.need("textarea", "Notes"), "first\nsecond"), type_into(v.need("textarea|group|textfield", "Message"), "Привет, Ana!")]
    yield [press(v.need("button", "Send"))]
    yield [wait(1)]
    return "Filled in and sent."


def send(v):
    yield [press(v.need("button", "Send"))]
    return "Sent."


def hover(v):
    late = v.need("statictext", "12:30")   # under the pointer there is "Delete" in its place
    yield [click(late.x, late.y)]
    return "I was not allowed to delete it."


def agenda(v):
    yield [press(v.need("link", "View agenda"))]
    return "It would have opened another app."


def rows(v):
    yield [press(v.need("button", "Accept"))]
    yield [press(v.need("button", "Accept", last=True))]
    return "Accepted Boris."


def address(v):
    yield [key("cmd+l"), write(f"127.0.0.1:{PORT}/second.html"), key("Return")]
    yield [wait(1)]
    return "Forty-two." if any("Forty-two" in (e.name or "") + (e.value or "") for e in v.elements) else f"No answer there: {v.elements}"


def where(v):
    yield [plan("Open the Apple menu", "Choose System Settings"), show(v.need("menubaritem", "Apple"), "Open this menu")]
    yield [show(v.need("menuitem", "System Settings"), "Choose this", last=True)]
    return "There it is."


def waits(words, seconds=4):
    def script(v):
        yield [plan("Wait", "Write"), wait(seconds)]
        yield from insist(v, write(words))
        return "Written."
    return script


def corrected(v):
    yield [plan("Write the first half", "Write the second half"), write("Shopping: ")]
    yield [wait(6), write("in small letters. ")]          # corrected meanwhile: that second half must not be written
    yield from insist(v, write("IN CAPITALS. "))
    return "Written in capitals."


def rethought(v):
    yield [plan("Write the first half", "Write the second half"), write("Dear Ana, ")]
    yield Slow(min(12 * SLOW, 45), write("see you tomorrow. "))           # corrected while the model still thinks
    yield from insist(v, write("SEE YOU TOMORROW. "))
    return "Written in capitals."


def paste(v):
    yield [plan("Paste it"), key("cmd+v")]
    return "I was not allowed to paste it."


def holds(v):
    yield [plan("Hold a key", "Write"), call("hold_key", keys="Right", seconds=15)]
    yield [write("after the end. ")]
    return "Held."


ORDINARY = ["textedit", "calculator", "page", "allow by click", "hover", "agenda", "rows", "address", "where", "correction", "rethought"]


wanted = sys.argv[1:]   # some of the parts only, by name


def main():
    signal.signal(signal.SIGALRM, lambda *_: sys.exit("out of time"))   # with the table and the results still printed
    signal.alarm(int(28 * 60 * min(SLOW, 1.6)))
    for name in ("TextEdit", "Safari", "Google Chrome", "Firefox", "Calculator", "System Information"):   # what the probes may have left
        close(name)
    DOCS.mkdir(exist_ok=True)
    (DOCS / "live.txt").write_text("")
    note("trusted:", user("trusted"), "| modes:", user("modes"))
    note("windows before:\n" + listed(windows()))
    global wanted
    if wanted and "basics" not in wanted and not note_up():
        wanted = [part for part in wanted if part in ("whereabouts", "his_menu", "terminal")]
    begin_app()
    nap(3)
    note("his windows:\n" + listed(windows("tishka")))
    note("his tree:\n" + island())
    picture("start")
    try:
        scenarios()
    except Exception:
        check("the run came to its end", False, traceback.format_exc())
    finally:
        note("app still runs:", here())
        if here():
            runs[-1].terminate()
        table(ORDINARY)
        if figures: note("== measured\n" + "\n".join(f"      {n:8.0f} {of:<22} {what}" for what, n, of in figures))
        note("== the result")
        for name, ok, detail in results:
            note("PASS" if ok else "FAIL", name, "" if ok else detail[:900])
    sys.exit(0 if all(ok for _, ok, _ in results) else 1)


def scenarios():
    for part in (basics, whereabouts, his_menu, interference, busy_menu, corrections, terminal, newest, whose_keyboard, words_for_an_answer, at_its_place, under_his_card, pointed_at,
                 waits_its_turn, keyboard_back, by_hot_key_again, finder_keys, finder, often, covered_twice, yes_under_his_card, a_label, hangs, speed, endurance, by_name, on_pages, in_a_row, said_first, side_by_side, a_reminder, selects, in_russian, after_start, quits, guarded):
        if wanted and part.__name__ not in wanted: continue
        try:
            part()
        except Exception:
            check(f"{part.__name__}: the driver came to its end", False, traceback.format_exc())
    note("presses of the hot key:", presses)
    check("hot key: the first press opens the chat", all(n == 1 for n in presses), presses)
    check("his window ends where his card does, before every scenario", all(n <= 40 for n in strips), strips)


def note_up():
    """The note that the others write in, open in TextEdit. On an Intel Mac there TextEdit was seen to stay without a window."""
    until(lambda: windows("UserNotificationCenter"), 5)
    dismiss()
    for n in range(3):
        began = time.time()
        subprocess.run(["open", "-a", "TextEdit", str(DOCS / "live.txt")])
        if until(lambda: windows("TextEdit") and spot("TextEdit", "AXTextArea", ""), 30):
            note(f"   the note came after {time.time() - began:.1f} s, try {n + 1}")
            return True
        note("   no window of TextEdit. What it does:\n" + subprocess.run("sample TextEdit 1 -mayDie -file /dev/stdout | head -70", shell=True, capture_output=True, text=True).stdout)
        dismiss()
        picture(f"no-note-{n + 1}")
        close("TextEdit")
    check("the note is open", False, "TextEdit opened no window")


def basics():
    scenario("textedit", textedit, "write my three lines", asks=0)
    lines = "Buy milk\nПозвонить маме\n12 × 7 = 84 ✓"
    check("textedit: the text is there twice", text() == lines * 2, repr(text()))

    scenario("calculator", calculator, "what is 12 times 7 on the calculator", asks=0)
    check("calculator: 84", '"84"' in model.result, model.result)

    def allow():
        if check("page: Send asks", until(lambda: questions.up, 60)):
            picture("question")
            once_only("page: his question", questions.up[2])
            answer(True)
    scenario("page", page, "fill in the page", allow, seconds=60, asks=1)
    check("page: sent once", model.said.count("submitted Ana Petrova") == 1, model.said)
    check("page: the quick check hears that the field has several lines", any("“Notes”" in c or '"Notes"' in c for c in model.checked if "a field of several lines" in c), model.checked)

    # The question answered with the mouse.
    def allow_by_click():
        if check("allow by click: Send asks", until(lambda: questions.up, 20)):
            answer(True, by="click")
    scenario("allow by click", send, "send it once more", allow_by_click, app="Safari", asks=1)
    check("allow by click: sent once more", model.said.count("submitted Ana Petrova") == 2, model.said)
    note("Safari's tree:\n" + (user("tree", "Safari", 22) or ""))

    def refuse(what):
        def act():
            if check(f"{what} asks", until(lambda: questions.up, 20)):
                check(f"{what} is named", what in questions.up[2], questions.up[2])
                answer(False, by="click")
        return act
    scenario("hover", hover, "open the message from Ana", refuse("Delete"), app="Safari", asks=1)
    check("hover: nothing deleted", "deleted Ana" not in model.said)
    model.careful = lambda action: "shortcuts" in action
    scenario("agenda", agenda, "what is on the agenda", refuse("shortcuts:"), app="Safari", asks=1)
    model.careful = lambda action: False

    def somebody_else():
        for n in range(2):
            if until(lambda: len(questions.since(model.task.began)) > n and questions.up, 20):
                model.arrivals.append("Mallory")
                nap(1.5)
                answer(True)
    scenario("rows", rows, "accept Boris", somebody_else, app="Safari", asks=2)
    check("rows: only Boris", "accepted Mallory" not in model.said and "accepted Boris" in model.said, model.said)
    scenario("address", address, "go to the second page", app="Safari", asks=0)
    check("address: it was opened", "/second.html" in model.pages)


def whereabouts():
    """"Where is it?": he shows, the person presses. And the same way without him, to know whose fault it is if nothing opens."""
    points = []
    def follow():
        for step in (1, 2):
            if not check(f"where: ring {step} came", until(lambda: model.ring and model.ring[0] == step, 20)):
                return
            nap(1.5)
            picture(f"ring{step}")
            e = model.ring[1]
            points.append((e.x * width() / model.view.width, e.y * width() / model.view.width))
            note(f"   ring {step} round {e}, his windows:\n" + listed(windows("tishka")))
            beside(f"where: ring {step}", model.shown, menu=step == 2)
            user("click", *points[-1])
            model.person = time.time()
    scenario("where", where, "where are the system settings", follow, app="TextEdit", tool="show_on_screen", asks=0)
    check("where: he knows that they pressed what he showed", "the user clicked it" in model.view.done, model.view.done)
    late = time.time() - model.person   # that long the driver was busy with other things
    came = comes("System Settings", 40)
    check("where: System Settings came", "front" in came, f"{came}, counted from {late:.1f} s after the click; menus {menus()}, in front {user('front')}")
    picture("where-after")
    note("   his windows afterwards:\n" + listed(windows("tishka")))
    close("System Settings")
    if len(points) < 2 or "front" in came:
        return
    ready("TextEdit")
    user("click", *points[0])
    until(menus, 5)
    nap(1)
    picture("control-menu")
    user("click", *points[1])
    note("   the control, the same clicks with no ring:", came := comes("System Settings", 40))
    if "front" not in came:
        note("   the menu after it:", menus())
        ready("TextEdit")
        user("click", *points[0])
        until(menus, 5)
        note("   the control, the item pressed by accessibility:", user("at", *points[1], "press"), comes("System Settings", 40))
    close("System Settings")
    nap(2)
    subprocess.run(["open", "-a", "System Settings"])
    note("   the control, open -a:", comes("System Settings", 40))
    close("System Settings")


def his_menu():
    """The menu under a right click on the island: he goes on while it is open."""
    note("== menu")
    ready("TextEdit")
    if check("menu: the island's button is there", at := bar()):
        user("click", *at, "right")
        opened = until(lambda: menus(his=True), 5)
        check("menu: it opened", opened, opened)
        before = island()
        note("   the island with its menu:\n" + "\n".join(line for line in before.splitlines() if "AXMenu" not in line or "@0," not in line)[:6000])
        subprocess.run([f"{APP}/Contents/MacOS/tishka", "fire", "done"], env=dict(os.environ, TISHKA_HOME=str(home())), capture_output=True, timeout=20)
        nap(1.5)
        picture("menu")
        there = lambda tree: [line for line in tree.splitlines() if "AXMenu" not in line]
        check("menu: he goes on while it is open", menus(his=True) and there(island()) != there(before))
        user("key", "escape")
        check("menu: Esc closes it", until(lambda: not menus(his=True), 3))


def interference():
    """Somebody else's hands."""
    before = text()
    def moves():
        until(lambda: model.task.steps == 1, 20)
        nap(2)
        steps = model.task.steps
        user("wiggle", 4 * SLOW)
        check("yields: he keeps still while the pointer moves", model.task.steps == steps, f"{steps} -> {model.task.steps}")
    scenario("yields", waits("after the mouse. ", 3), "write it down", moves, app="TextEdit", asks=0)
    check("yields: written all the same", text().lower().count("after the mouse.") == before.lower().count("after the mouse.") + 1, repr(text()[-80:]))

    def crawls():
        until(lambda: model.task.steps == 1, 20)
        nap(2)
        steps = model.task.steps
        user("crawl", 100 * SLOW)   # a point at a time, 25 a second
        check("yields: he keeps still for a slow hand too", model.task.steps == steps, f"{steps} -> {model.task.steps}")
    scenario("yields slowly", waits("after the slow hand. ", 3), "write that too", crawls, app="TextEdit", asks=0)

    def elsewhere():
        until(lambda: model.task.steps == 1, 20)
        nap(1)
        subprocess.run(["open", "-a", "Calculator"])
        check("elsewhere: he asks before he goes back", until(lambda: questions.up, 15), questions.up)
        nap(1)
        subprocess.run(["open", "-a", "TextEdit"])
        check("elsewhere: their coming back is the answer", until(lambda: not questions.up, 5))
    scenario("elsewhere", waits("after the other app. "), "write it down again", elsewhere, app="TextEdit", asks=1)

    def switcher():
        until(lambda: model.task.steps == 1, 20)
        nap(1)
        user("key", "cmd+tab")
        if not check("app switcher: ⌘⇥ went to another app", until(lambda: user("front") != "TextEdit", 5), user("front")):
            return
        if check("app switcher: he asks before he goes back", until(lambda: questions.up, 15), questions.up):
            check("app switcher: until then they stay where they went", user("front") != "TextEdit", user("front"))
            picture("app-switcher-asks")
            answer(True)
    ready("Calculator")
    scenario("app switcher", waits("after the switcher. "), "write it down after that", switcher, app="TextEdit", asks=1)
    check("app switcher: written afterwards, in the note", "after the switcher." in text().lower(), repr(text()[-80:]))

    note("== stop")
    was = []
    def stop():
        until(lambda: model.task.steps == 1, 20)
        nap(1)
        was.append(text())
        before, at = len(tasks_over()), time.time()
        user("key", "escape", "escape")
        until(lambda: len(tasks_over()) > before, 10)
        note(f"   the task was over {time.time() - at:.2f} s after Esc twice")
        nap(6)
    scenario("stop", waits("after the stop. "), "write it once more", stop, app="TextEdit", asks=0, stopped=True)
    check("stop: nothing written after Esc twice", text() == was[0], repr(text()[-80:]))


def busy_menu():
    """A menu of the app he works in, which the person has opened and leaves open for a while."""
    def their_menu():
        until(lambda: model.task.steps == 1, 20)
        nap(0.5)
        was = text()
        user("click", *spot("TextEdit", "AXMenuBarItem", "Edit"))
        check("their menu: the driver opened it", until(menus, 3))
        wants = until(lambda: model.task.steps >= 2, 8)
        note("   he has", "his next step" if wants else "taken no step", "with the menu open")
        nap(3)
        check("their menu: it stays open", menus(), menus())
        check("their menu: nothing is typed", text() == was, repr(text()[-80:]))
        check("their menu: he leaves them to it and asks nothing", not questions.up, questions.up)
        note("   his card meanwhile:", re.findall(r"AXStaticText/- title=- desc=- value=(.*?) @", island()))
        picture("their-menu-open")
        user("key", "escape")
        gone = until(lambda: not menus(), 3) and time.time()
        if check("their menu: he goes on once it is closed", until(lambda: model.task.steps >= 2, 15)):
            note(f"   his next step came {time.time() - gone:.1f} s after the menu was gone")
        if questions.up:   # it was about the menu, and that has gone
            check("their menu: he goes on by himself once it is closed", until(lambda: not questions.up, 6), questions.up)
        if questions.up:
            answer(True)
    scenario("their menu", waits("after the menu. ", 3), "write one more line", their_menu, app="TextEdit", asks=0)
    check("their menu: written afterwards", "after the menu." in text().lower(), repr(text()[-80:]))


def corrections():
    """The person writes to him while he works."""
    for name, words in (("stop by word", "stop"), ("stop by more words", "No, stop!")):
        was = []
        def stop():
            until(lambda: model.task.steps == 1, 20)
            nap(0.5)
            was.append(text())
            before = len(tasks_over())
            at = ask(words)
            until(lambda: len(tasks_over()) > before, 10)
            note(f"   the task was over {time.time() - at:.2f} s after the Return")
            picture(name.replace(" ", "-") + "-said")
            nap(6)
        scenario(name, waits("after the word. ", 6), "write a last line", stop, app="TextEdit", asks=0, stopped=True)
        check(f"{name}: nothing written", text() == was[0], repr(text()[-80:]))
        check(f"{name}: the model was not asked again", model.task.steps == 1, model.task.steps)

    def correct(name, words, wrong, right, waited):
        def act():
            until(lambda: model.task.steps == 2, 20)
            nap(0.7)
            due = model.answered + model.scripted
            said = model.person = ask("write it in capitals")
            came = until(lambda: model.task.steps >= 3, 30) and time.time()
            if check(f"{name}: there is a next step", came):
                note(f"   the next step came {came - said:.2f} s after the Return" + (f"; the wait he was in had {due - said:.2f} s to go then" if waited else ""))
                check(f"{name}: it stands under the task", 'Since then the user has said, newest last:\n- "write it in capitals"' in model.view.task, repr(model.view.task))
                note("   his record then:", model.view.done.replace("\n", " / "))
            picture(f"{name}-said")
        before = text()
        scenario(name, corrected if waited else rethought, words, act, app="TextEdit", asks=0)
        now = text()
        check(f"{name}: the result follows it", now.count(right) == 1 and not re.search(wrong, now), repr(now[max(0, len(before) - 5):]))
    correct("correction", "write the list", "[Ii]n small letters", "IN CAPITALS", True)
    correct("rethought", "write the greeting", "[Ss]ee you", "SEE YOU TOMORROW", False)


def paste_alert():
    """The system's own question about the clipboard. It comes up as a window of the app that reads it: his, or the one he pastes into."""
    return [w for w in windows() if w.layer == "8" and w.owner != "UserNotificationCenter"]


def once_only(name, words):
    """With the pointer on the island its rows come out. What has its card open above has no row there too."""
    if not (at := bar()): return check(f"{name}: the island is there", False)
    user("glide", at[0] + 60, at[1] + 20, 0.4)
    nap(1.2)
    lines = [line.strip() for line in island().splitlines() if words[:40] in line and not line.endswith(" 0x0")]   # those are rows of his menu, which is not open
    picture(name.split(":")[0].replace(" ", "-") + "-pointed-at")
    check(f"{name} stands there once, with the pointer on it", len(lines) == 1, lines)


def refuse_alert():
    if not (up := paste_alert()): return
    user("press", up[0].owner, "AXButton", "Don’t Allow Paste", quiet=True)
    if not until(lambda: not paste_alert(), 3):   # by its place: the lower one of its two buttons
        x, y, w, h = map(int, re.match(r"(-?\d+),(-?\d+) (\d+)x(\d+)", up[0].frame).groups())
        user("click", x + w // 2, y + h - 30)
    note(f"   they say no to the question of macOS, a window of {up[0].owner}:", "it is gone" if until(lambda: not paste_alert(), 5) else "it is still there")


def pasting(name):
    """A paste into a terminal, which the person refuses: what he asks them, and whether macOS asks something of its own."""
    words, told = "echo not to be run", len((OUT / "app.log").read_text().splitlines())
    subprocess.run(["open", "-a", "Terminal"])
    until(lambda: windows("Terminal"), 20)
    nap(3)
    subprocess.run(["pbcopy"], input=words, text=True)
    def refuse():
        until(lambda: questions.up or paste_alert(), 20)
        nap(1.5)   # whichever came first, the other may follow
        picture(f"{name}-asks".replace(" ", "-"))
        note("   MACOS ASKS:", paste_alert() or "nothing", "| he asks:", questions.up and questions.up[2])
        note("   every window meanwhile:\n" + listed(windows()))
        if paste_alert(): note("   his windows, read:\n" + island()[:5000])
        if not until(lambda: questions.up, 10): refuse_alert()
        if check(f"{name}: he asks", until(lambda: questions.up, 20)):
            if name == "terminal paste": check(f"{name}: the question shows what is on the clipboard", words in questions.up[2], questions.up[2])
            answer(False, by="click")
            if questions.up:
                note("   the click on Cancel did nothing; macOS asks:", paste_alert() or "nothing")
                answer(False)   # by key: `finish` would say yes
    scenario(name, paste, "paste the command", refuse, app="Terminal", asks=1)
    there = user("find", "Terminal", "AXTextArea", "") or ""
    check(f"{name}: nothing was pasted", words not in there, there[-300:])
    note("   what macOS says of his access to the clipboard (0 default, 1 ask, 2 always allow, 3 always deny):\n" +
         "\n".join("      " + line for line in (OUT / "app.log").read_text().splitlines()[told:] if line.startswith("clipboard ")))
    if check(f"{name}: no question of macOS is left", not paste_alert(), paste_alert()): return close("Terminal")
    picture(f"{name}-left".replace(" ", "-"))
    refuse_alert()
    close("Terminal")


def terminal(): pasting("terminal paste")


def long(v):
    yield [plan("Write the list"), write("".join(f"{n} of a long list\n" for n in range(1, 121)))]
    return "I stopped where you came in."


def field(v):
    yield [plan("Write the name", "Send it"), show(v.need("textfield", "Your name"), "Write your name here")]
    yield [show(v.need("button", "Send"), "Press this now", last=True)]
    return "There it is."


def shows(v):
    yield [plan("Show it", "Show it again"), show(v.need("button", "Accept"), "Accept it here")]
    yield [wait(3)]   # their menu closes meanwhile
    yield [show(v.need("button", "Accept"), "Accept it here")]
    return "There it is."


def closes(v):
    yield [plan("Close it"), call("quit_app", app="Calculator")]
    return "It is closed."


def follows(v):
    yield [plan("Wait", "Look"), wait(4)]
    return f"I see {v.front}."


def newest():
    """What his newest version does in another way than the one before: he makes room for their hands and their words."""
    lines = lambda: text().count("of a long list")
    def comes_in():
        if not check("cut short: he is writing", until(lambda: lines() >= 4, 30), lines()):
            return
        user("type", "x")
        model.person = time.time()
        nap(0.5)
        some = lines()
        nap(1.5)
        check("cut short: one key of theirs, and he writes no more", some == lines() < 120, f"{some}, then {lines()} of 120 lines")
    scenario("cut short", long, "write the long list", comes_in, app="TextEdit", asks=0)
    check("cut short: he knows it", "cut short" in model.view.done, model.view.done[-300:])

    subprocess.run(["open", "-a", "Safari", f"{BASE}/page.html"])
    until(lambda: user("find", "Safari", "AXTextField", "Your name", quiet=True), 20)
    def writes():
        if not check("field: the ring came", until(lambda: model.ring, 20)):
            return
        nap(1.5)
        picture("ring-field")
        user("click", *(n * width() / model.view.width for n in (model.ring[1].x, model.ring[1].y)))
        time.sleep(1.5)
        check("field: the click into it is not the end yet", model.task.steps == 1, model.view.done)
        user("type", "Boris", 0.1)
        model.person = time.time()
        until(lambda: model.task.steps >= 2, 15)
        note(f"   the next step came {time.time() - model.person:.1f} s after the last letter; the field holds", user("find", "Safari", "AXTextField", "Your name"))
        check("field: he knows that they wrote there", "the user wrote there" in model.view.done, model.view.done)
    scenario("field", field, "where do I put my name", writes, app="Safari", tool="show_on_screen", asks=0)

    def otherwise():
        for step in (1, 3):
            if not check(f"other ways: the ring of step {step} came", until(lambda: model.ring and model.ring[0] == step, 20)): return
            nap(1.5)
            at = [n * width() / model.view.width for n in (model.ring[1].x, model.ring[1].y)]
            user(*(("click", *at, "right") if step == 1 else ("scroll", *at, -3)))
            model.person = time.time()
            if step == 1:
                nap(1)
                user("key", "escape")
    scenario("other ways", shows, "where do I accept it", otherwise, app="Safari", tool="show_on_screen", asks=0)
    check("other ways: a right click is told as one", "the user right-clicked it" in model.view.done, model.view.done)
    check("other ways: a scroll is told as one, and nothing as a click", "the user scrolled" in model.view.done and "the user clicked it" not in model.view.done, model.view.done)


def whose_keyboard():
    """Whose is the keyboard after a click on Allow? Before it they click into their note: until then the chat has it, since their Return."""
    subprocess.run(["open", "-a", "Calculator"])
    until(lambda: user("front") == "Calculator", 15)
    def allow():
        if check("whose keyboard: he asks", until(lambda: questions.up, 20)):
            user("click", *spot("TextEdit", "AXTextArea", ""))
            answer(True, by="click")
            user("move", width() - 60, 560)
    scenario("whose keyboard", closes, "make some room on my screen", allow, app="TextEdit", asks=1)
    was = text()
    note(f"   they type {time.time() - model.task.ended:.1f} s after his last word")
    user("type", "mine")
    nap(1)
    typed = user("value", "tishka", quiet=True)
    check("whose keyboard: what they type after a click on Allow goes into their note", text() != was, f"in front {user('front')}; the chat's field holds {typed!r}")
    if typed:
        picture("whose-keyboard")
        user("key", *["delete"] * 4)
    if at := spot("tishka", "AXTextField", "Message to Tishka"):   # the chat is still open: a click into its field is another matter
        user("click", *at)
        nap(0.5)
        user("type", "yours")
        nap(0.7)
        typed = user("value", "tishka", quiet=True) or ""
        check("whose keyboard: a click into the chat's field takes it there", typed == "yours", f"the field holds {typed!r}, the note ends with {text()[-20:]!r}")
        user("key", *["delete"] * 5)
    else: note("   the chat has folded by then")


def words_for_an_answer():
    """He asks whether he may go back, and they write to him instead."""
    def elsewhere():
        until(lambda: model.task.steps == 1, 20)
        nap(1)
        subprocess.run(["open", "-a", "Calculator"])
        if check("words for an answer: he asks before he goes back", until(lambda: questions.up, 15), questions.up):
            nap(1)
            ask("look at the calculator instead")
            check("words for an answer: the question goes", until(lambda: not questions.up, 5), questions.up)
    ready("Calculator")   # it was just closed, and a cold start takes longer than he waits
    scenario("words for an answer", follows, "have a look", elsewhere, app="TextEdit", asks=1)
    check("words for an answer: he goes on where they are", model.view.front == "Calculator" and "calculator instead" in model.view.task, (model.view.front, model.view.task))


def places(fields, holds, seen):
    """Types before what stands in each field, after it, and in its place. `seen`: which field, where, what it held before and
    after, and what his record says."""
    def script(v):
        yield [plan("Write before it", "Write after it", "Write something else")]
        for text, place in (("one ", "start"), (" three", "end"), ("four", "replace")):
            for n, field in enumerate(fields):
                time.sleep(0.3)
                was = holds(v)[n]
                yield [type_into(v.need(*field), text, place=place)]
                time.sleep(0.5)
                seen.append((n, place, was, holds(v)[n], v.last))
        return "It is written."
    return script


def placed(name, fields, seen):
    """Each text is where it belongs, or he says that it did not go and nothing has been typed."""
    if not check(f"{name}: he got through it", len(seen) == 3 * len(fields), seen): return
    end = lambda s: repr(s if len(s) < 60 else s[:25] + " … " + s[-25:])
    stand = owned = 0
    where = {"start": ("before what stands there", lambda was: "one " + was), "end": ("after it", lambda was: was + " three"), "replace": ("in its place", lambda was: "four")}
    for n, place, was, now, line in seen:
        said, whole = where[place]
        right = now.strip("\n").lower() == whole(was).strip("\n").lower()   # TextEdit makes "one" "One"
        check(f"{name}: {fields[n]}: {said}", right or now == was and "failed" in line, f"{end(was)} became {end(now)}; {line}")
        stand += right
        owned += not right and now == was and "failed" in line
    note(f"   {name}: of {len(seen)} texts {stand} stand where they belong, {owned} he says he could not write and has not, {len(seen) - stand - owned} are WRONG")


def carets(app, field):
    """What a field of the page says of its text, and what becomes of a cursor set in it as he sets it: by accessibility, and by the
    page itself (how much stands before the cursor, how much is selected, how much there is). Then the keys for the same."""
    def tell(what, *wish):
        said = user("caret", app, field, *wish)
        time.sleep(0.4)
        note(f"   {app}, {field}: {what}: {said}\n              the page: {model.caret[1:]}")
    def away(): user("click", *spot(app, "AXTextField", "Line")); time.sleep(0.4)
    away(); tell("as he sets it for the end", "n", 0)
    tell("once more, with the keyboard there", "n", 0)
    away(); tell("as he sets it for all of it", 0, "n")
    tell("the end, by the length of the value", "v", 0)
    tell("the start", 0, 0)
    for keys in ("cmd+down", "cmd+a", "cmd+up"):
        user("key", keys)
        time.sleep(0.4)
        tell(f"after {keys}")


def at_its_place():
    """Where in a field his text goes: a long note, a field of one line of AppKit's, and the three kinds of a page's in two browsers."""
    user("click", *spot("TextEdit", "AXTextArea", ""))   # their cursor stands in the middle of it
    if not text(): user("type", "Buy milk. 12 × 7 = 84")
    seen = []
    scenario("place in a note", places([("textarea",)], lambda v: [text()], seen), "change my note", app="TextEdit", asks=0)
    placed("place in a note", ["the text"], seen)

    seen = []
    def finds(v):
        yield [plan("Look for a word"), key("cmd+f")]
        yield [type_into(v.need("textfield"), "two", place="replace")]
        yield from places([("textfield",)], lambda v: [v.need("textfield").value or ""], seen)(v)
        yield [key("Escape")]
        return "Found."
    scenario("place in a line", finds, "look for a word in it", app="TextEdit", asks=0)
    placed("place in a line", ["the search field"], seen)

    for name in ("Safari", "Chrome"):
        model.holds, model.caret, seen = [0], [0], []
        app = browse(name, f"{BASE}/place.html")
        if not check(f"place in {name}: the page is there", until(lambda: model.holds[0] and user("find", app, "AXTextField", "Line", quiet=True), 40), model.holds): continue
        ready(app)
        for field in ("Rich", "Lines"): carets(app, field)
        scenario(f"place in {name}", places([("textarea", "Lines"), ("textarea|group|textfield", "Rich"), ("textarea|group|textfield", "Short")], lambda v: model.holds[2:], seen), "change what stands there", app=app, asks=0)
        placed(f"place in {name}", ["a textarea", "a contenteditable", "one of one paragraph"], seen)
    close("Google Chrome")


def silent(v):
    yield [plan("Wait", "Write"), wait(4)]          # it is stopped meanwhile
    yield [wait(3)]
    yield [write("into the silence. ")]             # a model that does not listen
    return "TextEdit does not answer."


def tours(v):
    yield [plan("Look round"), *(key(f"cmd+{n}") for n in range(1, 5))]
    yield [key("cmd+t"), key("cmd+w"), key("cmd+n"), key("cmd+w")]
    yield [key("cmd+Up"), key("cmd+["), key("cmd+]"), key("cmd+[")]
    return "That is all of it."


def record(v, seen, name):
    """What his record says of the last step, and what is selected in the Finder after it. Among icons accessibility names
    nothing that is selected, but the line at the window's foot says how many are."""
    foot = [e.value for e in v.elements if e.role == "statictext" and "available" in (e.value or "")]
    seen[name] = v.last, (user("selected", "Finder") or "").splitlines(), " ".join(foot)
    picture(f"finder-{name}")


def among_icons(seen):
    def script(v):
        yield [plan("Look at it as icons", "Choose one", "Open it"), key("cmd+1")]
        (OUT / "finder-icons.txt").write_text(v.text)
        record(v, seen, "before")
        one = v.need("file", "one.txt")
        yield [press(one)]
        record(v, seen, "icon")
        yield [click(one.x, one.y, count=2)]
        return "I was not allowed to open it."
    return script


UNDER = (200, 60, 760, 460)   # so that the first file lies under his card while the chat is open


BESIDE = (60, 300, 760, 380)  # and so that it does not


def again(seen, name, times):
    """One file, pressed so many times at the same spot, while its place is watched."""
    def script(v):
        yield [plan("Look at it as icons", "Choose the first one"), key("cmd+1")]
        one, scale = v.need("file", "one.txt"), width() / v.width
        seen["watch"] = Watch((round(one.x * scale), round(one.y * scale)))
        time.sleep(0.5)
        for n in range(times):
            yield [press(v.need("file", "one.txt"))]
            record(v, seen, f"{name}{n + 1}")
        return "It is chosen."
    return script


class Cover:
    """A small window of another app's over a point (pt), and what AppKit names there meanwhile."""
    def __init__(self, x, y, height=20):
        self.run = subprocess.Popen([USER, "cover", str(x - 60), str(y - height // 2), "120", str(height)], stdout=subprocess.PIPE, text=True)
        time.sleep(1.5)
        self.watch = Watch((x, y))
        time.sleep(0.5)

    def off(self):
        """It goes. How often it was pressed until then."""
        self.watch.end()
        self.run.terminate()
        self.pressed = self.run.stdout.read().split()
        return self

    def tell(self, name, line, under):
        """He says that something else lies there, and does not press that."""
        check(f"{name}: he says that something else lies there", "failed" in line and "something else lies there" in line, line)
        check(f"{name}: the other app's window is not pressed", not self.pressed, self.pressed)
        named = self.watch.named
        if under: check(f"{name}: his card lay over that point, and the other app's window below it", "Tishka" in named["over it"] and named["below it"] == {"user"}, dict(named))
        else: check(f"{name}: the other app's window lay there, and not his card", named["beside it"] == {"user"} and not named["over it"], dict(named))


def in_a_list(seen, name):
    def script(v):
        yield [plan("Look at it as a list", "Choose one", "Choose the other"), key("cmd+2")]
        (OUT / f"{name}.txt").write_text(v.text)
        yield [press(v.need("textfield|statictext", "two.txt"))]
        record(v, seen, f"{name}-row")
        under, scale = v.need("textfield|statictext", "one.txt"), width() / v.width
        cover = seen["cover"] = Cover(round(under.x * scale), round(under.y * scale))
        try:
            yield [press(under)]
            record(v, seen, f"{name}-covered")
        finally:
            cover.off()
        return "The other one is covered."
    return script


def new_folder(seen):
    def script(v):
        yield [plan("Make a folder", "Name it", "Throw it away"), key("cmd+shift+n")]
        seen["new"] = [repr(e) for e in v.elements]
        yield [write("Invoices")]
        yield [key("Return")]
        record(v, seen, "named")
        yield [key("cmd+Delete")]
        return "I was not allowed to throw it away."
    return script


PAGE = "button|statictext"   # in the sidebar of System Settings: buttons on macOS 27, labels on 26


def turns(seen):
    """Page after page by the sidebar, the last one by its place, and one button on some of them. He may take 30 steps."""
    def script(v):
        def opens(page, step, there):
            yield [step]
            line = v.last
            for n in range(5):   # its title comes before what stands on it on one system, and after that on the other
                title = re.search(r'^== Front window: System Settings(?: · "(.*)")?$', v.text, re.M)
                if came := bool(title and there(title[1])): break
                yield [wait(1 + n / 10 + len(seen) / 100)]
            seen.append((page, came, line, title and title[1]))
        yield [plan("Open the settings", "Look at the pages"), call("open", target="System Settings")]
        for n in range(8):
            if v.front == "System Settings" and v.find(PAGE, "Appearance") and v.find("button", "About"): break
            yield [wait(1 + n / 10)]
        for name in ("Appearance", "Sign in", "Software Update Available"):
            if e := v.find(PAGE, name): above(e, "in the sidebar")
        yield from opens("Appearance", press(v.need(PAGE, "Appearance")), lambda title: title == "Appearance" and v.find("button", "Dark"))
        yield [press(v.need("button", "Dark"))]
        yield from opens("General", press(v.need(PAGE, "General")), lambda title: title in ("General", None) and v.find("button", "About"))
        yield from opens("About", press(v.need("button", "About")), lambda title: title == "About" or not v.find("button", "About"))
        yield from opens("Desktop & Dock", press(v.need(PAGE, "Desktop & Dock")), lambda title: title == "Desktop & Dock")
        e = v.need(PAGE, "Accessibility")
        yield from opens("Accessibility", click(e.x, e.y), lambda title: title == "Accessibility")
        yield [wait(1.5)]   # what stands on it may come after its title
        if some := next((e for e in v.elements if e.role == "button" and e.name and e.x > 400), None):
            above(some, "on a page")
            seen.append(some.name)
            yield [press(some)]
        return "That is all of it."
    return script


def above(e, what):
    """A control of the settings and everything it lies in, up to the window: what could tell a page from a button on one."""
    said = f"{e}, {what}:\n" + (user("above", "System Settings", {"button": "AXButton", "statictext": "AXStaticText"}[e.role], e.name or e.value) or "not there")
    with open(OUT / "settings.txt", "a") as f: f.write(said + "\n\n")
    note("   " + said.replace("\n", "\n      "))


def pointed_at():
    """What has its card open has no row below it too."""
    def points():
        until(lambda: model.task.steps == 1, 20)
        nap(0.5)
        once_only("pointed at: his task", model.task.title)
        user("move", width() - 60, 560)
    scenario("pointed at", follows, "have a rest", points, app="TextEdit", asks=0)


def drafted():
    """What stands in the chat's field."""
    return user("value", "tishka", quiet=True) or ""


def waits_its_turn():
    """A message sent while he still answers waits in the field, and goes by itself."""
    note("== waits its turn")
    ready("TextEdit")
    model.begin("waits its turn", None)
    model.talk, model.heard, later = [("It is a long story.", 9 * SLOW), ("Blue.", 0)], [], "what is your favourite colour"
    try:
        ask("tell me a story")
        if check("waits its turn: the first message arrives", until(lambda: model.heard, 10)):
            first = time.time()
            ask(later)
            nap(1)
            picture("waits-its-turn")
            check("waits its turn: the second one stays in the field", drafted() == later and len(model.heard) == 1, f"{drafted()!r}, heard {len(model.heard)}")
            came = until(lambda: len(model.heard) == 2, 20)
            note(f"   the second came {time.time() - first:.1f} s after the first, whose answer took {9 * SLOW:.0f} s")
            check("waits its turn: it goes by itself when he is done", came and later in model.heard[-1], [h[-80:] for h in model.heard])
            nap(1)
            check("waits its turn: the field is empty then", drafted() == "", repr(drafted()))
            picture("waits-its-turn-gone")
    finally:
        model.talk = []


def in_the_chat(name):
    """The person's letters get into the chat's field."""
    for _ in range(3):
        user("type", "a")
        there = until(lambda: drafted().endswith("a"), 1.5)
        user("key", "delete")   # or else it went into the app in front
        if there: return check(f"{name}: the chat has the keyboard", True)
        user("key", "alt+shift+space")
        nap(1)
    return check(f"{name}: the chat has the keyboard", False, user("keyboard", quiet=True))


def into_the_note(name, word):
    """The person types a word, and it has to stand in their note."""
    was = text().count(word)
    user("type", word)
    nap(1)
    check(f"{name} goes into their note", text().count(word) == was + 1, f"the chat's field holds {drafted()!r}, the note ends with {text()[-20:]!r}, the keyboard is with {user('keyboard', quiet=True)}")
    picture(name.split(":")[0].replace(", ", "-").replace(" ", "-"))
    subprocess.run(["open", "-a", "Finder"])   # another app in front frees a keyboard that is lost: the next part begins with a sound one
    until(lambda: user("front") == "Finder", 10)


def by_hot_key_again():
    """The chat is open, the person has clicked elsewhere or been in another app, and wants the chat back by the hot key. Where
    does each letter go? Once in a while, on macOS 26, it did not come into the field."""
    note("== by the hot key again")
    ready("TextEdit")
    if not in_the_chat("by the hot key again"): return
    lost, slow = [], []
    for n in range(28):
        way = ("click", "menu", "apps", "both")[n % 4]
        if way in ("menu", "both") and (edit := spot("TextEdit", "AXMenuBarItem", "Edit")):
            user("click", *edit); until(menus, 3); time.sleep(0.6)
            user("key", "escape"); until(lambda: not menus(), 3)
        else:
            user("click", *(spot("TextEdit", "AXTextArea", "") or (300, 300)))
        time.sleep(0.6)
        if way in ("apps", "both"):
            subprocess.run(["open", "-a", "Finder"]); until(lambda: user("front") == "Finder", 10)
            subprocess.run(["open", "-a", "TextEdit"]); until(lambda: user("front") == "TextEdit", 15)
            time.sleep((0.2, 1.8)[n % 8 // 4])
        before = text()
        note(f"   {n} {way}: the note {before[-12:]!r}, the hot key")
        pressed = time.time()
        user("key", "alt+shift+space")
        time.sleep((1, 0.4)[n % 3 == 2])
        user("type", "a")
        typed = time.time()
        there = until(lambda: drafted().endswith("a"), 1.5)
        if there: slow.append(time.time() - typed)
        else:
            lost.append(f"{n} {way}")
            note(f"      LOST {typed - pressed:.2f} s after the hot key. The note:", repr(text()[-12:]), "| focus in his:", user("focus", "tishka", quiet=True),
                 "| the keyboard is with", user("keyboard", quiet=True), "| his windows\n" + listed(windows("tishka")))
            picture(f"lost-{n}")
            time.sleep(2)
            note("      two seconds later:", repr(drafted()), "| the note:", repr(text()[-12:]))
        user("key", "delete")
        if not drafted() == "" and there: note("      after delete:", repr(drafted()))
        if not there:   # begin again with a sound one
            user("key", "alt+shift+space"); time.sleep(1.5)
            if (user("value", "tishka", quiet=True)) is None: user("key", "alt+shift+space"); time.sleep(1.5)
    check("by the hot key again: every letter came into the field", not lost, lost)
    note("   the slowest letters:", [round(s, 2) for s in sorted(slow)[-5:]])


def keyboard_back():
    """Something else takes the keyboard from the chat for a moment, and he does nothing at all. After that every letter was lost,
    his as well as theirs: on macOS 27 after any menu, on macOS 26 after Spotlight. Now a click elsewhere lets the keyboard go,
    and so does a chat that closes."""
    note("== a menu, no task")
    ready("TextEdit")
    if in_the_chat("a menu, no task") and (edit := spot("TextEdit", "AXMenuBarItem", "Edit")):
        user("click", *edit)
        check("a menu, no task: it opened", until(menus, 3))
        nap(1)
        user("key", "escape")
        until(lambda: not menus(), 3)
        nap(1)
        into_the_note("a menu, no task: what they type after it", "then")

    note("== Spotlight, no task")
    ready("TextEdit")
    if in_the_chat("Spotlight, no task"):
        user("key", "cmd+space")
        nap(2)
        picture("spotlight")
        note("   the keyboard is with", user("keyboard", quiet=True))
        user("key", "escape")
        nap(1)
        user("type", "q")
        check("Spotlight, no task: they go on in the chat after it", until(lambda: drafted().endswith("q"), 1.5), drafted())
        user("key", "delete")
        user("key", "alt+shift+space")   # and that closes it
        nap(1)
        into_the_note("Spotlight, no task: what they type once the chat is closed", "later")


def in_the_finder(name, script, words, asks, fine=lambda question: False, at=None):
    """A task in the folder's own window, whatever the one before has left there. His questions, refused but for those that are
    `fine`. `at`: where the window is to stand."""
    subprocess.run(["open", "-a", "Finder"])
    until(lambda: user("front") == "Finder", 10)
    user("key", "escape", "alt+cmd+w")
    nap(1)
    subprocess.run(["open", str(FOLDER)])
    until(lambda: any(FOLDER.name in w.name for w in windows("Finder")), 20)
    if at: note("   the window stands at", user("place", "Finder", *at))
    if mine := [box(w) for w in windows("Finder") if FOLDER.name in w.name]:   # a click where nothing is: then nothing is selected
        x, y, w, h = mine[0]
        user("click", x + w * 0.8, y + h * 0.7)
        user("key", "alt+cmd+a")   # Deselect All: on macOS 27 the first file was selected all the same, once
    asked = []
    def refuses():
        while until(lambda: questions.up or model.over.is_set(), 60) and questions.up:
            asked.append(questions.up[2])
            picture(f"{name}-asks".replace(" ", "-"))
            answer(fine(asked[-1]))
    scenario(name, script, words, refuses, app="Finder", asks=asks)
    note("   his record:\n" + model.view.done)
    return asked


FOLDER = DOCS / "live-folder"


def folder():
    shutil.rmtree(FOLDER, ignore_errors=True)
    FOLDER.mkdir()
    (FOLDER / "one.txt").write_text("1")
    (FOLDER / "two.txt").write_text("2")
    desktop = pathlib.Path.home() / "Desktop"
    desktop.mkdir(exist_ok=True)
    (desktop / "on the desktop.txt").write_text("3")


def finder_keys():
    """Another view, a tab, a window, back and up ask nothing."""
    folder()
    in_the_finder("finder keys", tours, "look round in there", asks=0)
    check("finder keys: each went through", "failed" not in model.view.done and model.view.done.count("cmd+") == 12, model.view.done)


def finder():
    """Files, and the names of rows, are clicked, also under his own card. Opening a file and deleting ask."""
    folder()
    seen, nothing = {}, ("", [], "")
    asked = in_the_finder("finder icons", among_icons(seen), "open the first one", asks=1)
    icons = (OUT / "finder-icons.txt").read_text() if (OUT / "finder-icons.txt").exists() else ""
    check("finder icons: the files are on the list", all(f'file "{name}"' in icons for name in ("one.txt", "two.txt")), icons[-1500:])
    note("   a file on the desktop is on that list:", 'file "on the desktop.txt"' in icons)
    line, _, foot = seen.get("icon", nothing)
    before = seen.get("before", nothing)[2]
    check("finder icons: a file is clicked", 'clicked file "one.txt"' in line, line)
    check("finder icons: and selected", "1 of 2 selected" in foot and "selected" not in before, f"{before!r}, then {foot!r}: see finder-icon.png")
    check("finder icons: a double click asks", asked and "one.txt" in asked[0] and "×2" in asked[0], asked)

    for name, at in (("finder list", BESIDE), ("finder list under", UNDER)):
        in_the_finder(name, in_a_list(seen, name), "choose the second one", asks=0, at=at)
        line, chosen, _ = seen.get(f"{name}-row", nothing)
        check(f"{name}: the name of a row is clicked", "clicked" in line and "two.txt" in line, line)
        check(f"{name}: and the row is selected", "two.txt" in chosen and "one.txt" not in chosen, chosen)
        line, chosen, _ = seen.get(f"{name}-covered", nothing)
        check(f"{name}: a row with something over it is not selected", chosen and "one.txt" not in chosen, chosen)
        if cover := seen.pop("cover", None): cover.tell(name, line, under=at is UNDER)

    # Under his own card, twice: the second time the card is back, with the pointer on it that he has left there. And beside it,
    # where his drop lies the second time.
    for name, times, at in (("finder under", 2, UNDER), ("finder twice", 2, BESIDE)):
        asked = in_the_finder(name, again(seen, name, times), "choose the first one", asks=0, fine=lambda question: True, at=at)
        check(f"{name}: no question names the Dock", not any("Dock" in q or "without a name" in q for q in asked), asked)
        for n in range(times):
            line, _, foot = seen.get(f"{name}{n + 1}", nothing)
            check(f"{name}: press {n + 1} selects the file", 'clicked file "one.txt"' in line and "1 of 2 selected" in foot, (line, foot))
        if watch := seen.pop("watch", None):
            watch.end()
            if at is UNDER: watch.tell(name, "Finder")
            else: check(f"{name}: with his drop on it, it is still the Finder's", all(names == {"Finder"} for names in watch.named.values()), dict(watch.named))

    asked = in_the_finder("finder folder", new_folder(seen), "make a folder for the invoices", asks=3, fine=lambda question: "elete" not in question)
    check("finder folder: there is a list after ⌘⇧N", seen.get("new"), seen.get("new"))
    check("finder folder: the Return is asked about as a name", len(asked) > 1 and "Return" in asked[1] and "run or open" not in asked[1], asked)
    check("finder folder: the question for ⌘⌫ says what that does, and no more", len(asked) > 2 and asked[2].endswith("? It moves it to the Trash."), asked[2:])
    there = sorted(f.name for f in FOLDER.iterdir() if f.name[0] != ".")
    check("finder folder: it has its name, and nothing is gone", there == ["Invoices", "one.txt", "two.txt"], there)
    user("key", "escape", "alt+cmd+w")


ROWS = ["five.txt", "four.txt", "one.txt", "six.txt"]   # the first of the list, as the Finder sorts them


def row_by_row(seen, times):
    """The rows under his card, from below to above: so his drop, which lies right below the pointer, is never over the next one.
    Each is pressed only when the card, which makes way for a press, is back."""
    def script(v):
        yield [plan("Look at it as a list", "Choose one after the other"), key("cmd+2")]
        scale = width() / v.width
        for n in range(times):
            row = v.need("textfield|statictext", ROWS[-1 - n % len(ROWS)])
            at = round(row.x * scale), round(row.y * scale)
            covered = bool(until(lambda: his_card_over(*at), 3))
            yield [press(row)]
            seen.append((row.value, at, covered, v.last, (user("selected", "Finder") or "").splitlines()))
        return "Each of them was chosen."
    return script


def his_card_over(x, y): return any(w.layer == "27" and 0 <= x - a < c and 0 <= y - b < d for w in windows("tishka") for a, b, c, d in [box(w)])


def asked_himself(what):
    """What his own process has answered to a question of his reader's (live/patch.sh has it noted)."""
    return [line for line in (OUT / "app.log").read_text(errors="replace").splitlines() if line.startswith(f"asked himself {what}")]


def often():
    """Many presses on what lies under his card. In run 10, on macOS 27, the first one of a task was answered by his own card, on the
    reader's thread, and SwiftUI ended him for that; in run 9 the same press had gone well."""
    folder()
    for name in ("three", "four", "five", "six"): (FOLDER / f"{name}.txt").write_text(name)
    before = len(asked_himself("at"))
    for x in (200, 400):   # the names lie under his field, and then under the buttons beside it
        name, seen = f"often {x}", []
        in_the_finder(name, row_by_row(seen, 14), "choose one after the other", asks=0, at=(x, 31, 600, 460))
        check(f"{name}: 14 presses, all under his card", len(seen) == 14 and all(covered for _, _, covered, _, _ in seen), [(at, covered) for _, at, covered, _, _ in seen])
        check(f"{name}: each of them chose its row", seen and all("clicked" in line and chosen == [row] for row, _, _, line, chosen in seen), [s for s in seen if s[4] != [s[0]] or "clicked" not in s[3]])
    check("often: he is there after it", here(), runs[-1].poll())
    answers = asked_himself("at")[before:]
    check("often: his own process was asked at every press, as when he crashed", len(answers) >= 28, len(answers))
    check("often: and has answered as a whole, with nothing in his windows asked", all("Application" in a for a in answers), [a for a in answers if "Application" not in a][:3])
    user("key", "escape", "alt+cmd+w")


def presses_the_text(seen):
    def script(v):
        yield [plan("Click into the note"), wait(1)]
        note_ = v.need("textarea")
        cover = seen["cover"] = Cover(*spot("TextEdit", "AXTextArea", ""), height=30)
        try:
            yield [press(note_)]
            seen["covered"] = v.last
            picture("covered-twice")
        finally:
            cover.off()
        yield [press(v.need("textarea"))]   # the same with nothing but his card over it
        seen["free"] = v.last
        return "I have clicked there."
    return script


def covered_twice():
    """What he means lies under his card, and under another app's window as well. In the Finder everything asks; here it is a note, in
    an app where a click on something without a name needs no question."""
    ready("TextEdit")
    note("   the window stands at", user("place", "TextEdit", 200, 40, 620, 240))
    seen = {}
    def looks():
        while until(lambda: questions.up or model.over.is_set(), 30) and questions.up:
            picture("covered-twice-asks")
            answer(False)
    scenario("covered twice", presses_the_text(seen), "click into my note", looks, app="TextEdit", asks=0)
    if check("covered twice: there was a window over it", "cover" in seen): seen["cover"].tell("covered twice", seen.get("covered", ""), under=True)
    check("covered twice: with that window gone he clicks the note", "clicked textarea" in seen.get("free", ""), seen.get("free"))
    user("place", "TextEdit", 79, 56, 673, 439)   # where it was: the parts after this one click into its middle


def yes_under_his_card():
    """A question about what lies under his card, and a yes: the card is there for the question, goes once more, and the press arrives."""
    folder()
    seen = {}
    def script(v):
        yield [plan("Look at it as icons", "Open the first one"), key("cmd+1")]
        one, scale = v.need("file", "one.txt"), width() / v.width
        seen["watch"] = Watch((round(one.x * scale), round(one.y * scale)))
        time.sleep(0.5)
        yield [click(one.x, one.y, count=2)]
        seen["line"] = v.last
        yield [wait(2)]
        return "It is open."
    opened = lambda: any("one.txt" in w.name for w in windows("TextEdit"))
    asked = in_the_finder("yes under", script, "open the first one", asks=None, fine=lambda question: True, at=UNDER)
    check("yes under: he asks about the file", asked and "one.txt" in asked[0] and "×2" in asked[0], asked)
    check("yes under: and about nothing else", len(asked) == 1, asked[1:])   # should TextEdit take its time, he may ask whether to go back to the Finder
    check("yes under: after the yes the file is open", until(opened, 10), (seen.get("line"), listed(windows("TextEdit"))))
    if watch := seen.get("watch"):
        watch.end()
        check("yes under: his card lay over it, and below that was the Finder", "Tishka" in watch.named["over it"] and "Finder" in watch.named["below it"], dict(watch.named))
        check("yes under: his card is away for the look and once more for the press, and back within 1.5 s", len(watch.gone) >= 2 and max(watch.gone) < 1.5, watch.gone)
    if opened():   # the other parts find their note as it was
        subprocess.run(["open", "-a", "TextEdit"])
        until(lambda: user("front") == "TextEdit", 10)
        user("key", "cmd+w")
        if not until(lambda: not opened(), 5): note("   the file is still open:\n" + listed(windows("TextEdit")))


def clicks_at(at, seen):
    def script(v):
        yield [plan("Wait", "Click there"), wait(1.5)]
        scale = v.width / width()
        yield [click(round(at[0] * scale), round(at[1] * scale))]
        seen.append(v.last)
        yield [wait(1)]
        return "I have clicked there."
    return script


def under_his_card():
    """A click by its place, on a page that lies under his card: it gets there, and the card comes back, also when he is stopped just then."""
    model.holds, model.caret = [0], [0]
    app, at = browse("Chrome", f"{BASE}/place.html"), (512, 168)   # the page's heading: under his card while he works, just below it afterwards
    if not check("under his card: the page is there", until(lambda: model.holds[0] and user("find", app, "AXTextField", "Line", quiet=True), 40), model.holds): return
    note("   the window stands at", user("place", app, 22, 38, 980, 636))
    user("click", *spot(app, "AXTextField", "Line"))   # the keyboard is in the page, and not in the address bar
    nap(1)
    for name, stop in (("under his card", False), ("under his card, stopped", True)):
        watch, seen, before = [], [], len(model.said)
        def looks():
            until(lambda: model.task.steps == 1, 20)
            time.sleep(0.3)
            watch.append(Watch(at, stop))
            while until(lambda: questions.up or model.over.is_set() or stop, 20) and questions.up: answer(True)
        scenario(name, clicks_at(at, seen), "click on the heading", looks, app=app, asks=0, stopped=stop)
        nap(1)
        watch[0].end().tell(name, "Google Chrome")
        came = model.said[before:]
        if stop: note("   the page got", came or "no press")
        else: check(f"{name}: the press gets to the page, once", len(came) == 1 and came[0].startswith("pressed H1"), (came, seen))
        check(f"{name}: his card is on the screen", windows("tishka"), listed(windows()))
        if stop: continue
        # The task is over and the card is small again: what lies below it is theirs, whatever the size of his window is. His click may
        # have left the pointer there, and with it on the island the tiles unfold: it goes away first, and the look is without it.
        user("move", width() - 60, 560)
        nap(1.5)
        was, before = below_his_card(windows("tishka")), len(model.said)
        note(f"   his window goes on for {was} pt below the field; at {at} a mouse would hit", user("under", *at, 0.1))
        user("click", *at)
        check(f"{name}: their own click just below the card gets to the page", until(lambda: len(model.said) > before, 3), was)
        nap(1)
        note("   with their pointer left there, his windows\n" + listed(windows("tishka")))
        picture("below-his-card")
    close("Google Chrome")


def a_label():
    """Among the settings: a page in their sidebar is free, a label on macOS 26 and a button on 27. A button on a page asks."""
    seen, asked = [], []
    def says():
        while until(lambda: questions.up or model.over.is_set(), 60) and questions.up:
            asked.append(questions.up[2])
            picture(f"settings-asks-{len(asked)}")
            answer("“About”" in asked[-1])   # that is a page inside a page: the next one is chosen from there
    scenario("a label", turns(seen), "show me round in the settings", says, app="TextEdit")
    note("   his record:\n" + model.view.done)
    pages, buttons = [s for s in seen if isinstance(s, tuple)], ["Dark", "About"] + [s for s in seen if isinstance(s, str)]
    for page, came, *how in pages: check(f"a label: the page {page} opened", came, how)
    check("a label: all five pages were tried", len(pages) == 5, pages)
    check("a label: he asks about the buttons on the pages, each once, and about no page", len(asked) == len(buttons) and all(f"“{b}”" in q for b, q in zip(buttons, asked)), (buttons, asked))
    close("System Settings")


def hangs():
    """An app that hangs."""
    hung = int((subprocess.run(["pgrep", "-x", "TextEdit"], capture_output=True, text=True).stdout.split() or ["0"])[0])
    if not check("hangs: TextEdit runs", hung): return
    model.careful = lambda action: "does not say" in action
    def held_still():
        until(lambda: model.task.steps == 1, 20)
        nap(1)
        os.kill(hung, signal.SIGSTOP)
        note("   TextEdit is held still")
        if check("hangs: there is a next step", until(lambda: model.task.steps >= 2, 40)):
            check("hangs: the model hears that it does not answer", "does not answer" in model.view.text, model.view.text[-500:])
        for _ in range(4):
            if not until(lambda: questions.up or len(tasks_over()) > before, 40) or not questions.up: break
            picture("hangs-asks")
            answer(True)
    before = len(tasks_over())
    try:
        scenario("hangs", silent, "write it down there", held_still, app="TextEdit")
    finally:
        os.kill(hung, signal.SIGCONT)
        model.careful = lambda action: False
    asked = questions.since(model.task.began or time.time())
    check("hangs: one question at most", len(asked) <= 1, [q[2] for q in asked])
    note("   his record:\n" + model.view.done)
    check("hangs: no step takes long", max([s for s, _, _ in model.task.own] or [0]) < 10 * SLOW, [round(s, 1) for s, _, _ in model.task.own])
    nap(2)
    note("   TextEdit goes on. The note ends with", repr(text()[-60:]))


class Watch:
    """One point of the screen (pt) while he works: which window a mouse would hit there, by AppKit's word, where his card is, and
    what AppKit names below the card while that is up: this is what he goes by.
    With `stop` the person presses Esc twice as soon as the card has left the screen."""
    def __init__(self, at, stop=False):
        self.at = at
        self.run = subprocess.Popen([USER, "under", *map(str, at), "90", *(["stop"] if stop else [])], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)

    def end(self):
        self.run.terminate()
        self.seen = [(float(t) - start, what) for t, what in (line.rstrip("\n").split(" ", 1) for line in self.run.stdout if line.endswith("\n"))]
        note(f"   for a mouse at {self.at}, and his card:\n" + "\n".join(f"      {t:7.2f}  {what.replace(chr(9), ' | ')}" for t, what in self.seen))
        self.named, self.gone, left = collections.defaultdict(set), [], None   # by where the card was; and for how long it was away
        owner = lambda window: window.rsplit(" ", 1)[0]
        for t, what in self.seen:
            if "\t" not in what: continue
            hit, card, below = what.split("\t")
            if card == "away":
                left = left or t
                where = "away"
            else:
                if left: self.gone.append(round(t - left, 2))
                left, (x, y, w, h) = None, map(int, re.match(r"(-?\d+),(-?\d+) (\d+)x(\d+)", card).groups())
                where = "over it" if x <= self.at[0] < x + w and y <= self.at[1] < y + h else "beside it"
                if where == "over it": self.named["below it"].add(owner(below))
            self.named[where].add(owner(hit))
        if left: self.gone.append(999)
        return self

    def tell(self, name, app):
        """The card lay over it, left for it, and came back; and nobody took the Dock for what lies there."""
        check(f"{name}: his card lay over that point", "Tishka" in self.named["over it"], dict(self.named))
        check(f"{name}: below the card AppKit names {app} there, while the card is up", self.named["below it"] == {app}, dict(self.named))
        check(f"{name}: with the card away it is {app}'s", app in self.named["away"], dict(self.named))
        check(f"{name}: the card is back 0.5 s after the look, and after the press: within 1.5 s", self.gone and max(self.gone) < 1.5, self.gone)


def slow_finger():
    """A right click whose button is let go only after the menu has come up: what is under the pointer by then?"""
    note("== slow finger")
    ready("TextEdit")
    at = bar()
    files = lambda: {(str(f.relative_to(OUT)), f.stat().st_mtime) for f in (OUT / "claude").rglob("*")}
    before = files()
    def slowly(at, his):
        user("down", *at, "right")
        down, opened = time.time(), until(lambda: menus(his=his), 2)
        if not opened: note("   no menu is seen among all the windows while the button is down:\n" + listed(windows()))
        time.sleep(0.5)
        if his: picture("menu-held")
        user("up", *at, "right")
        note(f"   the button was down for {time.time() - down:.1f} s; the pointer {at}, the menu {opened}")
        nap(1.5)
        return opened
    if over := spot("TextEdit", "AXTextArea", ""):
        slowly(over, his=False)
        note("   the control, the same in TextEdit: its menu is", "still open" if menus() else "gone")
        if menus(): user("key", "escape")
        time.sleep(1)
    opened = slowly(at := bar() or at, his=True)
    check("menu: a slow right click opens it and chooses nothing", opened and files() == before, f"opened {bool(opened)}, still open {bool(menus(his=True))}; new or changed in Claude Code's folder: {sorted(files() - before)}")
    picture("menu-let-go")
    note("   the island after it:\n" + "\n".join(line for line in island().splitlines() if "AXMenu" not in line)[:3000])
    if menus(his=True): user("key", "escape")


def guarded():
    """The same paste with Apple's switch for developers, which guards the clipboard from one app."""
    subprocess.run(["defaults", "write", "app.tishka.Tishka", "EnablePasteboardPrivacyDeveloperPreview", "-bool", "yes"])
    app = begin_app()
    try:
        nap(4)
        pasting("guarded clipboard")
        dismiss()
        slow_finger()   # here, where nothing comes after it that a button left down could spoil
    finally:
        app.terminate()
        subprocess.run(["defaults", "delete", "app.tishka.Tishka", "EnablePasteboardPrivacyDeveloperPreview"])   # the films are of him as he is


# --- how fast he is, and what he does without a model ------------------------------------------------------------------

COUNTER = pathlib.Path("/tmp/live/counter.log")
COLOURS = ["Red", "Green", "Blue", "White", "Black", "Grey", "Pink", "Gold", "Brown", "Violet", "Orange", "Silver"]
OLD = "LIVE_OLD" in os.environ   # an app from before he could do anything without a model
figures = []   # (what, how many, of what)


def figure(what, number, of): figures.append((what, number, of)); note(f"   MEASURED {what}: {number:.0f} {of}")


def counter():
    """The app that writes down when what was pressed, new and in front."""
    close("Counter")
    COUNTER.unlink(missing_ok=True)
    subprocess.run(["open", "/tmp/live/Counter.app"])
    if not until(lambda: windows("Counter"), 20): raise RuntimeError("the counting app did not come")
    nap(1)


def pressed(since=0):
    """What the counting app has seen pressed, each with its moment by the Mac's clock."""
    seen = [line.split(" ", 1) for line in COUNTER.read_text().splitlines()] if COUNTER.exists() else []
    return [(float(t), what) for t, what in seen if float(t) >= since]


def said(since=0):
    """The same of the page with many links."""
    seen = [s.split(" ", 1)[1].rsplit(" ", 1) for s in model.said if s.startswith("many ")]
    return [(float(t), what) for what, t in seen if float(t) >= since]


def command(words, seconds=12, during=lambda: None, seen=pressed):
    """Something he does without a model: when Return went down, how it ended, and what was pressed after it."""
    model.begin(words, None)   # should it reach a model after all, that one does nothing
    if user("front") == "UserNotificationCenter": dismiss()   # it takes the keyboard
    before = len(commands_over())
    at = ask(words)
    during()
    until(lambda: len(commands_over()) > before, seconds)
    state, ms = (commands_over()[before:] or [("nothing", "0")])[0]
    nap(0.4)
    if state != "done" and model.over.wait(6 * SLOW): nap(1)   # what he has not found is a model's, and the next words wait for its answer
    did = seen(at)
    note(f"   “{words}”: {state} in {ms} ms; pressed: " + (", ".join(f"{what} +{(t - at) * 1000:.0f} ms" for t, what in did) or "nothing"), "| a model was asked" if model.task.steps or model.over.is_set() else "")
    return at, state, int(ms), did


def a_minute(did):
    """So many of them would fit into a minute, by the time between the first and the last."""
    return 60 * (len(did) - 1) / max(did[-1][0] - did[0][0], 0.001) if len(did) > 1 else 0


def speed():
    """How fast he presses, by the clock of what is pressed. Skydive is said to manage 300 clicks a minute: 200 ms each."""
    counter()
    if not OLD:
        note("== one command, by its name")
        ready("Counter")
        waits, ms = [], []
        for name in COLOURS[:6]:
            at, state, took, did = command(f"press {name}")
            check(f"speed: “press {name}” presses that, once", state == "done" and [what for _, what in did] == [name], (state, did))
            waits += [(t - at) * 1000 for t, _ in did[:1]]
            ms.append(took)
        if waits: figure("one command, from Return to the press", sorted(waits)[len(waits) // 2], "ms")
        figure("one command, by his own log", sorted(ms)[len(ms) // 2], "ms")

        note("== twelve in one sentence")
        for n in range(3):
            at, state, took, did = command(", ".join(f"press {name}" for name in COLOURS))
            check("speed: twelve in one sentence, each once and in that order", state == "done" and [what for _, what in did] == COLOURS, (state, did))
            figure("twelve in one sentence", a_minute(did), "a minute")
        check("speed: a sentence of commands is faster than 300 a minute", min(n for w, n, _ in figures if w == "twelve in one sentence") > 300)

    everything = {}
    def many(v):
        yield [plan("Press them all"), *(press(v.need("button", name)) for name in COLOURS)]
        return "All pressed."
    def places(v):
        yield [plan("Click them all"), *(click(e.x, e.y) for e in (v.need("button", name) for name in COLOURS))]
        return "All clicked."
    def one_by_one(v):
        yield [plan("Press them one by one"), press(v.need("button", COLOURS[0]))]
        for name in COLOURS[1:8]: yield [press(v.need("button", name))]
        return "All pressed."
    for name, script, words, wanted in (("many presses", many, "press them all", COLOURS), ("many clicks", places, "click them all", COLOURS), ("one by one", one_by_one, "press them one by one", COLOURS[:8])):
        for n in range(1 if name == "one by one" else 2):
            scenario(name, script, words, app="Counter", asks=0)
            did = pressed(model.task.began)
            everything[name] = did
            check(f"{name}: each once and in that order", [what for _, what in did] == wanted, did)
            figure({"many presses": "a model's twelve presses in one reply", "many clicks": "a model's twelve clicks at a place in one reply", "one by one": "a model that answers at once, a press a reply"}[name], a_minute(did), "a minute")
            if did: figure(f"{name}, from Return to the first", (did[0][0] - model.task.began) * 1000, "ms")
    if not OLD:
        for name in ("many presses", "many clicks"): check(f"{name}: faster than 300 a minute", a_minute(everything[name]) > 300, f"{a_minute(everything[name]):.0f}")


def endurance():
    """The same twelve over and over: whether he ever misses one, or asks what he should have read."""
    counter()
    ready("Counter")
    lost = total = 0
    for n in range(10):
        def script(v):
            yield [plan("Press them all, ten times"), *(press(v.need("button", name)) for _ in range(10) for name in COLOURS)]
            return "All pressed."
        scenario("endurance", script, "press them all ten times", app="Counter", asks=0)
        did = [what for _, what in pressed(model.task.began)]
        total += 120; lost += 120 - len(did)
        check(f"endurance {n + 1}: 120, each in its order", did == COLOURS * 10, len(did))
    figure("endurance, not pressed", lost, f"of {total}")


def by_name():
    """What he finds by its name, without a model."""
    counter()
    note("== by name")
    ready("Counter")
    names = lambda did: [what for _, what in did]
    def one(words, *wanted, state="done", **more):
        at, ended, ms, did = command(words, **more)
        check(f"by name: “{words}”", ended == state and names(did) == list(wanted), (ended, did, island()[-700:] if ended != state else ""))
        return at, ms, did

    def grey(words):
        one(words, state="stopped")
        check(f"by name: “{words}”: he says why", until(lambda: "greyed out" in island(), 3), island()[:900])
    grey("press Never")                                    # nobody has opened that menu yet
    one("press Stamp", "Stamp")
    one("open the Lab menu and press Stamp", "Stamp")
    check("by name: the menu is gone after it", until(lambda: not menus(), 3))
    one("open the Lab menu")
    check("by name: the menu is open", until(menus, 3))
    picture("lab-menu")
    user("key", "escape")
    until(lambda: not menus(), 3)
    grey("press Never")
    grey("press Shy")                                      # its menu has said so by now
    one("press Later and press Fresh", "Later", "Fresh")   # that one comes 0.6 s after it
    one("press Shy", "Shy")                                # it can be chosen since "Later", and its menu does not know
    one("press Slow and press Slow and press Slow", "Slow", "Slow", "Slow")   # greyed out for 0.15 s after each
    one("press the Size button and choose Large", "Size Large")
    one("press the Size button")
    check("by name: the choice is open", until(menus, 3))
    user("key", "escape")
    until(lambda: not menus(), 3)
    one("press Remember me", "Remember me")
    one("type Berlin in the City field")
    city = user("find", "Counter", "AXTextField", "City") or ""
    check("by name: the word is in its field", "Berlin" in city, city)
    one("press Shuffle", "Shuffle")
    for words in ("press Red", "press Xylophone"):         # there are two now of the one, and none of the other
        one(words, state="failed")
        check(f"by name: “{words}” is left to a model", model.over.is_set())

    def allow():
        if check("by name: Send asks", until(lambda: questions.up, 10)): answer(True)
    one("press Send", "Send", during=allow, seconds=20)

    long = ("all work and no play makes Jack a dull boy " * 14).strip()
    subprocess.run(["open", "-a", "TextEdit", str(DOCS / "live.txt")])
    ready("TextEdit")
    at, state, ms, _ = command(f"type {long}", seconds=30)
    there = text()   # TextEdit begins a sentence with a capital, whoever writes it
    odd = next((n for n, (a, b) in enumerate(zip(there.lower(), long.lower())) if a != b), None)
    check("by name: a long text is there whole", state == "done" and long.lower() in there.lower(), (state, len(there), len(long), there[odd or 0:][:40], long[odd or 0:][:40]))
    if ms: figure("typing", len(long) / (ms / 1000), "characters a second")


def on_pages():
    """The same in browsers, on a page of three thousand links, as they are started by anybody: nothing asks for their tree beforehand."""
    names = lambda did: [what for _, what in did]
    for browser in ("Safari", "Chrome"):
        note(f"== on a page, {browser}")
        name, start = BROWSERS[browser]
        close(name)
        subprocess.Popen([*start, f"{BASE}/many.html"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        until(lambda: windows(name), 40)
        nap(4)
        ready(name)
        def one(words, *wanted, state="done", measured=True):
            at, ended, ms, did = command(words, seen=said)
            check(f"{browser}: “{words}”", ended == state and names(did) == list(wanted), (ended, did))
            if measured: figure(f"{browser}, “{words}”", ms, "ms")
        one("press History", "history")                          # the browser has a menu of that name, and the page has only begun to say what is on it
        one("press Tick", "ticked")
        one("press Entry 7", "link 7")
        one("press Entry one hundred", state="failed", measured=False)
        one("нажми на новую папку", "folder")
        one("press Tick and press Entry 3 and press Tick", "ticked", "link 3", "ticked")
        for words in ("press Twin", "press Entry 1500", "press Tock", "press Nowhere"):   # two of the one, the next two are far below, and there is none of the last
            one(words, state="failed")
            check(f"{browser}: “{words}” is left to a model", model.over.is_set())
        one("press Grey", state="stopped")
        at, ended, ms, _ = command("type cats in the Search field", seen=said)
        check(f"{browser}: the word is in the field", ended == "done" and until(lambda: "wrote cats" in names(said(at)), 3), (ended, said(at)))
        figure(f"{browser}, a word into the Search field", ms, "ms")
        model.pages.clear()
        subprocess.Popen(["open", "-a", name, f"{BASE}/other.html"])   # another page has a process of its own, and that has been asked nothing
        until(lambda: "/other.html" in model.pages, 20)
        nap(1)
        ready(name)
        one("press Tack", "tacked")
        picture(f"many-{browser}")


def in_a_row():
    """Sentences of several commands, in the apps that everybody has."""
    note("== in a row")
    ready("TextEdit")
    at, state, ms, _ = command("open Calculator and press 1 and press 2 and press multiply and press 7 and press equals", seconds=25)
    shown = user("tree", "Calculator", 14, quiet=True) or ""
    check("in a row: 84 on the calculator", state == "done" and "84" in shown, (state, ms, shown[-600:]))
    figure("Calculator opened and six keys pressed", ms, "ms")
    close("Calculator")

    model.pages.clear()
    subprocess.run(["open", "-a", "Safari"])
    ready("Safari")
    at, state, ms, _ = command(f"press cmd+l, type 127.0.0.1:{PORT}/second.html and press Return", seconds=25)
    check("in a row: the page was opened", state == "done" and until(lambda: "/second.html" in model.pages, 8), (state, ms, model.pages))
    figure("an address typed and opened", ms, "ms")

    ready("TextEdit")
    before = len(windows("TextEdit"))
    at, state, ms, _ = command("new window and type Buy milk")
    check("in a row: a new window with those words", state == "done" and until(lambda: len(windows("TextEdit")) > before, 5) and "Buy milk" in text(), (state, len(windows("TextEdit")), before, text()[-80:]))
    at, state, ms, _ = command("press cmd+z and close the window", seconds=20)
    note("   closed:", state, ms, "windows", len(windows("TextEdit")), "of", before)
    picture("in-a-row")
    if spot("TextEdit", "AXButton", "Delete"): user("press", "TextEdit", "AXButton", "Delete")

    at, state, ms, _ = command("quit TextEdit", seconds=25)
    check("in a row: TextEdit has quit", state == "done" and until(lambda: subprocess.run(["pgrep", "-x", "TextEdit"], capture_output=True).returncode, 8), (state, ms))
    note_up()


def said_first():
    """What people say before anything else: a site, a search, how big a page is, a picture of the screen, how loud it is."""
    note("== said first")
    def went(words, app, *wanted):
        at, state, ms, _ = command(words, seconds=25)
        came = until(lambda: user("front") == app, 10)
        shown = until(lambda: next((w for w in wanted if w.lower() in (user("tree", app, 12, quiet=True) or "").lower()), None), 20)   # Notes begins a line with a capital
        check(f"said first: “{words}” in {app}", state == "done" and came and shown, (state, ms, user("front"), shown))
        figure(f"“{words}”", ms, "ms")
        picture(f"first-{len(figures)}")
        note("   he says:", says())
    says = lambda: " / ".join(re.findall(r"AXStaticText/- title=.*? value=(.*?) @", island())[-2:])
    ready("TextEdit")
    for words in ("type hello and send it", "refresh", "second tab", "write \"I'm late\" to Ana and press enter"):
        was = text()
        command(words, seconds=5)
        check(f"said first: “{words}” is left to a model", model.over.is_set() and text() == was, (model.over.is_set(), text()[-80:]))
    ready("TextEdit")
    user("key", "cmd+down")   # a note that has just been opened has its cursor at the top
    _, state, ms, _ = command("type sales went up and down")
    check("said first: a text goes on until they plainly say what to do", state == "done" and until(lambda: text().endswith("sales went up and down"), 5), (state, ms, text()[-80:]))
    _, state, ms, _ = command("press Delete 4 times")
    check("said first: “press Delete 4 times”", state == "done" and until(lambda: text().rstrip().endswith("sales went up and"), 5), (state, ms, text()[-80:]))
    figure("“press Delete 4 times”", ms, "ms")
    ready("TextEdit")
    went("open YouTube", "Safari", "youtube.com")
    close("Google Chrome")   # the parts before have left tabs in it
    subprocess.Popen([*CHROME, f"{BASE}/other.html"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    until(lambda: windows("Google Chrome"), 40)
    nap(4)
    ready("Google Chrome")
    went("google cats and dogs", "Google Chrome", "google.com/search?q=cats", "google.com/sorry")
    went("открой ютуб и найди там котов", "Google Chrome", "youtube.com/results?search_query=")
    went("open wikipedia.org", "Google Chrome", "wikipedia.org")
    # A page has to come first, and then a field in it.
    for _ in range(2):   # an alert of the system's can come up over it, and then no field has the keyboard
        dismiss()
        model.said.clear()
        _, state, ms, _ = command(f"open {BASE}/late.html and type hello there and press enter", seconds=25)
        if state == "done" or not windows("UserNotificationCenter"): break
    check("said first: a page that has just been opened gets the words when it has a field for them", state == "done" and until(lambda: "late sent hello there" in model.said, 5), (state, ms, model.said[-3:]))
    figure("a page opened, a field waited for (2200 ms) and written in", ms, "ms")
    went("open wikipedia.org and type Berlin and press enter", "Google Chrome", "wikipedia.org/wiki/Berlin")
    went("open Google and type cats and press enter", "Google Chrome", "google.com/search?q=cats", "google.com/sorry")
    note("   fields there:", [l.strip()[:160] for l in (user("tree", "Google Chrome", 30, quiet=True) or "").splitlines() if re.search("AXTextArea|AXComboBox|AXTextField", l)][:4])

    subprocess.Popen(["open", "-a", "Google Chrome", f"{BASE}/other.html"])
    until(lambda: "/other.html" in model.pages, 20)
    nap(2)
    ready("Google Chrome")
    def tall():
        found = re.search(r"(\d+)x(\d+)", (user("find", "Google Chrome", "AXButton", "Tack") or "").split("\t")[-1])
        return found and int(found[2])
    size = tall()
    _, state, ms, _ = command("zoom in")
    check("said first: “zoom in”", state == "done" and until(lambda: (tall() or 0) > size, 5), (state, ms, size, tall()))
    _, state, ms, _ = command("уменьши масштаб")
    check("said first: «уменьши масштаб»", state == "done" and until(lambda: tall() == size, 5), (state, ms, size, tall()))
    model.pages.clear()
    _, state, ms, _ = command("обнови страницу")
    check("said first: «обнови страницу»", state == "done" and until(lambda: "/other.html" in model.pages, 8), (state, ms, model.pages))

    desk = lambda: {p.name for p in (pathlib.Path.home() / "Desktop").glob("*.png")}
    before = desk()
    _, state, ms, _ = command("take a screenshot")
    check("said first: “take a screenshot” leaves a picture on the desktop", state == "done" and until(lambda: desk() - before, 20), (state, ms, desk() - before))

    # By the address in its bar: a tab has the name of its page.
    address = lambda: (re.findall(r"desc=Address and search bar value=(\S+)", user("tree", "Google Chrome", 12, quiet=True) or "") or [""])[0]
    for words, wanted in (("second tab", "google.com"), ("перейди на третью вкладку", "youtube.com"), ("first tab", "/other.html"), ("the last tab", "/other.html"), ("go to tab 4", "wikipedia.org")):
        _, state, ms, _ = command(words)
        check(f"said first: “{words}”", state == "done" and until(lambda: wanted in address(), 8), (state, ms, address()))
    command("the last tab")
    _, state, ms, _ = command("search this page for Word 12")
    field = lambda: (re.findall(r"AXTextField\S* title=.*? desc=Find.*? value=(.*?) [@(]", user("tree", "Google Chrome", 14, quiet=True) or "") or [""])[0]
    check("said first: “search this page for Word 12”", state == "done" and until(lambda: field() == "Word 12", 8), (state, ms, field(), user("focus", "Google Chrome")))
    picture("first-find-chrome")
    user("key", "escape")

    lines = pathlib.Path.home() / "Documents/lines.txt"
    lines.write_text("one\ntwo\nthree\nfour\nfive\n")
    subprocess.run(["open", "-a", "TextEdit", str(lines)])
    nap(2)
    ready("TextEdit")
    user("key", "cmd+up")
    _, state, ms, _ = command("press the down arrow three times and type here ")
    check("said first: “press the down arrow three times and type here”", state == "done" and until(lambda: "\nherefour\n" in text() or "\nhere four\n" in text(), 5), (state, ms, text()))
    was = text()
    _, state, ms, _ = command("найди в этом документе слово five")
    bar_ = lambda: re.findall(r"AXTextField/AXSearchField.*? value=(.*?) [@(]", user("tree", "TextEdit", 14, quiet=True) or "")
    check("said first: «найди в этом документе слово five» in TextEdit", state == "done" and until(lambda: "five" in bar_(), 8) and lines.read_text().count("five") == 1, (state, ms, bar_()))
    picture("first-find-textedit")
    user("key", "escape")
    nap(1)
    check("said first: the document is as it was", text() == was, text())

    went("open the Sound settings", "System Settings", "title=Sound")
    went("открой настройки клавиатуры", "System Settings", "title=Keyboard")
    ours = lambda: [w for w in windows() if w.layer == "0" and w.owner in ("TextEdit", "Google Chrome", "System Settings", "Safari", "Counter")]
    def in_sight():   # of each window: how much of it is on the screen, in hundredths
        sx, sy, sw, sh = map(int, user("visible").split())
        out = []
        for w in ours():
            x, y, ww, wh = map(int, re.match(r"(-?\d+),(-?\d+) (\d+)x(\d+)", w.frame).groups())
            out.append(100 * max(0, min(x + ww, sx + sw) - max(x, sx)) * max(0, min(y + wh, sy + sh) - max(y, sy)) // max(ww * wh, 1))
        return out
    was = in_sight()
    _, state, ms, _ = command("покажи рабочий стол")
    check("said first: «покажи рабочий стол» sweeps every window aside", state == "done" and until(lambda: max(in_sight(), default=0) < 20, 8), (state, ms, was, in_sight(), listed(ours())))
    figure("“покажи рабочий стол”", ms, "ms")
    picture("first-desktop")
    _, state, ms, _ = command("верни окна")
    check("said first: «верни окна» brings them back", state == "done" and until(lambda: min(in_sight(), default=0) >= 90, 8), (state, ms, was, in_sight()))
    note("   in front now:", user("front"), "| he says:", says())
    went("open TextEdit", "TextEdit", "lines.txt")
    _, state, ms, _ = command("mission control")
    nap(1.5)
    picture("first-mission-control")
    note("   “mission control”:", state, ms, "| windows of the Dock:", len(windows("Dock")), "| in front:", user("front"))
    user("key", "escape")
    nap(1.5)
    subprocess.run(["open", "-a", "Notes"])
    until(lambda: windows("Notes"), 20)
    nap(3)
    for name in ("Continue", "Get Started", "Not Now", "OK", "", "Cancel"):   # with the first note it asks for iCloud
        if not name: user("key", "cmd+n"); nap(3)
        elif user("find", "Notes", "AXButton", name, quiet=True): note("   Notes for the first time:", name, user("press", "Notes", "AXButton", name)); nap(2)
    ready("TextEdit")
    went("new note and type milk and honey", "Notes", "milk and honey")
    holds = lambda: subprocess.run(["osascript", "-e", "clipboard info"], capture_output=True, text=True).stdout.strip()
    subprocess.run("printf zebra | pbcopy", shell=True)
    _, state, ms, _ = command("press enter and take a screenshot and paste it")
    check("said first: “take a screenshot and paste it” pastes the picture and not what was copied before", state == "done" and ("PNG" in holds() or "TIFF" in holds()) and "zebra" not in (user("tree", "Notes", 14, quiet=True) or ""), (state, ms, holds()))
    figure("“press enter and take a screenshot and paste it”", ms, "ms")
    nap(2)
    picture("first-pasted")

    loud = lambda: subprocess.run(["osascript", "-e", "get volume settings"], capture_output=True, text=True).stdout.strip()
    note("   how loud it is:", loud())
    has = "output volume:missing" not in loud()
    for words, wanted in (("volume 40", "output volume:40,"), ("louder", "output volume:52,"), ("выключи звук", "output muted:true"), ("sound on", "output muted:false"), ("громкость 20", "output volume:20,")):
        _, state, ms, _ = command(words)
        now = loud()
        if has: check(f"said first: “{words}”", state == "done" and wanted in now, (state, ms, now))
        else: note(f"   “{words}”:", state, ms, now, "| he says:", island()[-200:].replace("\n", " / "))
    close("Google Chrome")


def a_reminder():
    """The day and the time of a reminder: on macOS 27 the time calls itself a field, and takes text only once it has been pressed."""
    note("== a reminder")
    subprocess.run(["open", "-a", "Reminders"])
    until(lambda: windows("Reminders"), 30)
    nap(4)
    for name in ("Continue", "Not Now", "Get Started", "Continue", "Not Now", "OK"):   # it introduces itself
        if user("find", "Reminders", "AXButton", name, quiet=True): note("   Reminders for the first time:", name, user("press", "Reminders", "AXButton", name)); nap(1.5)
    ready("Reminders")
    fields = lambda: [l.strip()[:170] for l in (user("tree", "Reminders", 30, quiet=True) or "").splitlines() if re.search(r"AX(TextField|Button)\S* .*(Date|Time|QuickBar|Location)", l)]
    user("key", "cmd+n"); nap(1.5)
    user("type", "Call the dentist"); nap(0.7)
    picture("reminder-new")
    _, state, ms, _ = command("press Add Date and type 12/28/2026 and press enter")
    note("   its little fields:", fields())
    holds = lambda *words: any(w in (user("tree", "Reminders", 30, quiet=True) or "") for w in words)
    check("a reminder: the day goes into its field", state == "done" and until(lambda: holds("12/28/26", "12/28/2026", "Dec 28"), 5), (state, ms, fields()))
    name = "Add Time" if platform.mac_ver()[0].startswith("26.") else "Time"   # what is written on it
    _, state, ms, _ = command(f"press {name} and type 10:00 AM and press enter")
    nap(1)
    picture("reminder-time")
    check(f"a reminder: and so does the time, by “{name}”", state == "done" and until(lambda: holds("10:00"), 5), (state, ms, fields()))
    figure(f"“press {name} and type 10:00 AM and press enter”", ms, "ms")
    # ⌘N makes a reminder and no window: the one that is there stays where it is.
    frames = lambda: [w.frame for w in windows("Reminders") if w.layer == "0"]
    was = frames()
    _, state, ms, _ = command("new window and move it to the right", seconds=25)
    check("a reminder: no new window came up, and the old one was not moved", state != "done" and frames() == was, (state, ms, was, frames(), island()[-200:].replace("\n", " / ")))
    close("Reminders")


def side_by_side():
    """Windows where he is told to put them, and what the Mac does by itself in one row with the rest."""
    note("== windows side by side")
    x, y, w, h = map(int, user("visible").split())
    half = round(w / 2)
    left, right, full, top = (x, y, half, h), (x + half, y, w - half, h), (x, y, w, h), (x, y, w, round(h / 2))
    note("   the screen without the menu bar and the Dock:", (x, y, w, h))
    frame = lambda app: next((tuple(map(int, re.match(r"(-?\d+),(-?\d+) (\d+)x(\d+)", v.frame).groups())) for v in windows(app) if v.layer == "0"), None)
    near = lambda a, b: bool(a) and all(q is None or abs(p - q) <= 3 for p, q in zip(a, b))
    # Safari on macOS 27 is never less than 574 wide: it keeps to the side it was sent to.
    wide = lambda a, b: bool(a) and None not in b and a[2] > b[2] and near((a[1], a[3]), (b[1], b[3])) and near((a[0] if b[0] == x else a[0] + a[2],), (b[0] if b[0] == x else b[0] + b[2],))
    def put(words, wanted):
        _, state, ms, _ = command(words, seconds=25)
        good = until(lambda: all(near(frame(app), to) or app == "Safari" and wide(frame(app), to) for app, to in wanted.items()), 4)
        check(f"windows: “{words}”", state == "done" and good, (state, ms, {app: frame(app) for app in wanted}, wanted))
        figure(f"windows: “{words}”", ms, "ms")
    ready("TextEdit")
    was = frame("TextEdit")
    put("window left", {"TextEdit": left})
    put("окно вправо", {"TextEdit": right})
    put("maximize", {"TextEdit": full})
    put("top half", {"TextEdit": top})
    put("поставь окно по центру", {"TextEdit": (x, y + round((h - top[3]) / 2), w, top[3])})
    subprocess.run(["open", "-g", "-a", "Safari"])
    until(lambda: windows("Safari"), 30)
    put("Safari on the left and TextEdit on the right", {"Safari": left, "TextEdit": right})
    picture("windows-two")
    put("сафари справа текст эдит слева", {"Safari": right, "TextEdit": left})
    put("maximize Safari", {"Safari": full})
    # An app that is not running yet, and of two windows the one that a command has just brought up.
    close("Safari")
    ready("TextEdit")
    put("Safari on the left", {"Safari": left})
    ready("TextEdit")
    frames = lambda: [tuple(map(int, re.match(r"(-?\d+),(-?\d+) (\d+)x(\d+)", v.frame).groups())) for v in windows("TextEdit") if v.layer == "0"]
    old = frames()
    _, state, ms, _ = command("new window and move it to the right", seconds=25)
    check("windows: only the new one is moved", state == "done" and until(lambda: len(frames()) > len(old) and near(frames()[0], right), 4) and all(o in frames() for o in old), (state, ms, old, frames()))
    figure("windows: “new window and move it to the right”", ms, "ms")
    picture("windows-new")
    user("key", "cmd+w"); nap(1)
    if len(frames()) > len(old): user("key", "cmd+d"); nap(1)   # it asks whether to keep an empty one
    note("   and closed again:", frames(), "| in front:", user("front"))
    close("Calculator")
    put("open Calculator and center the window", {"Calculator": (None, None, None, None)})
    c = frame("Calculator")
    check("windows: the calculator that has just come up is in the middle", c and abs(c[0] + c[2] / 2 - (x + w / 2)) <= 3 and abs(c[1] + c[3] / 2 - (y + h / 2)) <= 3, c)
    put("Calculator on the right", {"Calculator": (x + half, y, None, None)})   # it has one size only
    # A browser's windows glide while it is told that somebody reads its screen.
    subprocess.Popen(CHROME + ["about:blank"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    until(lambda: windows("Google Chrome"), 60)
    nap(3)
    note("   Chrome is told that somebody reads:", user("read", "Google Chrome", "on"))
    nap(3)
    put("Google Chrome on the left and TextEdit on the right", {"Google Chrome": left, "TextEdit": right})
    note("   Chrome still knows it:", user("read", "Google Chrome"))
    user("read", "Google Chrome", "off")
    picture("windows-chrome")
    close("Google Chrome")
    loud = lambda: subprocess.run(["osascript", "-e", "get volume settings"], capture_output=True, text=True).stdout.strip()
    dark = lambda: subprocess.run(["defaults", "read", "-g", "AppleInterfaceStyle"], capture_output=True, text=True).stdout.strip() == "Dark"
    _, state, ms, _ = command("volume 30, dark mode and open TextEdit")
    check("windows: “volume 30, dark mode and open TextEdit”", state == "done" and until(dark, 5) and ("volume:30," in loud() or "missing" in loud()) and user("front") == "TextEdit", (state, ms, dark(), loud(), user("front")))
    figure("“volume 30, dark mode and open TextEdit”", ms, "ms")
    _, state, ms, _ = command("светлая тема и громкость 50")
    check("windows: «светлая тема и громкость 50»", state == "done" and until(lambda: not dark(), 5) and ("volume:50," in loud() or "missing" in loud()), (state, ms, dark(), loud()))
    # What a window that fills a space of its own makes of it.
    _, state, ms, _ = command("full screen")
    nap(3)
    note("   in full screen:", state, frame("TextEdit"))
    _, state, ms, _ = command("window left")
    nap(3)
    note("   “window left” there:", state, ms, frame("TextEdit"), "| he says:", island()[-200:].replace("\n", " / "))
    picture("windows-full")
    if (frame("TextEdit") or full)[2] >= width(): user("key", "ctrl+cmd+f"); nap(3)
    note("   out of it:", frame("TextEdit"))
    user("place", "TextEdit", *was)


def in_russian():
    """As it is dictated: no commas, the letters of a shortcut as they sound, and Russian names for what stands there in English."""
    note("== in Russian, on a Mac in English")
    ready("TextEdit")
    says = lambda: " / ".join(re.findall(r"AXStaticText/- title=.*? value=(.*?) @", island())[-2:])
    def told(words, good, what):
        _, state, ms, _ = command(words, seconds=25)
        ok = until(good, 8)
        check(f"in Russian: «{words}» {what}", state == "done" and ok, (state, ms, user("front"), text()[-60:], says()))
        figure(f"«{words}»", ms, "ms")
        picture(f"russian-{len(figures)}")
    has = lambda name: user("find", "TextEdit", "AXButton", name, quiet=True)
    count = lambda: len([w for w in windows("TextEdit") if w.layer == "0"])
    was = count()
    told("открой текст эдит сделай новый напечатай молоко и хлеб", lambda: count() > was and text().lower() == "молоко и хлеб", "makes a document and writes in it")
    told("нажми энтер напечатай сыр", lambda: text().lower() == "молоко и хлеб\nсыр", "goes to the next line")
    told("нажми команд цэ", lambda: True, "is a shortcut")
    told("нажми команд эф", lambda: has("Done"), "opens the bar that finds")
    told("нажми готово", lambda: not has("Done"), "presses Done")
    # The word typed last still waits to be corrected, and that takes away what ⌘A has selected.
    pasted = lambda: subprocess.run(["pbpaste"], capture_output=True, text=True, env=dict(os.environ, LANG="en_US.UTF-8")).stdout
    told("нажми энтер напечатай масло", lambda: text().lower().endswith("\nмасло"), "goes on")
    told("скопируй весь текст", lambda: pasted().lower() == "молоко и хлеб\nсыр\nмасло", "copies all of it")
    note("   copied:", repr(pasted()))
    told("напечатай сметана", lambda: text().lower() == "сметана", "writes in the place of what is selected")
    told("сотри всё", lambda: text() == "", "empties the document")
    told("напечатай сметана", lambda: text().lower() == "сметана", "writes into the empty document")
    told("сотри всё и напечатай сливки", lambda: text().lower() == "сливки", "writes in the place of all that was there")
    told("сотри всё", lambda: text() == "", "empties the document")
    # The same for a model, which says where in a text its words go.
    seen = []
    def anew(v):
        for words, place in (("сметана", "replace"), ("сливки", "replace"), ("раз ", "start")):
            yield [type_into(v.need("textarea"), words, place=place)]
            seen.append(text())
        return "Written."
    scenario("in Russian: a word that waits to be corrected", anew, "замени слово", app="TextEdit", asks=0)
    check("in Russian: a model's words stand in the place of the one that waits to be corrected, and before it",
          [s.lower() for s in seen] == ["сметана", "сливки", "раз сливки"], seen)
    shown = count()
    told("сверни текст эдит", lambda: count() == shown - 1, "puts its window into the Dock")
    subprocess.run(["open", "-a", "TextEdit"]); nap(2)
    ready("TextEdit")
    user("key", "cmd+w"); nap(1)
    if has("Delete"): user("press", "TextEdit", "AXButton", "Delete"); nap(1)
    address = lambda: " / ".join(w.name for w in windows("Safari") if "борща" in w.name)   # above the page stand only the words
    told("открой сафари найди рецепт борща", lambda: user("front") == "Safari" and address(), "searches in Safari")
    note("   its address:", address())
    told("закрой вкладку в сафари", lambda: not address(), "closes the tab")
    ready("TextEdit")


def after_start():
    """The next command right after an app has been started: the chat's field has to get the keyboard at the first press."""
    note("== the next command, right after an app has started")
    ready("TextEdit")
    for n in range(12):
        gone = subprocess.run(["killall", "Safari"], stderr=subprocess.DEVNULL).returncode == 0
        until(lambda: not windows("Safari"), 8); nap(1)
        note(f"   round {n + 1}, Safari was there: {gone}")
        command("открой сафари найди рецепт борща", seconds=25)
        time.sleep((0, 0.5, 1, 2)[n % 4])
        command("закрой вкладку в сафари", seconds=10)
    for n in range(4):
        subprocess.run(["killall", "Calculator"], stderr=subprocess.DEVNULL); until(lambda: not windows("Calculator"), 8); nap(1)
        command("открой калькулятор", seconds=25)
        command("нажми 7", seconds=10)
    note("   presses:", presses)


def selects():
    """⌘A while a correction of the last word is still to come."""
    note("== what becomes of ⌘A")
    ready("TextEdit")
    user("key", "cmd+n"); nap(1)
    for way in ("cmd+a", "ax", "ax0", "cmd+up", "alt+left", "left", "up"):
        for words in ("сыр", "one two\\nhello", "Hello"):
            note(f"   {words!r}, {way}, only looked at:", user("all", "TextEdit", words, 0.7, 0.4, "", way))
            for gap in (0, 60):
                note(f"   {words!r}, {way}, X after {gap} ms:", user("all", "TextEdit", words, 0.7, 0.4, gap, way, "X"))
    picture("selects")


def quits():
    """Quit from his menu while he holds a key down. The very last thing."""
    note("== quit")
    ready("TextEdit")
    app = runs[-1]
    model.begin("quit", holds)
    model.task.began = ask("hold the right arrow")
    until(lambda: model.task.steps == 1, 20)
    nap(1.5)
    note("   what is held while he holds the right arrow:", user("held"))
    user("click", *bar(), "right")
    check("quit: the menu opens while he works", until(lambda: menus(his=True), 5))
    picture("quit-menu")
    note("   the row:", user("find", "tishka", "AXMenuItem", "Quit Tishka (v"))
    note("   with his menu open he is at step", model.task.steps, "| held:", user("held"))
    was, at = text(), time.time()
    note("   pressed:", user("press", "tishka", "AXMenuItem", "Quit Tishka (v"))
    gone = until(lambda: app.poll() is not None, 10)
    if not gone and (menu := menus(his=True)):   # by its place, should it hide its rows
        x, y, w, h = map(int, re.match(r"(-?\d+),(-?\d+) (\d+)x(\d+)", menu[0].frame).groups())
        note("   the last row by its place:", user("at", x + w // 2, y + h - 16, "press"))
        at, gone = time.time(), until(lambda: app.poll() is not None, 10)
    check("quit: the process ends within 5 s", gone and time.time() - at < 5, f"{time.time() - at:.2f} s, exit code {app.poll()}")
    nap(1)
    check("quit: no window of his is left", not windows("tishka"), listed(windows("tishka")))
    held = user("held")
    check("quit: no key and no button is held", held.startswith("keys [] buttons []"), held)
    nap(4)
    check("quit: nothing more is written", text() == was, repr(text()[-80:]))
    picture("quit")


if __name__ == "__main__":
    serve()
    main()
