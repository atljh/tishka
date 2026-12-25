#!/usr/bin/env python3
"""Three short films of him at work, on a larger display. The workflow lets his drop, his ring and their words be filmed."""
import select
from run import *


class Film:
    """The display as a film; pictures one by one should that not work."""
    def __init__(self, name):
        self.name, self.file = name, OUT / f"{name}.mp4"
        self.camera = subprocess.Popen([USER, "film", str(self.file)], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        said = self.camera.stdout.readline().strip() if select.select([self.camera.stdout], [], [], 15 * SLOW)[0] else "nothing"
        self.rolls = said == "filming"
        if not self.rolls:
            note("   no film:", said)
            self.camera.kill()
            folder = OUT / f"{name}-frames"
            folder.mkdir()
            self.camera = subprocess.Popen([USER, "frames", str(folder)], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)

    def end(self):
        self.camera.send_signal(signal.SIGINT if self.rolls else signal.SIGTERM)
        try: said = self.camera.communicate(timeout=30 * SLOW)[0].strip()
        except subprocess.TimeoutExpired:
            said = "the camera did not stop"
            self.camera.kill()
        note("   the film:", said)
        check(f"{self.name}: filmed", self.rolls and self.file.exists() and self.file.stat().st_size > 100_000, said)


ASIDE = 1240, 140   # right of the island, over the desktop


def go(x, y, down=None):
    """The hand goes there and clicks. In a menu it first goes straight `down`: across the corner it would brush the next
    title in the menu bar, and that one's menu would open."""
    if down is not None: user("glide", down, round(y), 0.5)
    user("glide", round(x), round(y), 0.8)
    time.sleep(0.25)
    user("click", round(x), round(y))
    model.person = time.time()


def scene(name, title, script, words, during=lambda: None, tool="use_computer", says="Done.", app="TextEdit"):
    note(f"== {name}")
    folded = lambda: all(int(w.frame.split("x")[-1]) < 60 for w in windows("tishka"))
    note("   the chat of the scene before has folded:", bool(until(folded, 45)))
    ready(app)
    user("move", *ASIDE)
    model.begin(name, script, tool, says)
    model.task.title = title
    before, film = len(tasks_over()), Film(name)
    try:
        time.sleep(1)
        model.task.began = ask(words, pace=0.06)
        during()
        ended = finish(before, 90)
        time.sleep(3)
        return check(f"{name}: ended by itself", ended and model.over.wait(10) and not model.failure, model.failure or "")
    except Exception:
        return check(f"{name}: the driver did its part", False, traceback.format_exc())
    finally:
        film.end()
        picture(f"{name}-last")
        if model.failure: note("   what is in front:\n" + (user("tree", user("front"), 16) or "")[:20000])


# --- the scenes ------------------------------------------------------------------------------------------------------

SUPPLIES = "Coffee, 2 kg\nOat milk, 6\nPaper cups"


def order(browser):
    def script(v):
        yield [plan("Write the list", "Fill in the order", "Send it"), write(SUPPLIES, "Writing the list")]
        yield [call("open", target=browser, say="Now the order")]
        for n in range(9):
            if v.find("textfield", "Name"):
                break
            yield [wait(1 + n / 10)]
        yield [type_into(v.need("textfield", "Name"), "Ana Petrova", "Filling in the form")]
        yield [type_into(v.need("textarea|textfield|group", "What do you need?"), SUPPLIES)]
        yield [press(v.need("button", "Send order"), "Ready to send")]
        return "The list is in your note, and the order is sent."
    return script


def thanks(v):
    yield [plan("Write the note", "Sign it"), write("Dear Ana,\n\nThank you for a wonderful week.\n", "Writing to Ana")]
    yield Slow(12, write("\nBest regards"))
    yield from insist(v, write("\nWith love from all of us", "Signing it from all of you"))
    return "The note is ready, from all of you."


def dark(v):
    yield [plan("Open the Apple menu", "Choose System Settings", "Choose Appearance", "Choose Dark"), show(v.need("menubaritem", "Apple"), "Open the Apple menu")]
    yield [show(v.need("menuitem", "System Settings"), "Choose System Settings")]
    for name, words in (("Appearance", "Choose Appearance"), ("Dark", "Choose Dark")):
        for n in range(15):
            if v.front == "System Settings" and v.find(None, name):
                break
            yield [wait(1 + n / 10)]
        yield [show(v.need(None, name), words, last=name == "Dark")]
    return "There it is."


def follow():
    """The person presses what the ring is round, until the last one."""
    seen, x = 0, None
    fresh = lambda: model.ring and model.ring[0] > seen
    while True:
        until(lambda: fresh() or model.over.is_set(), 40)
        if not fresh():
            return
        seen, e = model.ring
        time.sleep(2)
        note("   the ring is round", e, "| his windows\n" + listed(windows("tishka")))
        beside(f"film-where: {model.shown}", model.shown, menu=e.role == "menuitem")
        down, x = x if e.role == "menuitem" else None, round(e.x * width() / model.view.width)
        go(x, e.y * width() / model.view.width, down)
        if (e.name or e.value) == "Dark":
            return time.sleep(2)


def note_file(name, title):
    """A note with a title in it, in letters that can be read in a film. The cursor goes under the title."""
    head = rf"\fs52\b {title}\b0\par " if title else ""
    file = DOCS / f"{name}.rtf"
    file.write_text(r"{\rtf1\ansi{\fonttbl{\f0\fswiss HelveticaNeue;}}\f0 " + head + r"\fs40\par}")
    subprocess.run(["open", "-a", "TextEdit", str(file)])
    until(lambda: user("front") == "TextEdit" and any(name in w.name for w in windows("TextEdit")), 20)
    time.sleep(1)


def main():
    signal.signal(signal.SIGALRM, lambda *_: sys.exit("out of time"))
    signal.alarm(int(14 * 60 * min(SLOW, 1.6)))
    wanted = sys.argv[1:] or ["order", "correction", "where"]
    for app in ("TextEdit", "Safari", "Google Chrome", "Calculator", "Terminal", "System Settings"):
        close(app)
    subprocess.run(["open", "-a", "Finder"])   # its windows would stand behind the others
    until(lambda: user("front") == "Finder", 10)
    user("key", "alt+cmd+w")
    note("a larger display:", user("mode", 1600, 900))
    time.sleep(4)
    note(user("modes"))
    painted = OUT / "browser.txt"
    painted = painted.read_text() if painted.exists() else "Safari"
    backdrop = subprocess.Popen([USER, "backdrop"])
    note("the browser:", painted)
    app = begin_app()
    time.sleep(12)   # he has said hello by then
    try:
        if "order" in wanted:
            browser = browse(painted, f"{BASE}/order.html")
            note("   the browser came:", comes(browser, 40))
            until(lambda: windows("UserNotificationCenter"), 8)
            dismiss()
            user("place", browser, 830, 225, 720, 590)
            note_file("Friday", "For Friday")
            user("place", "TextEdit", 50, 225, 740, 590)
            user("key", "cmd+down")
            def allow():
                while until(lambda: questions.up or model.over.is_set(), 60) and questions.up:
                    answer(True, by="click", after=2.5)
                    user("glide", *ASIDE, 0.7)
            scene("film-order", "Write the list and order it", order(browser), "Write down coffee, oat milk and paper cups, then order them", allow,
                  says="The list is in your note, and the order is sent.")
            close(browser)
            close("TextEdit")

        note_file("Note", "")
        user("place", "TextEdit", 430, 235, 740, 560)
        user("key", "cmd+down")
        if "correction" in wanted:
            def correct():
                until(lambda: model.task.steps == 2, 30)
                time.sleep(1)
                ask("sign it from all of us", pace=0.06)
            scene("film-correction", "Write a thank-you note to Ana", thanks, "Write a thank-you note to Ana", correct, says="The note is ready, from all of you.")

        if "where" not in wanted: return
        if scene("film-where", "Show where dark mode is", dark, "Where do I switch to dark mode?", follow, tool="show_on_screen", says="Here it is."):
            check("film-where: he knew each press for one", model.view.done.count("the user clicked it") == 3, model.view.done)
        else:   # as far as the way is known to go
            close("System Settings")
            scene("film-where-short", "Show where the settings are", where, "Where are the system settings?", follow, tool="show_on_screen", says="Here they are.")
    except Exception:
        check("the films came to their end", False, traceback.format_exc())
    finally:
        app.terminate()
        backdrop.kill()
        note("== the result")
        for name, ok, detail in results:
            note("PASS" if ok else "FAIL", name, "" if ok else detail[:900])
    sys.exit(0 if all(ok for _, ok, _ in results) else 1)


if __name__ == "__main__":
    serve()
    main()
