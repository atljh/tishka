import AVFoundation
import SwiftUI
import TishkaCore

/// Whether the camera may be opened right now. This never asks for permission: the shell does that.
enum MirrorAvailability: Equatable {
    case ready
    /// No `NSCameraUsageDescription`: an unbundled binary that touches the camera is killed.
    case needsBundle
    case notAllowed

    static func check(hasUsageString: Bool, status: AVAuthorizationStatus) -> MirrorAvailability {
        guard hasUsageString else { return .needsBundle }
        return status == .authorized ? .ready : .notAllowed
    }

    static var current: MirrorAvailability {
        // Without the usage string not even the status is asked for.
        guard Bundle.main.object(forInfoDictionaryKey: "NSCameraUsageDescription") != nil else { return .needsBundle }
        return check(hasUsageString: true, status: AVCaptureDevice.authorizationStatus(for: .video))
    }
}

/// The camera check before a call: yourself, mirrored, for as long as the snapshot says.
struct MirrorView: View {
    var ctx: IslandContext
    @Environment(\.ink) private var ink

    static let size = CGSize(width: 220, height: 138)

    var body: some View {
        let availability: MirrorAvailability? = ctx.live ? .current : nil
        Group {
            if availability == .ready {
                CameraPreview()
            } else {
                VStack(spacing: 6) {
                    Image(systemName: availability == nil ? "video.fill" : "video.slash.fill").font(.system(size: 18))
                        .foregroundStyle(ink.tertiary)
                    if let availability {
                        Text(verbatim: availability == .needsBundle
                             ? tr("The camera works only from the Tishka app", "Камера работает только из приложения Tishka")
                             : tr("Tishka has no access to the camera", "У Тишки нет доступа к камере"))
                            .font(.island(11)).multilineTextAlignment(.center)
                            .foregroundStyle(ink.secondary)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(ink.hover)
            }
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tr("Camera check", "Проверка камеры"))
    }
}

/// The capture session behind the preview. Everything that can block runs on its own queue.
private final class MirrorCamera: @unchecked Sendable {
    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "tishka.mirror")

    func makeLayer() -> AVCaptureVideoPreviewLayer {
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        return layer
    }

    func start(mirroring layer: AVCaptureVideoPreviewLayer) {
        // Neither is Sendable. The session is used on this queue only; of the layer, only its connection is read here.
        nonisolated(unsafe) let layer = layer, session = session
        queue.async {
            guard session.inputs.isEmpty, let device = AVCaptureDevice.default(for: .video),
                  let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else { return }
            session.beginConfiguration()
            session.addInput(input)
            if let connection = layer.connection, connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = true
            }
            session.commitConfiguration()
            session.startRunning()
        }
    }

    func stop() {
        nonisolated(unsafe) let session = session   // not `self`: this also runs from deinit
        queue.async {
            session.stopRunning()
            session.inputs.forEach(session.removeInput)
        }
    }

    deinit { stop() }
}

private struct CameraPreview: NSViewRepresentable {
    func makeCoordinator() -> MirrorCamera { MirrorCamera() }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        let layer = context.coordinator.makeLayer()
        view.layer = layer
        view.wantsLayer = true
        context.coordinator.start(mirroring: layer)
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}

    static func dismantleNSView(_ view: NSView, coordinator: MirrorCamera) { coordinator.stop() }
}
