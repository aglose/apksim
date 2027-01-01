// Live Text, from Apple's documentation. ImageAnalyzer.isSupported is false, as on a device without the neural engine for it; an analysis
// that is asked for all the same throws, so there is never one, and the interaction shows nothing over the image.
@_exported import VisionKit  // Clang module
import CoreImage
import CoreVideo
import ImageIO
import UIKit

@_silgen_name("apx_gap") private func apx_gap(_ what: UnsafePointer<CChar>)
func gap(_ what: String) { what.withCString(apx_gap) }

/// UNDOCUMENTED: what error it is.
struct AnalysisUnsupported: Error, LocalizedError {
    var errorDescription: String? { "Image analysis is not supported on this device." }
}

public final class ImageAnalysis: @unchecked Sendable {
    init() {}
    public final func hasResults(for analysisTypes: ImageAnalyzer.AnalysisTypes) -> Bool { false }
    public final var transcript: String { "" }
}

public final class ImageAnalyzer: Sendable {
    public struct AnalysisTypes: OptionSet, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let text = AnalysisTypes(rawValue: 1 << 0)
        public static let machineReadableCode = AnalysisTypes(rawValue: 1 << 1)
        public static let visualLookUp = AnalysisTypes(rawValue: 1 << 2)
    }
    public struct Configuration: Sendable {
        public let analysisTypes: AnalysisTypes
        public var locales: [String] = []
        public init(_ types: AnalysisTypes) { analysisTypes = types }
    }
    public init() {}
    public final class var isSupported: Bool { false }
    public final class var supportedTextRecognitionLanguages: [String] { [] }

    private func refuse() throws -> ImageAnalysis {
        gap("VisionKit: images are not analyzed")
        throw AnalysisUnsupported()
    }
    public final func analyze(_ image: UIImage, configuration: Configuration) async throws -> ImageAnalysis { try refuse() }
    public final func analyze(_ image: UIImage, orientation: UIImage.Orientation, configuration: Configuration) async throws -> ImageAnalysis { try refuse() }
    public final func analyze(_ cgImage: CGImage, orientation: CGImagePropertyOrientation, configuration: Configuration) async throws -> ImageAnalysis { try refuse() }
    public final func analyze(_ ciImage: CIImage, orientation: CGImagePropertyOrientation, configuration: Configuration) async throws -> ImageAnalysis { try refuse() }
    public final func analyze(_ pixelBuffer: CVPixelBuffer, orientation: CGImagePropertyOrientation, configuration: Configuration) async throws -> ImageAnalysis {
        try refuse()
    }
    public final func analyze(imageAt url: URL, orientation: CGImagePropertyOrientation, configuration: Configuration) async throws -> ImageAnalysis { try refuse() }
}

@MainActor @objc public final class ImageAnalysisInteraction: NSObject, UIInteraction {
    public struct InteractionTypes: OptionSet, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let automatic = InteractionTypes(rawValue: 1 << 0)
        public static let textSelection = InteractionTypes(rawValue: 1 << 1)
        public static let dataDetectors = InteractionTypes(rawValue: 1 << 2)
        public static let imageSubject = InteractionTypes(rawValue: 1 << 3)
        public static let visualLookUp = InteractionTypes(rawValue: 1 << 4)
        public static let automaticTextOnly = InteractionTypes(rawValue: 1 << 5)
    }
    public enum SubjectUnavailable: Error, Hashable, Sendable { case imageUnavailable }
    /// Never found.
    public struct Subject: Hashable, Sendable {
        let id: Int
        @MainActor public var bounds: CGRect { .zero }
        public var image: UIImage { get async throws { throw SubjectUnavailable.imageUnavailable } }
        public static func == (lhs: Subject, rhs: Subject) -> Bool { lhs.id == rhs.id }
        public func hash(into hasher: inout Hasher) { hasher.combine(id) }
    }

    public weak final var delegate: (any ImageAnalysisInteractionDelegate)?
    public final var analysis: ImageAnalysis?
    public final var preferredInteractionTypes: InteractionTypes = []
    public final var activeInteractionTypes: InteractionTypes { [] }
    public final var allowLongPressForDataDetectorsInTextMode = true
    public final var selectableItemsHighlighted = false
    public final var isSupplementaryInterfaceHidden = false
    public final var supplementaryInterfaceContentInsets = UIEdgeInsets.zero
    public final var supplementaryInterfaceFont: UIFont?
    public final var selectedRanges: [Range<String.Index>] = []
    public final var highlightedSubjects: Set<Subject> = []
    public final private(set) weak var view: UIView?
    public override init() { super.init() }
    public convenience init(_ delegate: any ImageAnalysisInteractionDelegate) {
        self.init()
        self.delegate = delegate
    }
    public final func willMove(to view: UIView?) {}
    public final func didMove(to view: UIView?) { self.view = view }
    public final var contentsRect: CGRect { delegate?.contentsRect(for: self) ?? CGRect(x: 0, y: 0, width: 1, height: 1) }
    public final func setContentsRectNeedsUpdate() {}
    public final func setSupplementaryInterfaceHidden(_ hidden: Bool, animated: Bool) { isSupplementaryInterfaceHidden = hidden }
    public final var liveTextButtonVisible: Bool { false }
    public final var hasActiveTextSelection: Bool { false }
    public final func resetTextSelection() { selectedRanges = [] }
    public final var text: String { "" }
    public final var selectedText: String { "" }
    public final var selectedAttributedText: AttributedString { AttributedString() }
    public final func hasInteractiveItem(at point: CGPoint) -> Bool { false }
    public final func hasText(at point: CGPoint) -> Bool { false }
    public final func analysisHasText(at point: CGPoint) -> Bool { false }
    public final func hasDataDetector(at point: CGPoint) -> Bool { false }
    public final func hasSupplementaryInterface(at point: CGPoint) -> Bool { false }
    public final var subjects: Set<Subject> { get async { [] } }
    public final func subject(at point: CGPoint) async -> Subject? { nil }
    public final func image(for subjects: Set<Subject>) async throws -> UIImage { throw SubjectUnavailable.imageUnavailable }
}

@MainActor public protocol ImageAnalysisInteractionDelegate: AnyObject {
    func interaction(_ interaction: ImageAnalysisInteraction, shouldBeginAt point: CGPoint, for interactionType: ImageAnalysisInteraction.InteractionTypes) -> Bool
    func contentsRect(for interaction: ImageAnalysisInteraction) -> CGRect
    func contentView(for interaction: ImageAnalysisInteraction) -> UIView?
    func presentingViewController(for interaction: ImageAnalysisInteraction) -> UIViewController?
    func interaction(_ interaction: ImageAnalysisInteraction, liveTextButtonDidChangeToVisible visible: Bool)
    func interaction(_ interaction: ImageAnalysisInteraction, highlightSelectedItemsDidChange highlightSelectedItems: Bool)
    func textSelectionDidChange(_ interaction: ImageAnalysisInteraction)
}
extension ImageAnalysisInteractionDelegate {
    public func interaction(_ interaction: ImageAnalysisInteraction, shouldBeginAt point: CGPoint,
                            for interactionType: ImageAnalysisInteraction.InteractionTypes) -> Bool { true }
    public func contentsRect(for interaction: ImageAnalysisInteraction) -> CGRect { CGRect(x: 0, y: 0, width: 1, height: 1) }
    public func contentView(for interaction: ImageAnalysisInteraction) -> UIView? { nil }
    public func presentingViewController(for interaction: ImageAnalysisInteraction) -> UIViewController? { nil }
    public func interaction(_ interaction: ImageAnalysisInteraction, liveTextButtonDidChangeToVisible visible: Bool) {}
    public func interaction(_ interaction: ImageAnalysisInteraction, highlightSelectedItemsDidChange highlightSelectedItems: Bool) {}
    public func textSelectionDidChange(_ interaction: ImageAnalysisInteraction) {}
}
