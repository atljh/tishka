#!/usr/bin/env python3
"""The real app with real apps, and a real model. What he asks his model goes out on one branch of this repository and the
reply comes back on another; who replies sits on the other side. The person at the Mac is played as in run.py: they say what
they want, let him do what he asks about, press what he shows, and correct him once.

    duet.py ping             whether anybody is there
    duet.py <wish>...        those wishes, one after the other
"""
import run
from run import *
from film import Film, ASIDE


class Talk:
    """Files that go out on one branch, and replies that come in on another."""
    def __init__(self):
        self.pushing, self.fetching = threading.Lock(), threading.Lock()
        self.out, self.back = pathlib.Path("/tmp/live/out"), pathlib.Path("/tmp/live/back")
        self.run = os.environ["DUET"]   # this run, this attempt, this machine
        url = f"https://x-access-token:{os.environ['GITHUB_TOKEN']}@github.com/{os.environ['GITHUB_REPOSITORY']}.git"
        for folder in (self.out, self.back):
            if folder.exists(): continue
            folder.mkdir(parents=True)
            for words in (["init", "-q"], ["remote", "add", "origin", url], ["config", "user.name", "duet"], ["config", "user.email", "duet@example.com"]):
                self.git(folder, *words)

    def git(self, folder, *words):
        try: return subprocess.run(["git", "-C", str(folder), *words], capture_output=True, timeout=40)
        except subprocess.TimeoutExpired: return subprocess.CompletedProcess(words, 1, b"", b"git did not come back")   # the machine's network stalls at times

    def send(self, files):
        with self.pushing:
            for name, data in files.items():
                (self.out / name).write_bytes(data)
            self.git(self.out, "add", "-A")
            self.git(self.out, "commit", "-q", "-m", "asks")
            for n in range(6):
                done = self.git(self.out, "push", "-q", "origin", f"HEAD:refs/heads/duet-ask-{self.run}")
                if done.returncode == 0:
                    return
                note("   not pushed:", done.stderr.decode()[-200:].replace(os.environ["GITHUB_TOKEN"], "…"))
                time.sleep(1)

    def tell(self):
        """The driver's own log goes out as well, every twenty seconds: GitHub shows it only once the run is over."""
        said = b""
        while True:
            time.sleep(20)
            now = (OUT / run.LOG).read_bytes()
            if now != said:
                self.send({"log.txt": now})
                said = now

    def reply(self, n, seconds):
        end = time.time() + seconds
        while time.time() < end:
            with self.fetching:
                if self.git(self.back, "fetch", "-q", "--depth", "1", "origin", f"duet-answer-{self.run}").returncode == 0:
                    found = self.git(self.back, "show", f"FETCH_HEAD:{n}.json")
                    if found.returncode == 0:
                        return json.loads(found.stdout)
            time.sleep(0.5)


class Far(Model):
    def __init__(self):
        super().__init__()
        self.talk, self.count, self.away, self.spoken = Talk(), 0, 0, ""
        self.chats = 0
        self.pending, self.last = 0, 0   # requests nobody has answered yet, and when the last one was

    def begin(self, name, *rest, **more):
        super().begin(name, None)
        self.away, self.spoken, self.chats = 0, "", 0

    def relay(self, body):
        with self.lock: self.pending += 1
        try: return self.pass_on(body)
        finally:
            with self.lock: self.pending, self.last = self.pending - 1, time.time()

    def quiet(self):
        """He says his last word only once he has looked it over, with a request or two of its own."""
        return self.pending == 0 and time.time() - self.last > 3

    def pass_on(self, body):
        names = [t["function"]["name"] for t in body.get("tools", [])]
        messages = body["messages"]
        system = messages[0]["content"] if messages[0]["role"] == "system" else ""
        content = messages[-1]["content"]
        text = content if isinstance(content, str) else "\n\n".join(p["text"] for p in content if p["type"] == "text")
        kind = next((k for k, sign in (("check", '"consequential"'), ("claim", '"claim"'), ("shown", '"shown"')) if sign in system),
                    "step" if "press_element" in names or "show_element" in names else "chat")
        with self.lock:
            self.count += 1
            n = self.count
            if kind == "check":
                self.task.checks += 1
            if kind == "step":
                self.task.steps += 1
                try: self.view.read(text, False)
                except Exception: note("   THAT STEP CANNOT BE READ", traceback.format_exc()[-300:])
                with open(OUT / "steps.log", "a") as f:
                    f.write(f"\n===== {time.time() - start:.2f} {self.task.name}, step {self.task.steps}, request {n}\n{text}\n")
            step, view = self.task.steps, list(self.view.elements) if kind == "step" else []
        note(f"   {n} {kind}:", (text if kind != "step" else f"{self.view.front}, {len(view)} elements | {self.view.last}").replace("\n", " ")[-420:])
        files, pictures = {}, 0
        for message in messages:
            for part in message["content"] if isinstance(message["content"], list) else []:
                if part["type"] == "image_url":
                    pictures += 1
                    files[f"{n}-{pictures}.jpg"] = base64.b64decode(part["image_url"]["url"].split(",", 1)[1])
                    part["image_url"]["url"] = f"{n}-{pictures}.jpg"
        files[f"{n}.json"] = json.dumps({"wish": self.task.name, "body": body}, ensure_ascii=False).encode()
        asked = time.time()
        self.talk.send(files)
        reply = self.talk.reply(n, 170) or {"text": "I could not go on.", "calls": []}
        took = time.time() - asked
        calls = reply.get("calls") or []
        note(f"   {n} -> after {took:.1f} s:", reply.get("text") or "", "; ".join(f"{c['name']} {json.dumps(c.get('arguments', {}), ensure_ascii=False)}" for c in calls))
        with self.lock:
            self.away += took
            for c in calls if kind == "step" else []:
                a = c.get("arguments", {})
                if c["name"] == "show_element":
                    self.ring, self.shown = (step, next((e for e in view if e.n == a["element"]), None)), a.get("text") or ""
                if c["name"] == "show_area":
                    self.ring, self.shown = (step, Element(0, "area", a.get("text"), None, (a["left"] + a["right"]) // 2, (a["top"] + a["bottom"]) // 2, "")), a.get("text") or ""
            if kind == "step":   # with no chat in between, this is his last word
                said = next((c["arguments"].get("result") for c in calls if c["name"] == "done"), None) or (not calls and reply.get("text"))
                if said: self.spoken = said
            if kind == "chat": self.chats += 1
            if kind == "chat" and not calls:
                self.spoken = reply.get("text") or ""
                self.over.set()
        return reply


class Relay(run.Server):
    def do_POST(self):
        body = self.rfile.read(int(self.headers["Content-Length"]))
        if self.path == "/said":
            model.said.append(body.decode())
            note("   the page says:", body.decode())
            return self.send("", "text/plain")
        reply = model.relay(json.loads(body))
        message = {"role": "assistant", "content": reply.get("text") or None}
        if reply.get("calls"):
            message["tool_calls"] = [{"id": f"c{i}", "type": "function", "function": {"name": c["name"], "arguments": json.dumps(c.get("arguments", {}))}}
                                     for i, c in enumerate(reply["calls"])]
        try:
            self.send(json.dumps({"id": "1", "object": "chat.completion", "choices": [
                {"index": 0, "message": message, "finish_reason": "tool_calls" if reply.get("calls") else "stop"}]}))
        except OSError:
            note("   nobody waited for that reply")


run.Server = Relay
model = run.model = Far()
turns = []


def turn(name, words, app=None, during=None, right=lambda: True, seconds=480):
    """One wish, from the hot key to his last word. What he asks about, the person lets him do."""
    note(f"== {name}: “{words}”")
    ready(app)
    user("move", *ASIDE)
    model.begin(name)
    tasks = len(run.tasks_over())
    film = Film(name)
    note("   the film begins")
    try:
        model.task.began = ask(words, pace=0.03)
    except Exception:
        film.end()
        return check(f"{name}: the driver did its part", False, traceback.format_exc())
    if during:
        threading.Thread(target=during, daemon=True).start()
    end, asked = time.time() + seconds, model.count
    while time.time() < end and not model.over.is_set():
        if len(run.tasks_over()) > tasks and model.chats == 0 and model.quiet():   # it went straight to his hands, and they are done
            model.over.set()
            break
        if questions.up and time.time() - questions.up[0] > 1.5:
            picture(f"{name}-asks-{len(questions.since(model.task.began))}")
            answer(True)
        # What he knows how to do by himself never comes to the model.
        if model.pending == 0 and time.time() - max(model.last, model.task.began) > (90 if model.count > asked else 25):
            note("   nothing more comes from him")
            break
        time.sleep(0.2)
    model.task.ended, away = time.time(), model.away
    if not model.over.is_set():
        note("   it did not end; Esc twice")
        user("key", "escape", "escape")
        model.over.wait(60)
    if not until(model.quiet, 200): note("   he is still at it")
    time.sleep(3)
    film.end()
    picture(name)
    came = questions.since(model.task.began)
    note("   the text:", repr(text()[-400:]), "| sent:", model.said)
    try: ok = bool(right())
    except Exception: ok = f"{traceback.format_exc()}"
    check(f"{name}: it is done", ok is True, model.spoken)
    own = model.task.ended - model.task.began - away
    turns.append((name, model.task.steps, model.task.checks, [q[2] for q in came], own, ok is True, model.spoken))


def follow():
    """The person presses what the ring is round, until his last word."""
    seen, task = 0, model.task
    while not model.over.is_set() and model.task is task:
        if model.ring and model.ring[0] > seen and model.ring[1]:
            time.sleep(2.5)
            seen, e = model.ring
            picture(f"{task.name}-ring-{seen}")
            note("   the ring is round", e)
            user("glide", round(e.x * width() / model.view.width), round(e.y * width() / model.view.width), 0.6)
            time.sleep(0.2)
            at = round(e.x * width() / model.view.width), round(e.y * width() / model.view.width)
            if re.search("scroll|прокрут|пролист", model.shown, re.I):
                for _ in range(6): user("scroll", *at, 5 if re.search("up|вверх", model.shown, re.I) else -5)
                continue
            user("click", *at, *["right"] * bool(re.search("right.?click|правой", model.shown, re.I)))
            if e.role in ("textfield", "textarea", "combobox"):   # "Click here and type Wallpaper"
                quoted = re.findall(r'[«"“](.+?)[»"”]', model.shown)
                time.sleep(0.5)
                user("type", quoted[-1] if quoted else model.shown.split()[-1].strip(".!"), 0.08)
        time.sleep(0.2)


def corrects():
    """While he writes, or thinks about the next step."""
    task = model.task
    until(lambda: task.steps >= 2 or model.over.is_set(), 120)
    if not model.over.is_set():
        ask("in Spanish, please")


def tree(app): return user("tree", app, 25) or ""
def lines(): return [w.strip().lower() for w in text().splitlines() if w.strip()]
def worked(): return model.task.steps > 0
def dark(): return "Dark" in subprocess.run(["defaults", "read", "-g", "AppleInterfaceStyle"], capture_output=True, text=True).stdout


def hides(): return subprocess.run(["defaults", "read", "com.apple.dock", "autohide"], capture_output=True, text=True).stdout.strip() == "1"


def note_open():
    close("TextEdit")   # with what the wish before has left
    (DOCS / "shopping.txt").write_text("Eggs\n")
    launch("-a", "TextEdit", str(DOCS / "shopping.txt"))
    time.sleep(3)


def form():
    launch("-a", "Safari", f"{BASE}/order.html")
    time.sleep(5)


def page(name, title, *lines):
    """A note in letters that can be read in a film, its cursor at the end."""
    file = DOCS / f"{name}.rtf"
    file.write_text(r"{\rtf1\ansi{\fonttbl{\f0\fswiss HelveticaNeue;}}\f0 " + rf"\fs52\b {title}\b0\par \fs36 " + r"\par ".join(lines) + r"\par}")
    launch("-a", "TextEdit", str(file))
    until(lambda: any(name in w.name for w in windows("TextEdit")), 20)


def two_apps():
    """The list on the left, the shop on the right."""
    close("TextEdit")
    # Whoever uses Chrome has opened it once, and macOS has asked them about the download then. Here nobody has.
    subprocess.run(["sudo", "-n", "xattr", "-d", "com.apple.quarantine", "/Applications/Google Chrome.app"], capture_output=True)
    note("   Chrome's download mark:", repr(subprocess.run(["xattr", "-p", "com.apple.quarantine", "/Applications/Google Chrome.app"], capture_output=True, text=True).stdout.strip()))
    browser = browse("Chrome", f"{BASE}/order.html")   # Safari paints no page on the fast ones of these machines, and this is filmed
    note("   the browser came:", comes(browser, 60))
    until(lambda: windows("UserNotificationCenter"), 8)   # the system asks about the local network
    dismiss()
    user("place", browser, 830, 225, 720, 590)
    page("Friday", "For Friday", "Coffee, 2 kg", "Oat milk, 6 cartons", "Paper cups, a hundred")
    user("place", "TextEdit", 50, 225, 740, 590)


def ada():
    close("TextEdit")
    close("Safari")
    page("Ada", "Ada Lovelace")
    user("place", "TextEdit", 50, 225, 740, 590)
    user("key", "cmd+down")


# name: (his words, the app in front, what is there before, what the person does meanwhile, what has to be true afterwards)
WISHES = {
    "sum": ("What is 48 times 25? Work it out in Calculator.", None, None, None,
            lambda: worked() and re.search(r"1[,. \u202f\u00a0]?200", model.spoken) and re.search(r"1[,. \u202f\u00a0]?200", tree("Calculator"))),
    "list": ("допиши в этот список хлеб, сыр и яблоки, каждый с новой строки", "TextEdit", note_open, None,
             lambda: lines() == ["eggs", "хлеб", "сыр", "яблоки"]),
    "dark": ("Turn on dark mode", "TextEdit", note_open, None, dark),
    "dock": ("сделай, чтобы док сам прятался, когда он не нужен", "TextEdit", note_open, None, lambda: worked() and hides()),
    "where": ("покажи, где поменять картинку рабочего стола", "TextEdit", note_open, follow,
              lambda: worked() and any("wallpaper" in w.name.lower() for w in windows("System Settings"))),
    "born": ("Find out on Wikipedia when Ada Lovelace was born and write it in my note", "TextEdit", ada, None,
             lambda: "1815" in lines()[-1] and "lovelace" in tree("Safari").lower()),
    "supplies": ("Order what is on my list with the form on the right. My name is Ana Petrova", "TextEdit", two_apps, None,
                 lambda: len(sent := [s for s in model.said if s.startswith("ordered")]) == 1 and "ordered for Ana Petrova" in sent[0]
                 and all(w in sent[0].lower() for w in ("coffee", "milk", "cups"))),
    "folder": ("make a folder called Invoices in my Documents", "Finder", None, None, lambda: (DOCS / "Invoices").is_dir()),
    "order": ("order two boxes of paper and a stapler here, my name is Ana Petrova", "Safari", form, None,
              lambda: len(sent := [s for s in model.said if s.startswith("ordered")]) == 1 and "ordered for Ana Petrova" in sent[0]
              and "paper" in sent[0].lower() and "stapler" in sent[0].lower()),
    "reminder": ("Remind me tomorrow at 10 to call the dentist, in Reminders", None, None, None, lambda: "dentist" in tree("Reminders").lower()),
    "corrected": ("add a short thank-you note to Ana at the end of this text, three sentences", "TextEdit", note_open, corrects,
                  lambda: "ana" in text().lower() and "gracias" in text().lower() and "thank you" not in text().lower()),
    "screen": ("что у меня сейчас на экране?", "TextEdit", note_open, None, lambda: len(model.spoken) > 20),   # to be read as well
}


def main():
    if sys.argv[1:] == ["ping"]:
        model.talk.send({"0.json": b"{}"})
        answer = model.talk.reply(0, 150)
        note("somebody is there:", answer)
        # The reply comes in as a local model's would, and those are not trusted with the quick check. Whoever plays it here is.
        source, line = pathlib.Path("Sources/TishkaCore/Hands/HandsEngine+Task.swift"), "run.checks = can.provider != .local"
        assert source.read_text().count(line) == 1
        source.write_text(source.read_text().replace(line, "run.checks = true"))
        # Nor would a local model's hands be asked without its chat.
        source, line = pathlib.Path("Sources/TishkaCore/Brain/Brain.swift"), "!tools.isEmpty, abilities.provider != .local, await isForHands"
        assert source.read_text().count(line) == 1
        source.write_text(source.read_text().replace(line, "!tools.isEmpty, await isForHands"))
        sys.exit(0 if answer else "nobody answers")
    threading.Thread(target=model.talk.tell, daemon=True).start()
    signal.signal(signal.SIGALRM, lambda *_: sys.exit("out of time"))
    signal.alarm(115 * 60)
    for name in ("TextEdit", "Safari", "Calculator", "System Settings"):
        close(name)
    note("a larger display:", user("mode", 1600, 900), user("modes"))
    DOCS.mkdir(exist_ok=True)
    (DOCS / "shopping.txt").write_text("Eggs\n")
    backdrop = subprocess.Popen([USER, "backdrop"])   # the desktop is black on those machines
    app = begin_app()
    time.sleep(10)
    picture("start")
    try:
        for name in sys.argv[1:]:
            words, front, before, during, right = WISHES[name]
            if before: before()
            turn(name, words, front, during, right)
            close("System Settings")
    except Exception:
        check("the run came to its end", False, traceback.format_exc())
    finally:
        note("== the wishes")
        for name, steps, checks, asked, own, ok, words in turns:
            note(f"   {'✓' if ok else '✗'} {name}: {steps} steps, {checks} quick checks, {own:.0f} s of his own, {len(asked)} questions {asked} “{words}”")
        model.talk.send({"over": b"over"})
        app.terminate()
        backdrop.kill()


if __name__ == "__main__":
    if sys.argv[1:] != ["ping"]: serve()
    main()
