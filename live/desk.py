"""Which way shows the desktop and all the windows, and what each page of System Settings is called."""
import subprocess, time, os, pathlib
OUT = os.environ["LIVE_OUT"]
def run(*w): return subprocess.run(w, capture_output=True, text=True, timeout=30).stdout.strip()
def desk(*w): return run("/tmp/live/desk", *w)
def shot(name): subprocess.run(["screencapture", "-x", f"{OUT}/desk-{name}.png"])
def windows(): return " | ".join(l for l in run("/tmp/live/user", "windows").splitlines() if "TextEdit" in l or "Calculator" in l)
note = pathlib.Path.home() / "Documents/desk.txt"; note.parent.mkdir(exist_ok=True); note.write_text("Here.\n")
subprocess.run(["open", "-a", "TextEdit", str(note)]); subprocess.run(["open", "-a", "Calculator"]); time.sleep(5)
for name, there, back in (("expose-1", ("expose", "1"), ("expose", "1")), ("key", ("key",), ("key",)), ("expose", ("expose",), ("expose",)), ("hide", ("hide",), ())):
    shot(f"{name}-0"); print(f"== {name}\n   before:", desk(), windows(), flush=True)
    print("   ", desk(*there)); time.sleep(1.5); shot(f"{name}-1"); print("   there:", desk(), windows(), flush=True)
    if back: print("   ", desk(*back)); time.sleep(1.5); shot(f"{name}-2"); print("   back:", desk(), windows(), flush=True)
pages = """com.apple.Sound-Settings.extension com.apple.BluetoothSettings com.apple.wifi-settings-extension com.apple.Network-Settings.extension com.apple.Displays-Settings.extension
com.apple.Battery-Settings.extension com.apple.Keyboard-Settings.extension com.apple.Mouse-Settings.extension com.apple.Trackpad-Settings.extension com.apple.Notifications-Settings.extension
com.apple.Wallpaper-Settings.extension com.apple.Appearance-Settings.extension com.apple.settings.PrivacySecurity.extension com.apple.Accessibility-Settings.extension com.apple.Desktop-Settings.extension
com.apple.Lock-Screen-Settings.extension com.apple.Focus-Settings.extension com.apple.systempreferences.GeneralSettings com.apple.Software-Update-Settings.extension com.apple.settings.Storage
com.apple.Users-Groups-Settings.extension com.apple.Time-Machine-Settings.extension com.apple.NetworkExtensionSettingsUI.NESettingsUIExtension com.apple.Print-Scan-Settings.extension
com.apple.ControlCenter-Settings.extension com.apple.Spotlight-Settings.extension com.apple.Siri-Settings.extension com.apple.Localization-Settings.extension com.apple.Date-Time-Settings.extension
com.apple.Sharing-Settings.extension com.apple.LoginItems-Settings.extension com.apple.Screen-Time-Settings.extension com.apple.Internet-Accounts-Settings.extension com.apple.AirDrop-Handoff-Settings.extension""".split()
before = ""
for page in pages:
    began = time.time(); subprocess.run(["open", f"x-apple.systempreferences:{page}"]); title = ""
    while time.time() - began < 6 and title in ("", before): title = desk("title"); time.sleep(0.2)
    print(f"   page {page}: {title if title != before else 'NOTHING NEW, still ' + title} after {time.time() - began:.1f} s", flush=True); before = title
shot("settings")
