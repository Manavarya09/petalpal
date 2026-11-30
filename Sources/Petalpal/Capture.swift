import AppKit
import ScreenCaptureKit

/// Screenshots and full-meeting recordings of the main display, leaving Petalpal's own windows out.
enum ScreenGrab {
    static func filter() async throws -> SCContentFilter {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() }) ?? content.displays.first else {
            throw Brain.Failure(message: "No display to capture")
        }
        let me = content.applications.filter { $0.bundleIdentifier == Bundle.main.bundleIdentifier }
        return SCContentFilter(display: display, excludingApplications: me, exceptingWindows: [])
    }

    static func sized(_ f: SCContentFilter) -> SCStreamConfiguration {
        let cfg = SCStreamConfiguration()
        cfg.width = Int(f.contentRect.width * CGFloat(f.pointPixelScale))
        cfg.height = Int(f.contentRect.height * CGFloat(f.pointPixelScale))
        return cfg
    }

    static func screenshot(to url: URL) async throws {
        let f = try await filter()
        let cfg = sized(f)
        cfg.showsCursor = false
        let image = try await SCScreenshotManager.captureImage(contentFilter: f, configuration: cfg)
        guard let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            throw Brain.Failure(message: "Couldn't encode screenshot")
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try png.write(to: url)
    }
}

/// Records the screen with call audio and your mic into one .mov.
final class MeetingRecorder: NSObject, SCStreamDelegate, SCRecordingOutputDelegate {
    private var stream: SCStream?
    private var output: SCRecordingOutput?
    var onFail: ((String) -> Void)?

    func start(to url: URL) async throws {
        let f = try await ScreenGrab.filter()
        let cfg = ScreenGrab.sized(f)
        cfg.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        cfg.showsCursor = true
        cfg.capturesAudio = true
        cfg.excludesCurrentProcessAudio = true
        cfg.captureMicrophone = true
        let s = SCStream(filter: f, configuration: cfg, delegate: self)
        let rc = SCRecordingOutputConfiguration()
        rc.outputURL = url
        rc.outputFileType = .mov
        let o = SCRecordingOutput(configuration: rc, delegate: self)
        try s.addRecordingOutput(o)
        try await s.startCapture()
        stream = s; output = o
    }

    func stop() async {
        try? await stream?.stopCapture()
        stream = nil; output = nil
    }

    func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: any Error) {
        onFail?(error.localizedDescription)
    }
    func stream(_ stream: SCStream, didStopWithError error: any Error) {
        onFail?(error.localizedDescription)
    }
}
