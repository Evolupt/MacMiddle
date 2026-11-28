import AppKit

/// Petit "tok" discret joué quand un clic milieu est déclenché — utile pour
/// repérer les faux clics milieu dans les applications où ils ne se voient
/// pas (Finder, par exemple).
enum ClickSound {

    /// Son système utilisé. Ce chemin peut changer d'une version de macOS à
    /// l'autre : si le fichier est absent, on retombe sur le son nommé
    /// `fallbackSoundName`.
    private static let soundPath = "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/acknowledgment_sent.caf"

    /// Son de repli, du dossier /System/Library/Sounds. "Pop" est le plus
    /// proche d'un "tok" mat et court ; "Tink" est plus clair et aigu,
    /// "Morse" plus électronique.
    private static let fallbackSoundName = "Pop"

    private static let sound: NSSound? = {
        let loaded = NSSound(contentsOfFile: soundPath, byReference: true)
            ?? NSSound(named: NSSound.Name(fallbackSoundName))
        if loaded == nil {
            debugLog("⚠️ aucun son disponible pour le clic milieu (ni \(soundPath), ni \"\(fallbackSoundName)\")")
        }
        return loaded
    }()

    /// Charge le son à l'avance, pour que le premier "tok" ne soit pas en retard.
    static func preload() {
        _ = sound
    }

    /// À appeler depuis le callback du tap.
    ///
    /// La lecture est volontairement SYNCHRONE : repoussée avec
    /// `DispatchQueue.main.async`, elle provoquait un à-coup au moment du
    /// clic milieu (la mise en route de l'audio bloque le fil principal en
    /// plein début de glissé). Jouée ici, ce coût tombe avant que le clic ne
    /// soit posté, et rien n'est perceptible.
    static func play() {
        guard AppSettings.shared.soundEnabled, let sound = Self.sound else { return }
        if sound.isPlaying { sound.stop() }
        sound.volume = AppSettings.shared.volumeLevel()
        debugLog("🔊 volume du son : \(sound.volume)")
        sound.play()
    }
}
