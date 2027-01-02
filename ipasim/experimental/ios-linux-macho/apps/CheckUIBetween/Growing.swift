// Views of UIKit's that say later that they want another size, without anything new in SwiftUI.
import SwiftUI
import UIKit

final class Grower: UIView {
  var height: CGFloat = 20 { didSet { invalidateIntrinsicContentSize() } }
  var restless = false
  override var intrinsicContentSize: CGSize { CGSize(width: 100, height: height) }
  override func layoutSubviews() {
    super.layoutSubviews()
    if restless { invalidateIntrinsicContentSize() }
  }
  static weak var one: Grower?, two: Grower?, three: Grower?
}
struct Growing: View {
  struct Plain: UIViewRepresentable {
    func makeUIView(context: Context) -> Grower { let v = Grower(); v.backgroundColor = .systemRed; Grower.one = v; return v }
    func updateUIView(_ v: Grower, context: Context) {}
  }
  struct Controlled: UIViewControllerRepresentable {
    final class Controller: UIViewController { override func loadView() { let v = Grower(); v.backgroundColor = .systemGreen; v.restless = true; Grower.two = v; view = v } }
    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ c: Controller, context: Context) {}
  }
  // Its own answer; to give it, it changes the view.
  struct Asked: UIViewRepresentable {
    func makeUIView(context: Context) -> Grower { let v = Grower(); v.backgroundColor = .systemBlue; Grower.three = v; return v }
    func updateUIView(_ v: Grower, context: Context) {}
    func sizeThatFits(_ p: ProposedViewSize, uiView: Grower, context: Context) -> CGSize? { uiView.invalidateIntrinsicContentSize(); return CGSize(width: 50, height: uiView.height * 2) }
  }
  var body: some View {
    VStack(spacing: 0) {
      Text("top")
      Plain().fixedSize()
      Text("under one")
      Controlled().fixedSize()
      Text("under two")
      Asked()
      Text("under three")
      Button("Grow one") { Grower.one?.height = 70 }
      Button("Grow two") { Grower.two?.height = 70 }
      Button("Grow three") { Grower.three?.height = 45 }
    }
  }
}
