import AppKit

/// Compact horizontal toolbar. No capture or translation work is performed here.
@MainActor
final class TranslationToolbarView: NSVisualEffectView {
    private var sessionState = TranslationSessionState(configuration: TranslationConfiguration(
        scope: .selectedRegion, mode: .general, targetLanguage: .traditionalChinese
    ))

    var onPrimaryAction: (() -> Void)?
    var onScopeChange: ((TranslationConfiguration.CaptureScope) -> Void)?
    var onModeChange: ((TranslationMode) -> Void)?
    var onLanguageChange: ((TranslationTarget) -> Void)?
    var onClose: (() -> Void)?

    private let scopeControl = NSSegmentedControl()
    private let modeControl = NSSegmentedControl()
    private let languageControl = NSPopUpButton(frame: .zero, pullsDown: false)
    private let primaryButton = NSButton(title: "", target: nil, action: nil)
    private let closeButton = NSButton(title: "", target: nil, action: nil)

    private let contentStack = NSStackView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configure()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configure()
    }

    private func configure() {
        material = .hudWindow
        blendingMode = .behindWindow
        self.state = .active
        appearance = NSAppearance(named: .darkAqua)
        wantsLayer = true
        layer?.cornerRadius = 14
        layer?.masksToBounds = true

        scopeControl.segmentCount = 2
        scopeControl.trackingMode = .selectOne
        scopeControl.segmentStyle = .rounded
        scopeControl.setLabel(String(localized: "Full Screen"), forSegment: 0)
        scopeControl.setLabel(String(localized: "Selected Region"), forSegment: 1)
        scopeControl.setImage(NSImage(systemSymbolName: "display", accessibilityDescription: nil), forSegment: 0)
        scopeControl.setImage(NSImage(systemSymbolName: "rectangle.dashed", accessibilityDescription: nil), forSegment: 1)
        scopeControl.target = self
        scopeControl.action = #selector(scopeChanged)
        scopeControl.setAccessibilityLabel(String(localized: "Capture Region"))

        let modes = TranslationMode.allCases
        modeControl.segmentCount = modes.count
        modeControl.trackingMode = .selectOne
        modeControl.segmentStyle = .rounded
        let modeSymbols: [TranslationMode: String] = [
            .general: "text.viewfinder",
            .subtitle: "captions.bubble"
        ]
        for (index, mode) in modes.enumerated() {
            modeControl.setLabel(mode.displayName, forSegment: index)
            modeControl.setImage(NSImage(systemSymbolName: modeSymbols[mode] ?? "text.viewfinder", accessibilityDescription: nil), forSegment: index)
        }
        modeControl.target = self
        modeControl.action = #selector(modeChanged)
        modeControl.setAccessibilityLabel(String(localized: "Translation Mode"))

        languageControl.bezelStyle = .rounded
        languageControl.setAccessibilityLabel(String(localized: "Target Language"))
        for language in TranslationTarget.allCases {
            languageControl.addItem(withTitle: language.displayName)
            languageControl.lastItem?.representedObject = language.rawValue
        }
        languageControl.target = self
        languageControl.action = #selector(languageChanged)

        primaryButton.bezelStyle = .rounded
        primaryButton.controlSize = .large
        primaryButton.target = self
        primaryButton.action = #selector(primaryPressed)
        primaryButton.keyEquivalent = "\r"
        primaryButton.bezelColor = .systemBlue

        closeButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)
        closeButton.imagePosition = .imageOnly
        closeButton.isBordered = false
        closeButton.toolTip = String(localized: "Close Translation Toolbar")
        closeButton.setAccessibilityLabel(String(localized: "Close Translation Toolbar"))
        closeButton.target = self
        closeButton.action = #selector(closePressed)

        contentStack.orientation = .horizontal
        contentStack.alignment = .centerY
        contentStack.spacing = 14
        for view in [
            closeButton as NSView,
            group(String(localized: "Capture Region"), control: scopeControl),
            group(String(localized: "Translation Mode"), control: modeControl),
            group(String(localized: "Target Language"), control: languageControl),
            primaryButton
        ] {
            contentStack.addArrangedSubview(view)
        }
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(contentStack)

        NSLayoutConstraint.activate([
            closeButton.widthAnchor.constraint(equalToConstant: 28),
            closeButton.heightAnchor.constraint(equalToConstant: 28),
            contentStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            contentStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            contentStack.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            contentStack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12)
        ])

        // Account for localized labels instead of assuming a fixed English width.
        contentStack.setContentHuggingPriority(.required, for: .horizontal)
        reload(state: sessionState)
    }

    private func group(_ title: String, control: NSView) -> NSStackView {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 10, weight: .medium)
        label.textColor = .secondaryLabelColor

        let stack = NSStackView(views: [label, control])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 4
        return stack
    }

    /// The panel sizes itself using the native intrinsic sizes of its controls.
    var preferredSize: NSSize {
        let size = contentStack.fittingSize
        return NSSize(width: ceil(size.width + 32), height: max(72, ceil(size.height + 24)))
    }

    func reload(state: TranslationSessionState) {
        self.sessionState = state
        let configuration = state.configuration
        scopeControl.selectedSegment = configuration.scope == .fullScreen ? 0 : 1
        modeControl.selectedSegment = TranslationMode.allCases.firstIndex(of: configuration.mode) ?? 0
        if let index = languageControl.itemArray.firstIndex(where: {
            ($0.representedObject as? String) == configuration.targetLanguage.rawValue
        }) {
            languageControl.selectItem(at: index)
        }
        scopeControl.isEnabled = state.canChangeCaptureOptions
        modeControl.isEnabled = state.canChangeTranslationMode
        primaryButton.isEnabled = state.canStart || state.isActive
        primaryButton.title = state.isActive || state.phase == .stopping
            ? String(localized: "Stop")
            : String(localized: "Start")
        primaryButton.bezelColor = state.isActive ? .systemRed : .systemBlue
    }

    @objc private func scopeChanged() {
        onScopeChange?(scopeControl.selectedSegment == 0 ? .fullScreen : .selectedRegion)
    }

    @objc private func modeChanged() {
        let index = modeControl.selectedSegment
        guard TranslationMode.allCases.indices.contains(index) else { return }
        onModeChange?(TranslationMode.allCases[index])
    }

    @objc private func languageChanged() {
        guard let raw = languageControl.selectedItem?.representedObject as? String,
              let language = TranslationTarget(rawValue: raw) else { return }
        onLanguageChange?(language)
    }

    @objc private func primaryPressed() {
        onPrimaryAction?()
    }

    @objc private func closePressed() {
        onClose?()
    }
}
