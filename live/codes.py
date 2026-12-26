"""What a field says of its value: the text, nothing yet, or that it has none at all."""
import http.server, os, subprocess, threading, time
def run(*w):
    try: return subprocess.run([str(x) for x in w], capture_output=True, text=True, timeout=40).stdout.rstrip()
    except subprocess.TimeoutExpired: return "too slow"
def user(*w): return run("/tmp/live/user", *w)
def codes(app): print(f"== {app}\n" + run("/tmp/live/chip", "codes", app), flush=True)
page = b"""<title>Fields</title><input aria-label="Empty one"><input aria-label="Full one" value="hello"><input type="search" aria-label="Search"><input type="password" aria-label="Secret">
<textarea aria-label="Lines"></textarea><div contenteditable aria-label="Editable" style="height:40px"></div><input type="date" aria-label="Day"><input type="time" aria-label="Hour"><input type="number" aria-label="Number"><input list="l" aria-label="List"><datalist id="l"><option>a</datalist>"""
class Page(http.server.BaseHTTPRequestHandler):
    def do_GET(self): self.send_response(200); self.send_header("Content-Type", "text/html"); self.end_headers(); self.wfile.write(page)
    def log_message(self, *a): pass
server = http.server.HTTPServer(("127.0.0.1", 8765), Page); threading.Thread(target=server.serve_forever, daemon=True).start()
def google():
    """What the field of the best known page calls itself, empty and while it is written in, and what has the keyboard there."""
    subprocess.run(["open", "-a", "Google Chrome", "https://www.google.com/"]); time.sleep(9)
    for word in ("Accept all", "Reject all", "Stay signed out"): run("/tmp/live/chip", "press", "Google Chrome", word)
    print("== Google", flush=True); print("  has:", run("/tmp/live/chip", "has"))
    run("/tmp/live/chip", "focus", "Google Chrome", "Search"); time.sleep(0.5); user("type", "cats")
    began = time.time()
    for _ in range(6): print(f"  {1000 * (time.time() - began):.0f} ms:", run("/tmp/live/chip", "has").splitlines()[0][:200], flush=True); time.sleep(0.15)
    print(run("/tmp/live/chip", "has")[:900], flush=True); codes("Google Chrome")
google()
for app in ("Google Chrome", "Safari"):
    subprocess.run(["open", "-a", app, "http://127.0.0.1:8765/"]); time.sleep(8); codes(app); time.sleep(2); codes(app)
