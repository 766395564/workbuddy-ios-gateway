import Foundation
import AVFoundation
import Combine

/// Keeps the app alive in the background by looping a silent audio track.
///
/// iOS suspends normal apps shortly after they leave the foreground. Declaring
/// `UIBackgroundModes: audio` and holding an active audio session keeps the
/// process scheduled, which is what lets the local HTTP server keep answering.
///
/// Trade-offs (documented in the UI as well):
///   · the system shows a "playing" indicator in Control Center
///   · it costs a small amount of power
///   · App Review would reject this, but we install via TrollStore
final class KeepAliveAudio: ObservableObject {

    private var player: AVAudioPlayer?
    @Published private(set) var isActive = false

    /// Last failure, surfaced to the UI.
    @Published private(set) var lastError: String = ""

    func start() {
        guard !isActive else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)

            let url = try Self.silentWavURL()
            let p = try AVAudioPlayer(contentsOf: url)
            p.numberOfLoops = -1          // loop forever
            p.volume = 0                  // inaudible
            p.prepareToPlay()
            guard p.play() else {
                throw NSError(domain: "KeepAlive", code: -1,
                              userInfo: [NSLocalizedDescriptionKey: "AVAudioPlayer.play() 返回 false"])
            }
            player = p
            isActive = true
            lastError = ""
        } catch {
            lastError = "\(error.localizedDescription)"
            isActive = false
        }
    }

    func stop() {
        player?.stop()
        player = nil
        isActive = false
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
    }

    /// 2 seconds of 8 kHz mono 16-bit silence, written once to the temp dir.
    private static func silentWavURL() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("wb_gateway_silence.wav")
        if FileManager.default.fileExists(atPath: url.path) { return url }

        let sampleRate: UInt32 = 8000
        let channels: UInt16 = 1
        let bits: UInt16 = 16
        let seconds: UInt32 = 2
        let bytesPerFrame = UInt32(channels) * UInt32(bits / 8)
        let dataSize = sampleRate * bytesPerFrame * seconds

        var d = Data()
        func put32(_ v: UInt32) { var x = v.littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }
        func put16(_ v: UInt16) { var x = v.littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }

        d.append(contentsOf: Array("RIFF".utf8)); put32(36 + dataSize)
        d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); put32(16)
        put16(1)                                  // PCM
        put16(channels)
        put32(sampleRate)
        put32(sampleRate * bytesPerFrame)         // byte rate
        put16(UInt16(bytesPerFrame))              // block align
        put16(bits)
        d.append(contentsOf: Array("data".utf8)); put32(dataSize)
        d.append(Data(count: Int(dataSize)))      // all zeros == silence

        try d.write(to: url, options: .atomic)
        return url
    }
}
