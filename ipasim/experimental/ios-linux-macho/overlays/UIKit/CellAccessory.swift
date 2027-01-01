@_exported import UIKit
import Foundation

/// A mark beside the content of a list's cell.
@MainActor @preconcurrency public struct UICellAccessory {
  let object: __UICellAccessory
  nonisolated init(object: __UICellAccessory) { self.object = object }

  public typealias ActionHandler = () -> Void

  public enum DisplayedState: Hashable, Sendable { case always, whenEditing, whenNotEditing }

  public enum LayoutDimension {
    case actual, standard
    case custom(CGFloat)

    var width: CGFloat {
      switch self {
      case .actual: return 0
      case .standard: return UICellAccessoryStandardDimension
      case .custom(let width): return width
      }
    }
  }

  public enum Placement {
    /// Where among the other accessories of the same side.
    public typealias Position = (_ accessories: [UICellAccessory]) -> Int
    case leading(displayed: DisplayedState = .always, at: Position = { $0.endIndex })
    case trailing(displayed: DisplayedState = .always, at: Position = { $0.startIndex })
  }

  public enum AccessoryType { case disclosureIndicator, detail, checkmark, delete, insert, reorder, multiselect, outlineDisclosure, popUpMenu, label }

  // ---- Options ----

  public struct DisclosureIndicatorOptions {
    public var isHidden: Bool?, reservedLayoutWidth: LayoutDimension?, tintColor: UIColor?
    public init(isHidden: Bool? = nil, reservedLayoutWidth: LayoutDimension? = nil, tintColor: UIColor? = nil) {
      (self.isHidden, self.reservedLayoutWidth, self.tintColor) = (isHidden, reservedLayoutWidth, tintColor)
    }
  }
  public struct DetailOptions {
    public var isHidden: Bool?, reservedLayoutWidth: LayoutDimension?, tintColor: UIColor?
    public init(isHidden: Bool? = nil, reservedLayoutWidth: LayoutDimension? = nil, tintColor: UIColor? = nil) {
      (self.isHidden, self.reservedLayoutWidth, self.tintColor) = (isHidden, reservedLayoutWidth, tintColor)
    }
  }
  public struct CheckmarkOptions {
    public var isHidden: Bool?, reservedLayoutWidth: LayoutDimension?, tintColor: UIColor?
    public init(isHidden: Bool? = nil, reservedLayoutWidth: LayoutDimension? = nil, tintColor: UIColor? = nil) {
      (self.isHidden, self.reservedLayoutWidth, self.tintColor) = (isHidden, reservedLayoutWidth, tintColor)
    }
  }
  public struct DeleteOptions {
    public var isHidden: Bool?, reservedLayoutWidth: LayoutDimension?, tintColor: UIColor?, backgroundColor: UIColor?
    public init(
      isHidden: Bool? = nil, reservedLayoutWidth: LayoutDimension? = nil, tintColor: UIColor? = nil, backgroundColor: UIColor? = nil
    ) {
      (self.isHidden, self.reservedLayoutWidth) = (isHidden, reservedLayoutWidth)
      (self.tintColor, self.backgroundColor) = (tintColor, backgroundColor)
    }
  }
  public struct InsertOptions {
    public var isHidden: Bool?, reservedLayoutWidth: LayoutDimension?, tintColor: UIColor?, backgroundColor: UIColor?
    public init(
      isHidden: Bool? = nil, reservedLayoutWidth: LayoutDimension? = nil, tintColor: UIColor? = nil, backgroundColor: UIColor? = nil
    ) {
      (self.isHidden, self.reservedLayoutWidth) = (isHidden, reservedLayoutWidth)
      (self.tintColor, self.backgroundColor) = (tintColor, backgroundColor)
    }
  }
  public struct ReorderOptions {
    public var isHidden: Bool?, reservedLayoutWidth: LayoutDimension?, tintColor: UIColor?, showsVerticalSeparator: Bool?
    public init(
      isHidden: Bool? = nil, reservedLayoutWidth: LayoutDimension? = nil, tintColor: UIColor? = nil, showsVerticalSeparator: Bool? = nil
    ) {
      (self.isHidden, self.reservedLayoutWidth) = (isHidden, reservedLayoutWidth)
      (self.tintColor, self.showsVerticalSeparator) = (tintColor, showsVerticalSeparator)
    }
  }
  public struct MultiselectOptions {
    public var isHidden: Bool?, reservedLayoutWidth: LayoutDimension?, tintColor: UIColor?, backgroundColor: UIColor?
    public init(
      isHidden: Bool? = nil, reservedLayoutWidth: LayoutDimension? = nil, tintColor: UIColor? = nil, backgroundColor: UIColor? = nil
    ) {
      (self.isHidden, self.reservedLayoutWidth) = (isHidden, reservedLayoutWidth)
      (self.tintColor, self.backgroundColor) = (tintColor, backgroundColor)
    }
  }
  public struct OutlineDisclosureOptions {
    public enum Style: InOrder, Hashable, Sendable {
      case automatic, header, cell
      static var inOrder: [Self] { [.automatic, .header, .cell] }
    }
    public var style: Style?, isHidden: Bool?, reservedLayoutWidth: LayoutDimension?, tintColor: UIColor?
    public init(
      style: Style? = nil, isHidden: Bool? = nil, reservedLayoutWidth: LayoutDimension? = nil, tintColor: UIColor? = nil
    ) {
      (self.style, self.isHidden) = (style, isHidden)
      (self.reservedLayoutWidth, self.tintColor) = (reservedLayoutWidth, tintColor)
    }
  }
  public struct LabelOptions {
    public var isHidden: Bool?, reservedLayoutWidth: LayoutDimension?, tintColor: UIColor?, font: UIFont?
    public var adjustsFontForContentSizeCategory: Bool?
    public init(
      isHidden: Bool? = nil, reservedLayoutWidth: LayoutDimension? = nil, tintColor: UIColor? = nil, font: UIFont? = nil,
      adjustsFontForContentSizeCategory: Bool? = nil
    ) {
      (self.isHidden, self.reservedLayoutWidth, self.tintColor) = (isHidden, reservedLayoutWidth, tintColor)
      (self.font, self.adjustsFontForContentSizeCategory) = (font, adjustsFontForContentSizeCategory)
    }
  }

  // ---- The accessories ----

  private init(
    _ object: __UICellAccessory, _ displayed: DisplayedState, _ isHidden: Bool?, _ reservedLayoutWidth: LayoutDimension?,
    _ tintColor: UIColor?
  ) {
    switch displayed {
    case .always: object.displayedState = .always
    case .whenEditing: object.displayedState = .whenEditing
    case .whenNotEditing: object.displayedState = .whenNotEditing
    }
    if let isHidden { object.isHidden = isHidden }
    if let reservedLayoutWidth { object.reservedLayoutWidth = reservedLayoutWidth.width }
    if let tintColor { object.tintColor = tintColor }
    self.object = object
  }

  public static func disclosureIndicator(
    displayed: DisplayedState = .always, options: DisclosureIndicatorOptions = DisclosureIndicatorOptions()
  ) -> UICellAccessory {
    UICellAccessory(
      __UICellAccessoryDisclosureIndicator(), displayed, options.isHidden, options.reservedLayoutWidth, options.tintColor)
  }
  public static func detail(
    displayed: DisplayedState = .always, options: DetailOptions = DetailOptions(), actionHandler: ActionHandler? = nil
  ) -> UICellAccessory {
    let object = __UICellAccessoryDetail()
    object.actionHandler = actionHandler
    return UICellAccessory(object, displayed, options.isHidden, options.reservedLayoutWidth, options.tintColor)
  }
  public static func checkmark(
    displayed: DisplayedState = .always, options: CheckmarkOptions = CheckmarkOptions()
  ) -> UICellAccessory {
    UICellAccessory(__UICellAccessoryCheckmark(), displayed, options.isHidden, options.reservedLayoutWidth, options.tintColor)
  }
  public static func delete(
    displayed: DisplayedState = .whenEditing, options: DeleteOptions = DeleteOptions(), actionHandler: ActionHandler? = nil
  ) -> UICellAccessory {
    let object = __UICellAccessoryDelete()
    if let color = options.backgroundColor { object.backgroundColor = color }
    object.actionHandler = actionHandler
    return UICellAccessory(object, displayed, options.isHidden, options.reservedLayoutWidth, options.tintColor)
  }
  public static func insert(
    displayed: DisplayedState = .whenEditing, options: InsertOptions = InsertOptions(), actionHandler: ActionHandler? = nil
  ) -> UICellAccessory {
    let object = __UICellAccessoryInsert()
    if let color = options.backgroundColor { object.backgroundColor = color }
    object.actionHandler = actionHandler
    return UICellAccessory(object, displayed, options.isHidden, options.reservedLayoutWidth, options.tintColor)
  }
  public static func reorder(
    displayed: DisplayedState = .whenEditing, options: ReorderOptions = ReorderOptions()
  ) -> UICellAccessory {
    let object = __UICellAccessoryReorder()
    if let shows = options.showsVerticalSeparator { object.showsVerticalSeparator = shows }
    return UICellAccessory(object, displayed, options.isHidden, options.reservedLayoutWidth, options.tintColor)
  }
  public static func multiselect(
    displayed: DisplayedState = .whenEditing, options: MultiselectOptions = MultiselectOptions()
  ) -> UICellAccessory {
    let object = __UICellAccessoryMultiselect()
    if let color = options.backgroundColor { object.backgroundColor = color }
    return UICellAccessory(object, displayed, options.isHidden, options.reservedLayoutWidth, options.tintColor)
  }
  public static func outlineDisclosure(
    displayed: DisplayedState = .always, options: OutlineDisclosureOptions = OutlineDisclosureOptions(),
    actionHandler: ActionHandler? = nil
  ) -> UICellAccessory {
    let object = __UICellAccessoryOutlineDisclosure()
    if let style = options.style { object.style = __UICellAccessoryOutlineDisclosureStyle(rawValue: style.rawValue)! }
    object.actionHandler = actionHandler
    return UICellAccessory(object, displayed, options.isHidden, options.reservedLayoutWidth, options.tintColor)
  }
  public static func label(
    text: String, displayed: DisplayedState = .always, options: LabelOptions = LabelOptions()
  ) -> UICellAccessory {
    let object = __UICellAccessoryLabel(text: text)
    if let font = options.font { object.font = font }
    if let adjusts = options.adjustsFontForContentSizeCategory { object.adjustsFontForContentSizeCategory = adjusts }
    return UICellAccessory(object, displayed, options.isHidden, options.reservedLayoutWidth, options.tintColor)
  }

  public struct CustomViewConfiguration {
    public let customView: UIView
    public let placement: Placement
    public var isHidden: Bool
    public var reservedLayoutWidth: LayoutDimension
    public var tintColor: UIColor?
    public var maintainsFixedSize: Bool
    public init(
      customView: UIView, placement: Placement, isHidden: Bool? = nil, reservedLayoutWidth: LayoutDimension? = nil,
      tintColor: UIColor? = nil, maintainsFixedSize: Bool? = nil
    ) {
      (self.customView, self.placement, self.isHidden) = (customView, placement, isHidden ?? false)
      (self.reservedLayoutWidth, self.tintColor) = (reservedLayoutWidth ?? .actual, tintColor)
      self.maintainsFixedSize = maintainsFixedSize ?? false
    }
  }
  public static func customView(configuration: CustomViewConfiguration) -> UICellAccessory {
    let side: __UICellAccessoryPlacement, displayed: DisplayedState, position: Placement.Position
    switch configuration.placement {
    case .leading(let shown, let at): (side, displayed, position) = (.leading, shown, at)
    case .trailing(let shown, let at): (side, displayed, position) = (.trailing, shown, at)
    }
    let object = __UICellAccessoryCustomView(customView: configuration.customView, placement: side)
    object.maintainsFixedSize = configuration.maintainsFixedSize
    object.position = { position($0.map { UICellAccessory(object: $0) }) }
    return UICellAccessory(object, displayed, configuration.isHidden, configuration.reservedLayoutWidth, configuration.tintColor)
  }
}
