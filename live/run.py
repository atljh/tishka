#!/usr/bin/env python3
"""A live run on a Mac nobody sits at: the real app, real apps, real keys and clicks, and a script in place of the model.

It plays both ends. As the model it answers the app's requests by a scenario, from the very element list the app sends.
As the person at the Mac it presses the hot keys, types into the chat, answers questions and gets in the way.
"""
import http.server, json, os, pathlib, re, signal, subprocess, sys, threading, time, traceback

if os.environ.get("CI") != "true":
    sys.exit("This takes over the mouse and the keyboard: it runs only on a machine that nobody uses.")

HERE = pathlib.Path(__file__).resolve().parent
OUT = pathlib.Path(os.environ["LIVE_OUT"])
APP = os.environ["LIVE_APP"]
USER = os.environ["LIVE_USER"]
PORT = 48211
BASE = f"http://127.0.0.1:{PORT}"
DOCS = pathlib.Path.home() / "Documents"
start = time.time()


def note(*words):
    line = f"{time.time() - start:7.2f}  " + " ".join(str(w) for w in words)
    print(line, flush=True)
    with open(OUT / "run.log", "a") as f:
        f.write(line + "\n")


# --- what one step shows ---------------------------------------------------------------------------------------------

class Element:
    def __init__(self, n, role, name, value, x, y, window):
        self.n, self.role, self.name, self.value, self.x, self.y, self.window = n, role, name, value, x, y, window

    def __repr__(self):
        return f"#{self.n} {self.role} {self.name!r} = {self.value!r} @{self.x},{self.y}"


class View:
    """One step as the model reads it."""
    LINE = re.compile(r'^#(\d+) (\w+)(?: ("(?:[^"\\]|\\.)*"))?(?: = ("(?:[^"\\]|\\.)*"))? @(-?\d+),(-?\d+)$')

    def read(self, text, picture):
        self.text, self.picture = text, picture
        front = re.search(r"^Front app: (.*)\. Screen: (\d+)x(\d+) pixels\.$", text, re.M)
        self.front, self.width = front[1], int(front[2])
        self.done = text.split("Done so far:\n", 1)[1].split("\n\nFront app:", 1)[0]
        self.elements, window = [], ""
        for line in text.split("Windows and their elements:\n", 1)[1].split("\n"):
            if line.startswith("== "):
                window = line[3:]
            elif m := self.LINE.match(line):
                say = lambda s: json.loads(s) if s else None
                self.elements.append(Element(int(m[1]), m[2], say(m[3]), say(m[4]), int(m[5]), int(m[6]), window))

    def find(self, role, *names, last=False):
        called = lambda e: (e.name or (e.value if e.role == "statictext" else "") or "").strip().lower()   # plain text has no name, only a value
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
def press(e): return call("press_element", element=e.n)
def type_into(e, text): return call("type_into", element=e.n, text=text)
def key(keys, times=1): return call("key", keys=keys, repeat=times)
def write(text): return call("type", text=text)
def click(x, y, count=1, button="left"): return call("click", x=x, y=y, button=button, count=count, modifiers="")
def show(e, text, last=False): return call("show_element", element=e.n, text=text, last=last)


# --- the model -------------------------------------------------------------------------------------------------------

class Model:
    def __init__(self):
        self.lock = threading.RLock()
        self.view = View()
        self.script = self.running = None
        self.tool = "use_computer"
        self.over = threading.Event()
        self.answered = None          # when the last reply went out: the time to the next request is his own
        self.gaps, self.checks, self.steps = [], [], 0
        self.careful = lambda action: False
        self.failure = None
        self.said, self.arrivals, self.pages = [], [], []

    def begin(self, script, tool="use_computer"):
        with self.lock:
            self.script, self.running, self.tool, self.failure = script, None, tool, None
            self.steps, self.answered = 0, None
            self.over.clear()

    def reply(self, body):
        names = [t["function"]["name"] for t in body.get("tools", [])]
        messages = body["messages"]
        system = messages[0]["content"] if messages[0]["role"] == "system" else ""
        content = messages[-1]["content"]
        text = content if isinstance(content, str) else "\n\n".join(p["text"] for p in content if p["type"] == "text")
        picture = not isinstance(content, str) and any(p["type"] == "image_url" for p in content)
        with self.lock:
            if '"consequential"' in system:
                action = text.split("\n", 1)[0]
                answer = bool(self.careful(action))
                self.checks.append((action, answer))
                note("   check:", action, "->", "ask" if answer else "fine")
                return json.dumps({"consequential": answer})
            if '"claim"' in system:
                return json.dumps({"claim": "none", "denied": True})
            if '"shown"' in system:
                return json.dumps({"shown": True})
            if "press_element" in names or "show_element" in names:
                return self.step(text, picture)
            return self.chat(messages, names)

    def chat(self, messages, names):
        if messages[-1]["role"] == "tool" or not names:
            result = messages[-1]["content"]
            note("   the chat hears:", str(result).replace("\n", " ")[:700])
            self.result = str(result)
            self.over.set()
            return "That is what I did."
        words = messages[-1]["content"]
        note("   the chat is asked:", (words if isinstance(words, str) else str(words))[-160:].replace("\n", " "))
        return [(self.tool, {"task": "the scenario"})]

    def step(self, text, picture):
        if self.answered:
            self.gaps.append(time.time() - self.answered)
        self.steps += 1
        self.view.read(text, picture)
        with open(OUT / "steps.log", "a") as f:
            f.write(f"\n===== {time.time() - start:.2f} step {self.steps} picture {picture}\n{text}\n")
        note(f"   step {self.steps}: {self.view.front}, {len(self.view.elements)} elements{', a picture' if picture else ''} | {self.view.done.splitlines()[-1][:200] if self.view.done else ''}")
        try:
            if self.running is None:
                self.running = self.script(self.view)
            answer = next(self.running)
        except StopIteration as done:
            answer = done.value or "Done."
        except Exception as error:
            self.failure = f"{type(error).__name__}: {error}"
            note("   SCENARIO FAILED", self.failure)
            answer = "I could not go on."
        note("   ->", answer if isinstance(answer, str) else "; ".join(f"{n} {json.dumps({k: v for k, v in a.items() if k != 'say'}, ensure_ascii=False)}" for n, a in answer))
        self.answered = time.time()
        return answer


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
        if self.path in ("/page.html", "/second.html"):
            model.pages.append(self.path)
            page = (HERE / "page.html").read_text() if self.path == "/page.html" else "<title>Second page</title><h1>The second page</h1><p>Forty-two.</p>"
            return self.send(page, "text/html; charset=utf-8")
        self.send("", "text/plain", 404)

    def do_POST(self):
        body = self.rfile.read(int(self.headers["Content-Length"]))
        if self.path == "/said":
            model.said.append(body.decode())
            note("   the page says:", body.decode())
            return self.send("", "text/plain")
        answer = model.reply(json.loads(body))
        message = {"role": "assistant", "content": answer if isinstance(answer, str) else None}
        if not isinstance(answer, str):
            message["tool_calls"] = [{"id": f"c{i}", "type": "function", "function": {"name": n, "arguments": json.dumps(a)}} for i, (n, a) in enumerate(answer)]
        self.send(json.dumps({"id": "1", "object": "chat.completion", "choices": [
            {"index": 0, "message": message, "finish_reason": "stop" if isinstance(answer, str) else "tool_calls"}]}))

    def log_message(self, *_): pass


# --- the person ------------------------------------------------------------------------------------------------------

def user(*words, quiet=False):
    done = subprocess.run([USER, *map(str, words)], capture_output=True, text=True, timeout=60)
    if done.returncode and not quiet:
        note("   user", *words, "failed:", done.stderr.strip())
    return done.stdout.strip() if done.returncode == 0 else None


def picture(name):
    subprocess.run(["screencapture", "-x", str(OUT / f"{name}.png")], timeout=30)


def until(what, seconds=20):
    end = time.time() + seconds
    while time.time() < end:
        if (found := what()):
            return found
        time.sleep(0.1)
    return None


def width():
    """The display's, in points."""
    return int(re.search(r"(\d+)x\d+", next(w for w in user("windows").splitlines() if "Menubar" in w or w.startswith("Window Server")).split("\t")[2])[1])


def question(): return user("find", "tishka", "AXButton", "Allow", quiet=True)
def island(): return user("tree", "tishka", 14, quiet=True) or ""


def answer(yes, by="key"):
    """The person's click on Allow or Cancel, or the keys for it."""
    text = island()
    note("   the island asks:", " | ".join(re.findall(r"(?:title|desc|value)=([^\n]*?\?[^\n]*?)(?= (?:title|desc|value)=| @)", text))[:600])
    if by == "key":
        user("key", "cmd+return" if yes else "cmd+escape")
    elif spot := user("find", "tishka", "AXButton", "Allow" if yes else "Cancel"):
        user("click", *spot.split("\t")[0].split(" "))


def ask(words):
    """⌥⇧Space, the words, Return."""
    if "AXText" in (user("focus", "tishka", quiet=True) or ""):   # it has the keyboard already: one writes on
        user("type", words)
        time.sleep(0.2)
        return user("key", "return")
    for n in range(3):
        before = (user("focus", "tishka", quiet=True), (user("windows", "tishka") or "").replace("\n", " / "), user("front"))
        began = time.time()
        user("key", "alt+shift+space")
        if until(lambda: "AXText" in (user("focus", "tishka", quiet=True) or ""), 3):
            break
        note(f"   press {n + 1} brought no field. Before:", *before)
        note("      after:", user("focus", "tishka", quiet=True), (user("windows", "tishka") or "").replace("\n", " / "), user("front"))
        note("      the island:\n" + "\n".join(island().splitlines()[:22]))
    note(f"   the chat's field after {time.time() - began:.2f} s, press {n + 1}:", user("focus", "tishka", quiet=True))
    presses.append(n + 1)
    user("type", words)
    time.sleep(0.2)
    user("key", "return")


results, presses = [], []


def check(name, ok, detail=""):
    results.append((name, bool(ok), str(detail)))
    note("  ", "PASS" if ok else "FAIL", name, f"({detail})" if detail != "" else "")


def scenario(name, script, words, during=lambda: None, tool="use_computer", seconds=60):
    note(f"== {name}")
    model.begin(script, tool)
    ask(words)
    try:
        during()
    except Exception:
        note("   the driver failed:", traceback.format_exc())
    ended = model.over.wait(seconds)
    if not ended:
        note("   it did not end; Esc twice")
        picture(f"stuck-{name}")
        user("key", "escape", "escape")
        model.over.wait(10)
    check(f"{name}: ended by itself", ended and not model.failure, model.failure or "")
    picture(name)
    time.sleep(1)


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
    for _ in range(6):
        if v.find("textfield", "Your name"):
            break
        yield [call("wait", seconds=1)]
    yield [type_into(v.need("textfield", "Your name"), "Ana Petrova")]
    yield [type_into(v.need("textarea", "Notes"), "first\nsecond"), type_into(v.need("textarea|group|textfield", "Message"), "Привет, Ana!")]
    yield [press(v.need("button", "Send"))]
    yield [call("wait", seconds=1)]
    return "Filled in and sent."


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
    yield [call("wait", seconds=1)]
    return "Forty-two." if any("Forty-two" in (e.name or "") + (e.value or "") for e in v.elements) else f"No answer there: {v.elements}"


def where(v):
    yield [plan("Open the Apple menu", "Choose System Settings"), show(v.need("menubaritem", "Apple"), "Open this menu")]
    yield [show(v.need("menuitem", "System Settings"), "Choose this", last=True)]
    return "There it is."


def waits(v):
    yield [plan("Wait", "Write"), call("wait", seconds=4)]
    yield [write("after the user. ")]
    return "Written."


def main():
    server = http.server.ThreadingHTTPServer(("127.0.0.1", PORT), Server)
    threading.Thread(target=server.serve_forever, daemon=True).start()

    home = OUT / "home"
    home.mkdir()
    (home / "settings.json").write_text(json.dumps({
        "provider": "local", "localURL": f"{BASE}/v1/", "localFast": "fast", "localStrong": "strong", "language": "en"}))
    DOCS.mkdir(exist_ok=True)
    (DOCS / "live.txt").write_text("")
    note("trusted:", user("trusted"))
    note("windows before:\n" + (user("windows") or ""))
    env = dict(os.environ, TISHKA_HOME=str(home), CLAUDE_CONFIG_DIR=str(OUT / "claude"))
    app = subprocess.Popen([f"{APP}/Contents/MacOS/tishka"], env=env, stdout=open(OUT / "app.log", "w"), stderr=subprocess.STDOUT)
    film = subprocess.Popen(["screencapture", "-v", "-V", "420", "-x", str(OUT / "live.mov")], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    time.sleep(4)
    note("his windows:\n" + (user("windows", "tishka") or ""))
    note("his tree:\n" + island())
    picture("start")

    scenario("textedit", textedit, "write my three lines")
    value = user("value", "TextEdit") or ""
    lines = "Buy milk\nПозвонить маме\n12 × 7 = 84 ✓"
    check("textedit: the text is there twice", value == lines * 2, repr(value))
    check("textedit: no question", not question())

    scenario("calculator", calculator, "what is 12 times 7 on the calculator")
    check("calculator: 84", "84" in getattr(model, "result", ""), "")

    def allow_send():
        check("page: Send asks", until(question, 40))
        picture("question")
        answer(True)
    scenario("page", page, "fill in the page", allow_send, seconds=90)
    check("page: sent once", model.said.count("submitted Ana Petrova") == 1, model.said)
    note("Safari's tree:\n" + (user("tree", "Safari", 22) or ""))

    def refuse(what):
        def act():
            check(f"{what} asks", until(question, 20))
            check(f"{what} is named", what in island(), "")
            answer(False, by="click")
        return act
    scenario("hover", hover, "open the message from Ana", refuse("Delete"))
    check("hover: nothing deleted", "deleted Ana" not in model.said)
    model.careful = lambda action: "shortcuts" in action
    scenario("agenda", agenda, "what is on the agenda", refuse("shortcuts:"))
    model.careful = lambda action: False

    def somebody_else():
        if until(question, 20):
            model.arrivals.append("Mallory")
            time.sleep(1.5)
            answer(True)
    scenario("rows", rows, "accept Boris", lambda: ([somebody_else() for _ in range(2)], None)[1])
    check("rows: only Boris", "accepted Mallory" not in model.said, model.said)
    scenario("address", address, "go to the second page")
    check("address: it was opened", "/second.html" in model.pages)

    # "Where is it?": he shows, the person presses.
    def follow():
        points = lambda e: (e.x * width() / model.view.width, e.y * width() / model.view.width)
        for step, (role, name) in enumerate([("menubaritem", "Apple"), ("menuitem", "System Settings")]):
            if not until(lambda: model.steps > step and model.view.find(role, name), 15):
                return check(f"where: step {step + 1} came", False)
            time.sleep(1.5)
            picture(f"ring{step + 1}")
            note("   his windows:\n" + (user("windows", "tishka") or ""))
            user("click", *points(model.view.find(role, name)))
    subprocess.run(["open", "-a", "TextEdit"])
    time.sleep(1)
    scenario("where", where, "where are the system settings", follow, tool="show_on_screen")
    check("where: System Settings came", until(lambda: user("front") == "System Settings", 10), user("front"))
    time.sleep(2)
    picture("where-after")
    subprocess.run(["killall", "System Settings"])

    # The menu under a right click: he goes on while it is open.
    note("== menu")
    if spot := user("find", "tishka", "*", "Tishka"):
        user("click", *spot.split("\t")[0].split(" "), "right")
        opened = until(lambda: [w for w in (user("windows", "tishka") or "").splitlines() if "\t101\t" in w], 5)
        check("menu: it opened", opened, opened)
        before = island()
        subprocess.run([f"{APP}/Contents/MacOS/tishka", "fire", "done"], env=dict(os.environ, TISHKA_HOME=str(OUT / "home")), capture_output=True)
        time.sleep(1.5)
        picture("menu")
        check("menu: he goes on while it is open", island() != before)
        user("key", "escape")
        time.sleep(0.5)

    # Somebody else's hands.
    subprocess.run(["open", "-a", "TextEdit"])
    time.sleep(1)
    before = user("value", "TextEdit")
    def moves():
        time.sleep(3)
        steps = model.steps
        user("wiggle", 3)
        check("yields: he keeps still while the pointer moves", model.steps == steps, f"{steps} -> {model.steps}")
    scenario("yields", waits, "write it down", moves)
    check("yields: written all the same", (user("value", "TextEdit") or "").count("after the user.") == 1)

    def elsewhere():
        time.sleep(2.5)
        subprocess.run(["open", "-a", "Calculator"])
        check("elsewhere: he asks before he goes back", until(question, 15))
        subprocess.run(["open", "-a", "TextEdit"])
    subprocess.run(["open", "-a", "TextEdit"])
    time.sleep(1)
    scenario("elsewhere", waits, "write it down again", elsewhere)

    def stop():
        time.sleep(2.5)
        user("key", "escape", "escape")
    subprocess.run(["open", "-a", "TextEdit"])
    time.sleep(1)
    count = (user("value", "TextEdit") or "").count("after the user.")
    note("== stop")
    model.begin(waits)
    ask("write it once more")
    stop()
    time.sleep(4)
    check("stop: nothing written after Esc twice", (user("value", "TextEdit") or "").count("after the user.") == count)
    picture("stopped")

    note("presses of the hot key:", presses)
    check("hot key: the first press opens the chat", all(n == 1 for n in presses), presses)
    gaps = sorted(model.gaps)
    if gaps:
        note(f"his own time between a reply and the next request, {len(gaps)} steps: median {gaps[len(gaps) // 2]:.2f} s, longest {gaps[-1]:.2f} s")
    note("app still runs:", app.poll() is None)
    film.send_signal(signal.SIGINT)
    try:
        film.wait(30)
    except subprocess.TimeoutExpired:
        film.kill()
    app.terminate()
    time.sleep(1)
    note("== the result")
    for name, ok, detail in results:
        note("PASS" if ok else "FAIL", name, "" if ok else detail[:600])
    sys.exit(0 if all(ok for _, ok, _ in results) else 1)


if __name__ == "__main__":
    main()
