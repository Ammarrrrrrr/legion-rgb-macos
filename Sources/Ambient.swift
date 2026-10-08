import CoreGraphics
import CoreMedia
import Foundation
import ScreenCaptureKit

/// Samples the main display at a tiny size and averages four vertical strips,
/// one per keyboard zone. Needs Screen Recording permission.
final class ScreenSampler: NSObject, SCStreamOutput, SCStreamDelegate {
    static var hasAccess: Bool { CGPreflightScreenCaptureAccess() }

    @discardableResult
    static func requestAccess() -> Bool { CGRequestScreenCaptureAccess() }

    private(set) var error: String?
    private var stream: SCStream?
    private let queue = DispatchQueue(label: "Legion RGB ambient frames")
    private let lock = NSLock()
    private var colors: [UInt8]?

    var latest: [UInt8]? { lock.withLock { colors } }

    /// Starts capturing; blocks the calling (effect) thread until running or failed.
    func start(fps: Int) -> Bool {
        let done = DispatchSemaphore(value: 0)
        Task {
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                guard let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() }) ?? content.displays.first else {
                    throw NSError(domain: "LegionRGB", code: 1, userInfo: [NSLocalizedDescriptionKey: "no display to capture"])
                }
                let configuration = SCStreamConfiguration()
                configuration.width = 64
                configuration.height = 36
                configuration.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(fps))
                configuration.pixelFormat = kCVPixelFormatType_32BGRA
                configuration.showsCursor = false
                configuration.queueDepth = 3
                let stream = SCStream(filter: SCContentFilter(display: display, excludingWindows: []), configuration: configuration, delegate: self)
                try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
                try await stream.startCapture()
                self.stream = stream
            } catch {
                self.error = error.localizedDescription
            }
            done.signal()
        }
        done.wait()
        return stream != nil
    }

    func stop() {
        stream?.stopCapture { _ in }
        stream = nil
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid, let pixels = sampleBuffer.imageBuffer else { return }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
           let status = attachments.first?[.status] as? Int, status != SCFrameStatus.complete.rawValue {
            return  // idle or blank frame: keep the last colors
        }

        CVPixelBufferLockBaseAddress(pixels, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pixels)?.assumingMemoryBound(to: UInt8.self) else { return }
        let width = CVPixelBufferGetWidth(pixels), height = CVPixelBufferGetHeight(pixels)
        let rowBytes = CVPixelBufferGetBytesPerRow(pixels)

        var sums = [Int](repeating: 0, count: 12)
        var counts = [Int](repeating: 0, count: 4)
        for y in 0..<height {
            let row = base + y * rowBytes
            for x in 0..<width {
                let zone = min(x * 4 / width, 3)
                let pixel = row + x * 4  // BGRA
                sums[zone * 3] += Int(pixel[2])
                sums[zone * 3 + 1] += Int(pixel[1])
                sums[zone * 3 + 2] += Int(pixel[0])
                counts[zone] += 1
            }
        }
        let averaged = (0..<12).map { UInt8(sums[$0] / max(counts[$0 / 3], 1)) }
        lock.withLock { colors = averaged }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        self.error = error.localizedDescription
    }
}
