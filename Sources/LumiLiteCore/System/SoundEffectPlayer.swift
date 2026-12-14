import AppKit
import Foundation

public enum UISoundCue: Sendable {
    case tap
    case strongTap
    case toggle
    case typeKey
    case chirp
    case done
}

@MainActor
public final class SoundEffectPlayer {
    private var soundCache: [String: NSSound] = [:]

    public init() {}

    public func prewarm(settings: LumiSettings) {
        guard settings.uiSounds else { return }
        let name = resolveSystemSoundName(cue: .tap, pack: settings.soundPack)
        _ = cachedTemplateSound(named: name)
    }

    public func play(_ cue: UISoundCue, settings: LumiSettings) {
        if cue == .typeKey {
            guard settings.typingSounds && settings.uiSounds else { return }
        } else if cue == .chirp {
            guard settings.uiSounds && settings.lumiLook.sounds else { return }
        } else {
            guard settings.uiSounds else { return }
        }

        let baseVolume = Float(min(max(settings.soundVolume, 0), 1))
        guard baseVolume > 0.01 else { return }
        let volume = (cue == .chirp && settings.lumiCalm) ? baseVolume * 0.45 : baseVolume

        let soundName = resolveSystemSoundName(cue: cue, pack: settings.soundPack)
        guard let sound = cachedTemplateSound(named: soundName)?.copy() as? NSSound else {
            return
        }
        sound.volume = cue == .typeKey ? volume * 0.35 : volume * 0.75
        sound.play()
    }

    private func cachedTemplateSound(named name: String) -> NSSound? {
        if let existing = soundCache[name] {
            return existing
        }
        guard let loaded = NSSound(named: NSSound.Name(name)) else {
            return nil
        }
        soundCache[name] = loaded
        return loaded
    }

    private func resolveSystemSoundName(cue: UISoundCue, pack: SoundPack) -> String {
        switch cue {
        case .done:
            return "Glass"
        case .chirp:
            return pack == .bubble ? "Pop" : "Purr"
        case .typeKey:
            switch pack {
            case .mech: return "Tink"
            case .basic: return "Pop"
            case .bubble: return "Bottle"
            case .press: return "Morse"
            }
        case .tap, .toggle:
            switch pack {
            case .mech: return "Tink"
            case .basic: return "Pop"
            case .bubble: return "Submarine"
            case .press: return "Morse"
            }
        case .strongTap:
            switch pack {
            case .mech: return "Hero"
            case .basic: return "Pop"
            case .bubble: return "Blow"
            case .press: return "Funk"
            }
        }
    }
}
