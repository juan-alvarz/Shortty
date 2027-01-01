import AppKit
import Observation
import SwiftUI

@Observable
final class EditorModel {
    enum Tool { case select, pencil, arrow, text, rectangle, ellipse, step, magnifier, blur, spotlight, recognizeText, textCard, copyText, crop, ruler,
                     backdrop, insert } // these two only show their options (Guided)

    private(set) var image: CGImage
    /// False until the first capture/image is loaded (the window starts with a 1px placeholder).
    private(set) var hasImage = false
    /// The history file this capture came from, if any (the history strip highlights it).
    private(set) var sourceFile: URL?
    /// ⌘ is held: tool buttons show their keys.
    var showsShortcutHints = false
    /// Where the selection is on screen (canvas view points, top-left origin), for the selection bar.
    /// Set by the canvas; nil while nothing is selected, a drag is in progress, or text is being typed.
    var selectionFrame: CGRect?
    /// Bottom to top. Mutations made outside the methods below must call `recordChange(from:)` to be undoable.
    var annotations: [Annotation] = [] { didSet { scheduleSave() } }
    var selection: Annotation.ID? { didSet { if selection != nil { group = [] } } }
    /// Several annotations picked with a drag over empty space (Select tool); `selection` is nil while it's set.
    var group: Set<Annotation.ID> = []
    var tool: Tool = .pencil {
        didSet {
            endEditing()
            if isPlaying { isPlaying = false }
            if tool != .select { selection = nil; group = [] }
            if tool != .crop { cropBox = nil }
            if tool != .ruler { rulerPoint = nil; rulerPixels = nil; rulerAxes = .both }
        }
    }
    /// Crop tool: the box being adjusted, not applied yet (image px).
    var cropBox: CGRect?
    /// The applied crop (image px): the output is just this area. Non-destructive: Reset or undo brings the rest back.
    private(set) var crop: CGRect? { didSet { scheduleSave() } }
    /// Color for new annotations; picking one also recolors the selection.
    private(set) var color = Theme.accent
    /// Style for new arrows; changing it also updates a selected arrow.
    private(set) var arrowStyle: ArrowStyle = .line
    /// Style for new text; changing it also updates selected text.
    private(set) var textStyle: TextStyle = .callout
    /// The text annotation being typed into, if any.
    private(set) var editingID: Annotation.ID?
    @ObservationIgnored private var annotationsBeforeEdit: [Annotation] = []
    /// Variants for new blur/spotlight/magnifier annotations; changing them also updates the selection.
    private(set) var redactStyle: RedactStyle = .blur
    private(set) var spotlightShape: AreaShape = .rectangle
    private(set) var magnifierShape: AreaShape = .ellipse
    /// A short message shown at the bottom of the editor (e.g. after copying recognized text).
    var toast: String?
    /// Where recognized text goes. The self-check swaps in a private pasteboard.
    @ObservationIgnored var textPasteboard: NSPasteboard = .general
    /// Recognize Text mode: every word Live Text found in the picture; nil until it has looked.
    var recognizedText: String?
    /// Live Text has a selection (the panel offers Copy, ⌘C copies text instead of the image).
    var hasTextSelection = false
    /// Set by the canvas: copies the current Live Text selection.
    @ObservationIgnored var copySelectedText: (() -> Void)?
    /// Gradient Backdrop: nil = off. Applies to the whole result (shown live and exported).
    var backdrop: Backdrop?
    /// "Capture new area" in the insert menu; the window controller hides the editor, captures, and inserts.
    @ObservationIgnored var onInsertCapture: (() -> Void)?
    /// New Capture (Guided): the window controller closes the editor and captures.
    @ObservationIgnored var onNewCapture: ((CaptureAction) -> Void)?
    /// Pin to screen: the window controller floats the finished picture and closes the editor.
    @ObservationIgnored var onPin: ((CGImage) -> Void)?
    /// Text Card and Copy Text: the area being dragged over (image px), shown until the mouse goes up.
    var textAreaBox: CGRect?
    /// Select tool: the area being dragged over to pick several annotations, shown until the mouse goes up.
    var marqueeBox: CGRect?
    /// Ruler tool: the pointer (image px) while it's over the canvas, and which runs it measures.
    var rulerPoint: CGPoint?
    var rulerAxes: RulerPixels.Axes = .both
    /// A full copy of the picture's pixels: only kept while measuring.
    @ObservationIgnored var rulerPixels: RulerPixels?
    /// Text Card: the window controller reads the area's text and opens the card panel.
    @ObservationIgnored var onTextCard: ((CGRect) -> Void)?
    /// What Text Card and Copy Text read: the screenshot with its blur/erase drawn in, so hidden text stays hidden.
    var textSource: CGImage { image.rendering(annotations.filter { $0.tool == .blur }, crop: image.bounds) }

    func pin() {
        endEditing()
        onPin?(rendered)
    }
    /// The slider value per tool: thickness in image px; font size for text; block size for blur; dim % for spotlight.
    private(set) var toolWidths: [Tool: CGFloat] = [.pencil: 4, .arrow: 6, .text: 28, .rectangle: 4, .ellipse: 4,
                                                    .magnifier: 4, .blur: 12, .spotlight: 60, .step: 36]
    /// nil = fit to window. Otherwise points per natural point (1 = one image pixel per screen pixel).
    var zoom: CGFloat?
    /// What the canvas actually shows right now (fit or explicit); the toolbar reads this.
    var displayedZoom: CGFloat = 1
    /// Called after copy/save with what to tell the user, so the window can close and say it.
    var onFinish: ((_ notice: String) -> Void)?

    private var undoStack: [SavedEdits] = []
    private var redoStack: [SavedEdits] = []
    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    /// The edits from before a live drag (a slider, a trim handle); set while one is in progress.
    @ObservationIgnored private var editsBeforeLiveChange: SavedEdits?
    var isLiveChanging: Bool { editsBeforeLiveChange != nil }

    init(image: CGImage) { self.image = image }

    /// Replaces the image for a new capture. A capture from the history gets back the edits saved with it.
    func load(_ image: CGImage, from file: URL? = nil) {
        saveEdits() // the capture being replaced keeps its edits
        privateSearch?.cancel()
        privateSearch = nil
        self.image = image
        sourceFile = file
        frames = file.flatMap { $0.pathExtension == "gif" ? CGImageSourceCreateWithURL($0 as CFURL, nil) : nil }
        frameCount = frames.map(CGImageSourceGetCount) ?? 1
        frame = 0
        hasImage = true
        let saved = file.flatMap(CaptureHistory.loadEdits(for:))
        annotations = saved?.annotations ?? []
        selection = nil
        crop = saved?.crop
        trim = saved?.trim
        showFrame(keptFrames.lowerBound)
        isPlaying = isGIF
        cropBox = nil
        recognizedText = nil
        hasTextSelection = false
        undoStack = []
        redoStack = []
        zoom = nil
        pendingSave?.cancel() // just restored: nothing new to write
    }

    // MARK: GIF recordings

    /// The frames of a GIF recording (its history file is a .gif). `image` is the frame shown, and what's drawn is
    /// on every frame: Copy, Save and drags hand over a GIF.
    @ObservationIgnored private var frames: CGImageSource?
    private(set) var frameCount = 1
    private(set) var frame = 0
    var isGIF: Bool { frameCount > 1 }
    private var gif: URL? { isGIF ? sourceFile : nil }
    private var edits: SavedEdits { SavedEdits(annotations: annotations, crop: crop, trim: trim) }
    @ObservationIgnored private var playback: Task<Void, Never>?

    /// The part of the recording that plays and is handed over; nil is all of it. Like the crop, nothing is thrown away.
    private(set) var trim: ClosedRange<Int>? { didSet { scheduleSave() } }
    var keptFrames: ClosedRange<Int> { trim ?? 0...(frameCount - 1) }

    /// Cuts what comes before `first` or after `last`, and shows the frame at the cut. At least one frame stays.
    func trim(first: Int) { trim(to: first.clamped(to: 0...keptFrames.upperBound)...keptFrames.upperBound, showing: \.lowerBound) }
    func trim(last: Int) { trim(to: keptFrames.lowerBound...last.clamped(to: keptFrames.lowerBound...(frameCount - 1)), showing: \.upperBound) }

    private func trim(to range: ClosedRange<Int>, showing end: KeyPath<ClosedRange<Int>, Int>) {
        trim = range == 0...(frameCount - 1) ? nil : range
        showFrame(range[keyPath: end])
    }

    /// Loops through the frames kept. Picking a tool or pressing on the picture pauses it, so you draw on a still frame.
    var isPlaying = false { didSet { updatePlayback() } }
    /// False while the editor is closed, minimized or fully covered: no frames are decoded, and playing goes on after.
    @ObservationIgnored var isOnScreen = true { didSet { updatePlayback() } }

    private func updatePlayback() {
        playback?.cancel()
        guard isPlaying, isOnScreen else { return }
        playback = Task { [weak self] in
            while (try? await Task.sleep(for: .seconds(1) / GIF.framesPerSecond)) != nil, let self {
                self.showFrame(self.keptFrames.contains(self.frame + 1) ? self.frame + 1 : self.keptFrames.lowerBound)
            }
        }
    }

    /// shortcut: ImageIO decodes a GIF from its start, so jumping back in a long full-screen recording takes up to
    /// half a second (playing forward is 6 ms a frame). Keep decoded frames if scrubbing needs to be smooth.
    func showFrame(_ index: Int) {
        guard index != frame, let frames, let next = CGImageSourceCreateImageAtIndex(frames, index, nil) else { return }
        frame = index
        image = next
    }

    // MARK: Saving edits (captures from the history)

    @ObservationIgnored private var pendingSave: Task<Void, Never>?

    /// Keeps a history capture's edits on disk as you work, half a second after the last change,
    /// so opening another capture (or quitting) loses nothing.
    private func scheduleSave() {
        guard sourceFile != nil else { return }
        pendingSave?.cancel()
        pendingSave = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            if !Task.isCancelled { self?.saveEdits() }
        }
    }

    /// Bumped after each save, so the history strip reloads this capture's preview.
    private(set) var savedRevision = 0

    /// Writes the current capture's edits right away (internal for the self-check).
    func saveEdits() {
        pendingSave?.cancel()
        pendingSave = nil
        guard let sourceFile else { return }
        // ponytail: renders at full size, then scales down; fine at one render per half second of editing.
        CaptureHistory.saveEdits(edits, for: sourceFile) { image.rendering(annotations, crop: crop) }
        savedRevision += 1
    }

    /// The crop when there is one, else the image plus anything drawn past its edges.
    var contentRect: CGRect { crop ?? image.canvasRect(for: annotations) }
    /// Everything shown and exported: the content, plus the backdrop's padding when it's on.
    var canvasRect: CGRect {
        guard let backdrop else { return contentRect }
        let pad = backdrop.paddingSize(for: contentRect)
        return contentRect.insetBy(dx: -pad, dy: -pad)
    }
    var isRetina: Bool { sourceFile?.isRetina == true }
    /// What Copy, Save and drags hand over is at 1×.
    var exportsAt1x: Bool { isRetina && AppSettings.shared.exportsAt1x }
    /// The size of what's handed over.
    var pixelSize: String {
        let scale: CGFloat = exportsAt1x ? 0.5 : 1
        return "\(Int((canvasRect.width * scale).rounded()))×\(Int((canvasRect.height * scale).rounded()))px"
    }
    var selectedAnnotation: Annotation? { annotations.first { $0.id == selection } }
    private var selectedIndex: Int? { annotations.firstIndex { $0.id == selection } }

    // MARK: Editing

    /// Whose options the floating panel shows: the selection's kind, else the current tool.
    var optionsTool: Tool { selectedAnnotation?.tool ?? tool }
    /// The floating options panel: for any drawing tool, or when something is selected.
    var showsOptions: Bool {
        if let selected = selectedAnnotation { return !selected.isImage } // inserted pictures have nothing to adjust
        return tool != .select
    }
    var showsArrowStyles: Bool { optionsTool == .arrow }
    var showsTextStyles: Bool { optionsTool == .text }
    /// Crop, the text tools and Ruler have buttons or a hint instead; erase has nothing to adjust.
    var showsWidthSlider: Bool { ![.crop, .recognizeText, .textCard, .copyText, .ruler, .backdrop, .insert].contains(optionsTool) && (optionsTool != .blur || redactStyle.usesStrength) }
    var currentWidthRange: ClosedRange<CGFloat> {
        switch optionsTool {
        case .text: 12...120
        case .blur: 4...40
        case .spotlight: 20...90
        case .step: 16...96
        default: 2...24
        }
    }

    /// What the thickness slider shows: the selection's width, else the current tool's.
    var currentWidth: CGFloat { selectedAnnotation?.width ?? width(for: tool) }

    func width(for tool: Tool) -> CGFloat { toolWidths[tool] ?? Theme.strokeWidth }

    func select(_ id: Annotation.ID?) {
        if id != editingID { endEditing() }
        selection = id
        group = []
        guard let selected = selectedAnnotation else { return }
        color = selected.color
        if case .arrow(_, _, _, let style) = selected.shape { arrowStyle = style }
        switch selected.shape {
        case .text(_, _, let style, _): textStyle = style
        case .redact(_, let style, _): redactStyle = style
        case .spotlight(_, let shape): spotlightShape = shape
        case .magnifier(_, _, let shape): magnifierShape = shape
        default: break
        }
    }

    func setRedactStyle(_ style: RedactStyle) {
        redactStyle = style
        guard let i = selectedIndex, case .redact(let rect, _, let boxes) = annotations[i].shape else { return }
        edit { $0[i].shape = .redact(rect: rect, style: style, textBoxes: boxes) }
        refreshTextBoxes(annotations[i].id)
    }

    /// Rectangle/ellipse for the spotlight, the magnifier or the outline, whichever the panel is showing.
    func setAreaShape(_ shape: AreaShape) {
        switch optionsTool {
        case .spotlight: spotlightShape = shape
        case .magnifier: magnifierShape = shape
        default:
            let selected = selection
            if tool != .select { tool = shape == .rectangle ? .rectangle : .ellipse } // deselects
            selection = selected
        }
        guard let i = selectedIndex else { return }
        switch annotations[i].shape {
        case .rectangle(let rect), .ellipse(let rect): edit { $0[i].shape = shape == .rectangle ? .rectangle(rect) : .ellipse(rect) }
        case .spotlight(let rect, _): edit { $0[i].shape = .spotlight(rect: rect, shape: shape) }
        case .magnifier(let source, let target, _): edit { $0[i].shape = .magnifier(source: source, target: target, shape: shape) }
        default: break
        }
    }

    /// Re-finds the text under a Blur Text / Erase Text area after it's drawn, moved, resized or restyled.
    /// Derived data, so no undo step of its own.
    func refreshTextBoxes(_ id: Annotation.ID) {
        guard let i = annotations.firstIndex(where: { $0.id == id }), case .redact(let rect, let style, _) = annotations[i].shape else { return }
        let boxes = style.textOnly ? TextRecognition.lineBoxes(in: image, rect: rect) : []
        annotations[i].shape = .redact(rect: rect, style: style, textBoxes: boxes)
    }

    // MARK: Blur Private Info

    /// Set while it's looking: a few seconds for a big picture. The button says so.
    private(set) var privateSearch: Task<Void, Never>?

    /// Finds the emails, phone numbers, card numbers and API keys in the whole picture and hides each one, as its own blur
    /// (or erase, when that's picked) so a wrong guess can be deleted. All of them are one undo step.
    func hidePrivateInfo() {
        guard privateSearch == nil else { return }
        let picture = textSource // what's hidden already isn't found again
        let reading = Task.detached(priority: .userInitiated) { TextRecognition.privateBoxes(in: picture) }
        privateSearch = Task {
            let boxes = await withTaskCancellationHandler { await reading.value } onCancel: { reading.cancel() }
            guard !Task.isCancelled else { return } // another capture is open now
            privateSearch = nil
            let style: RedactStyle = redactStyle.usesStrength ? .blur : .erase
            edit { annotations in
                annotations += boxes.map { box in
                    // Blocks at least half as tall as the text: with smaller ones, big letters stay readable.
                    Annotation(shape: .redact(rect: box, style: style, textBoxes: []), color: color,
                               width: max(width(for: .blur), min(box.height / 2, 40)))
                }
            }
            let found = "\(boxes.count) private detail\(boxes.count == 1 ? "" : "s")\(isGIF ? " on this frame" : "")"
            toast = boxes.isEmpty ? "No emails, phones, cards or keys found\(isGIF ? " on this frame" : "")"
                : "\(style == .blur ? "Blurred" : "Erased") \(found). Check for any it missed"
        }
    }

    // MARK: Copy Text

    /// Reads the area's text and puts it on the clipboard, like Capture Text. An area without text leaves the clipboard alone.
    func readText(in area: CGRect) {
        guard let picture = textSource.cropping(to: area.integral) else { return }
        toast = "Reading text…"
        Task {
            let found = await Task.detached(priority: .userInitiated) { TextRecognition.readable(in: picture) }.value
            toast = TextCapture.copy(found, to: textPasteboard)
        }
    }

    // MARK: Recognize Text (Live Text)

    /// Copies text to the clipboard (or the self-check's private pasteboard) and says so.
    func copyText(_ text: String, message: String) {
        textPasteboard.clearContents()
        textPasteboard.setString(text, forType: .string)
        toast = message
    }

    func copyAllText() {
        guard let text = recognizedText, !text.isEmpty else {
            toast = "No text found"
            return
        }
        copyText(text, message: "Copied all text")
    }

    func setTextStyle(_ style: TextStyle) {
        textStyle = style
        guard let i = selectedIndex, case .text(let origin, let string, _, let pointer) = annotations[i].shape else { return }
        edit { $0[i].shape = .text(origin: origin, string: string, style: style, pointer: pointer) }
    }

    // MARK: Text editing (the canvas shows an inline editor while `editingID` is set)

    /// `before`: annotations from before the text was created, so creating + typing is one undo step.
    func beginEditing(_ id: Annotation.ID, before: [Annotation]? = nil) {
        endEditing()
        annotationsBeforeEdit = before ?? annotations
        selection = id
        editingID = id
    }

    func setText(_ string: String) {
        guard let i = annotations.firstIndex(where: { $0.id == editingID }),
              case .text(let origin, _, let style, var pointer) = annotations[i].shape, let oldBox = annotations[i].textBox?.box else { return }
        annotations[i].shape = .text(origin: origin, string: string, style: style, pointer: pointer)
        // The default pointer stays under the box as lines are added or removed; an aimed one stays on its target.
        let fontSize = annotations[i].width, oldDefault = TextBox.defaultPointer(below: oldBox, fontSize: fontSize)
        if hypot(pointer.x - oldDefault.x, pointer.y - oldDefault.y) < 0.5, let newBox = annotations[i].textBox?.box {
            pointer = TextBox.defaultPointer(below: newBox, fontSize: fontSize)
            annotations[i].shape = .text(origin: origin, string: string, style: style, pointer: pointer)
        }
    }

    /// Finishes typing: empty text is removed, the whole edit becomes one undo step.
    func endEditing() {
        guard let id = editingID else { return }
        editingID = nil
        if let i = annotations.firstIndex(where: { $0.id == id }), annotations[i].isDegenerate {
            annotations.remove(at: i)
            if selection == id { selection = nil }
        }
        recordChange(from: annotationsBeforeEdit)
    }

    func setArrowStyle(_ style: ArrowStyle) {
        arrowStyle = style
        guard let i = selectedIndex, case .arrow(let start, let end, let bend, _) = annotations[i].shape else { return }
        edit { $0[i].shape = .arrow(start: start, end: end, bend: bend, style: style) }
    }

    /// Sets the selection's thickness (and remembers it for that kind of annotation), or the current tool's.
    /// `undoable: false` for live slider drags, like `setColor`.
    func setWidth(_ width: CGFloat, undoable: Bool = true) {
        if let kind = selectedAnnotation.map(\.tool) ?? (tool == .select ? nil : tool) { toolWidths[kind] = width }
        updateSelection(undoable: undoable) { $0.width = width }
    }

    /// `undoable: false` for live slider drags; `liveChange(false)` records one step at the end.
    func setColor(_ newColor: Color, undoable: Bool = true) {
        color = newColor
        updateSelection(undoable: undoable) { $0.color = newColor }
    }

    /// Picks every annotation lying entirely inside `area`: one becomes the selection, several the group.
    func selectGroup(in area: CGRect) {
        let picked = annotations.filter { area.contains($0.bounds) }.map(\.id)
        select(picked.count == 1 ? picked[0] : nil)
        if picked.count > 1 { group = Set(picked) }
    }

    /// The selection, or the group, as indices.
    private var selectedIndices: [Int] {
        group.isEmpty ? selectedIndex.map { [$0] } ?? [] : annotations.indices.filter { group.contains(annotations[$0].id) }
    }

    // Indices looked up before `edit` starts: reading `annotations` inside its inout access would be an exclusivity violation.
    private func updateSelection(undoable: Bool, _ change: (inout Annotation) -> Void) {
        let indices = selectedIndices
        guard !indices.isEmpty else { return }
        if undoable { edit { for i in indices { change(&$0[i]) } } } else { for i in indices { change(&annotations[i]) } }
    }

    /// Slider and trim drags: `true` when one starts, `false` when it ends, which records the whole drag as one undo step.
    func liveChange(_ began: Bool) {
        if began {
            editsBeforeLiveChange = edits
        } else if let before = editsBeforeLiveChange {
            recordChange(from: before)
            editsBeforeLiveChange = nil
        }
    }

    func deleteSelection() {
        let indices = selectedIndices
        guard !indices.isEmpty else { return }
        edit { $0.remove(atOffsets: IndexSet(indices)) }
        select(nil)
    }

    /// A copy a little down and to the right, selected.
    func duplicateSelection() {
        guard let selected = selectedAnnotation else { return }
        let copy = Annotation(shape: selected.shape, color: selected.color, width: selected.width).moved(by: CGPoint(x: 24, y: 24))
        edit { $0.append(copy) }
        select(copy.id)
    }

    /// Draws the selection above everything else (the end of the list is the top).
    func bringSelectionToFront() {
        guard let i = selectedIndex, i < annotations.count - 1 else { return }
        edit { let item = $0.remove(at: i); $0.append(item) }
    }

    /// Draws the selection under everything else, e.g. a picture behind the arrows that point at it.
    func sendSelectionToBack() {
        guard let i = selectedIndex, i > 0 else { return }
        edit { let item = $0.remove(at: i); $0.insert(item, at: 0) }
    }

    func nudgeSelection(by offset: CGPoint) {
        let indices = selectedIndices
        guard !indices.isEmpty else { return }
        edit { for i in indices { $0[i] = $0[i].moved(by: offset) } }
        for i in indices { refreshTextBoxes(annotations[i].id) }
    }

    /// Makes the change from `before` to the current annotations undoable (no-op if nothing changed).
    func recordChange(from before: [Annotation]) {
        var old = edits
        old.annotations = before
        recordChange(from: old)
    }

    private func recordChange(from before: SavedEdits) {
        guard before != edits else { return }
        undoStack.append(before)
        redoStack.removeAll()
    }

    func undo() { step(from: &undoStack, to: &redoStack) }
    func redo() { step(from: &redoStack, to: &undoStack) }

    /// Restores the last snapshot of `source`, saving the current state onto `target`.
    private func step(from source: inout [SavedEdits], to target: inout [SavedEdits]) {
        guard let snapshot = source.popLast() else { return }
        target.append(edits)
        annotations = snapshot.annotations
        crop = snapshot.crop
        trim = snapshot.trim
        showFrame(frame.clamped(to: keptFrames))
        if selectedIndex == nil { selection = nil }
        group = group.filter { id in annotations.contains { $0.id == id } }
    }

    // MARK: Crop

    /// Crops to the box being adjusted (Return or the Crop button), then goes back to Select.
    func applyCrop() {
        guard let box = cropBox?.standardized.integral, box.width >= 4, box.height >= 4 else { return }
        let before = edits
        crop = box
        recordChange(from: before)
        tool = .select
    }

    /// Back to the whole picture (undoable).
    func resetCrop() {
        guard crop != nil else { return }
        let before = edits
        crop = nil
        recordChange(from: before)
    }

    private func edit(_ change: (inout [Annotation]) -> Void) {
        let before = annotations
        change(&annotations)
        recordChange(from: before)
    }

    // MARK: Zoom

    static let zoomRange: ClosedRange<CGFloat> = 0.1...8
    func zoomIn() { zoom = (displayedZoom * 1.25).clamped(to: Self.zoomRange) }
    func zoomOut() { zoom = (displayedZoom / 1.25).clamped(to: Self.zoomRange) }
    func zoomToFit() { zoom = nil }

    // MARK: Output

    var rendered: CGImage { image.rendering(annotations, crop: crop, backdrop: backdrop) }
    private var exported: CGImage { ImageExport.sized(rendered, retina: isRetina) }

    // MARK: Inserting pictures

    /// Adds a picture as a movable, resizable object (selected, Select tool on). Big pictures are scaled to fit.
    func insertImage(_ picture: CGImage, centeredAt point: CGPoint? = nil) {
        endEditing()
        let limit = max(CGFloat(image.width), CGFloat(image.height)) * 0.6
        let scale = min(1, limit / CGFloat(max(picture.width, picture.height, 1)))
        let size = CGSize(width: (CGFloat(picture.width) * scale).rounded(), height: (CGFloat(picture.height) * scale).rounded())
        let center = point ?? CGPoint(x: image.bounds.midX, y: image.bounds.midY)
        let annotation = Annotation(shape: .image(rect: CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2,
                                                               width: size.width, height: size.height), image: Picture(picture)),
                                    color: color, width: 0)
        edit { $0.append(annotation) }
        tool = .select
        select(annotation.id)
    }

    /// Inserts every picture on `pasteboard`: image files (copied in Finder or dropped) or image data.
    /// Returns how many were inserted. Several are fanned out a little so they don't stack exactly.
    @discardableResult
    func insertImages(from pasteboard: NSPasteboard, centeredAt point: CGPoint? = nil) -> Int {
        let files = (pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? [])
            .compactMap { CGImage.load(from: $0) }
        let pictures = !files.isEmpty ? files : (pasteboard.readObjects(forClasses: [NSImage.self]) as? [NSImage] ?? [])
            .compactMap { $0.cgImage(forProposedRect: nil, context: nil, hints: nil) }
        let start = point ?? CGPoint(x: image.bounds.midX, y: image.bounds.midY)
        for (i, picture) in pictures.enumerated() {
            insertImage(picture, centeredAt: CGPoint(x: start.x + CGFloat(i) * 24, y: start.y + CGFloat(i) * 24))
        }
        return pictures.count
    }

    func copy() {
        endEditing()
        do {
            if let gif { try ImageExport.copyGIF(gif, edits: edits, backdrop: backdrop) } else { ImageExport.copy(exported) }
            onFinish?(ImageExport.copiedNotice)
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    func save() {
        endEditing()
        do {
            let folder = AppSettings.shared.saveFolder
            let url = try gif.map { try ImageExport.saveGIF($0, edits: edits, backdrop: backdrop, to: folder) } ?? ImageExport.save(exported, to: folder)
            onFinish?(ImageExport.savedNotice(url))
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    /// What the drag handle hands over: the finished picture as a temporary PNG, or GIF.
    func temporaryFile() throws -> URL {
        endEditing()
        return try gif.map { try ImageExport.temporaryGIF($0, edits: edits, backdrop: backdrop) } ?? ImageExport.temporaryFile(exported)
    }
}
