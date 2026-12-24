import Foundation
import Testing

/// macOS shows these when it asks for a permission, in the language of the system.
@Suite struct PermissionTextTests {
    @Test func everyPermissionIsExplainedInRussianToo() throws {
        let resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../Resources")
        func plist(_ name: String) throws -> [String: Any] {
            let data = try Data(contentsOf: resources.appendingPathComponent(name))
            return try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        }
        let english = try plist("Info.plist").filter { $0.key.hasSuffix("UsageDescription") }
        let russian = try plist("ru.lproj/InfoPlist.strings")
        #expect(english.count >= 6 && Set(english.keys) == Set(russian.keys))
        for (key, text) in russian { #expect((text as? String)?.contains { ("а"..."я").contains($0) } == true, "\(key)") }
    }
}
