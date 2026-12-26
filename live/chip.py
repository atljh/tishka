"""What the little fields of a reminder say of themselves, and which way a text gets into them."""
import subprocess, time, os, sys
OUT = os.environ["LIVE_OUT"]
n = 0
def run(*w): return subprocess.run([str(x) for x in w], capture_output=True, text=True, timeout=40).stdout.strip()
def chip(*w):
    said = run("/tmp/live/chip", *w); print(f"   {' '.join(w)}: {said}", flush=True); return said
def user(*w): return run("/tmp/live/user", *w)
def shot(name):
    global n; n += 1; subprocess.run(["screencapture", "-x", f"{OUT}/{n:02d}-{name}.png"])
def click(name):
    spot = run("/tmp/live/chip", "spot", "Reminders", name).split()
    if len(spot) == 2: user("click", *spot)
    print("   clicked", name, spot, flush=True); time.sleep(0.6)
def new(title, date=True):
    """A new reminder with a date, its time still open."""
    for _ in range(3): user("key", "escape"); time.sleep(0.2)
    user("key", "cmd+n"); time.sleep(1.2); user("type", title); time.sleep(0.5)
subprocess.run(["open", "-a", "Reminders"]); time.sleep(8)
shot("open")
for word in ("Continue", "Not Now", "Continue", "Not Now"):
    print("  ", word, chip("press", "Reminders", word)); time.sleep(1.5)
shot("ready")
ways = {
    "focus and text": lambda name, text: (chip("focus", "Reminders", name), chip("type", text)),
    "focus, a moment, text": lambda name, text: (chip("focus", "Reminders", name), time.sleep(1), chip("type", text)),
    "press and text": lambda name, text: (chip("press", "Reminders", name), chip("type", text)),
    "click and text": lambda name, text: (click(name), chip("has"), chip("type", text)),
    "focus, space, text": lambda name, text: (chip("focus", "Reminders", name), user("key", "space"), time.sleep(0.5), chip("has"), chip("type", text)),
}
for i, (way, act) in enumerate(ways.items()):
    print(f"== {way}", flush=True)
    new(f"Try {i}")
    if i == 0: chip("about", "Reminders", "Add Date")
    print("  the date", flush=True); act("Add Date", "12/28/2026"); shot(f"{i}-date-typed"); user("key", "return"); time.sleep(0.8); shot(f"{i}-date"); chip("short", "Reminders", "Add Date"); chip("has")
    if i == 0: chip("about", "Reminders", "Time")
    print("  the time", flush=True); act("Time", "10:00 AM"); shot(f"{i}-time-typed"); user("key", "return"); time.sleep(0.8); shot(f"{i}-time"); chip("has")
    print("   the tree:\n" + "\n".join(l for l in user("tree", "Reminders", 30).splitlines() if "AXTextField" in l)[:1500], flush=True)
