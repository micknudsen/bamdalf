import AppKit
import BamdalfKit
import CryptoKit
import Darwin
import Foundation

/// Drives the real public session and native controls. No alternative sampler,
/// query cache, layout, or renderer is implemented in this measurement executable.
@main
struct PrefetchQualification {
    struct ProtocolFile: Decodable {
        let schema_version: Int
        let cases: [Case]
    }

    struct Case: Decodable {
        let id: String
        let bam: String?
        let reference_bundle: String?
        let repetitions: Int
        let fresh_session: Bool
        let setup: [Step]
        let steps: [Step]
        let finish: [Step]?
        let duration_seconds: Double?
        let pause_ms: Double?
        let prefetch_enabled: Bool
        let complete_regions: [CompleteRegion]
    }

    struct CompleteRegion: Codable, Sendable {
        let reference: String
        let start: Int64
        let end: Int64
        func contains(_ interval: GenomicInterval) -> Bool {
            interval.reference == reference && interval.start >= start && interval.end <= end
        }
    }

    struct Step: Decodable {
        let id: String
        let action: String
        let interval: String?
        let fraction: Double?
        let delta: Int32?
        let measure: Bool?
        let expected_query: String?
        let expected_interval: String?
        let expected_sampled: Bool?
        let expected_suppressed: Bool?
        let expected_records: Int?
        let expected_queried_records: Int?
        let expected_continuity: Bool?
        let expected_depths: [Int]?
        let pan_track_width: Double?
        let expected_overview: BarProfile?
        let expected_scroll_change: Bool?
        let expected_selection_of: String?
        let capture: Bool?
        let target_ms: Double?
        let query_free_target_ms: Double?
        let period_ms: Double?
        let expected_draft: String?
    }

    struct Failure: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }

    struct QuerySnapshot: Sendable {
        var calls = 0
        var records = 0
        var wallMilliseconds = 0.0
        var optionalCalls = 0
        var optionalRecords = 0
        var optionalWallMilliseconds = 0.0
    }

    struct QueryEvent: Codable, Sendable {
        let kind: String
        let reference: String
        let start: Int64
        let end: Int64
        let started_seconds: Double
        var finished_seconds: Double?
        var returned_records: Int?
        var outcome: String?
    }

    actor Queries {
        private let origin = wallSeconds()
        private let regions: [CompleteRegion]
        private var work = QuerySnapshot()
        private var events: [QueryEvent] = []
        private var coverageFailure: String?
        private var failRequired = false
        init(regions: [CompleteRegion]) { self.regions = regions }
        func armRequiredFailure() { failRequired = true }
        func consumeRequiredFailure() -> Bool {
            let result = failRequired
            failRequired = false
            return result
        }
        func begin(_ kind: String, _ interval: GenomicInterval) throws -> Int {
            guard regions.contains(where: { $0.contains(interval) }) else {
                let message = "\(kind) query outside complete source extraction: \(interval.formatted)"
                coverageFailure = message
                throw Failure(message)
            }
            if kind == "required" { work.calls += 1 } else { work.optionalCalls += 1 }
            let id = events.count
            events.append(QueryEvent(kind: kind, reference: interval.reference, start: interval.start,
                                     end: interval.end, started_seconds: wallSeconds() - origin))
            return id
        }
        func finish(_ id: Int, records: Int?, error: Error? = nil) {
            let finish = wallSeconds() - origin
            let milliseconds = (finish - events[id].started_seconds) * 1000
            events[id].finished_seconds = finish
            events[id].returned_records = records
            events[id].outcome = error.map {
                if $0 is CancellationError { return "canceled" }
                if $0 is RegionalQueryBudgetExceeded { return "budget" }
                return String(describing: $0)
            } ?? "complete"
            if events[id].kind == "required" {
                work.records += records ?? 0; work.wallMilliseconds += milliseconds
            } else {
                work.optionalRecords += records ?? 0; work.optionalWallMilliseconds += milliseconds
            }
        }
        func snapshot() -> QuerySnapshot { work }
        func checkCoverage() throws {
            if let coverageFailure { throw Failure(coverageFailure) }
        }
        func idle() -> Bool {
            events.allSatisfy { $0.finished_seconds != nil }
                && wallSeconds() - origin - (events.compactMap(\.finished_seconds).max() ?? 0) >= 0.1
        }
        func write(to url: URL) throws {
            try checkCoverage()
            let allowed = ["complete", "canceled", "budget", "Injected required query failure"]
            guard events.allSatisfy({ $0.outcome.map(allowed.contains) == true }) else {
                throw Failure("Query trace contains an unfinished or unexpected failure")
            }
            try JSONEncoder().encode(events).write(to: url)
        }
    }

    struct Memory: Codable, Sendable {
        let elapsed_seconds: Double
        let resident_bytes: UInt64
        let physical_footprint_bytes: UInt64
        let process_peak_resident_bytes: UInt64
    }

    actor MemoryTrace {
        private let handle: FileHandle
        private let start: Double
        private(set) var count = 0
        private(set) var maximumResident: UInt64 = 0
        private(set) var maximumFootprint: UInt64 = 0
        init(url: URL) throws {
            guard FileManager.default.createFile(atPath: url.path, contents: nil) else {
                throw Failure("Cannot create memory trace")
            }
            handle = try FileHandle(forWritingTo: url)
            start = wallSeconds()
        }
        func sample() throws {
            let sample = try memory(elapsed: wallSeconds() - start)
            var data = try JSONEncoder().encode(sample)
            data.append(0x0A)
            try handle.write(contentsOf: data)
            maximumResident = max(maximumResident, sample.resident_bytes)
            maximumFootprint = max(maximumFootprint, sample.physical_footprint_bytes)
            count += 1
        }
        func close() throws { try handle.synchronize(); try handle.close() }
    }

    @MainActor
    static func main() {
        let application = NSApplication.shared
        application.setActivationPolicy(.accessory)
        Task { @MainActor in
            do {
                try await run(Array(CommandLine.arguments.dropFirst()))
                exit(EXIT_SUCCESS)
            } catch {
                FileHandle.standardError.write(Data("PrefetchQualification: \(error)\n".utf8))
                exit(EXIT_FAILURE)
            }
        }
        application.run()
    }

    private static func wallSeconds() -> Double {
        Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000
    }

    private static func memory(elapsed: Double) throws -> Memory {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { throw Failure("task_info failed: \(result)") }
        var usage = rusage()
        guard getrusage(RUSAGE_SELF, &usage) == 0 else { throw Failure("getrusage failed") }
        return Memory(elapsed_seconds: elapsed, resident_bytes: info.resident_size,
                      physical_footprint_bytes: info.phys_footprint,
                      process_peak_resident_bytes: UInt64(usage.ru_maxrss))
    }

    private static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func safeName(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95 }
    }

    @MainActor
    final class Workspace {
        let queries: Queries
        let prefetchEnabled: Bool
        let regions: [CompleteRegion]
        let session: ViewerSession
        let controller: ViewerWindowController
        let window: NSWindow
        let content: NSView
        let scroll: NSScrollView
        let renderer: NSView
        let ruler: NSView
        let referenceRow: NSView
        let field: NSTextField
        var rendererSurface: Surface!
        let rulerSurface: Surface
        var referenceSurface: Surface?
        var selections: [String: [UInt64]] = [:]
        private var dragAnchor: (x: CGFloat, fraction: Double)?

        init(item: Case) throws {
            queries = Queries(regions: item.complete_regions)
            prefetchEnabled = item.prefetch_enabled
            regions = item.complete_regions
            let queryWork = queries
            session = ViewerSession(prefetch: item.prefetch_enabled ? .init() : .disabled, loadRegion: { file, target in
                let id = try await queryWork.begin("required", target)
                do {
                    if await queryWork.consumeRequiredFailure() { throw Failure("Injected required query failure") }
                    let records = try await file.alignments(in: target)
                    await queryWork.finish(id, records: records.count)
                    return records
                } catch {
                    await queryWork.finish(id, records: nil, error: error)
                    throw error
                }
            }, samplingSeed: { 42 }, loadPrefetchRegion: { file, target, budget in
                let id = try await queryWork.begin("optional", target)
                do {
                    let records = try await file.alignments(in: target, budget: budget)
                    await queryWork.finish(id, records: records.count)
                    return records
                } catch {
                    await queryWork.finish(id, records: nil, error: error)
                    throw error
                }
            })
            controller = ViewerWindowController(session: session)
            guard let window = controller.window, let content = window.contentView,
                  let scroll = content.subviews.compactMap({ $0 as? NSScrollView }).first,
                  let renderer = scroll.documentView,
                  let ruler = content.subviews.first(where: { $0.accessibilityLabel() == "Genomic ruler" }),
                  let referenceRow = content.subviews.first(where: { $0.accessibilityLabel() == "Reference sequence" }),
                  let field = content.subviews.compactMap({ $0 as? NSTextField }).first(where: { $0.isEditable }) else {
                throw Failure("Missing native workspace/control")
            }
            self.window = window; self.content = content; self.scroll = scroll
            self.renderer = renderer; self.ruler = ruler; self.field = field
            self.referenceRow = referenceRow
            window.appearance = NSAppearance(named: .aqua)
            window.setContentSize(NSSize(width: 1100, height: 720))
            window.makeKeyAndOrderFront(nil)
            content.layoutSubtreeIfNeeded()
            rulerSurface = try Surface(size: ruler.bounds.size, scale: window.backingScaleFactor)
        }

        func open(_ item: Case) async throws {
            if let bundle = item.reference_bundle {
                await session.openReference(URL(fileURLWithPath: bundle).standardizedFileURL)
            }
            if let path = item.bam {
                await controller.openBAM(at: URL(fileURLWithPath: path).standardizedFileURL)
            }
            guard item.bam != nil || item.reference_bundle != nil,
                  (session.presentation.referenceURL != nil) == (item.reference_bundle != nil),
                  (session.presentation.bamURL != nil) == (item.bam != nil),
                  session.presentation.indexChoice == nil, session.presentation.openError == nil else {
                throw Failure(session.presentation.openError?.message ?? "Opening needs exactly one sibling index")
            }
            try await Task.sleep(for: .milliseconds(50))
            content.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            rendererSurface = try Surface(size: scroll.contentSize, scale: window.backingScaleFactor)
            if item.reference_bundle != nil {
                referenceSurface = try Surface(size: referenceRow.bounds.size, scale: window.backingScaleFactor)
            }
        }

        func close() {
            if let sheet = window.attachedSheet { window.endSheet(sheet) }
            window.close()
        }

        func mouse(_ type: NSEvent.EventType, fraction: Double, clicks: Int = 1,
                   modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
            let x: CGFloat
            if let anchor = dragAnchor, type == .leftMouseDragged || type == .leftMouseUp {
                x = anchor.x + renderer.bounds.width * (fraction - anchor.fraction)
            } else {
                x = renderer.bounds.width * fraction
                if type == .leftMouseDown, clicks == 1, modifiers.isEmpty { dragAnchor = (x, fraction) }
            }
            guard let event = NSEvent.mouseEvent(with: type,
                location: renderer.convert(NSPoint(x: x,
                                                   y: renderer.visibleRect.minY + 8), to: nil),
                modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 1,
                clickCount: clicks, pressure: 1) else { throw Failure("Cannot make pointer event") }
            return event
        }

        func action(_ step: Step) throws {
            switch step.action {
            case "type", "required_failure", "draft":
                guard let text = step.interval else { throw Failure("type needs interval") }
                window.makeFirstResponder(field)
                guard let editor = field.currentEditor() as? NSTextView else {
                    throw Failure("Native interval field editor unavailable")
                }
                editor.insertText(text, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
                if step.action != "draft" { editor.doCommand(by: #selector(NSResponder.insertNewline(_:))) }
                // Keep keyboard focus out of the renderer, matching real typing.
            case "pan_left", "pan_right", "zoom_in", "zoom_out":
                let labels = ["pan_left": "Pan left", "pan_right": "Pan right", "zoom_in": "Zoom in", "zoom_out": "Zoom out"]
                guard let button = content.subviews.compactMap({ $0 as? NSButton }).first(where: { $0.accessibilityLabel() == labels[step.action] }), button.isEnabled else {
                    throw Failure("Native \(step.action) control unavailable")
                }
                // Dispatch the actual control's configured action. performClick
                // also waits through a synthetic highlight animation; that is
                // not the user-input handler's cost in a real mouse-up action.
                guard let action = button.action, button.sendAction(action, to: button.target) else {
                    throw Failure("Native \(step.action) action was not dispatched")
                }
            case "mouse_down":
                renderer.mouseDown(with: try mouse(.leftMouseDown, fraction: step.fraction ?? 0.5))
            case "mouse_drag":
                renderer.mouseDragged(with: try mouse(.leftMouseDragged, fraction: step.fraction ?? 0.5))
            case "mouse_up":
                renderer.mouseUp(with: try mouse(.leftMouseUp, fraction: step.fraction ?? 0.5))
                dragAnchor = nil
            case "double_click", "option_click":
                let count = step.action == "double_click" ? 2 : 1
                let modifiers: NSEvent.ModifierFlags = step.action == "option_click" ? .option : []
                renderer.mouseDown(with: try mouse(.leftMouseDown, fraction: step.fraction ?? 0.5, clicks: count, modifiers: modifiers))
                renderer.mouseUp(with: try mouse(.leftMouseUp, fraction: step.fraction ?? 0.5, clicks: count, modifiers: modifiers))
            case "scroll":
                guard let wheel = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                                          wheel1: step.delta ?? -36, wheel2: 0, wheel3: 0),
                      let event = NSEvent(cgEvent: wheel) else { throw Failure("Cannot make wheel event") }
                renderer.scrollWheel(with: event)
            case "settle_optional": break // Awaited by perform, outside measured motion.
            case "dismiss_error":
                guard let error = session.presentation.regionalError, let sheet = window.attachedSheet else {
                    throw Failure("Expected native regional-error sheet")
                }
                window.endSheet(sheet, returnCode: .alertFirstButtonReturn)
                session.dismissRegionalError(error.id)
            default: throw Failure("Unknown action \(step.action)")
            }
        }

        func ready(allowError: Bool = false, allowDraft: Bool = false) async throws {
            let deadline = wallSeconds() + 30
            while session.presentation.isLoading {
                guard wallSeconds() < deadline else { throw Failure("Regional load exceeded 30 second observation timeout") }
                try await Task.sleep(for: .milliseconds(1))
            }
            guard (allowDraft || session.presentation.intervalError == nil),
                  (allowError || session.presentation.regionalError == nil),
                  session.presentation.target != nil else {
                throw Failure(session.presentation.intervalError ?? session.presentation.regionalError?.message ?? "No target")
            }
        }

        func settle() async throws {
            let deadline = wallSeconds() + 30
            while !(await queries.idle()) {
                guard wallSeconds() < deadline else { throw Failure("Optional work did not settle in 30 seconds") }
                try await Task.sleep(for: .milliseconds(5))
            }
            try await queries.checkCoverage()
        }

        func validateDesiredCoverage() throws {
            let view = session.presentation
            guard let target = view.target, !view.isAlignmentSuppressed,
                  let reference = view.references.first(where: { $0.name == target.reference }) else { return }
            let visibleStart = max(1, target.start + Int64(floor(view.previewOffsetInBases)))
            let visibleEnd = min(reference.length, target.end + Int64(ceil(view.previewOffsetInBases)))
            let buffer = prefetchEnabled ? max(visibleEnd - visibleStart + 1, 250) : 0
            let desiredStart = max(1, visibleStart - 250 - buffer)
            let desiredEnd = min(reference.length, visibleEnd + 250 + buffer)
            guard regions.contains(where: { $0.reference == target.reference && $0.start <= desiredStart && $0.end >= desiredEnd }) else {
                throw Failure("Desired R/C exceeds complete source extraction: \(target.reference):\(desiredStart)-\(desiredEnd)")
            }
        }

        func draw() {
            content.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            rendererSurface.draw(renderer, window: window)
            rulerSurface.draw(ruler, window: window, rect: ruler.bounds)
            referenceSurface?.draw(referenceRow, window: window, rect: referenceRow.bounds)
        }

        func capture(_ prefix: URL) throws {
            try rendererSurface.writePNG(prefix.appendingPathExtension("alignments.png"))
            try rulerSurface.writePNG(prefix.appendingPathExtension("ruler.png"))
            if let referenceSurface {
                try referenceSurface.writePNG(prefix.appendingPathExtension("reference.png"))
                let visible = renderer.visibleRect
                let view = session.presentation
                let rows: [[String: Any]] = view.alignments.filter {
                    let y = CGFloat($0.row) * 18
                    return y + 18 > visible.minY && y < visible.maxY
                }.map { ["name": $0.name, "start": $0.referenceStart, "reverse": $0.isReverse, "row": $0.row] }
                var metadata: [String: Any] = ["records": rows, "originY": visible.minY,
                    "width": renderer.bounds.width, "height": visible.height, "scale": window.backingScaleFactor,
                    "interval": view.target?.formatted ?? "", "referenceWidth": referenceRow.bounds.width]
                metadata["targetStart"] = view.target?.start
                metadata["targetEnd"] = view.target?.end
                metadata["sourceMode"] = view.bamURL == nil ? "reference" : "paired"
                metadata["bam"] = view.bamURL?.lastPathComponent
                if let region = view.referenceBases {
                    metadata["referenceStart"] = region.interval.start
                    metadata["referenceSequence"] = String(decoding: region.bases, as: UTF8.self)
                }
                try writeJSON(metadata, to: prefix.appendingPathExtension("view.json"))
            }
            if let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds) {
                content.cacheDisplay(in: content.bounds, to: bitmap)
                if let data = bitmap.representation(using: .png, properties: [:]) {
                    try data.write(to: prefix.appendingPathExtension("supplementary-content.png"))
                }
            }
        }
    }

    /// Means from the independent BAM decoder, including offscreen group members.
    struct BarProfile: Decodable {
        let group_start: Int64
        let group_size: Int
        let means: [Double]
        let scale_label: String
    }

    /// Measures the first changed ruler and, when visible, complete coverage from the same action.
    @MainActor
    struct CoveragePan {
        let track: NSView
        let surface: Surface?
        let destination: GenomicInterval
        let profile: BarProfile?
        let maximum: Double

        init?(workspace: Workspace, step: Step) throws {
            guard step.expected_depths != nil || step.expected_overview != nil || step.pan_track_width != nil else { return nil }
            guard step.action == "pan_right", let initial = workspace.session.presentation.target,
                  let track = workspace.content.subviews.first(where: { $0.accessibilityLabel() == "Coverage" }) else {
                throw Failure("Expected a native pan with a starting interval and coverage track")
            }
            self.track = track
            let span = initial.end - initial.start + 1
            destination = GenomicInterval(reference: initial.reference, start: initial.start + span / 2,
                                          end: initial.end + span / 2)
            if let width = step.pan_track_width {
                guard workspace.ruler.bounds.width == width, workspace.renderer.visibleRect.width == width else {
                    throw Failure("Unexpected native track width")
                }
            }
            if let depths = step.expected_depths, let peak = depths.max(), depths.count == Int(span) {
                profile = BarProfile(group_start: destination.start, group_size: 1,
                                     means: depths.map(Double.init), scale_label: "\(peak)×")
            } else if step.expected_depths != nil {
                throw Failure("Invalid expected exact coverage")
            } else {
                profile = step.expected_overview
            }
            guard Self.ticks(workspace).contains(initial.formatted) else {
                throw Failure("Starting ruler did not draw the initial interval")
            }
            if let profile {
                let first = profile.group_start, size = Int64(profile.group_size)
                let end = first + Int64(profile.means.count) * size - 1
                guard size > 0, first <= destination.start, first + size > destination.start,
                      end >= destination.end, end - size < destination.end,
                      profile.means.allSatisfy({ $0.isFinite && $0 >= 0 }), let peak = profile.means.max(), peak > 0,
                      !track.isHidden, track.bounds.width == workspace.ruler.bounds.width,
                      let label = track.accessibilityValue() as? String, label.hasSuffix("×") else {
                    throw Failure("Expected full group means and visible, completed starting coverage")
                }
                maximum = peak
                surface = try Surface(size: track.bounds.size, scale: workspace.window.backingScaleFactor)
                if step.pan_track_width != nil {
                    surface?.draw(track, window: workspace.window, rect: track.bounds)
                }
            } else {
                guard track.isHidden else { throw Failure("Expected hidden baseline coverage") }
                maximum = 0
                surface = nil
            }
        }

        private static func ticks(_ workspace: Workspace) -> [String] {
            workspace.ruler.subviews.compactMap { ($0 as? NSTextField)?.stringValue }
        }

        // Check the timed bitmap after both timestamps. Each tested pixel is
        // inside its (possibly clipped) bar; allow one pixel at the vertical transition.
        func verifyDrawing() throws {
            guard let surface, let profile else { return }
            let bitmap = surface.bitmap
            let legendHeight = Int(14 * surface.scale)
            guard let background = bitmap.colorAt(x: bitmap.pixelsWide - 1, y: 0) else {
                throw Failure("Missing native coverage bitmap")
            }
            let hasLegend = (0..<legendHeight).contains { y in
                (0..<Int(60 * surface.scale)).contains { x in bitmap.colorAt(x: x, y: y) != background }
            }
            guard hasLegend else { throw Failure("Completed frame lacks its scale legend") }
            let pixelWidth = Double(bitmap.pixelsWide) / Double(destination.end - destination.start + 1)
            let plotHeight = Double(bitmap.pixelsHigh - legendHeight)
            for (index, mean) in profile.means.enumerated() {
                let offset = Int(profile.group_start - destination.start) + index * profile.group_size
                let left = max(0, Double(offset) * pixelWidth)
                let right = min(Double(bitmap.pixelsWide), Double(offset + profile.group_size) * pixelWidth)
                let x = Int((left + right) / 2)
                guard left <= Double(x), Double(x + 1) <= right + 1e-8 else {
                    throw Failure("No interior device pixel in bar \(index)")
                }
                let top = Double(bitmap.pixelsHigh) - plotHeight * mean / maximum
                for y in legendHeight..<bitmap.pixelsHigh {
                    let distance = Double(y) + 0.5 - top
                    if abs(distance) <= 1 { continue }
                    let hasBar = bitmap.colorAt(x: x, y: y) != background
                    guard hasBar == (distance > 0) else {
                        throw Failure("Incorrect coverage bar \(index), pixel \(x),\(y), expected mean \(mean)")
                    }
                }
            }
        }

        func observe(_ workspace: Workspace, since start: Double) async throws -> (movement: Double, coverage: Double?) {
            func drawFrame() -> Double {
                workspace.draw()
                surface?.draw(track, window: workspace.window, rect: track.bounds)
                return (wallSeconds() - start) * 1000
            }
            let movement = drawFrame()
            guard Self.ticks(workspace).contains(destination.formatted) else {
                throw Failure("First moved frame lacks destination ruler \(destination.formatted)")
            }
            guard let profile else {
                guard track.isHidden else { throw Failure("Baseline pan displayed coverage") }
                return (movement, nil)
            }
            var complete = movement
            if track.accessibilityValue() as? String == "Loading coverage…" {
                repeat {
                    guard wallSeconds() - start < 30 else { throw Failure("Timed out waiting for coverage") }
                    try await Task.sleep(for: .milliseconds(1))
                } while track.accessibilityValue() as? String == "Loading coverage…"
                complete = drawFrame()
            }
            guard !track.isHidden, track.accessibilityValue() as? String == profile.scale_label,
                  Self.ticks(workspace).contains(destination.formatted) else {
                throw Failure("Expected destination coverage scale \(profile.scale_label)")
            }
            return (movement, complete)
        }
    }

    @MainActor
    final class Surface {
        let bitmap: NSBitmapImageRep
        let context: NSGraphicsContext
        let scale: CGFloat
        init(size: NSSize, scale: CGFloat) throws {
            guard size.width > 0, size.height > 0,
                  let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil,
                    pixelsWide: Int(ceil(size.width * scale)), pixelsHigh: Int(ceil(size.height * scale)),
                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
                  let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
                throw Failure("Cannot allocate native drawing surface")
            }
            bitmap.size = size
            self.bitmap = bitmap; self.context = context; self.scale = scale
        }
        func draw(_ view: NSView, window: NSWindow, rect: NSRect? = nil) {
            let visible = rect ?? view.visibleRect
            let cg = context.cgContext
            cg.saveGState()
            cg.scaleBy(x: scale, y: scale)
            if view.isFlipped {
                cg.translateBy(x: 0, y: bitmap.size.height)
                cg.scaleBy(x: 1, y: -1)
            }
            cg.translateBy(x: -visible.minX, y: -visible.minY)
            cg.clip(to: visible)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: view.isFlipped)
            window.effectiveAppearance.performAsCurrentDrawingAppearance {
                NSColor.textBackgroundColor.setFill()
                visible.fill()
                view.draw(visible)
                // Ruler labels are native NSTextField children, not content of
                // the ruler's draw override. Rasterize them through their own
                // native draw methods as part of the same visual update.
                drawChildren(of: view, context: cg)
            }
            cg.flush()
            NSGraphicsContext.restoreGraphicsState()
            cg.restoreGState()
        }
        private func drawChildren(of view: NSView, context: CGContext) {
            for child in view.subviews where !child.isHidden {
                context.saveGState()
                context.translateBy(x: child.frame.minX, y: child.frame.minY)
                if view.isFlipped != child.isFlipped {
                    context.translateBy(x: 0, y: child.frame.height)
                    context.scaleBy(x: 1, y: -1)
                }
                context.clip(to: child.bounds)
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: child.isFlipped)
                child.draw(child.bounds)
                drawChildren(of: child, context: context)
                NSGraphicsContext.restoreGraphicsState()
                context.restoreGState()
            }
        }
        func writePNG(_ url: URL) throws {
            // NSBitmapImageRep can cache its first encoded image even while its
            // drawing context continues changing. Snapshot the current context.
            guard let image = context.cgContext.makeImage(),
                  let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
                throw Failure("Cannot encode capture")
            }
            try data.write(to: url)
        }
    }

    @MainActor
    private static func run(_ args: [String]) async throws {
        guard (2...3).contains(args.count) else {
            throw Failure("usage: PrefetchQualification PROTOCOL.json NEW_OUTPUT_DIRECTORY [CASE_ID]")
        }
        let protocolURL = URL(fileURLWithPath: args[0]).standardizedFileURL
        let output = URL(fileURLWithPath: args[1]).standardizedFileURL
        guard !FileManager.default.fileExists(atPath: output.path) else {
            throw Failure("Output already exists; preserve previous evidence")
        }
        let data = try Data(contentsOf: protocolURL)
        let plan = try JSONDecoder().decode(ProtocolFile.self, from: data)
        guard plan.schema_version == 1 else { throw Failure("Unsupported schema") }
        var identifiers = Set<String>()
        for item in plan.cases {
            guard safeName(item.id), identifiers.insert(item.id).inserted,
                  item.repetitions > 0, !item.steps.isEmpty,
                  item.duration_seconds == nil || (!item.fresh_session && item.duration_seconds! > 0),
                  !item.complete_regions.isEmpty,
                  item.complete_regions.allSatisfy({ $0.start >= 1 && $0.end >= $0.start }),
                  item.pause_ms == nil || item.pause_ms! >= 0 else { throw Failure("Invalid case \(item.id)") }
            for step in item.setup + item.steps + (item.finish ?? []) {
                guard safeName(step.id), step.fraction == nil || step.fraction!.isFinite,
                      step.target_ms == nil || step.target_ms! > 0,
                      step.period_ms == nil || step.period_ms! >= 0,
                      step.query_free_target_ms == nil || step.query_free_target_ms! > 0,
                      step.expected_query == nil || ["zero", "positive"].contains(step.expected_query!) else {
                    throw Failure("Invalid step \(step.id)")
                }
            }
        }
        let cases = plan.cases.filter { args.count == 2 || $0.id == args[2] }
        guard !cases.isEmpty else { throw Failure("No matching cases") }
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        try data.write(to: output.appendingPathComponent("protocol.json"))
        let executable = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
        let metadata: [String: Any] = [
            "schema_version": 1,
            "timestamp_utc": ISO8601DateFormatter().string(from: Date()),
            "protocol_sha256": sha256(data),
            "executable_sha256": sha256(try Data(contentsOf: executable)),
            "operating_system": ProcessInfo.processInfo.operatingSystemVersionString,
            "physical_memory_bytes": ProcessInfo.processInfo.physicalMemory,
            "window_width_points": 1100, "window_height_points": 720,
            "sampling_seed": 42,
            "scope": "Wall time begins before native input handling (field-editor insertion/Enter, native NSButton action dispatch without performClick synthetic highlighting, direct native pointer/wheel handlers) and includes regional completion, native layout/display requests and synchronous rasterization by the actual alignment and ruler NSViews and the selected reference row into reused track bitmaps. Excludes OS event-queue delivery, compositor presentation, PNG encoding, validation, and metric output. Polling regional readiness may add up to approximately 1 ms. OS file caches uncontrolled; fresh_session resets only application state. Native content captures may omit layer-backed content; each track is captured separately. Memory trace is process task_vm_info resident size and physical footprint every 250 ms; getrusage peak RSS is the process lifetime maximum, bytes on macOS."
        ]
        try writeJSON(metadata, to: output.appendingPathComponent("environment.json"))
        for item in cases {
            try await runCase(item, output: output)
        }
        try writeJSON(["completed": true, "cases": cases.map(\.id), "protocol_sha256": sha256(data)],
                      to: output.appendingPathComponent("completion.json"))
    }

    private static func writeJSON(_ object: Any, to url: URL) throws {
        try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]).write(to: url)
    }

    @MainActor
    private static func runCase(_ item: Case, output: URL) async throws {
        let directory = output.appendingPathComponent(item.id)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let trace = try MemoryTrace(url: directory.appendingPathComponent("memory.jsonl"))
        try await trace.sample()
        let tracing = Task.detached {
            while !Task.isCancelled {
                try await Task.sleep(for: .milliseconds(250))
                if !Task.isCancelled { try await trace.sample() }
            }
        }
        let recordsURL = directory.appendingPathComponent("samples.jsonl")
        guard FileManager.default.createFile(atPath: recordsURL.path, contents: nil) else { throw Failure("Cannot create samples") }
        let records = try FileHandle(forWritingTo: recordsURL)
        let started = wallSeconds()
        var workspace: Workspace?
        var iteration = 0
        var sampleCount = 0
        var durationStart: Double?
        var ioStart = rusage()
        guard getrusage(RUSAGE_SELF, &ioStart) == 0 else { throw Failure("getrusage start failed") }
        var totalRequired = 0
        var totalOptional = 0
        let remembered = Set((item.setup + item.steps + (item.finish ?? [])).compactMap(\.expected_selection_of))
        do {
            repeat {
                if workspace == nil {
                    workspace = try Workspace(item: item)
                    try await workspace!.open(item)
                    for step in item.setup {
                        try await perform(step, caseID: item.id, iteration: iteration, phase: "setup", workspace: workspace!,
                                          output: directory, records: records, remembered: remembered, elapsedStart: started)
                    }
                    if durationStart == nil { durationStart = wallSeconds() }
                }
                for step in item.steps {
                    try await perform(step, caseID: item.id, iteration: iteration, phase: "steps", workspace: workspace!,
                                      output: directory, records: records, remembered: remembered, elapsedStart: started)
                    sampleCount += 1
                    if let pause = item.pause_ms, pause > 0 {
                        try await Task.sleep(for: .milliseconds(pause))
                    }
                }
                iteration += 1
                if item.fresh_session {
                    for step in item.finish ?? [] {
                        try await perform(step, caseID: item.id, iteration: iteration - 1, phase: "finish", workspace: workspace!,
                                          output: directory, records: records, remembered: remembered, elapsedStart: started)
                    }
                    try await workspace!.settle()
                    try await workspace!.queries.write(to: directory.appendingPathComponent(String(format: "queries-session-%06d.json", iteration - 1)))
                    let counts = await workspace!.queries.snapshot()
                    totalRequired += counts.calls; totalOptional += counts.optionalCalls
                    workspace!.close(); workspace = nil
                }
            } while item.duration_seconds.map { wallSeconds() - durationStart! < $0 } ?? (iteration < item.repetitions)
            let navigationElapsed = wallSeconds() - (durationStart ?? started)
            if let workspace {
                for step in item.finish ?? [] {
                    try await perform(step, caseID: item.id, iteration: iteration - 1, phase: "finish", workspace: workspace,
                                      output: directory, records: records, remembered: remembered, elapsedStart: started)
                }
                try await workspace.settle()
                try await workspace.queries.write(to: directory.appendingPathComponent("queries-session-000000.json"))
                let counts = await workspace.queries.snapshot()
                totalRequired += counts.calls; totalOptional += counts.optionalCalls
                workspace.close()
            }
            if let duration = item.duration_seconds, navigationElapsed < duration {
                throw Failure("Memory route did not complete required active duration")
            }
            tracing.cancel()
            do { try await tracing.value } catch is CancellationError {}
            try await trace.sample()
            try await trace.close()
            try records.synchronize(); try records.close()
            let final = try memory(elapsed: wallSeconds() - started)
            var ioEnd = rusage()
            guard getrusage(RUSAGE_SELF, &ioEnd) == 0 else { throw Failure("getrusage finish failed") }
            try writeJSON([
                "case": item.id, "completed": true, "iterations": iteration,
                "prefetch_enabled": item.prefetch_enabled,
                "required_queries": totalRequired, "optional_queries": totalOptional,
                "input_block_operations": ioEnd.ru_inblock - ioStart.ru_inblock,
                "output_block_operations": ioEnd.ru_oublock - ioStart.ru_oublock,
                "steps": sampleCount, "elapsed_seconds": final.elapsed_seconds,
                "navigation_start_elapsed_seconds": (durationStart ?? started) - started,
                "navigation_elapsed_seconds": navigationElapsed,
                "sampled_peak_resident_bytes": await trace.maximumResident,
                "sampled_peak_physical_footprint_bytes": await trace.maximumFootprint,
                "process_lifetime_peak_resident_bytes": final.process_peak_resident_bytes,
                "memory_trace_samples": await trace.count,
                "memory_target_bytes": 2_147_483_648,
                "memory_target_met": final.process_peak_resident_bytes < 2_147_483_648
            ], to: directory.appendingPathComponent("completion.json"))
            print("Completed \(item.id): \(iteration) iterations, \(sampleCount) steps")
        } catch {
            workspace?.close()
            tracing.cancel()
            _ = try? await tracing.value
            try? await trace.close()
            try? records.close()
            throw error
        }
    }

    @MainActor
    private static func perform(_ step: Step, caseID: String, iteration: Int, phase: String, workspace: Workspace,
                                output: URL, records: FileHandle, remembered: Set<String>, elapsedStart: Double) async throws {
        let before = workspace.session.presentation
        let queryBefore = await workspace.queries.snapshot()
        if step.action == "required_failure" { await workspace.queries.armRequiredFailure() }
        let coveragePan = try CoveragePan(workspace: workspace, step: step)
        let start = wallSeconds()
        try workspace.action(step)
        let pan = try await coveragePan?.observe(workspace, since: start)
        // No synthetic submission obtains a task or forces a preview to commit.
        // Optional completion is awaited only by an explicit unmeasured setup step.
        if step.action == "settle_optional" { try await workspace.settle() }
        try await workspace.ready(allowError: step.action == "required_failure", allowDraft: step.action == "draft")
        let readyMilliseconds = (wallSeconds() - start) * 1000
        workspace.draw()
        let milliseconds = (wallSeconds() - start) * 1000
        try coveragePan?.verifyDrawing()
        let after = workspace.session.presentation
        if let target = after.target, after.referenceURL != nil,
           ["type", "pan_left", "pan_right", "zoom_in", "zoom_out", "double_click", "option_click", "mouse_up"].contains(step.action) {
            let showsCells = workspace.referenceRow.bounds.width >= CGFloat(target.end - target.start + 1)
            if showsCells {
                guard let region = after.referenceBases, region.interval.reference == target.reference,
                      region.interval.start <= target.start, region.interval.end >= target.end else {
                    throw Failure("\(caseID)/\(step.id): required visible reference sequence is missing")
                }
            } else if after.referenceBases != nil {
                throw Failure("\(caseID)/\(step.id): invisible reference detail was retained")
            }
        }
        try workspace.validateDesiredCoverage()
        try await workspace.queries.checkCoverage()
        if step.action == "required_failure" {
            guard after.regionalError != nil, workspace.window.attachedSheet != nil,
                  !after.isLoading, after.verticalOffset == 0 else {
                throw Failure("Required failure did not restore native ready view, alert, and top-of-stack")
            }
        }
        if let draft = step.expected_draft, after.intervalText != draft {
            throw Failure("\(caseID)/\(step.id): interval draft changed")
        }
        let queryAfter = await workspace.queries.snapshot()
        let queryCount = queryAfter.calls - queryBefore.calls
        if let expected = step.expected_query {
            guard expected == "zero" ? queryCount == 0 : queryCount > 0 else {
                throw Failure("\(caseID)/\(step.id): expected \(expected) queries, got \(queryCount)")
            }
        }
        if let expected = step.expected_interval {
            guard let target = after.target,
                  target.formatted.replacingOccurrences(of: ",", with: "") == expected.replacingOccurrences(of: ",", with: "") else {
                throw Failure("\(caseID)/\(step.id): target \(after.target?.formatted ?? "nil") differs from \(expected)")
            }
        }
        if let expected = step.expected_sampled, after.isDownsampled != expected {
            throw Failure("\(caseID)/\(step.id): unexpected sampling status")
        }
        if let expected = step.expected_suppressed, after.isAlignmentSuppressed != expected {
            throw Failure("\(caseID)/\(step.id): unexpected wide status")
        }
        if step.expected_scroll_change == true && after.verticalOffset == before.verticalOffset {
            throw Failure("\(caseID)/\(step.id): measured scrolling did not move the viewport")
        }
        if let expected = step.expected_records, after.alignments.count != expected {
            throw Failure("\(caseID)/\(step.id): expected \(expected) retained records, got \(after.alignments.count)")
        }
        if let expected = step.expected_queried_records, queryAfter.records - queryBefore.records != expected {
            throw Failure("\(caseID)/\(step.id): expected \(expected) query records, got \(queryAfter.records - queryBefore.records)")
        }
        var retained = 0
        if step.expected_continuity == true {
            let old = Dictionary(uniqueKeysWithValues: before.alignments.map { ($0.id, $0.row) })
            for alignment in after.alignments {
                if let row = old[alignment.id] {
                    guard row == alignment.row else { throw Failure("\(caseID)/\(step.id): retained row moved") }
                    retained += 1
                }
            }
            guard after.rowCount >= before.rowCount else { throw Failure("\(caseID)/\(step.id): retained row extent shrank") }
        }
        let ids = after.alignments.map(\.id).sorted()
        if let baseline = step.expected_selection_of {
            guard let previous = workspace.selections[baseline], previous == ids else {
                throw Failure("\(caseID)/\(step.id): selection differs from \(baseline)")
            }
        }
        if remembered.contains(step.id) { workspace.selections[step.id] = ids }
        var idBytes = Data()
        for id in ids { var value = id.bigEndian; withUnsafeBytes(of: &value) { idBytes.append(contentsOf: $0) } }
        let usage = try memory(elapsed: wallSeconds() - elapsedStart)
        var row: [String: Any] = [
            "case": caseID, "step": step.id, "phase": phase, "iteration": iteration,
            "action": step.action, "measured": phase == "steps" && step.measure != false,
            "wall_ms": milliseconds, "ready_ms": readyMilliseconds,
            "raster_ms": milliseconds - readyMilliseconds,
            "elapsed_seconds": usage.elapsed_seconds, "prefetch_enabled": workspace.prefetchEnabled,
            "reference_selected": after.referenceURL != nil, "bam_selected": after.bamURL != nil,
            "reference_bases_available": after.referenceBases?.bases.count ?? 0,
            "preview_offset_bases": after.previewOffsetInBases,
            "interval": after.target?.formatted ?? "", "query_calls": queryCount,
            "required_query_calls": queryCount,
            "optional_query_calls": queryAfter.optionalCalls - queryBefore.optionalCalls,
            "queried_records": queryAfter.records - queryBefore.records,
            "required_returned_records": queryAfter.records - queryBefore.records,
            "optional_returned_records": queryAfter.optionalRecords - queryBefore.optionalRecords,
            "optional_query_wall_ms": queryAfter.optionalWallMilliseconds - queryBefore.optionalWallMilliseconds,
            "query_wall_ms": queryAfter.wallMilliseconds - queryBefore.wallMilliseconds,
            "alignments": after.alignments.count, "rows": after.rowCount,
            "is_downsampled": after.isDownsampled, "is_suppressed": after.isAlignmentSuppressed,
            "vertical_offset_points": after.verticalOffset,
            "previous_vertical_offset_points": before.verticalOffset,
            "retained_rows_checked": retained, "selection_sha256": sha256(idBytes),
            "viewport_width_points": workspace.renderer.visibleRect.width,
            "viewport_height_points": workspace.renderer.visibleRect.height,
            "ruler_labels": workspace.ruler.subviews.compactMap { ($0 as? NSTextField)?.stringValue },
            "backing_scale": workspace.window.backingScaleFactor,
            "resident_bytes": usage.resident_bytes,
            "physical_footprint_bytes": usage.physical_footprint_bytes,
            "process_peak_resident_bytes": usage.process_peak_resident_bytes
        ]
        if let pan {
            row["first_movement_ms"] = pan.movement
            if let complete = pan.coverage {
                row["complete_coverage_ms"] = complete
                row["coverage_scale"] = coveragePan?.profile?.scale_label
            }
        }
        var target = step.target_ms
        if queryCount == 0, let queryFreeTarget = step.query_free_target_ms { target = min(target ?? queryFreeTarget, queryFreeTarget) }
        if let target { row["target_ms"] = target; row["met_target"] = milliseconds <= target }
        if step.capture == true && iteration == 0 {
            let prefix = output.appendingPathComponent("\(phase)-\(step.id)")
            try workspace.capture(prefix)
            row["capture_prefix"] = prefix.lastPathComponent
        }
        var data = try JSONSerialization.data(withJSONObject: row, options: [.sortedKeys])
        data.append(0x0A)
        try records.write(contentsOf: data)
        if let period = step.period_ms {
            let remaining = period - (wallSeconds() - start) * 1000
            if remaining > 0 { try await Task.sleep(for: .milliseconds(remaining)) }
        }
    }
}
