import AppKit

/// Message ping and ringtone for People (Lumi: message.mp3 at 0.3, looping ringtone at 0.5).
/// Uses built-in system sounds; nothing plays or stays loaded unless a message/call arrives.
@MainActor
final class PeopleSoundPlayer {
    private var ring: NSSound?

    func message(volume: Double) {
        guard let s = NSSound(named: "Tink")?.copy() as? NSSound else { return }
        s.volume = Float(0.3 * volume)
        s.play()
    }

    func startRinging(volume: Double) {
        stopRinging()
        guard let s = NSSound(named: "Submarine")?.copy() as? NSSound else { return }
        s.loops = true
        s.volume = Float(0.5 * volume)
        s.play()
        ring = s
    }

    func stopRinging() {
        ring?.stop()
        ring = nil
    }

    func joined() { NSSound(named: "Pop")?.play() }
    func left() { NSSound(named: "Bottle")?.play() }
}
