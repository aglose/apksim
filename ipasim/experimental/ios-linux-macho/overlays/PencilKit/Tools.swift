// The tools as values, and what of the canvas and the tool picker speaks of them.
@_exported import PencilKit  // Clang module
import CoreGraphics
import UIKit

public protocol PKTool {}

private func object(_ tool: any PKTool) -> PKToolReference? {
    switch tool {
    case let t as PKInkingTool: return t.reference
    case let t as PKEraserTool: return t.reference
    case let t as PKLassoTool: return t.reference
    default: return nil
    }
}
private func swiftTool(_ tool: PKToolReference) -> any PKTool {
    switch tool {
    case let t as PKInkingToolReference: return PKInkingTool(reference: t)
    case let t as PKEraserToolReference: return PKEraserTool(reference: t)
    default: return PKLassoTool()
    }
}

public struct PKInkingTool: PKTool, Equatable, @unchecked Sendable {
    public enum InkType: String, Sendable {
        case pen = "com.apple.ink.pen"
        case pencil = "com.apple.ink.pencil"
        case marker = "com.apple.ink.marker"
        case monoline = "com.apple.ink.monoline"
        case fountainPen = "com.apple.ink.fountainpen"
        case watercolor = "com.apple.ink.watercolor"
        case crayon = "com.apple.ink.crayon"
        case reed = "com.apple.ink.reed"

        var reference: __PKInkType { __PKInkType(rawValue: rawValue) }
        init(_ reference: __PKInkType) { self = InkType(rawValue: reference.rawValue) ?? .pen }
        public var defaultWidth: CGFloat { PKInkingToolReference.defaultWidth(forInkType: reference) }
        public var validWidthRange: ClosedRange<CGFloat> {
            PKInkingToolReference.minimumWidth(forInkType: reference)...PKInkingToolReference.maximumWidth(forInkType: reference)
        }
        public var requiredContentVersion: PKContentVersion { PKInkReference(inkType: reference, color: .black).requiredContentVersion }
    }
    var reference: PKInkingToolReference
    init(reference: PKInkingToolReference) { self.reference = reference }
    public init(_ inkType: InkType, color: UIColor = .black, width: CGFloat? = nil) {
        reference = PKInkingToolReference(inkType: inkType.reference, color: color, width: width ?? inkType.defaultWidth)
    }
    public init(_ inkType: InkType, color: UIColor = .black, width: CGFloat? = nil, azimuth: CGFloat) {
        reference = PKInkingToolReference(inkType: inkType.reference, color: color, width: width ?? inkType.defaultWidth, azimuth: azimuth)
    }
    public init(ink: PKInk, width: CGFloat) { reference = PKInkingToolReference(ink: ink.reference, width: width) }
    public var ink: PKInk { PKInk(reference: reference.ink) }
    public var inkType: InkType {
        get { InkType(reference.inkType) }
        set { self = PKInkingTool(newValue, color: color, width: width, azimuth: azimuth) }
    }
    public var color: UIColor {
        get { reference.color }
        set { self = PKInkingTool(inkType, color: newValue, width: width, azimuth: azimuth) }
    }
    public var width: CGFloat {
        get { reference.width }
        set { self = PKInkingTool(inkType, color: color, width: newValue, azimuth: azimuth) }
    }
    public var azimuth: CGFloat {
        get { reference.azimuth }
        set { self = PKInkingTool(inkType, color: color, width: width, azimuth: newValue) }
    }
    public var requiredContentVersion: PKContentVersion { reference.requiredContentVersion }
    public static func convertColor(_ color: UIColor, from: UIUserInterfaceStyle, to: UIUserInterfaceStyle) -> UIColor {
        PKInkingToolReference.convert(color, from: from, to: to)
    }
}

public struct PKEraserTool: PKTool, Equatable, @unchecked Sendable {
    public enum EraserType: Hashable, Sendable {
        case vector, bitmap, fixedWidthBitmap
        var reference: __PKEraserType { self == .vector ? .vector : self == .bitmap ? .bitmap : .fixedWidthBitmap }
        public var defaultWidth: CGFloat { PKEraserToolReference.defaultWidth(for: reference) }
        public var validWidthRange: ClosedRange<CGFloat> {
            PKEraserToolReference.minimumWidth(for: reference)...PKEraserToolReference.maximumWidth(for: reference)
        }
    }
    var reference: PKEraserToolReference
    init(reference: PKEraserToolReference) { self.reference = reference }
    public init(_ eraserType: EraserType) { reference = PKEraserToolReference(eraserType: eraserType.reference) }
    public init(_ eraserType: EraserType, width: CGFloat) { reference = PKEraserToolReference(eraserType: eraserType.reference, width: width) }
    public var eraserType: EraserType {
        get { reference.eraserType == .vector ? .vector : reference.eraserType == .bitmap ? .bitmap : .fixedWidthBitmap }
        set { self = PKEraserTool(newValue, width: width) }
    }
    public var width: CGFloat {
        get { reference.width }
        set { self = PKEraserTool(eraserType, width: newValue) }
    }
}

public struct PKLassoTool: PKTool, Equatable, Sendable {
    public init() {}
    var reference: PKLassoToolReference { PKLassoToolReference() }
}

extension PKCanvasView {
    @nonobjc public var drawing: PKDrawing {
        get { PKDrawing(reference: __drawing) }
        set { __drawing = newValue.reference }
    }
    @nonobjc public var tool: any PKTool {
        get { swiftTool(__tool) }
        set { if let t = object(newValue) { __tool = t } }
    }
}

extension PKToolPicker {
    @nonobjc public var selectedTool: any PKTool {
        get { swiftTool(__selectedTool) }
        set { if let t = object(newValue) { __selectedTool = t } }
    }
}
extension PKResponderState {
    /// nil: as the next responder has it.
    @nonobjc public var toolPickerVisibility: PKToolPickerVisibility? {
        get { __toolPickerVisibility == .inherited ? nil : __toolPickerVisibility }
        set { __toolPickerVisibility = newValue ?? .inherited }
    }
}
extension PKToolPickerVisibility {
    /// Between hidden and visible.
    public mutating func toggle() {
        if self == .hidden { self = .visible } else if self == .visible { self = .hidden }
    }
}
extension PKToolPickerItem {
    @nonobjc public var tool: (any PKTool)? { __tool.map(swiftTool) }
}
extension PKToolPickerInkingItem {
    @nonobjc public convenience init(type: PKInkingTool.InkType, color: UIColor? = nil, width: CGFloat? = nil, identifier: String? = nil) {
        self.init(__inkType: type.reference, color: color ?? .black, width: width ?? type.defaultWidth, identifier: identifier)
    }
    @nonobjc public convenience init(type: PKInkingTool.InkType, color: UIColor? = nil, width: CGFloat? = nil, azimuth: CGFloat? = nil, identifier: String? = nil) {
        let tool = PKInkingTool(type, color: color ?? .black, width: width)
        self.init(__inkType: type.reference, color: tool.color, width: tool.width, azimuth: azimuth ?? tool.azimuth, identifier: identifier)
    }
    @nonobjc public var inkingTool: PKInkingTool { PKInkingTool(reference: __inkingTool) }
}
extension PKToolPickerEraserItem {
    @nonobjc public convenience init(type: PKEraserTool.EraserType) { self.init(__eraserType: type.reference) }
    @nonobjc public convenience init(type: PKEraserTool.EraserType, width: CGFloat) { self.init(__eraserType: type.reference, width: width) }
    @nonobjc public var eraserTool: PKEraserTool { PKEraserTool(reference: __eraserTool) }
}
extension PKToolPickerLassoItem {
    @nonobjc public var lassoTool: PKLassoTool { PKLassoTool() }
}
extension PKToolPickerCustomItem {
    public struct Configuration {
        public var identifier: String
        public var name: String
        public var imageProvider: ((PKToolPickerCustomItem) -> UIImage)?
        public var viewControllerProvider: ((PKToolPickerCustomItem) -> UIViewController)?
        public var defaultWidth: CGFloat = 0
        public var widthVariants: [CGFloat: UIImage] = [:]
        public var defaultColor: UIColor = .black
        public var allowsColorSelection = false
        public var toolAttributeControls: ControlOptions = [.width, .opacity]
        public init(identifier: String, name: String) {
            self.identifier = identifier
            self.name = name
        }
    }
    @nonobjc public convenience init(configuration: Configuration) {
        let c = __PKToolPickerCustomItemConfiguration(identifier: configuration.identifier, name: configuration.name)
        c.imageProvider = configuration.imageProvider
        c.viewControllerProvider = configuration.viewControllerProvider
        c.defaultWidth = configuration.defaultWidth
        c.widthVariants = Dictionary(uniqueKeysWithValues: configuration.widthVariants.map { (NSNumber(value: Double($0)), $1) })
        c.defaultColor = configuration.defaultColor
        c.allowsColorSelection = configuration.allowsColorSelection
        c.toolAttributeControls = configuration.toolAttributeControls
        self.init(__configuration: c)
    }
    @nonobjc public var configuration: Configuration {
        let c = __configuration
        var v = Configuration(identifier: c.identifier, name: c.name)
        v.imageProvider = c.imageProvider
        v.viewControllerProvider = c.viewControllerProvider
        v.defaultWidth = c.defaultWidth
        v.widthVariants = Dictionary(uniqueKeysWithValues: c.widthVariants.map { (CGFloat($0.doubleValue), $1) })
        v.defaultColor = c.defaultColor
        v.allowsColorSelection = c.allowsColorSelection
        v.toolAttributeControls = c.toolAttributeControls
        return v
    }
}
