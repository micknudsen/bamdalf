import AppKit

enum VariantTrackContent {
    case loading
    case message(String)
    case markers(VariantRegion)
}

@MainActor
final class GenomicVariantView: GenomicTrackView {
    private(set) var showsOmissionNotice = false
    private let message = NSTextField(labelWithString: "")
    private var selectedSites: Set<VariantSite.ID> = []
    var inspect: (([VariantSite]) -> Void)?
    private var sites: [VariantSite] = []
    private var markers: [(site: Int, shape: Shape)] = []

    private enum Shape {
        case bar(InspectedSpan)
        case insertion(CGFloat)

        init?(_ marker: VariantMarker, in presentation: ViewerPresentation) {
            switch marker {
            case .bar(let interval):
                guard let span = InspectedSpan(interval, in: presentation) else { return nil }
                self = .bar(span)
            case .insertion(let after):
                guard let target = presentation.target else { return nil }
                let width = Double(target.end - target.start + 1)
                let offset = Double(after - target.start) + 1 - presentation.previewOffsetInBases
                guard (0...width).contains(offset) else { return nil }
                self = .insertion(CGFloat(offset / width))
            }
        }

        func rectangles(in bounds: NSRect) -> [NSRect] {
            switch self {
            case .bar(let span): return [span.bar(in: bounds)]
            case .insertion(let fraction):
                let x = (fraction * bounds.width).rounded()
                return [NSRect(x: x - 1, y: bounds.midY - 5, width: 2, height: 10),
                        NSRect(x: x - 3, y: bounds.midY - 6, width: 6, height: 2),
                        NSRect(x: x - 3, y: bounds.midY + 4, width: 6, height: 2)]
            }
        }
    }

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

    func show(_ content: VariantTrackContent?, in presentation: ViewerPresentation, selected: Set<VariantSite.ID>) {
        isHidden = content == nil
        self.presentation = presentation
        selectedSites = selected
        sites = []
        markers = []
        var status: String?
        showsOmissionNotice = false
        switch content {
        case .message(let text):
            status = text
        case .markers(let region):
            sites = region.sites
            for (index, site) in sites.enumerated() {
                for marker in site.markers {
                    if let shape = Shape(marker, in: presentation) { markers.append((index, shape)) }
                }
            }
            if markers.isEmpty {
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

    /// Evaluate the original selection even while loading another region or above marker zoom.
    func hasMarkerInViewport(_ site: VariantSite) -> Bool {
        guard let target = presentation.target, target.reference.utf8.elementsEqual(site.id.contig.utf8) else { return false }
        return site.markers.contains { Shape($0, in: presentation) != nil }
    }

    override func inspectionAction(at point: NSPoint) -> (() -> Void)? {
        guard let inspect else { return nil }
        var hits = IndexSet()
        for marker in markers where marker.shape.rectangles(in: bounds).contains(where: { $0.contains(point) }) {
            hits.insert(marker.site)
        }
        guard !hits.isEmpty else { return nil }
        let selected = hits.map { sites[$0] }
        return { inspect(selected) }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.systemBlue.setFill()
        for marker in markers {
            let rects = marker.shape.rectangles(in: bounds)
            for rect in rects where rect.intersects(dirtyRect) { rect.fill() }
            if selectedSites.contains(sites[marker.site].id) {
                let outline = rects.reduce(NSRect.null) { $0.union($1) }.insetBy(dx: -1.5, dy: -1.5)
                NSColor.controlAccentColor.setStroke()
                NSBezierPath(rect: outline).stroke()
            }
        }
    }
}
