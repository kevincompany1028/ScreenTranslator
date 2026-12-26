import AppKit

/// Compact horizontal toolbar. No capture or translation work is performed here.
@MainActor
final class TranslationToolbarView: NSVisualEffectView {
    private(set) var configuration = TranslationToolbarConfiguration.load()

    var onPrimaryAction: ((TranslationToolbarConfiguration) -> Void)?
    var onScopeChange: ((TranslationToolbarConfiguration) -> Void)?
    var onModeChange: ((TranslationToolbarConfiguration) -> Void)?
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
        state = .active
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

        modeControl.segmentCount = 2
        modeControl.trackingMode = .selectOne
        modeControl.segmentStyle = .rounded
        modeControl.setLabel(String(localized: "General Mode"), forSegment: 0)
        modeControl.setLabel(String(localized: "Subtitle Mode"), forSegment: 1)
        modeControl.setImage(NSImage(systemSymbolName: "text.viewfinder", accessibilityDescription: nil), forSegment: 0)
        modeControl.setImage(NSImage(systemSymbolName: "captions.bubble", accessibilityDescription: nil), forSegment: 1)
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
        reload(configuration: configuration, isCapturing: false)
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

    func reload(configuration: TranslationToolbarConfiguration, isCapturing: Bool) {
        self.configuration = configuration
        scopeControl.selectedSegment = configuration.scope == .fullScreen ? 0 : 1
        modeControl.selectedSegment = configuration.mode == .general ? 0 : 1
        if let index = languageControl.itemArray.firstIndex(where: {
            ($0.representedObject as? String) == configuration.targetLanguage.rawValue
        }) {
            languageControl.selectItem(at: index)
        }
        // Finish the current capture before changing its geometry or mode.
        scopeControl.isEnabled = !isCapturing
        modeControl.isEnabled = !isCapturing
        primaryButton.title = isCapturing
            ? String(localized: "Stop")
            : String(localized: "Start")
        primaryButton.bezelColor = isCapturing ? .systemRed : .systemBlue
    }

    @objc private func scopeChanged() {
        configuration.selectScope(
            scopeControl.selectedSegment == 0
                ? .fullScreen
                : .selectedRegion
        )

        reload(configuration: configuration, isCapturing: false)

        onScopeChange?(configuration)
    }

    @objc private func modeChanged() {
        configuration.selectMode(
            modeControl.selectedSegment == 0
                ? .general
                : .subtitle
        )

        reload(configuration: configuration, isCapturing: false)

        onModeChange?(configuration)
    }

    @objc private func languageChanged() {
        guard let raw = languageControl.selectedItem?.representedObject as? String,
              let language = TranslationTarget(rawValue: raw) else { return }
        configuration.selectLanguage(language)
        onLanguageChange?(language)
    }

    @objc private func primaryPressed() {
        onPrimaryAction?(configuration)
    }

    @objc private func closePressed() {
        onClose?()
    }
}
