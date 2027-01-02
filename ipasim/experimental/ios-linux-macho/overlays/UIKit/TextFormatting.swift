// UITextFormattingViewController in Swift: the change as an enumeration, the text's look and a style as values, and the delegate.
import Foundation
import UIKit

extension UITextFormattingViewController {
  public enum ChangeValue {
    case undefined, increaseFontSize, decreaseFontSize, increaseIndentation, decreaseIndentation
    case bold(Bool), italic(Bool), underline(Bool), strikethrough(Bool)
    case font(UIFont), fontSize(Double), lineHeightPointSize(Double), textColor(UIColor)
    case textAlignment(TextAlignment), textList(TextList?), highlight(Highlight?), formattingStyle(String)

    init(_ c: __UITextFormattingViewControllerChangeValue) {
      let number = c.numberValue?.doubleValue ?? 0
      switch c.changeType {
      case .setBold: self = .bold(true)
      case .removeBold: self = .bold(false)
      case .setItalic: self = .italic(true)
      case .removeItalic: self = .italic(false)
      case .setUnderline: self = .underline(true)
      case .removeUnderline: self = .underline(false)
      case .setStrikethrough: self = .strikethrough(true)
      case .removeStrikethrough: self = .strikethrough(false)
      case .increaseFontSize: self = .increaseFontSize
      case .decreaseFontSize: self = .decreaseFontSize
      case .increaseIndentation: self = .increaseIndentation
      case .decreaseIndentation: self = .decreaseIndentation
      case .fontSize: self = .fontSize(number)
      case .lineHeightPointSize: self = .lineHeightPointSize(number)
      case .textList: self = .textList(c.textList)
      case .highlight: self = .highlight(c.highlight)
      case .font: self = c.font.map { .font($0) } ?? .undefined
      case .textColor: self = c.color.map { .textColor($0) } ?? .undefined
      case .formattingStyle: self = c.formattingStyleKey.map { .formattingStyle($0) } ?? .undefined
      case .textAlignment:
        switch c.textAlignment {
        case .left: self = .textAlignment(.left)
        case .center: self = .textAlignment(.center)
        case .right: self = .textAlignment(.right)
        case .justified: self = .textAlignment(.justified)
        default: self = .textAlignment(.natural)
        }
      default: self = .undefined
      }
    }
  }

  public struct FormattingDescriptor {
    public var fonts: [UIFont] = [], textColors: [UIColor] = [], lineHeight: Double?
    public var underlinePresent = false, strikethroughPresent = false
    public var textAlignments: Set<TextAlignment> = [], textLists: Set<TextList> = [], highlights: Set<Highlight> = []
    public var formattingStyleKey: String?
    public init() {}
    public init(string: NSAttributedString, range: NSRange) { self.init(__UITextFormattingViewControllerFormattingDescriptor(string: string, range: range)) }
    public init(string: AttributedString) { let s = NSAttributedString(string); self.init(string: s, range: NSRange(location: 0, length: s.length)) }
    public init(attributes: AttributeContainer) { self.init(attributes: Dictionary(attributes)) }
    public init(attributes: [NSAttributedString.Key: Any]) {
      self.init(__UITextFormattingViewControllerFormattingDescriptor(attributes: Dictionary(uniqueKeysWithValues: attributes.map { ($0.key.rawValue, $0.value) })))
    }
    init(_ d: __UITextFormattingViewControllerFormattingDescriptor) {
      fonts = d.fonts ?? []; textColors = d.textColors ?? []; lineHeight = d.lineHeight > 0 ? Double(d.lineHeight) : nil
      underlinePresent = d.underlinePresent; strikethroughPresent = d.strikethroughPresent
      textAlignments = Set(d.textAlignments.map { TextAlignment(rawValue: $0) }); textLists = Set(d.textLists.map { TextList(rawValue: $0) })
      highlights = Set(d.highlights.map { Highlight(rawValue: $0) }); formattingStyleKey = d.formattingStyleKey
    }
    var object: __UITextFormattingViewControllerFormattingDescriptor {
      let d = __UITextFormattingViewControllerFormattingDescriptor()
      d.fonts = fonts.isEmpty ? nil : fonts; d.textColors = textColors.isEmpty ? nil : textColors; d.lineHeight = CGFloat(lineHeight ?? 0)
      d.underlinePresent = underlinePresent; d.strikethroughPresent = strikethroughPresent
      d.textAlignments = Set(textAlignments.map(\.rawValue)); d.textLists = Set(textLists.map(\.rawValue))
      d.highlights = Set(highlights.map(\.rawValue)); d.formattingStyleKey = formattingStyleKey
      return d
    }
  }

  @available(iOS 16, *) public struct FormattingStyle {
    public let styleKey: String, title: LocalizedStringResource, attributes: AttributeContainer
    public init(styleKey: String, title: LocalizedStringResource, attributes: AttributeContainer) { self.styleKey = styleKey; self.title = title; self.attributes = attributes }
    public init(styleKey: String, title: LocalizedStringResource, attributes: [NSAttributedString.Key: Any]) {
      self.init(styleKey: styleKey, title: title, attributes: AttributeContainer(attributes))
    }
  }

  @MainActor public protocol Delegate: AnyObject {
    func textFormattingViewController(_ viewController: UITextFormattingViewController, didChangeValue changeValue: ChangeValue)
    func textFormattingViewController(_ viewController: UITextFormattingViewController, shouldPresentColorPicker colorPicker: UIColorPickerViewController) -> Bool
    func textFormattingViewController(_ viewController: UITextFormattingViewController, shouldPresentFontPicker fontPicker: UIFontPickerViewController) -> Bool
    func textFormattingDidFinish(_ viewController: UITextFormattingViewController)
  }

  @preconcurrency public weak var delegate: (any Delegate)? {
    get { (__delegate as? Teller)?.delegate }
    set {
      let teller = newValue.map { Teller($0) }
      objc_setAssociatedObject(self, &tellerKey, teller, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)  // the controller holds its own delegate weakly
      __delegate = teller
    }
  }
  @preconcurrency public var formattingDescriptor: FormattingDescriptor? {
    get { __formattingDescriptor.map { FormattingDescriptor($0) } }
    set { __formattingDescriptor = newValue?.object }
  }
}

extension UITextFormattingViewController.Delegate {
  public func textFormattingViewController(_ viewController: UITextFormattingViewController, shouldPresentColorPicker colorPicker: UIColorPickerViewController) -> Bool { true }
  public func textFormattingViewController(_ viewController: UITextFormattingViewController, shouldPresentFontPicker fontPicker: UIFontPickerViewController) -> Bool { true }
  public func textFormattingDidFinish(_ viewController: UITextFormattingViewController) {}
}

extension UITextFormattingViewController.Configuration {
  @available(iOS 16, *) public var formattingStyles: [UITextFormattingViewController.FormattingStyle]? {
    get {
      __formattingStyles?.map { s in
        .init(styleKey: s.styleKey, title: LocalizedStringResource(stringLiteral: s.title),
              attributes: Dictionary(uniqueKeysWithValues: s.attributes.map { (NSAttributedString.Key(rawValue: $0.key), $0.value) }))
      }
    }
    set {
      __formattingStyles = newValue?.map { s in
        __UITextFormattingViewControllerFormattingStyle(styleKey: s.styleKey, title: String(localized: s.title),
          attributes: Dictionary(uniqueKeysWithValues: Dictionary(s.attributes).map { ($0.key.rawValue, $0.value) }))
      }
    }
  }
}

nonisolated(unsafe) private var tellerKey: UInt8 = 0
/// Hands what the page says to the app's delegate.
@MainActor private final class Teller: NSObject, __UITextFormattingViewControllerDelegate {
  weak var delegate: (any UITextFormattingViewController.Delegate)?
  init(_ d: any UITextFormattingViewController.Delegate) { delegate = d }
  func textFormattingViewController(_ viewController: UITextFormattingViewController, didChangeValue changeValue: __UITextFormattingViewControllerChangeValue) {
    delegate?.textFormattingViewController(viewController, didChangeValue: UITextFormattingViewController.ChangeValue(changeValue))
  }
  func textFormattingViewController(_ viewController: UITextFormattingViewController, shouldPresentColorPicker colorPicker: UIColorPickerViewController) -> Bool {
    delegate?.textFormattingViewController(viewController, shouldPresentColorPicker: colorPicker) ?? true
  }
  func textFormattingViewController(_ viewController: UITextFormattingViewController, shouldPresentFontPicker fontPicker: UIFontPickerViewController) -> Bool {
    delegate?.textFormattingViewController(viewController, shouldPresentFontPicker: fontPicker) ?? true
  }
  func textFormattingDidFinish(_ viewController: UITextFormattingViewController) { delegate?.textFormattingDidFinish(viewController) }
}
