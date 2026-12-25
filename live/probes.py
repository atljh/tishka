#!/usr/bin/env python3
"""What can only be found out on such a Mac, and without the app: what an event monitor is told of a click, who takes the
cursor out of a text field, and which recorder and which browser work there at all."""
import select, signal
from run import *

TOOLS = pathlib.Path(USER).parent


def monitor():
    """Somebody clicks, moves and types while live/monitor.swift says what it is told of that: monitor.log."""
    note("== what an event monitor is told")
    file = DOCS / "probe.txt"
    file.write_text("one two three four five six seven eight nine ten\n" * 40)
    subprocess.run(["open", "-a", "TextEdit", str(file)])
    until(lambda: user("front") == "TextEdit" and windows("TextEdit"), 30)
    time.sleep(2)
    with open(OUT / "monitor.log", "w") as log:
        probe = subprocess.Popen([TOOLS / "monitor"], stdin=subprocess.PIPE, stdout=log, stderr=subprocess.STDOUT, text=True)
        time.sleep(1.5)

        def act(what, *words, tagged=False, rest=0.9):
            print(f"{what}: {'as Tishka, ' if tagged else ''}{' '.join(map(str, words))}", file=probe.stdin, flush=True)
            time.sleep(0.15)
            user(*words, tagged=tagged)
            time.sleep(rest)

        def menu(title, item, **more):
            act(f"the menu-bar title {title}", "click", *spot("TextEdit", "AXMenuBarItem", title), **more)
            note(f"   {title} is open:", menus())
            if at := spot("TextEdit", "AXMenuItem", item):
                act(f"the menu item {item}", "click", *at, **more)
            note(f"   after the click on {item}:", menus(), "in front", user("front"))

        x, y = spot("TextEdit", "AXTextArea", "")
        act("a click in the text", "click", x, y)
        menu("Edit", "Select All")
        note("   it selected:", (user("focus", "TextEdit") or "")[:80])
        there = {w.owner for w in windows()}
        menu("Apple", "About This Mac")
        time.sleep(3)
        note("   new windows:", [w for w in windows() if w.owner not in there])
        picture("probe-about")
        for owner in {w.owner for w in windows()} - there:
            close(owner)
        subprocess.run(["open", "-a", "TextEdit"])
        time.sleep(1)
        act("an icon in the Dock", "click", *spot("Dock", "AXDockItem", "Finder"))
        note("   in front after it:", user("front"))
        if bento := next((w for w in windows("Control Center") if w.name.startswith("Bento")), None):
            at, size = bento.frame.split(" ")
            act("an icon on the right of the menu bar", "click", int(at.split(",")[0]) + int(size.split("x")[0]) // 2, 12, rest=1.5)
            act("Esc", "key", "escape")
        subprocess.run(["open", "-a", "TextEdit"])
        time.sleep(1)
        act("a right click in the text", "click", x, y, "right")
        act("Esc", "key", "escape")
        act("a slow hand, a point at a time", "crawl", 25)
        act("a hand", "glide", x - 80, y - 60, 0.4)
        act("a drag", "drag", x - 120, y, x + 60, y)
        act("the wheel", "scroll", x, y, -3)
        act("letters", "type", "ab")
        act("⌘⇥", "key", "cmd+tab", rest=1.5)
        note("   in front after ⌘⇥:", user("front"))
        subprocess.run(["open", "-a", "TextEdit"])
        time.sleep(1)
        act("a click in the text", "click", x, y, tagged=True)
        menu("Edit", "Select All", tagged=True)
        act("a hand", "glide", x - 80, y - 60, 0.2, tagged=True)
        probe.stdin.close()
        probe.wait(10)
    lines = (OUT / "monitor.log").read_text().splitlines()
    heading = ""
    for line in lines:   # the clicks, and whatever has no CGEvent
        if "## " in line: heading = line.split("## ")[1]
        elif " down " in line or "NIL" in line: note("  ", heading, "|", line.strip())
    note("   events:", sum("## " not in line for line in lines), "of them without a CGEvent:", sum("NIL" in line for line in lines))
    close("TextEdit")
    file.unlink()


def focus():
    note("== who takes the cursor out of the field")
    for options in ([], ["swiftui"], ["initial"], ["onscreen"], ["swiftui", "onscreen"]):
        done = subprocess.run([TOOLS / "focus", *options], capture_output=True, text=True, timeout=30)
        name = " ".join(options) or "plain"
        with open(OUT / "focus.log", "a") as f:
            f.write(f"===== {name}\n{done.stdout}{done.stderr}\n")
        note(f"   {name}:", " | ".join(line for line in done.stdout.splitlines() if "key=" in line))


def recorders():
    note("== what can film the screen")
    ways = [("screencapture with no input", [], subprocess.DEVNULL, None), ("screencapture with an open pipe", [], subprocess.PIPE, None),
            ("screencapture ended by SIGINT", [], subprocess.PIPE, signal.SIGINT), ("screencapture in a terminal", ["script", "-q", "/dev/null"], subprocess.PIPE, None)]
    for n, (name, before, stdin, end) in enumerate(ways):
        file, began = OUT / f"try-{n}.mov", time.time()
        camera = subprocess.Popen([*before, "screencapture", "-v", *([] if end else ["-V", "4"]), "-x", str(file)], stdin=stdin, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        if end:
            time.sleep(4)
            camera.send_signal(end)
        # The pipe stays open until it is over: `communicate` would close it.
        code = until(lambda: camera.poll() is not None and [camera.returncode], 20)
        if not code: camera.kill()
        said = camera.stdout.read().decode(errors="replace").strip() if code else ""
        note(f"   {name}:", "exit code", code, f"after {time.time() - began:.1f} s, {file.stat().st_size if file.exists() else 'no'} bytes |", said[:400])
        file.unlink(missing_ok=True)
    camera = subprocess.Popen([USER, "film", str(OUT / "try-film.mp4")], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    began = camera.stdout.readline().strip() if select.select([camera.stdout], [], [], 15)[0] else "nothing in 15 s"
    user("glide", 600, 500, 1)
    time.sleep(2)
    camera.send_signal(signal.SIGINT)
    try: said = camera.communicate(timeout=20)[0]
    except subprocess.TimeoutExpired: said = "it did not end"; camera.kill()
    note("   ScreenCaptureKit:", began, "|", said.strip(), "| exit code", camera.returncode)
    folder = OUT / "try-frames"
    folder.mkdir()
    camera = subprocess.Popen([USER, "frames", str(folder)], stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    time.sleep(3)
    camera.terminate()
    note("   pictures one by one:", len(list(folder.iterdir())), "in 3 s |", camera.communicate()[0].decode().strip()[:300])
    for file in folder.iterdir(): file.unlink()
    folder.rmdir()


def ink(name):
    """How much of the picture's left half is dark: a page that was not painted is white all over."""
    file = OUT / "ink.bmp"
    subprocess.run(["sips", "-s", "format", "bmp", str(OUT / f"{name}.png"), "--out", str(file)], capture_output=True)
    data = file.read_bytes()
    file.unlink()
    number = lambda at: int.from_bytes(data[at:at + 4], "little", signed=True)
    begin, w, h, each = number(10), number(18), number(22), data[28] // 8
    row, dark, seen = (w * each + 3) // 4 * 4, 0, 0
    for y in range(abs(h) // 4, abs(h) * 3 // 4, 2):
        line = begin + (h - 1 - y if h > 0 else y) * row
        for x in range(w // 40, w // 2, 2):
            seen, dark = seen + 1, dark + (sum(data[line + x * each:line + x * each + 3]) < 330)
    return dark / seen


def browsers():
    """Safari painted nothing in the first two runs: which browser does, for the films?"""
    note("== which browser paints a page")
    page = f"{BASE}/order.html"
    chrome = ["open", "-na", "Google Chrome", "--args", "--no-first-run", "--no-default-browser-check", "--use-mock-keychain"]
    ways = [("Safari", "Safari", ["open", "-a", "Safari", page]),
            ("Chrome", "Google Chrome", [*chrome, "--user-data-dir=/tmp/live/chrome", page]),
            ("Chrome-without-GPU", "Google Chrome", [*chrome, "--user-data-dir=/tmp/live/chrome", "--disable-gpu", page]),
            ("Chrome-GPU-inside", "Google Chrome", [*chrome, "--user-data-dir=/tmp/live/chrome", "--in-process-gpu", page]),
            ("Firefox", "Firefox", ["open", "-a", "Firefox", page])]
    painted = []
    for name, app, command in ways:
        subprocess.run(command)
        came = comes(app, 40)
        time.sleep(6)
        picture(f"browser-{name}")
        dark = ink(f"browser-{name}")
        if name == "Safari" and dark < 0.002:
            note("   Safari in another size:", user("place", "Safari", 30, 60, 900, 560))
            time.sleep(2)
            picture(f"browser-{name}-resized")
            note(f"   Safari resized: {ink(f'browser-{name}-resized'):.4f} dark")
        note(f"   {name}: {came}, {dark:.4f} dark, the page was fetched {model.pages.count('/order.html')} times")
        if dark > 0.002: painted.append(name)
        close(app)
        time.sleep(1)
    (OUT / "browser.txt").write_text("\n".join(painted))
    note("   painted by:", painted)


if __name__ == "__main__":
    serve()
    note("trusted:", user("trusted"), "|", user("modes"))
    failed = False
    for probe in (monitor, focus, recorders, browsers):
        try:
            probe()
        except Exception:
            failed = True
            note("   the probe failed:", traceback.format_exc())
    sys.exit(failed)
