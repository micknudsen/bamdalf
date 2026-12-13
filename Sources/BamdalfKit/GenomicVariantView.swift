import AppKit

enum VariantTrackContent {
    case loading
    case message(String)
    case markers(VariantRegion)
}

@MainActor
final class GenomicVariantView: NSView {
    private(set) var showsOmissionNotice = false
    private let message = NSTextField(labelWithString: "")
    private var spans: [InspectedSpan] = []
    private var insertionFractions: [CGFloat] = []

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
        spans = []
        insertionFractions = []
        var status: String?
        showsOmissionNotice = false
        switch content {
        case .message(let text):
            status = text
        case .markers(let region):
            spans = region.bars.compactMap { InspectedSpan($0, in: presentation) }
            if let target = presentation.target {
                let width = Double(target.end - target.start + 1)
                insertionFractions = region.insertionBoundaries.compactMap { after in
                    let offset = Double(after - target.start) + 1 - presentation.previewOffsetInBases
                    return (0...width).contains(offset) ? CGFloat(offset / width) : nil
                }
            }
            if spans.isEmpty && insertionFractions.isEmpty {
                if region.hasUnsupportedAlleles { status = "Only unsupported variants in view" }
                else if !region.hasOverlappingRecords { status = "No VCF records in view" }
            } else {
                showsOmissionNotice = region.hasUnsupportedAlleles
            }
        case .loading, nil:
            break
        }
        message.stringValue = status ?? ""
        message.isHidden = status == nil
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.systemBlue.setFill()
        for span in spans {
            let bar = span.bar(in: bounds)
            if bar.intersects(dirtyRect) { bar.fill() }
        }
        for fraction in insertionFractions {
            let x = (fraction * bounds.width).rounded()
            NSRect(x: x - 1, y: bounds.midY - 5, width: 2, height: 10).fill()
            for cap in [bounds.midY - 6, bounds.midY + 4] {
                NSRect(x: x - 3, y: cap, width: 6, height: 2).fill()
            }
        }
    }
}
