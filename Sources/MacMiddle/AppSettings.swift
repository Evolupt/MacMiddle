import Foundation

/// Réglages réglables depuis le menu, conservés d'un lancement à l'autre
/// (UserDefaults). Les valeurs sont lues en mémoire à chaque trame tactile,
/// et écrites sur disque uniquement quand l'utilisateur les change.
///
/// Remarque : un lancement via `swift run` et l'app construite par
/// `build_app.sh` n'ont pas le même identifiant, donc pas les mêmes
/// réglages enregistrés.
final class AppSettings {

    static let shared = AppSettings()

    /// La surface de contact minimale est réglée par un entier ; la surface
    /// réellement utilisée pour la détection vaut `entier × surfaceUnit`. Le
    /// capteur renvoie des multiples de 0,125 (0.12, 0.25, 0.38... à
    /// l'affichage), d'où cette unité : chaque cran correspond à un palier
    /// réel de la mesure.
    static let surfaceUnit: Float = 0.125
    /// Valeur maximale du curseur (16 × 0,125 = 2,0), de la marge au-dessus
    /// des surfaces observées sur la souris (jusqu'à environ 1,4).
    static let surfaceMax = 16

    static let volumeUnit: Float = 0.01
    static let volumeMax = 100

    private enum Key {
        static let mouseSurface = "mouseSurface"
        static let trackpadSurface = "trackpadSurface"
        static let trackpadFingers = "trackpadFingers"
        static let soundEnabled = "soundEnabled"
        static let soundVolume = "soundVolume"
    }

    private let defaults = UserDefaults.standard

    /// Magic Mouse. 6 × 0,125 = 0,75 : équivaut à l'ancien seuil de 0,7,
    /// puisque les mesures sont des multiples de 0,125.
    var mouseSurface: Int {
        didSet { defaults.set(mouseSurface, forKey: Key.mouseSurface) }
    }

    /// Trackpad. 0 par défaut : pas de filtrage, comme avant l'ajout du seuil
    /// (les surfaces mesurées par un trackpad n'ont pas la même échelle).
    var trackpadSurface: Int {
        didSet { defaults.set(trackpadSurface, forKey: Key.trackpadSurface) }
    }

    /// Nombre de doigts du geste sur le trackpad : 2 ou 3.
    var trackpadFingers: Int {
        didSet { defaults.set(trackpadFingers, forKey: Key.trackpadFingers) }
    }

    /// Petit "tok" à chaque clic milieu déclenché.
    var soundEnabled: Bool {
        didSet { defaults.set(soundEnabled, forKey: Key.soundEnabled) }
    }

    /// Volume du petit "tok".
    var soundVolume: Int {
        didSet { defaults.set(soundVolume, forKey: Key.soundVolume)
        ClickSound.play()
        }
    }

    private init() {
        let d = UserDefaults.standard
        mouseSurface = Self.clampSurface(d.object(forKey: Key.mouseSurface) as? Int ?? 6)
        trackpadSurface = Self.clampSurface(d.object(forKey: Key.trackpadSurface) as? Int ?? 0)
        trackpadFingers = (d.object(forKey: Key.trackpadFingers) as? Int ?? 2) == 3 ? 3 : 2
        soundEnabled = d.object(forKey: Key.soundEnabled) as? Bool ?? true
        soundVolume = Self.clampVolume(d.object(forKey: Key.soundVolume) as? Int ?? 15)
    }

    /// Surface minimale réellement appliquée pour un type de périphérique.
    func minimumSize(trackpad: Bool) -> Float {
        Float(trackpad ? trackpadSurface : mouseSurface) * Self.surfaceUnit
    }

    /// Surface minimale réellement appliquée pour un type de périphérique.
    func volumeLevel() -> Float {
        Float(soundVolume) * Self.volumeUnit
    }

    private static func clampSurface(_ value: Int) -> Int {
        min(max(value, 0), surfaceMax)
    }

    private static func clampVolume(_ value: Int) -> Int {
        min(max(value, 0), volumeMax)
    }
}
