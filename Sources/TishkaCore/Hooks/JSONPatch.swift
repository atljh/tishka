import Foundation

/// Writes a changed value back into the JSON text it was read from. What did not change keeps its bytes: indentation,
/// line ends, escapes, numbers, a byte-order mark, text that is not even text. What is new is laid out like its neighbours.
struct JSONPatch {
    /// A value in the text and, when it is an array or an object, its elements or members.
    private struct Node {
        var range: Range<Int>
        var parts: [Part] = []
    }
    /// One of those. `start` is its first byte (a member's key), `from` the first blank before it, `to` the comma or bracket after it.
    private struct Part {
        var from: Int, start: Int
        var value: Node
        var to: Int
    }

    private let bytes: [UInt8]
    private let newline: [UInt8]
    private var at = 0

    /// - Parameters:
    ///   - source: valid JSON.
    ///   - old: the value `source` holds.
    /// - Returns: `source` with as few bytes changed as it takes to hold `new`.
    static func apply(_ new: JSONValue, to source: Data, holding old: JSONValue) -> Data {
        var patch = JSONPatch(source)
        let root = patch.node()
        return Data(patch.bytes[..<root.range.lowerBound] + patch.rewritten(root, old, as: new, indent: [], unit: Array("  ".utf8))
            + patch.bytes[root.range.upperBound...])
    }

    private init(_ source: Data) {
        bytes = Array(source)
        newline = zip(bytes, bytes.dropFirst()).contains { $0 == 0x0D && $1 == 0x0A } ? [0x0D, 0x0A] : [0x0A]
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { at = 3 }
        skipBlanks()
    }

    // MARK: Reading

    private mutating func skipBlanks() { while at < bytes.count, bytes[at] <= 0x20 { at += 1 } }

    private mutating func skipString() {
        at += 1
        while bytes[at] != UInt8(ascii: "\"") { at += bytes[at] == UInt8(ascii: "\\") ? 2 : 1 }
        at += 1
    }

    /// The value that starts here. The text is known to be valid, so nothing is checked.
    private mutating func node() -> Node {
        let start = at
        var parts: [Part] = []
        switch bytes[at] {
        case UInt8(ascii: "\""):
            skipString()
        case UInt8(ascii: "{"), UInt8(ascii: "["):
            let isObject = bytes[at] == UInt8(ascii: "{"), close = isObject ? UInt8(ascii: "}") : UInt8(ascii: "]")
            at += 1
            var from = at
            skipBlanks()
            while bytes[at] != close {
                let start = at
                if isObject { skipString(); skipBlanks(); at += 1; skipBlanks() }       // the key and its colon
                let value = node()
                skipBlanks()
                parts.append(Part(from: from, start: start, value: value, to: at))
                if bytes[at] == UInt8(ascii: ",") { at += 1; from = at; skipBlanks() }
            }
            at += 1
        default:        // a number, true, false, null
            while at < bytes.count, bytes[at] > 0x20, !",]}".utf8.contains(bytes[at]) { at += 1 }
        }
        return Node(range: start..<at, parts: parts)
    }

    // MARK: Writing

    /// The text of `node`, which holds `old`, made to hold `new`.
    /// - Parameters:
    ///   - indent: how far the line it closes on is indented; nil when it sits in the middle of a line.
    ///   - unit: one step of indentation.
    private func rewritten(_ node: Node, _ old: JSONValue, as new: JSONValue, indent: [UInt8]?, unit: [UInt8]) -> [UInt8] {
        if old == new { return Array(bytes[node.range]) }
        let isObject = old.members != nil
        guard let was = Self.elements(old), let now = Self.elements(new), isObject == (new.members != nil) else { return laidOut(new, indent, unit) }

        // What is new gets a line of its own when the last of its neighbours has one. Without neighbours, when the brackets do.
        var inner = indent.map { $0 + unit }
        if let last = node.parts.last {
            let blanks = bytes[last.from..<last.start]
            inner = blanks.lastIndex(of: 0x0A).map { Array(blanks[($0 + 1)...]) }
        }
        var unit = unit
        if let inner, let indent, inner.count > indent.count, inner.starts(with: indent) { unit = Array(inner[indent.count...]) }
        let lead = inner.map { newline + $0 } ?? (was.isEmpty ? [] : [0x20])
        let tail = node.parts.last.map { Array(bytes[$0.value.range.upperBound..<$0.to]) } ?? indent.map { newline + $0 } ?? []

        var out = [bytes[node.range.lowerBound]]
        var next = 0                                // the first of `was` not dealt with yet
        var trail = 0..<0                           // blanks between the element just written and its comma
        for (index, element) in now.enumerated() {
            if index > 0 { out += bytes[trail]; out.append(UInt8(ascii: ",")) }
            // The same member, or what an element has become. In an array, one that stands where the next old one stood
            // and is needed nowhere else is that one, changed.
            var match = was[next...].firstIndex { isObject ? $0.key == element.key : Self.isStill($0.value, element.value) }
            if match == nil, !isObject, next < was.count, !now[(index + 1)...].contains(where: { $0.value == was[next].value }) { match = next }
            if let match {
                let part = node.parts[match], first = node.parts[index == 0 ? 0 : match]
                out += bytes[first.from..<first.start] + bytes[part.start..<part.value.range.lowerBound]
                out += rewritten(part.value, was[match].value, as: element.value, indent: inner, unit: unit)
                // The blanks before the closing bracket stay before the closing bracket.
                trail = match == was.count - 1 ? 0..<0 : part.value.range.upperBound..<part.to
                next = match + 1
            } else {
                out += lead
                if isObject { out += (JSONValue.string(element.key).serialized() + ": ").utf8 }
                out += laidOut(element.value, inner, unit)
                trail = 0..<0
            }
        }
        if !now.isEmpty { out += tail }
        out.append(bytes[node.range.upperBound - 1])
        return out
    }

    /// Whether an element of an array is still the same one: equal, or a group of hooks that lost one and still holds the others.
    private static func isStill(_ old: JSONValue, _ new: JSONValue) -> Bool {
        old == new || (old.members ?? []).contains { member in (member.value.array ?? []).contains { new[member.key]?.array?.contains($0) == true } }
    }

    /// The members of an object, or the elements of an array under no key.
    private static func elements(_ value: JSONValue) -> [JSONValue.Member]? {
        value.members ?? value.array?.map { .init("", $0) }
    }

    private func laidOut(_ value: JSONValue, _ indent: [UInt8]?, _ unit: [UInt8]) -> [UInt8] {
        guard let indent else { return Array(value.serialized().utf8) }
        // A line break in the output is layout, never part of a string: there it is written "\n".
        return value.serialized(indent: String(decoding: unit, as: UTF8.self)).utf8.flatMap { $0 == 0x0A ? newline + indent : [$0] }
    }
}
