"""What Google's own field says of itself in Chrome: its role, its name and its value, empty and once there are words in it."""
import os, subprocess, time
OUT = os.environ["LIVE_OUT"]
CHROME = ["/Applications/Google Chrome.app/Contents/MacOS/Google Chrome", "--user-data-dir=/tmp/live/chrome", "--no-first-run", "--no-default-browser-check",
          "--use-mock-keychain", "--hide-crash-restore-bubble", "--disable-features=MediaRouter"]
def run(*w, seconds=15):
    try: return subprocess.run([str(x) for x in w], capture_output=True, text=True, timeout=seconds).stdout.rstrip()
    except subprocess.TimeoutExpired: return "too slow"
def say(*w): print(*w, flush=True)
def chip(*w): return run("/tmp/live/chip", *w)
def user(*w): return run("/tmp/live/user", *w)
subprocess.Popen([*CHROME, "https://www.google.com/"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
time.sleep(12)
chip("codes", "Google Chrome")   # wakes it
time.sleep(3)
for word in ("Accept all", "Reject all", "Stay signed out"): chip("press", "Google Chrome", word)
time.sleep(1)
run("screencapture", "-x", f"{OUT}/google-1.png")
say("== at first\n  has:", chip("has")[:600])
say(chip("codes", "Google Chrome")[:2500])
say("  focus:", chip("focus", "Google Chrome", "Search")); time.sleep(0.5)
say("== with the keyboard\n  has:", chip("has")[:600])
user("type", "cats"); began = time.time()
for _ in range(8): say(f"  {1000 * (time.time() - began):.0f} ms:", (chip("has").splitlines() or [""])[0][:300]); time.sleep(0.15)
say("== with words in it\n  has:", chip("has")[:900])
say(chip("codes", "Google Chrome")[:2500])
run("screencapture", "-x", f"{OUT}/google-2.png")
