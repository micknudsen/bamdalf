import AppKit

enum VariantTrackContent {
    case message(String)
    case markers([GenomicInterval])
}

@MainActor
final class GenomicVariantView: NSView {
    private let message = NSTextField(labelWithString: "")
    private var spans: [InspectedSpan] = []

    override init(frame: NSRect) {
        super.init(frame: frame)
        clipsToBounds = true
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Variant track")
        message.textColor = .secondaryLabelColor
        message.translatesAutoresizingMaskIntoConstraints = false
        addSubview(message)
        NSLayoutConstraint.activate([
            message.leadingAnchor.constraint(equalTo: leadingAnchor),
            message.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    func show(_ content: VariantTrackContent?, in presentation: ViewerPresentation) {
        isHidden = content == nil
        switch content {
        case .message(let text):
            message.stringValue = text
            message.isHidden = false
            spans = []
        case .markers(let markers):
            message.isHidden = true
            spans = markers.compactMap { InspectedSpan($0, in: presentation) }
        case nil:
            message.isHidden = true
            spans = []
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.systemBlue.setFill()
        for span in spans {
            let bar = span.bar(in: bounds)
            if bar.intersects(dirtyRect) { bar.fill() }
        }
    }
}
