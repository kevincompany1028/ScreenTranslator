import AppKit

/// The window controls geometry; translated text never changes the window frame.
@MainActor
final class SubtitleView: NSView {
    private let scrollView = NSScrollView()
    private let textView = NSTextView(frame: .zero)
    private let fontSizeLabel = NSTextField(labelWithString: "")
    private let decreaseButton = NSButton(title: "A−", target: nil, action: nil)
    private let increaseButton = NSButton(title: "A+", target: nil, action: nil)
    private var currentSubtitle = ""
    private var fontSize = SubtitleConfiguration.fontSize

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configure()
        applyFontSize()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configure()
        applyFontSize()
    }

    private func configure() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder

        textView.frame = NSRect(x: 0, y: 0, width: 320, height: 100)
        textView.drawsBackground = false
        textView.isEditable = false
        textView.isSelectable = false
        textView.isRichText = false
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.minSize = .zero
        textView.maxSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude
        )
        textView.textContainerInset = NSSize(width: 12, height: 10)
        textView.textContainer?.containerSize = NSSize(
            width: 320, height: CGFloat.greatestFiniteMagnitude
        )
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.heightTracksTextView = false
        textView.textContainer?.lineFragmentPadding = 0
        scrollView.documentView = textView

        decreaseButton.target = self
        decreaseButton.action = #selector(decreaseFontSize)
        decreaseButton.toolTip = String(localized: "Decrease Subtitle Font Size")
        increaseButton.target = self
        increaseButton.action = #selector(increaseFontSize)
        increaseButton.toolTip = String(localized: "Increase Subtitle Font Size")
        decreaseButton.bezelStyle = .rounded
        increaseButton.bezelStyle = .rounded
        fontSizeLabel.textColor = .white
        fontSizeLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        fontSizeLabel.alignment = .center

        let controls = NSStackView(views: [decreaseButton, fontSizeLabel, increaseButton])
        controls.orientation = .horizontal
        controls.alignment = .centerY
        controls.spacing = 8
        controls.translatesAutoresizingMaskIntoConstraints = false

        addSubview(scrollView)
        addSubview(controls)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: controls.topAnchor, constant: -4),
            controls.centerXAnchor.constraint(equalTo: centerXAnchor),
            controls.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8)
        ])
    }

    func updateSubtitle(_ text: String) {
        guard currentSubtitle != text else { return }
        currentSubtitle = text
        drawSubtitle()
    }

    @objc private func decreaseFontSize() {
        fontSize = SubtitleConfiguration.clamped(fontSize - 2)
        SubtitleConfiguration.fontSize = fontSize
        applyFontSize()
    }

    @objc private func increaseFontSize() {
        fontSize = SubtitleConfiguration.clamped(fontSize + 2)
        SubtitleConfiguration.fontSize = fontSize
        applyFontSize()
    }

    private func applyFontSize() {
        fontSizeLabel.stringValue = "\(Int(fontSize)) pt"
        decreaseButton.isEnabled = fontSize > SubtitleConfiguration.minimumFontSize
        increaseButton.isEnabled = fontSize < SubtitleConfiguration.maximumFontSize
        drawSubtitle()
    }

    private func drawSubtitle() {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byWordWrapping

        let attributed = NSAttributedString(
            string: currentSubtitle,
            attributes: [
                .font: NSFont.systemFont(ofSize: fontSize),
                .foregroundColor: NSColor.white,
                .paragraphStyle: paragraph
            ]
        )
        textView.textStorage?.setAttributedString(attributed)
        textView.scrollToBeginningOfDocument(nil)
    }
}
