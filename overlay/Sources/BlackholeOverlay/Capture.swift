import AppKit
import CoreMedia
import CoreVideo
import ScreenCaptureKit

/// The live picture of one display, minus this app's own window, as IOSurface-backed
/// pixel buffers. The overlay lenses these pixels and draws them back on top.
final class ScreenCapture: NSObject, SCStreamOutput, SCStreamDelegate {
    private let queue = DispatchQueue(label: "blackhole-overlay.capture")
    private let lock = NSLock()
    private var latest: CVPixelBuffer?
    private var serial = 0
    private var stream: SCStream?
    private var generation = 0
    private(set) var running = false
    var log: (String) -> Void = { _ in }
    /// Called on the main thread when the stream could not start or has stopped.
    var onStop: ((String) -> Void)?

    func take() -> (buffer: CVPixelBuffer, serial: Int)? {
        lock.lock(); defer { lock.unlock() }
        guard let b = latest else { return nil }
        return (b, serial)
    }

    func start(displayID: CGDirectDisplayID, excluding windowID: CGWindowID, pixelWidth: Int, pixelHeight: Int) {
        stop()
        running = true
        generation += 1
        let gen = generation
        Task {
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
                guard let display = content.displays.first(where: { $0.displayID == displayID }) ?? content.displays.first else {
                    throw NSError(domain: "overlay", code: 1, userInfo: [NSLocalizedDescriptionKey: "no display to capture"])
                }
                // Leave out everything this process draws: the overlay itself, and the hover
                // legend, which would otherwise be bent along with the rest of the screen.
                let me = content.applications.filter { $0.processID == getpid() }
                let filter: SCContentFilter
                if !me.isEmpty {
                    filter = SCContentFilter(display: display, excludingApplications: me, exceptingWindows: [])
                } else {
                    let own = content.windows.filter { $0.windowID == windowID }
                    filter = SCContentFilter(display: display, excludingWindows: own)
                    self.log("this process is not listed as an application; excluding \(own.count) window(s) instead")
                }
                let cfg = SCStreamConfiguration()
                cfg.width = pixelWidth
                cfg.height = pixelHeight
                cfg.pixelFormat = kCVPixelFormatType_32BGRA
                cfg.minimumFrameInterval = CMTime(value: 1, timescale: 60)
                cfg.queueDepth = 5
                cfg.showsCursor = false            // the real cursor is composited above us anyway
                cfg.capturesAudio = false
                cfg.colorSpaceName = CGColorSpace.displayP3
                let s = SCStream(filter: filter, configuration: cfg, delegate: self)
                try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: self.queue)
                try await s.startCapture()
                await MainActor.run {
                    if gen == self.generation && self.running { self.stream = s } else { s.stopCapture { _ in } }
                }
            } catch {
                await MainActor.run {
                    guard gen == self.generation else { return }
                    self.running = false
                    self.onStop?(error.localizedDescription)
                }
            }
        }
    }

    func stop() {
        generation += 1
        running = false
        if let s = stream { s.stopCapture { _ in } }
        stream = nil
        lock.lock(); latest = nil; lock.unlock()
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sb: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sb.isValid, let pb = sb.imageBuffer else { return }
        if let arr = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
           let raw = arr.first?[.status] as? Int, let st = SCFrameStatus(rawValue: raw), st != .complete { return }
        lock.lock(); latest = pb; serial += 1; lock.unlock()
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async {
            guard stream === self.stream else { return }
            self.stream = nil
            self.running = false
            self.onStop?(error.localizedDescription)
        }
    }
}
