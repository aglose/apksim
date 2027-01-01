// What configurations and their states say of themselves: their properties, by name.
// UNDOCUMENTED: the texts, and which properties a mirror has. Here all public ones, and the text leaves out those that are nil.
import Foundation

/// Enumerations whose cases stand in the order of the numbers of UIKit's own type. Apps see no raw values of them.
protocol InOrder: Equatable { static var inOrder: [Self] { get } }
extension InOrder {
  var rawValue: Int { Self.inOrder.firstIndex(of: self)! }
  init?(rawValue: Int) {
    guard Self.inOrder.indices.contains(rawValue) else { return nil }
    self = Self.inOrder[rawValue]
  }
}

private func listing(of value: Any, _ mirror: Mirror) -> String {
  let parts = mirror.children.compactMap { child -> String? in
    let inner = Mirror(reflecting: child.value)
    if inner.displayStyle == .optional {
      guard let some = inner.children.first else { return nil }
      return "\(child.label ?? ""): \(some.value)"
    }
    return "\(child.label ?? ""): \(child.value)"
  }
  return "\(type(of: value))(\(parts.joined(separator: ", ")))"
}

extension UIViewConfigurationState: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
  public nonisolated var customMirror: Mirror {
    Mirror(self, children: [
      "traitCollection": traitCollection as Any,
      "isDisabled": isDisabled as Any,
      "isHighlighted": isHighlighted as Any,
      "isSelected": isSelected as Any,
      "isFocused": isFocused as Any,
      "isPinned": isPinned as Any,
    ], displayStyle: .struct)
  }
  public nonisolated var description: String { listing(of: self, customMirror) }
  public nonisolated var debugDescription: String { description }
}

extension UICellConfigurationState: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
  public nonisolated var customMirror: Mirror {
    Mirror(self, children: [
      "traitCollection": traitCollection as Any,
      "isDisabled": isDisabled as Any,
      "isHighlighted": isHighlighted as Any,
      "isSelected": isSelected as Any,
      "isFocused": isFocused as Any,
      "isPinned": isPinned as Any,
      "isEditing": isEditing as Any,
      "isExpanded": isExpanded as Any,
      "isSwiped": isSwiped as Any,
      "isReordering": isReordering as Any,
    ], displayStyle: .struct)
  }
  public nonisolated var description: String { listing(of: self, customMirror) }
  public nonisolated var debugDescription: String { description }
}

extension UIContentUnavailableConfigurationState: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
  public nonisolated var customMirror: Mirror {
    Mirror(self, children: [
      "traitCollection": traitCollection as Any,
      "searchText": searchText as Any,
    ], displayStyle: .struct)
  }
  public nonisolated var description: String { listing(of: self, customMirror) }
  public nonisolated var debugDescription: String { description }
}

extension UIBackgroundConfiguration: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
  public nonisolated var customMirror: Mirror {
    Mirror(self, children: [
      "customView": customView as Any,
      "cornerRadius": cornerRadius as Any,
      "backgroundInsets": backgroundInsets as Any,
      "backgroundColor": backgroundColor as Any,
      "backgroundColorTransformer": backgroundColorTransformer as Any,
      "visualEffect": visualEffect as Any,
      "image": image as Any,
      "strokeColor": strokeColor as Any,
      "strokeWidth": strokeWidth as Any,
      "strokeOutset": strokeOutset as Any,
    ], displayStyle: .struct)
  }
  public nonisolated var description: String { listing(of: self, customMirror) }
  public nonisolated var debugDescription: String { description }
}

extension UIListContentConfiguration: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
  public nonisolated var customMirror: Mirror {
    Mirror(self, children: [
      "image": image as Any,
      "imageProperties": imageProperties as Any,
      "text": text as Any,
      "attributedText": attributedText as Any,
      "textProperties": textProperties as Any,
      "secondaryText": secondaryText as Any,
      "secondaryAttributedText": secondaryAttributedText as Any,
      "secondaryTextProperties": secondaryTextProperties as Any,
      "axesPreservingSuperviewLayoutMargins": axesPreservingSuperviewLayoutMargins as Any,
      "directionalLayoutMargins": directionalLayoutMargins as Any,
      "prefersSideBySideTextAndSecondaryText": prefersSideBySideTextAndSecondaryText as Any,
      "imageToTextPadding": imageToTextPadding as Any,
      "textToSecondaryTextHorizontalPadding": textToSecondaryTextHorizontalPadding as Any,
      "textToSecondaryTextVerticalPadding": textToSecondaryTextVerticalPadding as Any,
    ], displayStyle: .struct)
  }
  public nonisolated var description: String { listing(of: self, customMirror) }
  public nonisolated var debugDescription: String { description }
}

extension UIListContentConfiguration.TextProperties: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
  public nonisolated var customMirror: Mirror {
    Mirror(self, children: [
      "font": font as Any,
      "color": color as Any,
      "colorTransformer": colorTransformer as Any,
      "alignment": alignment as Any,
      "lineBreakMode": lineBreakMode as Any,
      "numberOfLines": numberOfLines as Any,
      "adjustsFontSizeToFitWidth": adjustsFontSizeToFitWidth as Any,
      "minimumScaleFactor": minimumScaleFactor as Any,
      "allowsDefaultTighteningForTruncation": allowsDefaultTighteningForTruncation as Any,
      "adjustsFontForContentSizeCategory": adjustsFontForContentSizeCategory as Any,
      "showsExpansionTextWhenTruncated": showsExpansionTextWhenTruncated as Any,
      "transform": transform as Any,
    ], displayStyle: .struct)
  }
  public nonisolated var description: String { listing(of: self, customMirror) }
  public nonisolated var debugDescription: String { description }
}

extension UIListContentConfiguration.ImageProperties: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
  public nonisolated var customMirror: Mirror {
    Mirror(self, children: [
      "preferredSymbolConfiguration": preferredSymbolConfiguration as Any,
      "tintColor": tintColor as Any,
      "tintColorTransformer": tintColorTransformer as Any,
      "cornerRadius": cornerRadius as Any,
      "maximumSize": maximumSize as Any,
      "reservedLayoutSize": reservedLayoutSize as Any,
    ], displayStyle: .struct)
  }
  public nonisolated var description: String { listing(of: self, customMirror) }
  public nonisolated var debugDescription: String { description }
}

extension UIContentUnavailableConfiguration: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
  public nonisolated var customMirror: Mirror {
    Mirror(self, children: [
      "alignment": alignment as Any,
      "image": image as Any,
      "imageProperties": imageProperties as Any,
      "text": text as Any,
      "attributedText": attributedText as Any,
      "textProperties": textProperties as Any,
      "secondaryText": secondaryText as Any,
      "secondaryAttributedText": secondaryAttributedText as Any,
      "secondaryTextProperties": secondaryTextProperties as Any,
      "button": button as Any,
      "buttonProperties": buttonProperties as Any,
      "secondaryButton": secondaryButton as Any,
      "secondaryButtonProperties": secondaryButtonProperties as Any,
      "axesPreservingSuperviewLayoutMargins": axesPreservingSuperviewLayoutMargins as Any,
      "directionalLayoutMargins": directionalLayoutMargins as Any,
      "imageToTextPadding": imageToTextPadding as Any,
      "textToSecondaryTextPadding": textToSecondaryTextPadding as Any,
      "textToButtonPadding": textToButtonPadding as Any,
      "buttonToSecondaryButtonPadding": buttonToSecondaryButtonPadding as Any,
      "background": background as Any,
    ], displayStyle: .struct)
  }
  public nonisolated var description: String { listing(of: self, customMirror) }
  public nonisolated var debugDescription: String { description }
}

extension UIContentUnavailableConfiguration.TextProperties: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
  public nonisolated var customMirror: Mirror {
    Mirror(self, children: [
      "font": font as Any,
      "color": color as Any,
      "lineBreakMode": lineBreakMode as Any,
      "numberOfLines": numberOfLines as Any,
      "adjustsFontSizeToFitWidth": adjustsFontSizeToFitWidth as Any,
      "minimumScaleFactor": minimumScaleFactor as Any,
      "allowsDefaultTighteningForTruncation": allowsDefaultTighteningForTruncation as Any,
    ], displayStyle: .struct)
  }
  public nonisolated var description: String { listing(of: self, customMirror) }
  public nonisolated var debugDescription: String { description }
}

extension UIContentUnavailableConfiguration.ImageProperties: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
  public nonisolated var customMirror: Mirror {
    Mirror(self, children: [
      "preferredSymbolConfiguration": preferredSymbolConfiguration as Any,
      "tintColor": tintColor as Any,
      "cornerRadius": cornerRadius as Any,
      "maximumSize": maximumSize as Any,
      "accessibilityIgnoresInvertColors": accessibilityIgnoresInvertColors as Any,
    ], displayStyle: .struct)
  }
  public nonisolated var description: String { listing(of: self, customMirror) }
  public nonisolated var debugDescription: String { description }
}

extension UIContentUnavailableConfiguration.ButtonProperties: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
  public nonisolated var customMirror: Mirror {
    Mirror(self, children: [
      "primaryAction": primaryAction as Any,
      "menu": menu as Any,
      "isEnabled": isEnabled as Any,
    ], displayStyle: .struct)
  }
  public nonisolated var description: String { listing(of: self, customMirror) }
  public nonisolated var debugDescription: String { description }
}

extension UIListSeparatorConfiguration: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
  public nonisolated var customMirror: Mirror {
    Mirror(self, children: [
      "topSeparatorVisibility": topSeparatorVisibility as Any,
      "bottomSeparatorVisibility": bottomSeparatorVisibility as Any,
      "topSeparatorInsets": topSeparatorInsets as Any,
      "bottomSeparatorInsets": bottomSeparatorInsets as Any,
      "color": color as Any,
      "multipleSelectionColor": multipleSelectionColor as Any,
      "visualEffect": visualEffect as Any,
    ], displayStyle: .struct)
  }
  public nonisolated var description: String { listing(of: self, customMirror) }
  public nonisolated var debugDescription: String { description }
}
