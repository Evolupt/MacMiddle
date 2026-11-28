import Foundation

/// Surveille en continu le nombre de doigts posés sur les surfaces tactiles
/// (Magic Mouse, trackpad) et expose un simple état `isOpen` — pas de
/// callback : `MacMiddleEngine` lit cet état de façon synchrone, une
/// seule fois, au moment précis d'un clic (voir MacMiddleEngine.swift
/// pour le pourquoi de ce choix plutôt qu'une réaction en temps réel).
///
/// Chaque périphérique a son propre état et ses propres réglages :
/// - la Magic Mouse : `mouseFingers` doigts (2), surface minimale réglée dans
///   le menu ;
/// - le trackpad intégré : nombre de doigts (2 ou 3) et surface minimale
///   réglés dans le menu.
/// `isOpen` est vrai dès qu'au moins un périphérique a son portillon ouvert.
final class TouchGate {

    /// Nombre de doigts requis sur la Magic Mouse. Le trackpad a son propre
    /// réglage (menu), car 2 doigts y sont déjà pris par macOS pour le
    /// défilement et le clic secondaire.
    var mouseFingers = 2

    /// États du champ `state` considérés comme un doigt "actif". On ne
    /// garde QUE `.touching` (contact franc) : les états de transition
    /// (`.makingContact` / `.breakingContact`) sont plus sujets au bruit.
    var activeStates: Set<Int32> = [
        MTTouchState.touching.rawValue
    ]

    /// Le nombre de doigts doit rester suffisant pendant cette durée avant
    /// que le portillon ne s'ouvre réellement — filtre les blips d'une seule
    /// frame (bruit du capteur, doigt qui glisse) sans ajouter de latence
    /// perceptible sur un vrai geste maintenu.
    var openConfirmDelay: TimeInterval = 0.05

    /// Vrai si au moins un périphérique a son portillon ouvert.
    private(set) var isOpen = false
    /// Plus grand nombre de doigts actifs (après filtrage état + surface)
    /// parmi les périphériques, dans leur dernière trame.
    private(set) var currentCount = 0

    private struct DeviceState {
        let label: String
        let isTrackpad: Bool
        var count = 0
        var isOpen = false
        var pendingOpen: DispatchWorkItem?
    }

    private var devices: [MTDeviceRef] = []
    private var states: [DeviceState] = []

    // Uniquement renseignés en mode verbose (MACMIDDLE_VERBOSE=1).
    /// Empreinte (identifiants + états des contacts) de la dernière trame
    /// journalisée, par périphérique : on ne logge que quand elle change.
    private var lastSignature: [Int: Int] = [:]
    /// Dernière trame reçue par périphérique, pour `snapshotDescription`.
    private var lastFrames: [Int: (touches: [MTTouch], time: CFAbsoluteTime)] = [:]

    /// Une seule instance à la fois : l'API C n'a pas de paramètre de
    /// contexte, on route donc le callback statique vers cette instance.
    private static weak var current: TouchGate?

    /// Pointeur C brut vers `touchGateContactCallback`. On passe d'abord par
    /// une variable typée `@convention(c)` (uniquement des types primitifs,
    /// donc sans le bug de représentabilité rencontré plus haut) pour
    /// obtenir la forme "fine" (un seul mot machine) attendue par
    /// `unsafeBitCast` — la référencer directement ne suffit pas, elle
    /// garde une représentation Swift plus large.
    private static let rawCallback: UnsafeRawPointer = {
        let typed: @convention(c) (MTDeviceRef, UnsafeMutableRawPointer, Int32, Double, Int32) -> Int32 = touchGateContactCallback
        return unsafeBitCast(typed, to: UnsafeRawPointer.self)
    }()

    func start() {
        guard MultitouchPrivateAPI.isAvailable else {
            debugLog("⚠️ MultitouchSupport indisponible, le portillon tactile ne peut pas démarrer.")
            return
        }
        guard let createList = MultitouchPrivateAPI.deviceCreateList,
              let register = MultitouchPrivateAPI.registerContactFrameCallback,
              let deviceStart = MultitouchPrivateAPI.deviceStart else {
            return
        }

        Self.current = self

        guard let cfList = createList()?.takeRetainedValue() else {
            debugLog("⚠️ aucun périphérique multitouch détecté.")
            return
        }

        let count = CFArrayGetCount(cfList)
        debugLog("\(count) périphérique(s) multitouch détecté(s) (trackpad et/ou Magic Mouse).")
        if MultitouchPrivateAPI.deviceIsBuiltIn == nil {
            debugLog("⚠️ MTDeviceIsBuiltIn indisponible : tous les périphériques sont traités comme des souris.")
        }

        for i in 0..<count {
            guard let raw = CFArrayGetValueAtIndex(cfList, i) else { continue }
            let device = MTDeviceRef(mutating: raw)
            let index = devices.count
            // Intégré = trackpad du MacBook ; externe = Magic Mouse. (Un
            // Magic Trackpad externe serait donc traité comme une souris.)
            let builtIn = Self.isBuiltIn(device)
            let label = builtIn ? "#\(index) trackpad intégré" : "#\(index) externe"
            devices.append(device)
            states.append(DeviceState(label: label, isTrackpad: builtIn))
            debugLog("périphérique \(label)")
            register(device, Self.rawCallback)
            deviceStart(device, 0)
        }
    }

    func stop() {
        guard let unregister = MultitouchPrivateAPI.unregisterContactFrameCallback,
              let deviceStop = MultitouchPrivateAPI.deviceStop else { return }
        for device in devices {
            unregister(device, Self.rawCallback)
            deviceStop(device)
        }
        for state in states {
            state.pendingOpen?.cancel()
        }
        devices.removeAll()
        states.removeAll()
        lastSignature.removeAll()
        lastFrames.removeAll()
        isOpen = false
        currentCount = 0
    }

    // MARK: - Traitement des trames

    /// Appelé depuis le callback C, déjà sur le thread principal.
    fileprivate func handleFrame(device: MTDeviceRef, touches: [MTTouch]) {
        // Trame d'un périphérique inconnu (ex. reçue juste après un redémarrage) : ignorée.
        guard let index = devices.firstIndex(of: device), index < states.count else { return }

        let isTrackpad = states[index].isTrackpad
        let minimumSize = AppSettings.shared.minimumSize(trackpad: isTrackpad)
        let requiredFingers = isTrackpad ? AppSettings.shared.trackpadFingers : mouseFingers

        let count = touches.filter {
            activeStates.contains($0.state) && $0.size >= minimumSize
        }.count
        states[index].count = count
        currentCount = states.map { $0.count }.max() ?? 0

        if Debug.verbose {
            logFrame(index: index, touches: touches, count: count, minimumSize: minimumSize, requiredFingers: requiredFingers)
        }

        updateGate(index: index, shouldBeOpen: count >= requiredFingers)
    }

    private func updateGate(index: Int, shouldBeOpen: Bool) {
        if shouldBeOpen {
            guard !states[index].isOpen, states[index].pendingOpen == nil else { return }
            // On ne confirme l'ouverture qu'après `openConfirmDelay` : si le
            // nombre de doigts retombe avant, la branche `else` annule ce
            // work item et rien ne se déclenche.
            let work = DispatchWorkItem { [weak self] in
                guard let self = self, index < self.states.count else { return }
                self.states[index].pendingOpen = nil
                self.states[index].isOpen = true
                self.refreshOpen()
            }
            states[index].pendingOpen = work
            DispatchQueue.main.asyncAfter(deadline: .now() + openConfirmDelay, execute: work)
        } else {
            states[index].pendingOpen?.cancel()
            states[index].pendingOpen = nil
            states[index].isOpen = false
            refreshOpen()
        }
    }

    private func refreshOpen() {
        isOpen = states.contains { $0.isOpen }
    }

    // MARK: - Aide au diagnostic (logs)

    private func logFrame(index: Int, touches: [MTTouch], count: Int, minimumSize: Float, requiredFingers: Int) {
        lastFrames[index] = (touches: touches, time: CFAbsoluteTimeGetCurrent())

        // Empreinte sans allocation : identifiants + états des contacts.
        // On ne logge que quand elle change (apparition / disparition /
        // changement d'état d'un doigt), pas à chaque trame.
        var signature = touches.count
        for t in touches {
            signature = signature &* 31 &+ Int(t.identifier) &* 8 &+ Int(t.state)
        }
        guard lastSignature[index] != signature else { return }
        lastSignature[index] = signature

        let tooSmall = touches.filter {
            activeStates.contains($0.state) && $0.size < minimumSize
        }.count
        let rejected = tooSmall > 0 ? " (écartés par la surface : \(tooSmall))" : ""
        debugLog("\(label(index)) doigts actifs = \(count)/\(requiredFingers)\(rejected) — \(describe(touches, minimumSize: minimumSize))")
    }

    /// Dernier état connu de chaque périphérique tactile, détaillé doigt par
    /// doigt, avec l'ancienneté de la dernière trame. Destiné à être ajouté
    /// aux logs d'un clic pour voir exactement ce que le portillon "voyait" à
    /// cet instant. Vide hors mode verbose.
    var snapshotDescription: String {
        guard Debug.verbose else { return "" }
        if lastFrames.isEmpty { return "aucune trame reçue" }
        let now = CFAbsoluteTimeGetCurrent()
        return lastFrames.keys.sorted().compactMap { (index: Int) -> String? in
            guard let frame = lastFrames[index], index < states.count else { return nil }
            let age = String(format: "%.2f", now - frame.time)
            let minimumSize = AppSettings.shared.minimumSize(trackpad: states[index].isTrackpad)
            return "\(label(index)) il y a \(age)s : \(describe(frame.touches, minimumSize: minimumSize))"
        }.joined(separator: "  |  ")
    }

    private func label(_ index: Int) -> String {
        guard index >= 0, index < states.count else { return "[?]" }
        return "[\(states[index].label)]"
    }

    /// Un contact par bloc : ✓ s'il est compté comme doigt actif (état +
    /// surface), ✗ sinon ; puis identifiant, état, surface, position
    /// normalisée (0 à 1) sur la surface, et axes de l'ellipse de contact.
    private func describe(_ touches: [MTTouch], minimumSize: Float) -> String {
        if touches.isEmpty { return "aucun contact" }
        return touches.map { (t: MTTouch) -> String in
            let counted = activeStates.contains(t.state) && t.size >= minimumSize
            let mark = counted ? "✓" : "✗"
            let details = String(
                format: "id%d état%d taille %.2f pos(%.2f,%.2f) axes %.2f×%.2f",
                t.identifier, t.state, t.size,
                t.normalizedVector.position.x, t.normalizedVector.position.y,
                t.majorAxis, t.minorAxis
            )
            return "\(mark) \(details)"
        }.joined(separator: " · ")
    }

    private static func isBuiltIn(_ device: MTDeviceRef) -> Bool {
        guard let isBuiltIn = MultitouchPrivateAPI.deviceIsBuiltIn else { return false }
        return isBuiltIn(device) != 0
    }

    fileprivate static func dispatch(device: MTDeviceRef, touches: [MTTouch]) {
        guard let instance = current else { return }
        if Thread.isMainThread {
            instance.handleFrame(device: device, touches: touches)
        } else {
            DispatchQueue.main.async {
                instance.handleFrame(device: device, touches: touches)
            }
        }
    }
}

/// Trampoline C : l'API MultitouchSupport n'a pas de paramètre de contexte,
/// on repasse donc par l'instance courante de TouchGate.
///
/// `@_cdecl` expose cette fonction comme un symbole C pur — c'est ce qui
/// permet d'éviter le bug du compilateur évoqué dans MultitouchPrivate.swift
/// (on ne forme jamais explicitement le type `@convention(c)` à 5 paramètres
/// ailleurs que sur cette déclaration, que le compilateur valide via un
/// chemin différent, non buggé).
@_cdecl("macMiddleTouchCallback")
private func touchGateContactCallback(
    _ device: MTDeviceRef,
    _ data: UnsafeMutableRawPointer,
    _ nFingers: Int32,
    _ timestamp: Double,
    _ frame: Int32
) -> Int32 {
    guard nFingers > 0 else {
        TouchGate.dispatch(device: device, touches: [])
        return 0
    }
    // Réinterprétation du pointeur brut en [MTTouch] : opération purement
    // Swift, qui n'a pas besoin de passer par la vérification C/ObjC de la
    // signature de la fonction (contrairement à un paramètre typé).
    let typed = data.assumingMemoryBound(to: MTTouch.self)
    let buffer = UnsafeBufferPointer(start: typed, count: Int(nFingers))
    TouchGate.dispatch(device: device, touches: Array(buffer))
    return 0
}
