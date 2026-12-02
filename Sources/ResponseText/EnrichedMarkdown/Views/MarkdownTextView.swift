import SwiftUI
import UIKit

/// Lets the coordinator ask about handle grabs without knowing the concrete
/// text view type.
protocol SelectionHandleTouchReporting {
    var isTouchOnSelectionHandle: Bool { get }
}

/// A text container whose height never limits layout.
///
/// UIKit sizes a non-scrolling text view's container to the view's bounds,
/// and TextKit 2 lays out no line that ends below the container. A view
/// placed even a fraction of a point shorter than its measured text then
/// keeps its height but leaves its last line blank. The view is always sized
/// to its measured text, so a height limit can only drop lines.
final class MarkdownTextContainer: NSTextContainer {
    override var size: CGSize {
        get { super.size }
        set { super.size = CGSize(width: newValue.width, height: .greatestFiniteMagnitude) }
    }
}

class MarkdownTextView: UITextView, SelectionHandleTouchReporting {
    var styleConfig: MarkdownStyleConfig = .baseline() {
        didSet {
            updateDecorationStyleConfig()
            // `updateUIView` assigns this on every pass, so only a real change
            // may drop the measurement — clearing it unconditionally would
            // re-measure the document every frame, which is the whole point.
            if styleConfig != oldValue {
                cachedFit = nil
                spoilerOverlays.style = styleConfig.spoiler
            }
        }
    }

    /// The exact instance last handed to `attributedText`.
    ///
    /// `UITextView.attributedText` is `@NSCopying`, so its getter cannot serve
    /// as an identity token — reading it to compare would copy the whole
    /// document. This can.
    private var renderedText: NSAttributedString?

    private struct CachedFit {
        let width: CGFloat
        let text: NSAttributedString
        let height: CGFloat
    }

    /// Measuring lays out the whole document, and SwiftUI asks for it on every
    /// update pass — and again through `intrinsicContentSize`.
    private var cachedFit: CachedFit?

    /// Mirrored from the representable so VoiceOver link elements can invoke
    /// the press handler via accessibilityActivate.
    var onLinkPress: ((URL) -> Void)?

    /// Taps on links to the theme's custom destinations, with the link's text.
    var onCustomLinkPress: ((URL, String) -> Void)?

    /// Receives each outer quote's frame after a layout that moved one.
    var onBlockquoteFrames: (([CGRect]) -> Void)?
    private var reportedBlockquoteFrames: [CGRect]?

    /// Fired with the pre-toggle state when a tap lands in a task item's
    /// checkbox margin. Nil makes checkbox taps fully inert (the
    /// `markdownTaskListItemToggleEnabled(false)` case).
    var onTaskListItemTap: ((TaskListInteraction.Hit) -> Void)?

    /// Fired with the concealed range when a tap lands on a spoiler
    /// overlay. The overlay starts fading at once; the handler owns
    /// restoring the text (see `MarkdownRenderStore.revealSpoiler`).
    var onSpoilerTap: ((NSRange) -> Void)?

    private(set) lazy var spoilerOverlays = SpoilerOverlayManager(textView: self, style: styleConfig.spoiler)

    /// Our tap recognizer must not steal touches from the text view's own
    /// recognizers (selection, links), so it observes simultaneously.
    /// UITextView is the delegate of its internal recognizers — a separate
    /// object keeps ours out of that plumbing.
    private final class SimultaneousGestureDelegate: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            true
        }
    }

    private let tapGestureDelegate = SimultaneousGestureDelegate()

    /// VoiceOver elements and rotors, built on the first query after the
    /// text or labels change so streaming re-renders never pay for them.
    private var markdownAccessibilityElements: [MarkdownAccessibilityElement] = []
    private var markdownAccessibilityRotors: [UIAccessibilityCustomRotor] = []
    private var accessibilityTreeIsStale: Bool = true

    var accessibilityLabels: MarkdownAccessibilityLabels = .default {
        didSet {
            guard accessibilityLabels != oldValue else { return }
            accessibilityTreeIsStale = true
        }
    }

    override var accessibilityElements: [Any]? {
        get {
            let elements = accessibilityTree().elements
            return elements.isEmpty ? super.accessibilityElements : elements
        }
        set { super.accessibilityElements = newValue }
    }

    override var isAccessibilityElement: Bool {
        get { accessibilityTree().elements.isEmpty ? super.isAccessibilityElement : false }
        set { super.isAccessibilityElement = newValue }
    }

    override var accessibilityCustomRotors: [UIAccessibilityCustomRotor]? {
        get {
            let rotors = accessibilityTree().rotors
            return rotors.isEmpty ? super.accessibilityCustomRotors : rotors
        }
        set { super.accessibilityCustomRotors = newValue }
    }

    /// Gates the selection UI while keeping `isSelectable` on, so link taps
    /// keep working when selection is disabled. Selection requires first
    /// responder; link interaction does not.
    var isSelectionEnabled: Bool = true {
        didSet {
            guard isSelectionEnabled != oldValue else { return }
            if !isSelectionEnabled {
                selectedTextRange = nil
                if isFirstResponder {
                    resignFirstResponder()
                }
            }
        }
    }

    override var canBecomeFirstResponder: Bool {
        isSelectionEnabled && super.canBecomeFirstResponder
    }

    override var intrinsicContentSize: CGSize {
        let width = bounds.width > 0 ? bounds.width : UIView.noIntrinsicMetric
        guard width != UIView.noIntrinsicMetric else {
            return CGSize(width: UIView.noIntrinsicMetric, height: UIView.noIntrinsicMetric)
        }
        let size = sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: UIView.noIntrinsicMetric, height: size.height)
    }

    /// The text layout manager only holds its content storage weakly.
    private let contentStorage: NSTextContentStorage

    init() {
        let container = MarkdownTextContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        let layoutManager = NSTextLayoutManager()
        layoutManager.textContainer = container
        let storage = NSTextContentStorage()
        storage.addTextLayoutManager(layoutManager)
        contentStorage = storage
        super.init(frame: .zero, textContainer: container)
        configure()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func configure() {
        isEditable = false
        isSelectable = true
        isScrollEnabled = false
        backgroundColor = .clear
        textContainerInset = .zero
        textContainer.lineFragmentPadding = 0
        dataDetectorTypes = []
        linkTextAttributes = [:]
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let tapRecognizer = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        tapRecognizer.cancelsTouchesInView = false
        tapRecognizer.delegate = tapGestureDelegate
        addGestureRecognizer(tapRecognizer)

        setupDecoration()
    }

    /// Touch target around a selection knob: UIKit lets you grab them well
    /// outside what it draws, so this is half the 44pt minimum touch target.
    private static let selectionHandleGrabRadius: CGFloat = 22

    /// Where the most recent touch went down, in view coordinates.
    private var lastTouchDownLocation: CGPoint?

    /// True when that touch went down on one of the selection handles.
    ///
    /// The link callbacks carry no touch location of their own, and UIKit runs
    /// them before the range-adjustment gesture claims the touch, so this is
    /// what tells a handle drag apart from a press on the link underneath it.
    var isTouchOnSelectionHandle: Bool {
        guard let lastTouchDownLocation else { return false }
        return isPointOnSelectionHandle(lastTouchDownLocation)
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if event?.type == .touches,
           event?.allTouches?.contains(where: { $0.phase == .began }) == true {
            lastTouchDownLocation = point
        }
        return super.hitTest(point, with: event)
    }

    /// Whether `point` (view coordinates) lands on either knob. The start knob
    /// sits above the first caret and the end knob below the last — which is
    /// why the end knob so often overlaps the following line.
    func isPointOnSelectionHandle(_ point: CGPoint) -> Bool {
        guard isFirstResponder, let range = selectedTextRange, !range.isEmpty else { return false }

        let start = caretRect(for: range.start)
        let end = caretRect(for: range.end)
        let knobs = [
            CGPoint(x: start.midX, y: start.minY),
            CGPoint(x: end.midX, y: end.maxY)
        ]
        return knobs.contains { hypot($0.x - point.x, $0.y - point.y) <= Self.selectionHandleGrabRadius }
    }

    /// Whether `point` (view coordinates) lands on the selected text: the
    /// highlighted lines, a little taller so a finger on the line counts.
    func isPointInSelection(_ point: CGPoint) -> Bool {
        guard isFirstResponder, let range = selectedTextRange, !range.isEmpty else { return false }
        return selectionRects(for: range).contains { !$0.rect.isEmpty && $0.rect.insetBy(dx: -4, dy: -6).contains(point) }
    }

    /// The task item whose checkbox margin contains `point` (view
    /// coordinates), or nil.
    func taskListHit(at point: CGPoint) -> TaskListInteraction.Hit? {
        let containerPoint = CGPoint(
            x: point.x - textContainerInset.left,
            y: point.y - textContainerInset.top
        )
        return TaskListInteraction.hitTest(
            point: containerPoint,
            attributedText: attributedText ?? NSAttributedString(),
            textLayoutManager: textLayoutManager,
            containerWidth: bounds.width - textContainerInset.left - textContainerInset.right
        )
    }

    @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended else { return }
        let point = recognizer.location(in: self)

        if let onSpoilerTap, let range = spoilerOverlays.concealedRange(at: point) {
            spoilerOverlays.reveal(range: range)
            onSpoilerTap(range)
            return
        }

        guard let onTaskListItemTap, let hit = taskListHit(at: point) else { return }
        onTaskListItemTap(hit)
    }

    /// Injectable so tests avoid UIPasteboard.general, which a headless test
    /// process is not authorized to access.
    var pasteboard: UIPasteboard = .general

    /// The host's plain text for this document (`markdownPlainText`); copies
    /// are then plain text only.
    var plainTextSource: String?

    /// System Copy puts plain text plus a styled HTML flavor on the
    /// pasteboard, so rich-text targets keep the formatting.
    override func copy(_ sender: Any?) {
        guard let attributedText,
              attributedText.length > 0,
              selectedRange.length > 0,
              selectedRange.location != NSNotFound,
              selectedRange.location < attributedText.length
        else {
            super.copy(sender)
            return
        }

        copyText(in: selectedRange)
    }

    /// Message-level Copy uses the whole document without entering selection;
    /// `suffix` is plain text the host shows after it.
    func copyText(in range: NSRange, suffix: String? = nil) {
        let suffix = suffix.flatMap { $0.isEmpty ? nil : $0 }
        guard let attributedText, range.location >= 0, range.location < attributedText.length, range.length > 0 else {
            if let suffix { pasteboard.items = [["public.utf8-plain-text": suffix]] }
            return
        }
        let clamped = NSRange(location: range.location, length: min(range.length, attributedText.length - range.location))
        let plain = Self.joined(Self.pasteboardText(of: attributedText, in: clamped), suffix)
        if plainTextSource != nil {
            pasteboard.items = [["public.utf8-plain-text": plain]]
            return
        }
        var html = MarkdownHTMLGenerator.generateHTML(
            from: attributedText,
            in: clamped,
            config: styleConfig
        )
        if let suffix, let end = html.range(of: "</html>", options: .backwards) {
            let lines = suffix.components(separatedBy: "\n").map(MarkdownHTMLGenerator.escapeHTML).joined(separator: "<br>")
            html.insert(contentsOf: "<p>\(lines)</p>", at: end.lowerBound)
        }
        pasteboard.items = [[
            "public.utf8-plain-text": plain,
            "public.html": html
        ]]
    }

    /// Document text and a host suffix, one blank line apart.
    nonisolated static func joined(_ text: String, _ suffix: String?) -> String {
        guard let suffix, !suffix.isEmpty else { return text }
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return body.isEmpty ? suffix : body + "\n\n" + suffix
    }

    /// Copied and shared text: `plainText` with hard line breaks (U+2028) as
    /// newlines and without zero-width spaces (U+200B), as in the HTML flavor.
    nonisolated static func pasteboardText(of attributedText: NSAttributedString, in range: NSRange) -> String {
        plainText(of: attributedText, in: range)
            .replacingOccurrences(of: "\u{2028}", with: "\n")
            .replacingOccurrences(of: "\u{200B}", with: "")
    }

    /// Plain text for the pasteboard, with table attachment characters
    /// replaced by the table's tab-separated content.
    nonisolated static func plainText(of attributedText: NSAttributedString, in range: NSRange) -> String {
        var plain = ""
        attributedText.enumerateAttribute(.attachment, in: range) { value, runRange, _ in
            if let table = value as? TableAttachment {
                plain += table.plainText()
            } else if let attachment = value as? MarkdownPluginAttachment {
                plain += attachment.markdownText()
            } else {
                plain += (attributedText.string as NSString).substring(with: runRange)
            }
        }
        return plain
    }

    func setMarkdownAttributedText(_ attributedText: NSAttributedString) {
        // Identity first, and not as an optimization: the round trip through
        // `attributedText` does not compare equal to what was set, so the
        // guard below lets every update through and re-assigns the whole
        // document — measured at 30 re-assignments a second under a parent
        // that re-evaluates at frame rate.
        if let renderedText, renderedText === attributedText { return }
        guard !(self.attributedText?.isEqual(to: attributedText) ?? false) else { return }
        renderedText = attributedText
        cachedFit = nil
        self.attributedText = attributedText
        invalidateIntrinsicContentSize()
        setDecorationNeedsDisplay()
        accessibilityTreeIsStale = true
        // A text change alone does not schedule a layout pass, which is
        // where spoiler overlays are reconciled.
        setNeedsLayout()
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        if let cachedFit, cachedFit.width == size.width, cachedFit.text === renderedText {
            return CGSize(width: size.width, height: cachedFit.height)
        }
        let fitted = super.sizeThatFits(size)
        if let renderedText {
            cachedFit = CachedFit(width: size.width, text: renderedText, height: fitted.height)
        }
        return fitted
    }

    private func accessibilityTree() -> (elements: [MarkdownAccessibilityElement], rotors: [UIAccessibilityCustomRotor]) {
        if accessibilityTreeIsStale {
            accessibilityTreeIsStale = false
            let specs = MarkdownAccessibilityElementBuilder.specs(
                for: attributedText ?? NSAttributedString(),
                labels: accessibilityLabels
            )
            markdownAccessibilityElements = specs.map { MarkdownAccessibilityElement(textView: self, spec: $0) }
            markdownAccessibilityRotors = MarkdownAccessibilityRotors.rotors(
                for: markdownAccessibilityElements,
                labels: accessibilityLabels
            )
        }
        return (markdownAccessibilityElements, markdownAccessibilityRotors)
    }

    /// Screen-coordinate frame for a character range, unioned over its
    /// TextKit 2 layout fragments.
    func accessibilityScreenFrame(for range: NSRange) -> CGRect {
        var union = CGRect.null
        TextLayoutHelpers.enumerateSegmentFrames(of: range, in: self) { frame, _ in union = union.union(frame) }
        guard !union.isNull else { return .zero }
        return UIAccessibility.convertToScreenCoordinates(union, in: self)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layoutDecorationView()
        setDecorationNeedsDisplay()
        spoilerOverlays.update()
        reportBlockquoteFrames()
    }

    /// The visible text of the whole link that contains `range`.
    nonisolated static func linkText(in text: NSAttributedString, at range: NSRange) -> String {
        guard range.location != NSNotFound, range.location < text.length else { return "" }
        var effective = NSRange(location: 0, length: 0)
        let link = text.attribute(.link, at: range.location, longestEffectiveRange: &effective,
                                  in: NSRange(location: 0, length: text.length))
        let whole = link == nil ? range : effective
        return plainText(of: text, in: whole).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// One full-width frame per outer quote, from its first to its last line.
    func blockquoteFrames() -> [CGRect] {
        guard let attributedText, attributedText.length > 0 else { return [] }
        var frames: [Int: CGRect] = [:]
        attributedText.enumerateAttribute(MarkdownAttribute.blockquoteIndex,
                                          in: NSRange(location: 0, length: attributedText.length)) { value, range, _ in
            guard let index = MarkdownAttributeValue.intValue(from: value) else { return }
            TextLayoutHelpers.enumerateSegmentFrames(of: range, in: self) { frame, _ in
                frames[index] = frames[index]?.union(frame) ?? frame
            }
        }
        return frames.keys.sorted().compactMap { frames[$0] }.map {
            CGRect(x: 0, y: $0.minY, width: bounds.width, height: $0.height)
        }
    }

    private func reportBlockquoteFrames() {
        guard let onBlockquoteFrames, bounds.width > 0 else { return }
        let frames = blockquoteFrames()
        guard frames != reportedBlockquoteFrames else { return }
        reportedBlockquoteFrames = frames
        // Layout runs inside a SwiftUI update; the host stores this as state.
        DispatchQueue.main.async { onBlockquoteFrames(frames) }
    }
}

private extension MarkdownTextView {
    private static var backgroundDecorationViewKey: UInt8 = 0
    private static var foregroundDecorationViewKey: UInt8 = 0
    private static var viewportDecoratorKey: UInt8 = 0

    var backgroundDecorationView: MarkdownDecorationView {
        if let view = objc_getAssociatedObject(self, &Self.backgroundDecorationViewKey) as? MarkdownDecorationView {
            return view
        }
        let view = MarkdownDecorationView()
        view.pass = .background
        objc_setAssociatedObject(self, &Self.backgroundDecorationViewKey, view, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return view
    }

    var foregroundDecorationView: MarkdownDecorationView {
        if let view = objc_getAssociatedObject(self, &Self.foregroundDecorationViewKey) as? MarkdownDecorationView {
            return view
        }
        let view = MarkdownDecorationView()
        view.pass = .foreground
        objc_setAssociatedObject(self, &Self.foregroundDecorationViewKey, view, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return view
    }

    var viewportDecorator: MarkdownViewportDecorator {
        if let decorator = objc_getAssociatedObject(self, &Self.viewportDecoratorKey) as? MarkdownViewportDecorator {
            return decorator
        }
        let decorator = MarkdownViewportDecorator(
            backgroundView: backgroundDecorationView,
            foregroundView: foregroundDecorationView
        )
        objc_setAssociatedObject(self, &Self.viewportDecoratorKey, decorator, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return decorator
    }

    func setupDecoration() {
        let backgroundView = backgroundDecorationView
        let foregroundView = foregroundDecorationView
        backgroundView.textView = self
        foregroundView.textView = self
        backgroundView.viewportDecorator = viewportDecorator
        foregroundView.viewportDecorator = viewportDecorator
        viewportDecorator.updateStyleConfig(styleConfig)
        insertSubview(backgroundView, at: 0)
        addSubview(foregroundView)
    }

    func layoutDecorationView() {
        backgroundDecorationView.frame = bounds
        foregroundDecorationView.frame = bounds
    }

    func updateDecorationStyleConfig() {
        viewportDecorator.updateStyleConfig(styleConfig)
        backgroundDecorationView.setNeedsDisplay()
        foregroundDecorationView.setNeedsDisplay()
    }

    func setDecorationNeedsDisplay() {
        backgroundDecorationView.setNeedsDisplay()
        foregroundDecorationView.setNeedsDisplay()
    }
}
