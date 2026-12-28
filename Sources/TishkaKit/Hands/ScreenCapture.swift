import CoreGraphics
import Foundation
import ImageIO
import ScreenCaptureKit
import TishkaCore
import UniformTypeIdentifiers

/// Pictures of the main display, taken in memory and never written anywhere. Tishka's own windows
/// (the island, the drop, a question) and password managers are left out of every one of them.
enum ScreenCapture {
    static let jpegQuality = 0.7

    /// The main display, or `region` of it (pt), as a JPEG: a square of `side` px, black where the display ends.
    static func jpeg(region: CGRect?, side: Int) async throws -> HandsShot {
        let image = try await image(region: region, longEdge: side)
        let data = NSMutableData()
        guard let square = square(image, side: side),
              let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { throw failed }
        CGImageDestinationAddImage(destination, square, [kCGImageDestinationLossyCompressionQuality: jpegQuality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw failed }
        return HandsShot(jpeg: data as Data, size: CGSize(width: image.width, height: image.height))
    }

    /// `region` (pt) stretched to a square of `side` px: red, green and blue, from the top.
    static func pixels(_ region: CGRect, side: Int) async throws -> [UInt8] {
        let image = try await image(region: region, longEdge: 2 * side)
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = pixels.withUnsafeMutableBytes { bytes in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: bytes.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { throw failed }
        return pixels.indices.filter { $0 % 4 != 3 }.map { pixels[$0] }
    }

    /// `image` at the top left of a black square.
    static func square(_ image: CGImage, side: Int) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: side - image.height, width: image.width, height: image.height))
        return context.makeImage()
    }

    /// - Parameter longEdge: nil for every pixel the display has (reading text needs them).
    static func image(region: CGRect? = nil, longEdge: Int?) async throws -> CGImage {
        // ScreenCaptureKit asks the user by itself when it may not look. Asking is the engine's
        // business (the permission checklist), so without the permission nothing is called.
        guard CGPreflightScreenCaptureAccess() else { throw failed }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let main = CGMainDisplayID()
        guard let display = content.displays.first(where: { $0.displayID == main }) ?? content.displays.first else { throw failed }
        let hidden = content.applications.filter { leavesOut(pid: $0.processID, name: $0.applicationName, bundleID: $0.bundleIdentifier) }
        let filter = SCContentFilter(display: display, excludingApplications: hidden, exceptingWindows: [])
        let configuration = SCStreamConfiguration()
        configuration.showsCursor = false
        let whole = CGRect(x: 0, y: 0, width: display.width, height: display.height)
        let source = region.map { clamped($0, to: whole) } ?? whole
        if region != nil { configuration.sourceRect = source }
        let dense = CGFloat(filter.pointPixelScale)
        let size = longEdge.map { pixels(for: source.size, longEdge: $0) }
            ?? (width: Int((source.width * dense).rounded()), height: Int((source.height * dense).rounded()))
        configuration.width = size.width
        configuration.height = size.height
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
    }

    static func leavesOut(pid: pid_t, name: String, bundleID: String) -> Bool {
        pid == getpid() || NeverRead.matches(name: name, bundleID: bundleID)
    }

    /// The pixel size of a picture of `size` pt whose longer edge is `longEdge` px. A 1512 × 982 pt
    /// display at 1000 is 1000 × 649.
    static func pixels(for size: CGSize, longEdge: Int) -> (width: Int, height: Int) {
        let long = max(size.width, size.height, 1)
        let scale = CGFloat(longEdge) / long
        return (max(1, Int((size.width * scale).rounded())), max(1, Int((size.height * scale).rounded())))
    }

    /// `region` kept inside the display, and never thinner than a point.
    static func clamped(_ region: CGRect, to display: CGRect) -> CGRect {
        let inside = region.standardized.intersection(display)
        guard !inside.isNull, inside.width >= 1, inside.height >= 1 else { return display }
        return inside.integral.intersection(display)
    }

    private static var failed: HandsError { HandsError(tr("I couldn't take a picture of your screen.", "Мне не удалось сделать снимок экрана.")) }
}
