import AppKit

enum VariantTrackContent {
    case message(String)
    case markers(VariantRegion)

    init(_ region: VariantRegion) {
        if !region.hasRecords {
            self = .message("No VCF records in view")
        } else if region.bars.isEmpty && region.insertionBoundaries.isEmpty {
            self = .message("Only unsupported variants in view")
        } else {
            self = .markers(region)
        }
    }

    var showsOmissionNotice: Bool {
        guard case .markers(let region) = self else { return false }
        return region.hasUnsupportedAlleles
    }
}

@MainActor
final class GenomicVariantView: NSView {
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
        switch content {
        case .message(let text):
            message.stringValue = text
            message.isHidden = false
        case .markers(let region):
            message.isHidden = true
            spans = region.bars.compactMap { InspectedSpan($0, in: presentation) }
            if let target = presentation.target {
                let width = CGFloat(target.end - target.start + 1)
                insertionFractions = region.insertionBoundaries.compactMap { after in
                    let offset = CGFloat(after - target.start) + 1 - presentation.previewOffsetInBases
                    return (0...width).contains(offset) ? offset / width : nil
                }
            }
        case nil:
            message.isHidden = true
        }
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
