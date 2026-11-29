import AppKit

@MainActor
final class PileupInspectorView: NSView {
    private let mode = NSTextField(labelWithString: "")
    private let heading = NSTextField(labelWithString: "")
    private let mate = NSTextField(labelWithString: "")
    private let outside = NSTextField(labelWithString: "outside current view")
    private let detail = NSTextField(wrappingLabelWithString: "")
    let closeButton = NSButton(title: "Close", target: nil, action: nil)

    override init(frame: NSRect) {
        super.init(frame: frame)
        heading.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        heading.lineBreakMode = .byTruncatingTail
        heading.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        mate.setContentCompressionResistancePriority(.required, for: .horizontal)
        outside.textColor = .secondaryLabelColor
        outside.setContentCompressionResistancePriority(.required, for: .horizontal)
        let header = NSStackView(views: [mode, heading, mate, outside])
        header.spacing = 8
        for view in [header, detail, closeButton] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: leadingAnchor),
            header.trailingAnchor.constraint(lessThanOrEqualTo: closeButton.leadingAnchor, constant: -8),
            header.centerYAnchor.constraint(equalTo: closeButton.centerYAnchor),
            closeButton.trailingAnchor.constraint(equalTo: trailingAnchor),
            closeButton.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            detail.leadingAnchor.constraint(equalTo: leadingAnchor),
            detail.trailingAnchor.constraint(equalTo: trailingAnchor),
            detail.topAnchor.constraint(equalTo: closeButton.bottomAnchor, constant: 2),
            detail.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    func show(_ inspection: PileupInspection?, columnVisible: Bool) {
        isHidden = inspection == nil
        outside.isHidden = true
        mate.isHidden = true
        heading.toolTip = nil
        switch inspection {
        case .depth(let depth):
            mode.stringValue = "Depth"
            heading.stringValue = depth.heading
            detail.stringValue = depth.detail
            outside.isHidden = columnVisible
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
