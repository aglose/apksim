import Foundation

/// What an app tells the one who listens to the screen: something is said, or the screen is another.
/// UNDOCUMENTED: where `post()` is declared; the documentation shows only its use.
public enum AccessibilityNotification {
  /// Something to be said.
  public struct Announcement {
    let text: NSAttributedString
    public init(_ announcement: String) { text = NSAttributedString(string: announcement) }
    public init(_ announcement: AttributedString) { text = NSAttributedString(announcement) }
    public init(_ announcement: NSAttributedString) { text = announcement }
    public func post() { _ApxAccessibilityPost(0, text) }
  }
  /// Some of the screen is another now; the element that is looked at next, or a text to be said.
  public struct LayoutChanged {
    let element: Any?
    public init(_ element: Any? = nil) { self.element = element }
    public func post() { _ApxAccessibilityPost(1, element) }
  }
  /// Most of the screen is another now.
  public struct ScreenChanged {
    let element: Any?
    public init(_ element: Any? = nil) { self.element = element }
    public func post() { _ApxAccessibilityPost(2, element) }
  }
  /// A page was scrolled, and how that is said.
  public struct PageScrolled {
    let text: NSAttributedString
    public init(_ announcement: String) { text = NSAttributedString(string: announcement) }
    public init(_ announcement: AttributedString) { text = NSAttributedString(announcement) }
    public init(_ announcement: NSAttributedString) { text = announcement }
    public func post() { _ApxAccessibilityPost(3, text) }
  }
}
