import AppKit
import UniformTypeIdentifiers

@MainActor
public final class ViewerWindowController: NSWindowController, NSTextFieldDelegate, NSMenuItemValidation, NSWindowDelegate {
    public let referenceCreation: ReferenceCreationController
    let session: ViewerSession
    private let message = WorkspaceMessage(labelWithString: "")
    private let referenceField = NSTextField()
    private let vcfName = NSTextField(labelWithString: "")
    private let omissionNotice = NSTextField(labelWithString: "Unsupported variants omitted")
    private let filenameBelowIntervalError: NSLayoutConstraint
    private var displayedVCF: ObjectIdentifier?
    private let variants = GenomicVariantView(frame: .zero)
    private let variantHeight: NSLayoutConstraint
    private let intervalField = NSTextField()
    private let panLeftButton = NSButton()
    private let panRightButton = NSButton()
    private let zoomOutButton = NSButton()
    private let zoomInButton = NSButton()
    private let intervalError = NSTextField(wrappingLabelWithString: "")
    private let referenceRow = GenomicReferenceView(frame: .zero)
    private let referenceRowHeight: NSLayoutConstraint
    private let coverage = GenomicCoverageView(frame: .zero)
    private let coverageHeight: NSLayoutConstraint
    private let ruler = GenomicRulerView(frame: .zero)
    private let loadingIndicator = NSProgressIndicator()
    private let samplingWarning = SamplingWarningButton()
    private var regionalAlert: (id: UUID, alert: NSAlert)?
    private let alignmentScroll = NSScrollView()
    private let inspector = PileupInspectorView(frame: .zero)
    private let closedBottom: NSLayoutConstraint
    private let openBottom: NSLayoutConstraint
    private let alignmentStack = GenomicAlignmentView(frame: .zero)
    private var isRendering = false
    private var isScrolling = false
    private var displayedSessionID: UUID?
    private var indexAlert: NSAlert?

    public typealias PresentReferencePanel = @MainActor (NSSavePanel, NSWindow, @escaping @MainActor (URL?) -> Void) -> Void
    private let presentFilePanel: PresentReferencePanel

    public init(session: ViewerSession, referenceCreation: ReferenceCreationController? = nil, presentReferencePanel: @escaping PresentReferencePanel = { panel, window, complete in
        panel.beginSheetModal(for: window) { response in
            let url = response == .OK ? panel.url : nil
            panel.orderOut(nil)
            complete(url)
        }
    }) {
        self.referenceCreation = referenceCreation ?? ReferenceCreationController(presentPanel: presentReferencePanel)
        self.presentFilePanel = presentReferencePanel
        self.session = session
        filenameBelowIntervalError = vcfName.topAnchor.constraint(equalTo: intervalError.bottomAnchor, constant: 2)
        variantHeight = variants.heightAnchor.constraint(equalToConstant: 0)
        referenceRowHeight = referenceRow.heightAnchor.constraint(equalToConstant: 0)
        coverageHeight = coverage.heightAnchor.constraint(equalToConstant: 0)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1100, height: 720),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = session.presentation.windowTitle
        window.contentMinSize = NSSize(width: 640, height: 400)
        window.isReleasedWhenClosed = false
        window.center()

        let workspace = NSView()
        inspector.translatesAutoresizingMaskIntoConstraints = false
        workspace.addSubview(inspector)
        closedBottom = alignmentScroll.bottomAnchor.constraint(equalTo: workspace.bottomAnchor)
        openBottom = alignmentScroll.bottomAnchor.constraint(equalTo: inspector.topAnchor)
        NSLayoutConstraint.activate([
            inspector.leadingAnchor.constraint(equalTo: workspace.leadingAnchor, constant: 16),
            inspector.trailingAnchor.constraint(equalTo: workspace.trailingAnchor, constant: -16),
            inspector.bottomAnchor.constraint(equalTo: workspace.bottomAnchor),
        ])
        message.font = .systemFont(ofSize: 15)
        message.textColor = .secondaryLabelColor
        message.translatesAutoresizingMaskIntoConstraints = false
        workspace.addSubview(message)
        NSLayoutConstraint.activate([
            message.centerXAnchor.constraint(equalTo: workspace.centerXAnchor),
            message.centerYAnchor.constraint(equalTo: workspace.centerYAnchor),
        ])
        intervalField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        intervalField.placeholderString = "reference:position or reference:start-end"
        intervalField.setAccessibilityLabel("Genomic interval")
        intervalField.translatesAutoresizingMaskIntoConstraints = false
        workspace.addSubview(intervalField)
        referenceField.cell = ReferenceNameCell(textCell: "")
        referenceField.isEditable = false
        referenceField.isSelectable = false
        referenceField.isBezeled = true
        referenceField.bezelStyle = .roundedBezel
        referenceField.lineBreakMode = .byTruncatingTail
        referenceField.usesSingleLineMode = true
        referenceField.setAccessibilityLabel("Selected reference")
        referenceField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        referenceField.translatesAutoresizingMaskIntoConstraints = false
        workspace.addSubview(referenceField)
        let icon = NSImageView(image: NSImage(systemSymbolName: "doc", accessibilityDescription: nil)!)
        icon.setAccessibilityElement(false)
        icon.translatesAutoresizingMaskIntoConstraints = false
        referenceField.addSubview(icon)
        let preferredIntervalWidth = intervalField.widthAnchor.constraint(equalToConstant: 360)
        preferredIntervalWidth.priority = NSLayoutConstraint.Priority(490)
        let preferredReferenceWidth = referenceField.widthAnchor.constraint(equalToConstant: 220)
        preferredReferenceWidth.priority = NSLayoutConstraint.Priority(480)
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: referenceField.leadingAnchor, constant: 6),
            icon.centerYAnchor.constraint(equalTo: referenceField.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 14),
            referenceField.leadingAnchor.constraint(equalTo: intervalField.trailingAnchor, constant: 38),
            referenceField.trailingAnchor.constraint(lessThanOrEqualTo: workspace.trailingAnchor, constant: -16),
            referenceField.centerYAnchor.constraint(equalTo: intervalField.centerYAnchor),
            referenceField.heightAnchor.constraint(equalTo: intervalField.heightAnchor),
            referenceField.widthAnchor.constraint(greaterThanOrEqualToConstant: 132),
            referenceField.widthAnchor.constraint(lessThanOrEqualToConstant: 220),
            preferredReferenceWidth, preferredIntervalWidth,
        ])
        vcfName.lineBreakMode = .byTruncatingMiddle
        vcfName.usesSingleLineMode = true
        vcfName.alignment = .right
        vcfName.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        vcfName.translatesAutoresizingMaskIntoConstraints = false
        workspace.addSubview(vcfName)
        omissionNotice.textColor = .secondaryLabelColor
        omissionNotice.translatesAutoresizingMaskIntoConstraints = false
        workspace.addSubview(omissionNotice)
        // Give the notice and filename their own header line so both fit the minimum window.
        let filenameInToolbar = vcfName.centerYAnchor.constraint(equalTo: intervalField.centerYAnchor)
        filenameInToolbar.priority = .defaultLow
        NSLayoutConstraint.activate([
            vcfName.leadingAnchor.constraint(greaterThanOrEqualTo: referenceField.trailingAnchor, constant: 8),
            vcfName.trailingAnchor.constraint(equalTo: workspace.trailingAnchor, constant: -16),
            filenameInToolbar,
            omissionNotice.trailingAnchor.constraint(equalTo: vcfName.leadingAnchor, constant: -8),
            omissionNotice.centerYAnchor.constraint(equalTo: vcfName.centerYAnchor),
        ])
        for (button, symbol, label, action) in [
            (panLeftButton, "arrow.left", "Pan left", #selector(panLeft(_:))),
            (panRightButton, "arrow.right", "Pan right", #selector(panRight(_:))),
            (zoomOutButton, "minus", "Zoom out", #selector(zoomOut(_:))),
            (zoomInButton, "plus", "Zoom in", #selector(zoomIn(_:))),
        ] {
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
            button.setAccessibilityLabel(label)
            button.toolTip = label
            button.bezelStyle = .rounded
            button.action = action
            button.translatesAutoresizingMaskIntoConstraints = false
            workspace.addSubview(button)
            NSLayoutConstraint.activate([
                button.widthAnchor.constraint(equalToConstant: 32),
                button.centerYAnchor.constraint(equalTo: intervalField.centerYAnchor),
            ])
        }
        NSLayoutConstraint.activate([
            panLeftButton.leadingAnchor.constraint(equalTo: workspace.leadingAnchor, constant: 16),
            panRightButton.leadingAnchor.constraint(equalTo: panLeftButton.trailingAnchor, constant: 16),
            zoomOutButton.leadingAnchor.constraint(equalTo: panRightButton.trailingAnchor, constant: 16),
            zoomInButton.leadingAnchor.constraint(equalTo: zoomOutButton.trailingAnchor, constant: 16),
            intervalField.leadingAnchor.constraint(equalTo: zoomInButton.trailingAnchor, constant: 10),
            intervalField.topAnchor.constraint(equalTo: workspace.topAnchor, constant: 12),
            intervalField.widthAnchor.constraint(greaterThanOrEqualToConstant: 160),
        ])
        loadingIndicator.style = .spinning
        loadingIndicator.controlSize = .small
        loadingIndicator.isDisplayedWhenStopped = false
        loadingIndicator.setAccessibilityLabel("Loading alignments")
        loadingIndicator.translatesAutoresizingMaskIntoConstraints = false
        workspace.addSubview(loadingIndicator)
        NSLayoutConstraint.activate([
            loadingIndicator.leadingAnchor.constraint(equalTo: intervalField.trailingAnchor, constant: 10),
            loadingIndicator.centerYAnchor.constraint(equalTo: intervalField.centerYAnchor),
        ])
        samplingWarning.translatesAutoresizingMaskIntoConstraints = false
        workspace.addSubview(samplingWarning)
        NSLayoutConstraint.activate([
            samplingWarning.leadingAnchor.constraint(equalTo: intervalField.trailingAnchor, constant: 10),
            samplingWarning.centerYAnchor.constraint(equalTo: intervalField.centerYAnchor),
            samplingWarning.widthAnchor.constraint(equalToConstant: 18),
            samplingWarning.heightAnchor.constraint(equalToConstant: 18),
        ])
        intervalError.font = .systemFont(ofSize: 12)
        intervalError.textColor = .systemRed
        intervalError.setAccessibilityLabel("Interval validation")
        intervalError.translatesAutoresizingMaskIntoConstraints = false
        workspace.addSubview(intervalError)
        NSLayoutConstraint.activate([
            intervalError.leadingAnchor.constraint(equalTo: intervalField.leadingAnchor),
            intervalError.topAnchor.constraint(equalTo: intervalField.bottomAnchor, constant: 4),
            intervalError.trailingAnchor.constraint(lessThanOrEqualTo: workspace.trailingAnchor, constant: -16),
        ])
        ruler.translatesAutoresizingMaskIntoConstraints = false
        workspace.addSubview(ruler)
        let rulerBelowControls = ruler.topAnchor.constraint(equalTo: intervalError.bottomAnchor, constant: 12)
        rulerBelowControls.priority = .defaultLow
        NSLayoutConstraint.activate([
            rulerBelowControls,
            ruler.topAnchor.constraint(greaterThanOrEqualTo: vcfName.bottomAnchor, constant: 6),
            ruler.heightAnchor.constraint(equalToConstant: 68),
        ])
        referenceRow.translatesAutoresizingMaskIntoConstraints = false
        workspace.addSubview(referenceRow)
        NSLayoutConstraint.activate([
            referenceRow.leadingAnchor.constraint(equalTo: ruler.leadingAnchor),
            referenceRow.trailingAnchor.constraint(equalTo: ruler.trailingAnchor),
            referenceRow.topAnchor.constraint(equalTo: ruler.bottomAnchor),
            referenceRowHeight,
        ])
        variants.translatesAutoresizingMaskIntoConstraints = false
        workspace.addSubview(variants)
        NSLayoutConstraint.activate([
            variants.leadingAnchor.constraint(equalTo: ruler.leadingAnchor),
            variants.trailingAnchor.constraint(equalTo: ruler.trailingAnchor),
            variants.topAnchor.constraint(equalTo: referenceRow.bottomAnchor),
            variantHeight,
        ])
        coverage.translatesAutoresizingMaskIntoConstraints = false
        workspace.addSubview(coverage)
        NSLayoutConstraint.activate([
            coverage.leadingAnchor.constraint(equalTo: ruler.leadingAnchor),
            coverage.trailingAnchor.constraint(equalTo: ruler.trailingAnchor),
            coverage.topAnchor.constraint(equalTo: variants.bottomAnchor),
            coverageHeight,
        ])
        alignmentScroll.hasHorizontalScroller = false
        alignmentScroll.autohidesScrollers = true
        alignmentScroll.scrollerStyle = .overlay
        alignmentStack.autoresizingMask = [.width]
        alignmentScroll.documentView = alignmentStack
        alignmentScroll.contentView.postsBoundsChangedNotifications = true
        alignmentScroll.translatesAutoresizingMaskIntoConstraints = false
        workspace.addSubview(alignmentScroll)
        NSLayoutConstraint.activate([
            alignmentScroll.leadingAnchor.constraint(equalTo: workspace.leadingAnchor, constant: 16),
            alignmentScroll.trailingAnchor.constraint(equalTo: workspace.trailingAnchor, constant: -16),
            ruler.leadingAnchor.constraint(equalTo: alignmentScroll.contentView.leadingAnchor),
            ruler.trailingAnchor.constraint(equalTo: alignmentScroll.contentView.trailingAnchor),
            alignmentScroll.topAnchor.constraint(equalTo: coverage.bottomAnchor, constant: 4),
            closedBottom,
        ])
        workspace.addSubview(alignmentScroll, positioned: .below, relativeTo: message)
        window.contentView = workspace
        super.init(window: window)
        panLeftButton.target = self
        panRightButton.target = self
        zoomOutButton.target = self
        zoomInButton.target = self
        inspector.closeButton.target = self
        inspector.closeButton.action = #selector(closeInspection)
        variants.inspect = { [weak session] in session?.inspect($0) }
        coverage.inspect = { [weak session] in session?.inspect($0) }
        coverage.inspectGroup = { [weak session] in session?.inspect($0) }
        alignmentStack.inspect = { [weak session] in session?.inspect($0) }
        for track in [alignmentStack, coverage, variants] as [GenomicTrackView] {
            track.canNavigate = { [weak self] in
                guard let self else { return false }
                return self.session.presentation.target != nil && !self.session.presentation.isOpening
                    && self.window?.attachedSheet == nil
            }
            track.beginDrag = { [weak session] in session?.beginAlignmentDrag() }
            track.previewDrag = { [weak session] in session?.previewAlignmentDrag(horizontalFraction: $0) }
            track.endDrag = { [weak session] in session?.endAlignmentDrag() }
            track.zoomAt = { [weak session] direction, fraction in
                session?.zoom(direction, atHorizontalFraction: fraction)
            }
        }
        window.delegate = self
        intervalField.delegate = self
        NotificationCenter.default.addObserver(self, selector: #selector(alignmentDidScroll(_:)),
                                               name: NSView.boundsDidChangeNotification, object: alignmentScroll.contentView)
        alignmentScroll.contentView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(viewportDidResize(_:)),
                                               name: NSView.frameDidChangeNotification, object: alignmentScroll.contentView)
        session.onPresentationChange = { [weak self] in self?.render() }
        render()
        session.setViewportWidth(ruler.bounds.width)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Use init(session:)")
    }

    public func controlTextDidChange(_ notification: Notification) {
        session.editInterval(intervalField.stringValue)
    }

    public func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard control === intervalField, window?.attachedSheet == nil,
              session.presentation.intervalEntryAvailable else { return false }
        switch commandSelector {
        case #selector(NSResponder.insertNewline(_:)):
            session.submitInterval()
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            session.resetIntervalEditor()
            return true
        default:
            return false
        }
    }

    var canManageFiles: Bool { !session.presentation.isOpening && window?.attachedSheet == nil }

    public func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        // Popup choices also reach this validator while their sheet is open.
        switch menuItem.action {
        case #selector(openBAM(_:)), #selector(openReference(_:)):
            return canManageFiles
        case #selector(openVCF(_:)):
            return canManageFiles && session.presentation.intervalEntryAvailable
        case #selector(closeVCF(_:)):
            return canManageFiles && session.selectedVCF != nil
        case #selector(closeReference(_:)):
            return canManageFiles && session.selectedReference != nil
        case #selector(createReference(_:)):
            return true
        case #selector(goToInterval(_:)):
            return session.presentation.intervalEntryAvailable && window?.attachedSheet == nil
        default:
            return true
        }
    }

    public func makeFileMenu() -> NSMenu {
        let menu = NSMenu(title: "File")
        menu.addItem(withTitle: "Open BAM…", action: #selector(openBAM(_:)), keyEquivalent: "o").target = self
        menu.addItem(withTitle: "Create Reference…", action: #selector(createReference(_:)), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Open Reference…", action: #selector(openReference(_:)), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Close Reference", action: #selector(closeReference(_:)), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Open VCF…", action: #selector(openVCF(_:)), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Close VCF", action: #selector(closeVCF(_:)), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        return menu
    }

    public func makeGoMenu() -> NSMenu {
        let menu = NSMenu(title: "Go")
        let item = menu.addItem(withTitle: "Go to Interval", action: #selector(goToInterval(_:)), keyEquivalent: "l")
        item.target = self
        return menu
    }

    @objc public func goToInterval(_ sender: Any?) {
        guard session.presentation.intervalEntryAvailable, window?.attachedSheet == nil else { return }
        window?.makeFirstResponder(intervalField)
        intervalField.selectText(sender)
    }

    @objc public func panLeft(_ sender: Any?) {
        guard !session.presentation.isOpening, window?.attachedSheet == nil else { return }
        session.pan(.left)
    }

    @objc public func panRight(_ sender: Any?) {
        guard !session.presentation.isOpening, window?.attachedSheet == nil else { return }
        session.pan(.right)
    }

    @objc public func zoomOut(_ sender: Any?) {
        guard !session.presentation.isOpening, window?.attachedSheet == nil else { return }
        session.zoom(.out)
    }

    @objc public func zoomIn(_ sender: Any?) {
        guard !session.presentation.isOpening, window?.attachedSheet == nil else { return }
        session.zoom(.in)
    }

    @objc public func openReference(_ sender: Any?) {
        chooseFile(title: "Open Reference", type: UTType(filenameExtension: "bref", conformingTo: .data)!) { [session] url in
            await session.openReference(url)
        }
    }

    @objc private func openVCF(_ sender: Any?) {
        guard session.presentation.intervalEntryAvailable else { return }
        chooseFile(title: "Open VCF", type: .gzip) { [session] url in
            await session.openVCF(url)
        }
    }

    private func chooseFile(title: String, type: UTType, open: @escaping @MainActor (URL) async -> Void) {
        guard let window, canManageFiles else { return }
        let panel = NSOpenPanel()
        panel.title = title
        panel.prompt = "Open"
        panel.allowedContentTypes = [type]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        presentFilePanel(panel, window) { [weak self] url in
            guard let self, let url else { return }
            Task {
                await open(url)
                self.presentOpenResult()
            }
        }
    }

    @objc private func closeVCF(_ sender: Any?) {
        guard canManageFiles else { return }
        session.closeVCF()
    }

    @objc public func closeReference(_ sender: Any?) {
        guard let window, canManageFiles else { return }
        session.closeReference { conflict, closeBoth in
            let alert = NSAlert()
            alert.messageText = "Close the reference and VCF?"
            alert.informativeText = conflict
            alert.addButton(withTitle: "Close Both")
            alert.addButton(withTitle: "Cancel")
            alert.beginSheetModal(for: window) { response in
                if response == .alertFirstButtonReturn { closeBoth() }
            }
        }
    }

    @objc public func openBAM(_ sender: Any?) {
        guard let window, canManageFiles else { return }
        let panel = NSOpenPanel()
        panel.title = "Open BAM"
        panel.prompt = "Open"
        panel.allowedContentTypes = [UTType(filenameExtension: "bam") ?? .data]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .OK else { return }
            Task { @MainActor in
                await self.openBAM(at: panel.url)
            }
        }
    }

    /// Completes the native file chooser's selection through the viewer session.
    public func openBAM(at url: URL?) async {
        await session.openBAM(url)
        presentOpenResult()
    }

    @objc private func closeInspection() {
        variants.cancelPendingClick()
        coverage.cancelPendingClick()
        alignmentStack.cancelPendingClick()
        session.closeInspection()
    }

    private func render() {
        guard !isRendering else { return }
        isRendering = true
        defer { isRendering = false }
        var presentation = session.presentation
        let coverageSpan = InspectedSpan(session.inspection?.coverageInterval, in: presentation)
        if case .group = session.inspection {
            coverage.inspectedGroup = coverageSpan
        } else {
            coverage.inspectedGroup = nil
            presentation.inspectedColumn = coverageSpan
        }
        if isScrolling {
            alignmentStack.updateScrollOffset(presentation.verticalOffset)
            if alignmentStack.selection != nil { inspector.showVisibilityNote(alignmentStack.selectionVisibilityNote) }
            return
        }
        let referenceLength = presentation.target.flatMap { presentation.references.contig(named: $0.reference)?.length }
        let canNavigate = !presentation.isOpening && window?.attachedSheet == nil
        panLeftButton.isEnabled = canNavigate && (presentation.target?.start ?? 1) > 1
        panRightButton.isEnabled = canNavigate && (presentation.target?.end ?? 0) < (referenceLength ?? 0)
        let width = presentation.target.map { $0.end - $0.start + 1 } ?? 0
        zoomInButton.isEnabled = canNavigate && width > 1
        zoomOutButton.isEnabled = canNavigate && width > 0 && width < (referenceLength ?? 0)
        let name = presentation.referenceName ?? "No reference"
        if !referenceField.stringValue.utf8.elementsEqual(name.utf8) { referenceField.stringValue = name }
        referenceField.toolTip = presentation.referenceURL?.lastPathComponent
        let vcf = session.selectedVCF
        let vcfID = vcf.map(ObjectIdentifier.init)
        if displayedVCF != vcfID {
            variants.cancelPendingClick()
            displayedVCF = vcfID
        }
        vcfName.stringValue = vcf?.url.lastPathComponent ?? ""
        vcfName.toolTip = vcf?.url.lastPathComponent
        vcfName.isHidden = vcf == nil
        let selectedSites: [VariantSite] = if case .variant(let sites) = session.inspection { sites } else { [] }
        variants.show(session.variantTrack, in: presentation, selected: Set(selectedSites.map(\.id)))
        omissionNotice.isHidden = !variants.showsOmissionNotice
        filenameBelowIntervalError.isActive = variants.showsOmissionNotice
        variantHeight.constant = variants.isHidden ? 0 : 20
        window?.title = presentation.windowTitle
        message.stringValue = presentation.message
        intervalField.isHidden = !presentation.intervalEntryAvailable
        intervalField.isEnabled = presentation.intervalEntryAvailable
        if !intervalField.stringValue.utf8.elementsEqual(presentation.intervalText.utf8) {
            intervalField.stringValue = presentation.intervalText
        }
        intervalError.stringValue = presentation.intervalError ?? ""
        intervalError.isHidden = presentation.intervalError == nil
        samplingWarning.show(!presentation.isLoading && presentation.isDownsampled)
        loadingIndicator.isHidden = !presentation.isLoading
        if presentation.isLoading { loadingIndicator.startAnimation(nil) }
        else { loadingIndicator.stopAnimation(nil) }
        let loadingLabel = switch (presentation.bamURL, presentation.referenceURL) {
        case (.some, .some): "Loading genomic interval"
        case (nil, .some): "Loading reference"
        default: "Loading alignments"
        }
        loadingIndicator.setAccessibilityLabel(loadingLabel)
        let collapseReference = session.variantTrack != nil && presentation.target?.referenceScale(in: ruler.bounds.width) == nil
        referenceRowHeight.constant = presentation.referenceURL == nil || collapseReference ? 0 : 18
        referenceRow.isHidden = referenceRowHeight.constant == 0 || presentation.target == nil
        referenceRow.presentation = presentation
        coverageHeight.constant = presentation.coverage == nil ? 0 : GenomicCoverageView.legendHeight + GenomicCoverageView.plotHeight
        coverage.isHidden = presentation.coverage == nil
        coverage.presentation = presentation
        ruler.presentation = presentation
        ruler.isHidden = presentation.target == nil
        alignmentScroll.isHidden = presentation.target == nil
        alignmentScroll.hasVerticalScroller = presentation.bamURL != nil
        let outsideView = Set(selectedSites.filter { !variants.isVisible($0) }.map(\.id))
        inspector.show(session.displayedInspection, outsideView: outsideView)
        if closedBottom.isActive != (session.inspection == nil) {
            closedBottom.isActive = false
            openBottom.isActive = session.inspection != nil
            closedBottom.isActive = session.inspection == nil
        }
        window?.contentView?.layoutSubtreeIfNeeded()
        let size = alignmentScroll.contentView.bounds.size
        alignmentStack.frame = NSRect(x: 0, y: 0, width: size.width,
                                      height: max(CGFloat(presentation.rowCount) * GenomicAlignmentView.rowHeight,
                                                  size.height + CGFloat(presentation.verticalOffset)))
        if case .alignment(let selection) = session.inspection {
            alignmentStack.selection = selection
        } else {
            alignmentStack.selection = nil
        }
        alignmentStack.presentation = presentation
        alignmentScroll.contentView.scroll(to: NSPoint(x: 0, y: CGFloat(presentation.verticalOffset)))
        alignmentScroll.reflectScrolledClipView(alignmentScroll.contentView)
        if selectedSites.count == 1 {
            inspector.showVisibilityNote(outsideView.isEmpty ? nil : "outside current view")
        } else if session.inspection?.coverageInterval != nil {
            inspector.showVisibilityNote(coverageSpan == nil ? "outside current view" : nil)
        } else {
            inspector.showVisibilityNote(alignmentStack.selectionVisibilityNote)
        }
        if presentation.sessionID != displayedSessionID {
            displayedSessionID = presentation.sessionID
            window?.makeFirstResponder(intervalField)
        }
        presentRegionalError()
    }

    public func windowDidResize(_ notification: Notification) {
        render()
        session.setViewportWidth(ruler.bounds.width)
    }

    public func windowDidEndSheet(_ notification: Notification) {
        Task { @MainActor [weak self] in self?.render() }
    }

    private func presentRegionalError() {
        guard let window else { return }
        if let shown = regionalAlert, shown.id != session.presentation.regionalError?.id {
            regionalAlert = nil
            window.endSheet(shown.alert.window)
        }
        guard let error = session.presentation.regionalError, regionalAlert == nil,
              window.isVisible, window.attachedSheet == nil else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Could not load \(error.interval.formatted)"
        alert.informativeText = error.message
        alert.addButton(withTitle: "OK")
        regionalAlert = (error.id, alert)
        alert.beginSheetModal(for: window) { [weak self] _ in
            guard let self else { return }
            if self.regionalAlert?.id == error.id { self.regionalAlert = nil }
            self.session.dismissRegionalError(error.id)
        }
    }

    @objc private func viewportDidResize(_ notification: Notification) {
        // AppKit can tile its scroller during a session render. Apply the settled
        // viewport width after that presentation change has finished.
        Task { @MainActor [weak self] in
            guard let self else { return }
            session.setViewportWidth(alignmentScroll.contentView.bounds.width)
        }
    }

    @objc private func alignmentDidScroll(_ notification: Notification) {
        guard !isRendering else { return }
        isScrolling = true
        defer { isScrolling = false }
        session.scrollVertically(to: Double(alignmentScroll.contentView.bounds.origin.y))
    }

    private func presentOpenResult() {
        guard let window, window.isVisible else { return }
        if let choice = session.presentation.indexChoice {
            presentIndexChoice(choice, for: window)
        } else if let error = session.presentation.openError {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Could not open \(error.fileURL.lastPathComponent)"
            alert.informativeText = "\(error.fileURL.path)\n\n\(error.message)"
            alert.addButton(withTitle: "OK")
            alert.beginSheetModal(for: window) { [weak self] _ in self?.session.dismissOpenError() }
        }
    }

    private func presentIndexChoice(_ choice: IndexChoice, for window: NSWindow) {
        let alert = NSAlert()
        alert.messageText = "Choose a \(choice.source.rawValue) index"
        alert.informativeText = "Multiple supported indexes were found beside \(choice.fileURL.lastPathComponent). Choose the index to open."
        let openButton = alert.addButton(withTitle: "Open")
        openButton.isEnabled = false
        alert.addButton(withTitle: "Cancel")
        let picker = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 360, height: 28))
        picker.setAccessibilityLabel("\(choice.source.rawValue) index")
        picker.addItem(withTitle: "Choose an index…")
        picker.addItems(withTitles: choice.candidates.map(\.lastPathComponent))
        picker.target = self
        picker.action = #selector(indexSelectionChanged(_:))
        alert.accessoryView = picker
        indexAlert = alert
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self else { return }
            let selected = picker.indexOfSelectedItem - 1
            let index = response == .alertFirstButtonReturn && choice.candidates.indices.contains(selected)
                ? choice.candidates[selected] : nil
            self.indexAlert = nil
            Task { @MainActor in
                await self.session.chooseIndex(index)
                self.presentOpenResult()
            }
        }
    }

    @objc private func indexSelectionChanged(_ sender: NSPopUpButton) {
        indexAlert?.buttons.first?.isEnabled = sender.indexOfSelectedItem > 0
    }
}

/// Status text is visual; pointer navigation belongs to the alignment area beneath it.
private final class WorkspaceMessage: NSTextField {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private final class ReferenceNameCell: NSTextFieldCell {
    override func drawInterior(withFrame frame: NSRect, in view: NSView) {
        // Reserve the leading space for the file icon inside the native bezel.
        super.drawInterior(withFrame: frame.divided(atDistance: 22, from: .minXEdge).remainder, in: view)
    }
}
