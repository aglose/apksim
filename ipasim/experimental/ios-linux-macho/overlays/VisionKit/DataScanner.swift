// The scanner of a live camera, from Apple's documentation (https://developer.apple.com/documentation/visionkit). isSupported is false, as
// on a device without the hardware, and startScanning() throws .unsupported; the rest is what apps are compiled against.
@_exported import VisionKit  // Clang module
import UIKit
import Vision

public enum RecognizedItem: Identifiable, Sendable {
    public struct Bounds: Sendable {
        public var topLeft, topRight, bottomRight, bottomLeft: CGPoint
    }
    public struct Text: Identifiable, @unchecked Sendable {
        public let id: UUID
        public let observation: VNRecognizedTextObservation
        public let bounds: Bounds
        public var transcript: String { observation.topCandidates(1).first?.string ?? "" }
    }
    public struct Barcode: Identifiable, @unchecked Sendable {
        public let id: UUID
        public let observation: VNBarcodeObservation
        public let bounds: Bounds
        public var payloadStringValue: String? { observation.payloadStringValue }
    }
    case text(Text)
    case barcode(Barcode)
    public var id: UUID {
        switch self {
        case .text(let t): return t.id
        case .barcode(let b): return b.id
        }
    }
    public var bounds: Bounds {
        switch self {
        case .text(let t): return t.bounds
        case .barcode(let b): return b.bounds
        }
    }
}

@MainActor @objc open class DataScannerViewController: UIViewController {
    public enum QualityLevel: Hashable, Sendable { case balanced, fast, accurate }
    public enum ScanningUnavailable: Error, Hashable, Sendable { case unsupported, cameraRestricted }
    public enum TextContentType: Hashable, Sendable {
        case dateTimeDuration, emailAddress, flightNumber, fullStreetAddress, shipmentTrackingNumber, telephoneNumber, URL, currency
    }
    public struct RecognizedDataType: Hashable, Sendable {
        enum Kind: Hashable, @unchecked Sendable {
            case text([String], TextContentType?)
            case barcode([VNBarcodeSymbology])
        }
        let kind: Kind
        public static func text(languages: [String] = [], textContentType: TextContentType? = nil) -> RecognizedDataType {
            RecognizedDataType(kind: .text(languages, textContentType))
        }
        public static func barcode(symbologies: [VNBarcodeSymbology] = []) -> RecognizedDataType { RecognizedDataType(kind: .barcode(symbologies)) }
        public static func == (lhs: RecognizedDataType, rhs: RecognizedDataType) -> Bool { lhs.kind == rhs.kind }
        public func hash(into hasher: inout Hasher) { hasher.combine(kind) }
    }

    open class var isSupported: Bool { false }
    open class var isAvailable: Bool { false }
    open class var supportedTextRecognitionLanguages: [String] { [] }

    public final let recognizedDataTypes: Set<RecognizedDataType>
    public final let qualityLevel: QualityLevel
    public final let recognizesMultipleItems, isHighFrameRateTrackingEnabled, isPinchToZoomEnabled, isGuidanceEnabled, isHighlightingEnabled: Bool
    open weak var delegate: (any DataScannerViewControllerDelegate)?
    open var regionOfInterest: CGRect?
    open var zoomFactor = 1.0
    open var minZoomFactor: Double { 1 }
    open var maxZoomFactor: Double { 1 }
    open var isScanning: Bool { false }
    open private(set) lazy var overlayContainerView = UIView()

    public init(recognizedDataTypes: Set<RecognizedDataType>, qualityLevel: QualityLevel = .balanced, recognizesMultipleItems: Bool = false,
                isHighFrameRateTrackingEnabled: Bool = true, isPinchToZoomEnabled: Bool = true, isGuidanceEnabled: Bool = true,
                isHighlightingEnabled: Bool = false) {
        (self.recognizedDataTypes, self.qualityLevel, self.recognizesMultipleItems) = (recognizedDataTypes, qualityLevel, recognizesMultipleItems)
        (self.isHighFrameRateTrackingEnabled, self.isPinchToZoomEnabled) = (isHighFrameRateTrackingEnabled, isPinchToZoomEnabled)
        (self.isGuidanceEnabled, self.isHighlightingEnabled) = (isGuidanceEnabled, isHighlightingEnabled)
        super.init(nibName: nil, bundle: nil)
    }
    @available(*, unavailable)
    public required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    open override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        overlayContainerView.frame = view.bounds
        overlayContainerView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(overlayContainerView)
    }
    /// Nothing is ever recognized: the stream ends at once.
    open var recognizedItems: AsyncStream<[RecognizedItem]> { AsyncStream { $0.finish() } }
    open func startScanning() throws {
        gap("VisionKit: the data scanner has no camera")
        throw ScanningUnavailable.unsupported
    }
    open func stopScanning() {}
    open func capturePhoto() async throws -> UIImage {
        gap("VisionKit: the data scanner has no camera")
        throw ScanningUnavailable.unsupported
    }
}

@MainActor public protocol DataScannerViewControllerDelegate: AnyObject {
    func dataScannerDidZoom(_ dataScanner: DataScannerViewController)
    func dataScanner(_ dataScanner: DataScannerViewController, didTapOn item: RecognizedItem)
    func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem])
    func dataScanner(_ dataScanner: DataScannerViewController, didUpdate updatedItems: [RecognizedItem], allItems: [RecognizedItem])
    func dataScanner(_ dataScanner: DataScannerViewController, didRemove removedItems: [RecognizedItem], allItems: [RecognizedItem])
    func dataScanner(_ dataScanner: DataScannerViewController, becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable)
}
extension DataScannerViewControllerDelegate {
    public func dataScannerDidZoom(_ dataScanner: DataScannerViewController) {}
    public func dataScanner(_ dataScanner: DataScannerViewController, didTapOn item: RecognizedItem) {}
    public func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {}
    public func dataScanner(_ dataScanner: DataScannerViewController, didUpdate updatedItems: [RecognizedItem], allItems: [RecognizedItem]) {}
    public func dataScanner(_ dataScanner: DataScannerViewController, didRemove removedItems: [RecognizedItem], allItems: [RecognizedItem]) {}
    public func dataScanner(_ dataScanner: DataScannerViewController, becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {}
}
