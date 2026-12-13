import AppKit

@MainActor
final class PileupInspectorView: NSView {
    private let mode = NSTextField(labelWithString: "")
    private let heading = NSTextField(labelWithString: "")
    private let mate = NSTextField(labelWithString: "")
    private let visibilityLabel = NSTextField(labelWithString: "")
    private let detail = NSTextField(wrappingLabelWithString: "")
    private let detailScroll = NSScrollView()
    let closeButton = NSButton(title: "Close", target: nil, action: nil)

    override init(frame: NSRect) {
        super.init(frame: frame)
        heading.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        heading.lineBreakMode = .byTruncatingTail
        heading.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        mate.setContentCompressionResistancePriority(.required, for: .horizontal)
        visibilityLabel.textColor = .secondaryLabelColor
        visibilityLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        let header = NSStackView(views: [mode, heading, mate, visibilityLabel])
        header.spacing = 8
        detail.setContentCompressionResistancePriority(.required, for: .vertical)
        detail.translatesAutoresizingMaskIntoConstraints = false
        detailScroll.documentView = detail
        detailScroll.hasVerticalScroller = true
        detailScroll.autohidesScrollers = true
        detailScroll.scrollerStyle = .overlay
        detailScroll.drawsBackground = false
        for view in [header, detailScroll, closeButton] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        // Fit short inspections to their contents. Longer sequences scroll within the panel.
        let fittedHeight = detailScroll.heightAnchor.constraint(equalTo: detail.heightAnchor)
        fittedHeight.priority = .defaultHigh
        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: leadingAnchor),
            header.trailingAnchor.constraint(lessThanOrEqualTo: closeButton.leadingAnchor, constant: -8),
            header.centerYAnchor.constraint(equalTo: closeButton.centerYAnchor),
            closeButton.trailingAnchor.constraint(equalTo: trailingAnchor),
            closeButton.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            detailScroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            detailScroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            detailScroll.topAnchor.constraint(equalTo: closeButton.bottomAnchor, constant: 2),
            detailScroll.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            detailScroll.heightAnchor.constraint(lessThanOrEqualToConstant: 96),
            detail.leadingAnchor.constraint(equalTo: detailScroll.contentView.leadingAnchor),
            detail.topAnchor.constraint(equalTo: detailScroll.contentView.topAnchor),
            detail.widthAnchor.constraint(equalTo: detailScroll.contentView.widthAnchor),
            fittedHeight,
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    func showVisibilityNote(_ note: String?) {
        if let note, visibilityLabel.stringValue != note { visibilityLabel.stringValue = note }
        if visibilityLabel.isHidden != (note == nil) { visibilityLabel.isHidden = note == nil }
    }

    func show(_ inspection: PileupInspection?, outsideView: Set<VariantSite.ID>) {
        isHidden = inspection == nil
        mate.isHidden = true
        heading.toolTip = nil
        switch inspection {
        case .variant(let sites):
            mode.stringValue = "Variant"
            let outsideNote = "outside current view"
            if sites.count == 1, let site = sites.first {
                showVisibilityNote(outsideView.contains(site.id) ? outsideNote : nil)
                heading.stringValue = site.heading
                heading.toolTip = site.heading
                detail.stringValue = site.recordDetails
            } else {
                showVisibilityNote(nil)
                heading.stringValue = "\(sites.count) sites"
                detail.stringValue = sites.map { site in
                    let note = outsideView.contains(site.id) ? " · " + outsideNote : ""
                    return "\(site.heading)\(note)\n\(site.recordDetails)"
                }.joined(separator: "\n\n")
            }
        case .depth(let depth):
            mode.stringValue = "Depth"
            heading.stringValue = depth.heading
            detail.stringValue = depth.detail
        case .group(let group):
            mode.stringValue = "Depth"
            heading.stringValue = group.interval.formatted
            detail.stringValue = group.detail
        case .alignment(let selection):
            mode.stringValue = "Alignment"
            heading.stringValue = selection.record.name
            heading.toolTip = selection.record.name
            if let label = selection.record.mateLabel {
                mate.stringValue = label
                mate.isHidden = false
            }
            detail.stringValue = selection.detail
        case nil: break
        }
    }
}
