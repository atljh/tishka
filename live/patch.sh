#!/bin/bash
# Seven changes to the app, and they are made on GitHub's Macs only. His drop, his ring and their words can be filmed: what the model
# gets to see stays the same, since his windows are left out of its pictures by their owner. And his event monitor writes into
# app.log what it is told of every click and key: when, its kind, whether it went to another app, which key, where the CGEvent
# says it was, where the pointer is, and whether it is his own. The third: what the system says of his access to the clipboard,
# before he reads it and after. The fourth: he has the script judge what he is about to do, as he has a model of Claude's. The
# script comes to him as a model on the user's own Mac, and there he asks the person every time. The fifth: what AppKit answers
# when he frees the keyboard, 0 if it was stuck and 1010 if it was not. The sixth: every question about a place or about the
# keyboard that his own process has answered, on which thread, and what the answer was: on macOS 27 one of those ended him. The
# seventh: his log says in words why a task has failed, where it otherwise keeps to the kind of it.
set -euo pipefail
cd "$(dirname "$0")/.."
cd Sources/TishkaKit/Hands
test "$(grep -c 'sharingType = \.none' DropCursor.swift)" = 1
sed -i '' 's/sharingType = \.none/sharingType = .readOnly/' DropCursor.swift
test "$(grep -c 'func saw(_ event: NSEvent, elsewhere: Bool) {' UserMonitor.swift)" = 1
sed -i '' '/func saw(_ event: NSEvent, elsewhere: Bool) {/a\
if event.type != .mouseMoved { FileHandle.standardError.write(Data((["saw", Date().timeIntervalSince1970, event.type.rawValue, elsewhere, [.keyDown, .flagsChanged].contains(event.type) ? event.keyCode : 0, event.cgEvent?.location as Any, NSEvent.mouseLocation, event.cgEvent?.getIntegerValueField(.eventSourceUserData) == NativeInput.tag ? "his own" : ""] as [Any]).map { String(describing: $0) }.joined(separator: " ").utf8) + [10]) }
' UserMonitor.swift
test "$(grep -c 'static func clipboard(_ board: NSPasteboard, reading: Bool) async -> HandsClipboard {' MacDesktop.swift)" = 1
sed -i '' '/static func clipboard(_ board: NSPasteboard, reading: Bool) async -> HandsClipboard {/a\
func tell(_ when: String) { if #available(macOS 15.4, *) { FileHandle.standardError.write(Data((["clipboard", Date().timeIntervalSince1970, when, "reading", reading, "accessBehavior", board.accessBehavior.rawValue] as [Any]).map { String(describing: $0) }.joined(separator: " ").utf8) + [10]) } }; tell("before"); defer { tell("after") }
' MacDesktop.swift
cat >> AccessibilityReader.swift <<'SWIFT'

private func askedHimself(_ what: String, _ found: AXUIElement?) {
    var pid: pid_t = 0
    guard let found, AXUIElementGetPid(found, &pid) == .success, pid == getpid() else { return }
    FileHandle.standardError.write(Data("asked himself \(what) \(Date().timeIntervalSince1970) main thread \(Thread.isMainThread) \(CFCopyDescription(found) as String)\n".utf8))
}

@discardableResult
private func AXUIElementCopyElementAtPosition(_ element: AXUIElement, _ x: Float, _ y: Float, _ hit: UnsafeMutablePointer<AXUIElement?>) -> AXError {
    let error = ApplicationServices.AXUIElementCopyElementAtPosition(element, x, y, hit)
    askedHimself("at \(x),\(y)", hit.pointee)
    return error
}

@discardableResult
private func AXUIElementCopyAttributeValue(_ element: AXUIElement, _ attribute: CFString, _ value: UnsafeMutablePointer<CFTypeRef?>) -> AXError {
    let error = ApplicationServices.AXUIElementCopyAttributeValue(element, attribute, value)
    if attribute as String == kAXFocusedUIElementAttribute, let found = value.pointee, CFGetTypeID(found) == AXUIElementGetTypeID() {
        askedHimself("focus", (found as! AXUIElement))
    }
    return error
}
SWIFT
cd ../../TishkaCore/Hands
test "$(grep -c 'run\.checks = can\.provider != \.local' HandsEngine+Task.swift)" = 1
sed -i '' 's/run\.checks = can\.provider != \.local/run.checks = true/' HandsEngine+Task.swift
cd ../../TishkaKit/Island
test "$(grep -c 'let release = unsafeBitCast(method(for: Self.release), to: Release.self)' IslandPanel.swift)" = 1
sed -i '' 's/let release = unsafeBitCast(method(for: Self.release), to: Release.self)/let asked = unsafeBitCast(method(for: Self.release), to: Release.self); func release(_ app: AnyObject, _ what: Selector) -> Int32 { let answer = asked(app, what); FileHandle.standardError.write(Data("freed \\(Date().timeIntervalSince1970) \\(answer)\\n".utf8)); return answer }/' IslandPanel.swift
# What his window hears of the keyboard: when it gets it and loses it, each key, and who in it has it then.
python3 - <<'PY'
import re
p = "IslandPanel.swift"; s = open(p).read()
tell = 'FileHandle.standardError.write(Data("panel \\(Date().timeIntervalSince1970) %s first \\(firstResponder.map { String(describing: type(of: $0)) } ?? "-") key \\(isKeyWindow) holds \\(holdsKeyboard) wants \\(wantsKeyboard)\\n".utf8))'
one = "        super.becomeKey()\n"
assert s.count(one) == 1
s = s.replace(one, one + "        defer { " + tell % "became key" + " }\n")
two = "    func freeKeys() { NSApplication.shared.freeKeys() }\n"
assert s.count(two) == 1
s = s.replace(two, two + "    override func resignKey() { super.resignKey(); " + tell % "resigned" + " }\n    override func makeKey() { " + tell % "make key" + "; super.makeKey() }\n")
three = "    override func sendEvent(_ event: NSEvent) {\n"
assert s.count(three) == 1
s = s.replace(three, three + "        if event.type == .keyDown { " + tell % "key \\(event.keyCode)" + " }\n")
open(p, "w").write(s)
PY
cd ../../TishkaCore/Hands
test "$(grep -c 'hands: task failed .*String(describing: type(of: error))' HandsEngine.swift)" = 1
sed -i '' '/hands: task failed/s/String(describing: type(of: error))/String(describing: error)/' HandsEngine.swift
git diff -- ../..
test "$(git diff --numstat -- ../../../Sources | wc -l)" -eq 7
