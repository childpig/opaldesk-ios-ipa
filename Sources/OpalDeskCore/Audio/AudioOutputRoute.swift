import AVFoundation
import AudioToolbox

/// iOS playlist-grade output route identity. Unlike macOS, iOS does not expose a
/// CoreAudio `AudioDeviceID` for the output-unit current-device property, so the
/// route is identified by the active `AVAudioSession` output ports plus the hardware
/// output format of `AVAudioEngine`.
struct AudioOutputRoute: Equatable {
    let routeSignature: String
    let sampleRate: Double
    let channelCount: AVAudioChannelCount
    let formatID: AudioFormatID
    let formatFlags: AudioFormatFlags
    let channelLayoutTag: AudioChannelLayoutTag

    static func read(from node: AVAudioOutputNode) -> Self? {
        let session = AVAudioSession.sharedInstance()
        let outputs = session.currentRoute.outputs
            .map { "\($0.portType.rawValue):\($0.uid)" }
            .sorted()
            .joined(separator: "|")

        let format = node.outputFormat(forBus: 0)
        guard format.sampleRate.isFinite, format.sampleRate > 0, format.channelCount > 0 else {
            return nil
        }
        let description = format.streamDescription.pointee
        return Self(
            routeSignature: outputs,
            sampleRate: format.sampleRate,
            channelCount: format.channelCount,
            formatID: description.mFormatID,
            formatFlags: description.mFormatFlags,
            channelLayoutTag: format.channelLayout?.layoutTag ?? 0
        )
    }

    static func canKeepPlayback(
        previous: Self?, current: Self?, engineRunning: Bool, playerPlaying: Bool
    ) -> Bool {
        guard engineRunning, playerPlaying, let previous, let current else { return false }
        return previous == current
    }

    /// `.playback` keeps remote audio audible even when the iPhone ringer switch is
    /// muted, and permits background playback when `UIBackgroundModes` includes `audio`.
    static func activatePlaybackSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            if session.category != .playback {
                try session.setCategory(
                    .playback,
                    mode: .default,
                    options: [.allowBluetooth, .allowBluetoothA2DP, .allowAirPlay]
                )
            }
            if !session.isOtherAudioPlaying || session.category == .playback {
                try session.setActive(true, options: .notifyOthersOnDeactivation)
            }
        } catch {
            OpalDeskLog.warn("audio", "Failed to activate AVAudioSession: \(error.localizedDescription)")
        }
    }

    static func deactivatePlaybackSession() {
        do {
            try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        } catch {
            OpalDeskLog.warn("audio", "Failed to deactivate AVAudioSession: \(error.localizedDescription)")
        }
    }
}
