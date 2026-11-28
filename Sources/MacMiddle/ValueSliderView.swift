import Cocoa

/// Ligne de menu avec un curseur à valeurs entières : le titre à gauche, la
/// valeur courante à droite (mise en forme par la closure `format`), et le
/// curseur dessous. Le curseur « accroche » aux entiers.
///
/// Utilisée pour la surface de détection (« 6 → 0.75 ») et pour le volume du
/// son (« 15% »).
///
/// Les contrôles placés dans un menu peuvent s'afficher grisés au lieu de
/// prendre la couleur d'accentuation (on l'a vu avec NSSwitch) : on fixe
/// donc explicitement `trackFillColor`, propriété prévue pour ça sur NSSlider.
final class ValueSliderView: NSView {

    private let titleLabel = NSTextField(labelWithString: "")
    private let valueLabel = NSTextField(labelWithString: "")
    private let slider = NSSlider()
    private let formatValue: (Int) -> String
    private let onChange: (Int) -> Void
    private var currentValue: Int

    init(
        title: String,
        value: Int,
        maximum: Int,
        format: @escaping (Int) -> String,
        onChange: @escaping (Int) -> Void
    ) {
        self.formatValue = format
        self.onChange = onChange
        self.currentValue = value
        super.init(frame: NSRect(x: 0, y: 0, width: 240, height: 48))

        let menuFont = NSFont.menuFont(ofSize: 0)

        titleLabel.stringValue = title
        titleLabel.font = menuFont
        titleLabel.frame = NSRect(x: 14, y: 27, width: 150, height: 17)
        addSubview(titleLabel)

        valueLabel.alignment = .right
        valueLabel.font = NSFont.monospacedDigitSystemFont(ofSize: menuFont.pointSize, weight: .regular)
        valueLabel.textColor = .secondaryLabelColor
        valueLabel.frame = NSRect(x: 170, y: 27, width: 56, height: 17)
        valueLabel.autoresizingMask = [.minXMargin]
        addSubview(valueLabel)

        slider.minValue = 0
        slider.maxValue = Double(maximum)
        slider.doubleValue = Double(value)
        slider.isContinuous = true
        slider.trackFillColor = .controlAccentColor
        slider.target = self
        slider.action = #selector(sliderMoved(_:))
        slider.frame = NSRect(x: 14, y: 5, width: 212, height: 20)
        slider.autoresizingMask = [.width]
        addSubview(slider)

        valueLabel.stringValue = formatValue(currentValue)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) n'est pas utilisé")
    }

    @objc private func sliderMoved(_ sender: NSSlider) {
        let value = Int(sender.doubleValue.rounded())
        // Accroche le curseur à l'entier le plus proche.
        if Double(value) != sender.doubleValue {
            sender.doubleValue = Double(value)
        }
        guard value != currentValue else { return }
        currentValue = value
        valueLabel.stringValue = formatValue(value)
        onChange(value)
    }
}
