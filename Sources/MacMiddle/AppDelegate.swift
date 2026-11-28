import Cocoa
import ApplicationServices

final class AppDelegate: NSObject, NSApplicationDelegate {

    private var statusItem: NSStatusItem?
    private var toggleMainSwitch: ToggleSwitchView?
    private var toggleThreeFingersSwitch: ToggleSwitchView?
    private var toggleSoundSwitch: ToggleSwitchView?
    private var engine: MacMiddleEngine?

    /// État affiché/désiré par l'utilisateur. Distinct de `engine.isEnabled`
    /// pour pouvoir refléter le toggle dans le menu même avant que le
    /// moteur n'existe (permissions pas encore accordées).
    private var isEnabled = true {
        didSet {
            applyEnabledState()
            // Réactivation (désactivé -> activé) : on en profite pour
            // redémarrer entièrement le moteur, pas juste reprendre le
            // traitement des événements. Ça permet d'utiliser le
            // désactiver/réactiver comme un vrai "reconnecter la souris" en
            // cas de souci Bluetooth (déconnexion à la sortie de veille,
            // etc.) sans avoir à quitter/relancer toute l'app.
            guard isEnabled, !oldValue else { return }
            debugLog("🔁 réactivation manuelle -> redémarrage du moteur (tap + portillon tactile)")
            engine?.restart()
        }
    }

    private var useThreeFingersEnabled = AppSettings.shared.trackpadFingers == 3 {
        didSet {
            applyUseThreeFingersEnabledState()
            debugLog("🔁 Utiliser \(useThreeFingersEnabled ? "3" : "2") doigts pour le trackPad")
        }
    }

    private var isSoundEnabled = AppSettings.shared.soundEnabled {
        didSet {
            applySoundEnabledState()
            debugLog("🔁 \(isSoundEnabled ? "Activer" : "Désactiver") le son lors d'un click milieu")
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        ClickSound.preload()
        setupStatusItem()
        checkAccessibilityAndStart()
        observeSystemWake()
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem = item

        let settings = AppSettings.shared
        let menu = NSMenu()
        menu.addItem(makeToggleMenuItem())
        menu.addItem(NSMenuItem.separator())

        // Section Magic Mouse
        menu.addItem(makeSectionHeader("Magic Mouse"))
        menu.addItem(makeSurfaceItem(title: "Surface de détection", value: settings.mouseSurface) {
            AppSettings.shared.mouseSurface = $0
        })
        menu.addItem(NSMenuItem.separator())

        // Section Trackpad
        menu.addItem(makeSectionHeader("Trackpad"))
        menu.addItem(makeSurfaceItem(title: "Surface de détection", value: settings.trackpadSurface) {
            AppSettings.shared.trackpadSurface = $0
        })
        menu.addItem(makeToggleThreeFingers())
        menu.addItem(NSMenuItem.separator())

        // Section Détection clic milieu (son)
        menu.addItem(makeSectionHeader("Détection clic milieu"))
        menu.addItem(makeTogglePlaySound())
        menu.addItem(makeVolumeItem(title: "Volume", value: settings.soundVolume) {
            AppSettings.shared.soundVolume = $0
        })
        menu.addItem(NSMenuItem.separator())

        menu.addItem(NSMenuItem(title: "Quitter", action: #selector(quit), keyEquivalent: "q"))
        item.menu = menu

        applyEnabledState()
    }

    /// Titre de section : l'item natif de macOS 14+, ou à défaut un item
    /// désactivé en gras gris.
    private func makeSectionHeader(_ title: String) -> NSMenuItem {
        if #available(macOS 14.0, *) {
            return NSMenuItem.sectionHeader(title: title)
        }
        let header = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        header.isEnabled = false
        header.attributedTitle = NSAttributedString(
            string: title,
            attributes: [
                .font: NSFont.boldSystemFont(ofSize: 12),
                .foregroundColor: NSColor.secondaryLabelColor
            ]
        )
        return header
    }

    /// Curseur de la surface de détection : « 6 → 0.75 » (entier × 0,125).
    private func makeSurfaceItem(title: String, value: Int, onChange: @escaping (Int) -> Void) -> NSMenuItem {
        makeSliderItem(
            title: title,
            value: value,
            maximum: AppSettings.surfaceMax,
            format: { "\($0) → " + String(format: "%g", Double(Float($0) * AppSettings.surfaceUnit)) },
            onChange: onChange
        )
    }

    /// Curseur du volume du son : « 15% ».
    private func makeVolumeItem(title: String, value: Int, onChange: @escaping (Int) -> Void) -> NSMenuItem {
        makeSliderItem(
            title: title,
            value: value,
            maximum: AppSettings.volumeMax,
            format: { "\($0)%" },
            onChange: onChange
        )
    }

    private func makeSliderItem(
        title: String,
        value: Int,
        maximum: Int,
        format: @escaping (Int) -> String,
        onChange: @escaping (Int) -> Void
    ) -> NSMenuItem {
        let item = NSMenuItem()
        item.view = ValueSliderView(
            title: title,
            value: value,
            maximum: maximum,
            format: format,
            onChange: onChange
        )
        return item
    }

    private func makeTogglePlaySound() -> NSMenuItem {
        let menuItem = NSMenuItem()

        let toggle = ToggleSwitchView(
            frame: NSRect(x: 0, y: 0, width: 240, height: 26),
            label: "Émettre un son"
         )
        toggle.isOn = AppSettings.shared.soundEnabled
        toggle.target = self
        toggle.action = #selector(switchSoundToggled(_:))
        toggleSoundSwitch = toggle

        menuItem.view = toggle
        return menuItem
    }

    private func makeToggleThreeFingers() -> NSMenuItem {
        let menuItem = NSMenuItem()

        let toggle = ToggleSwitchView(
            frame: NSRect(x: 0, y: 0, width: 240, height: 26),
            label: "Utiliser 3 doigts"
         )
        toggle.isOn = AppSettings.shared.trackpadFingers == 3
        toggle.target = self
        toggle.action = #selector(switchThreeFingersToggled(_:))
        toggleThreeFingersSwitch = toggle

        menuItem.view = toggle
        return menuItem
    }

   /// Item de menu avec une vue personnalisée unique (sans conteneur ni
    /// sous-vues, voir ToggleSwitchView.swift) : libellé "MacMiddle" +
    /// commutateur façon iOS.
    private func makeToggleMenuItem() -> NSMenuItem {
        let menuItem = NSMenuItem()

        let toggle = ToggleSwitchView(
            frame: NSRect(x: 0, y: 0, width: 240, height: 26),
            label: "MacMiddle",
            weight: .semibold
         )
        toggle.target = self
        toggle.action = #selector(switchToggled(_:))
        toggleMainSwitch = toggle

        menuItem.view = toggle
        return menuItem
    }

    /// Met à jour l'icône (grisée + croix si désactivé), le commutateur du
    /// menu et le moteur, à partir de `isEnabled`.
    private func applyEnabledState() {
        guard let button = statusItem?.button else { return }
        let icon = MouseIcon.make(size: NSSize(width: 18, height: 18), enabled: isEnabled)
        // Mode "template" uniquement quand actif : on veut que le gris de
        // l'état désactivé reste bien gris, pas réinterprété par le thème.
        icon.isTemplate = isEnabled
        button.image = icon

        toggleMainSwitch?.isOn = isEnabled

        engine?.isEnabled = isEnabled
    }

    /// Met à jour l'utilisation de trois doigts à partir de `useThreeFingersEnabled`.
    private func applyUseThreeFingersEnabledState() {
        toggleThreeFingersSwitch?.isOn = useThreeFingersEnabled
        AppSettings.shared.trackpadFingers = useThreeFingersEnabled ? 3 : 2
    }

    /// Met à jour l'émission d'un son à partir de `isSoundEnabled`.
    private func applySoundEnabledState() {
        toggleSoundSwitch?.isOn = isSoundEnabled
        AppSettings.shared.soundEnabled = isSoundEnabled
    }

    @objc private func switchToggled(_ sender: ToggleSwitchView) {
        isEnabled = sender.isOn
    }

    @objc private func switchThreeFingersToggled(_ sender: ToggleSwitchView) {
        useThreeFingersEnabled = sender.isOn
    }

     @objc private func switchSoundToggled(_ sender: ToggleSwitchView) {
        isSoundEnabled = sender.isOn
    }

    /// Demande la permission Accessibilité si besoin, puis démarre le moteur
    /// dès qu'elle est accordée (on réessaie régulièrement).
    private func checkAccessibilityAndStart() {
        let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options: NSDictionary = [promptKey: true]
        let trusted = AXIsProcessTrustedWithOptions(options)

        if trusted {
            debugLog("Accessibilité = accordée")
            startEngine()
        } else {
            debugLog("Accessibilité pas encore accordée, nouvelle tentative dans 1.5s...")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                self?.checkAccessibilityAndStart()
            }
        }
    }

    private func startEngine() {
        guard engine == nil else { return }
        let engine = MacMiddleEngine()
        engine.isEnabled = isEnabled
        engine.start()
        self.engine = engine
    }

    /// À la mise en veille, la Magic Mouse (Bluetooth) se déconnecte ; au
    /// réveil elle se reconnecte avec une nouvelle référence système, ce qui
    /// invalide silencieusement l'ancienne inscription tactile — le moteur
    /// reste "actif" en apparence mais ne reçoit plus rien. On redémarre
    /// donc le moteur au réveil, en 2 tentatives (2s puis 6s) puisque le
    /// délai de reconnexion Bluetooth réel est variable et pas toujours
    /// couvert par une seule tentative rapide.
    private func observeSystemWake() {
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(systemDidWake),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )
    }

    @objc private func systemDidWake() {
        debugLog("💤➡️🟢 réveil système détecté, redémarrages programmés (2s puis 6s)")
        for delay in [2.0, 6.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self = self, let engine = self.engine else { return }
                engine.restart()
                engine.isEnabled = self.isEnabled
            }
        }
    }

    @objc private func quit() {
        NSApplication.shared.terminate(nil)
    }
}
