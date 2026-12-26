p = "Sources/TishkaKit/Island/ChatView.swift"
s = open(p).read()
old = "        /// Whenever the keyboard comes to a field, with Tab too"
assert s.count(old) == 1
s = s.replace(old, """        override var nextValidKeyView: NSView? { nil }
        override var previousValidKeyView: NSView? { nil }

""" + old)
open(p, "w").write(s)
