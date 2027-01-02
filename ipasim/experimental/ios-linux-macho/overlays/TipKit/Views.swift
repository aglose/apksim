// https://developer.apple.com/documentation/tipkit/tipview
// How a tip looks: a card in the page, or a popover with an arrow to what it is about. The sizes are guesses (UNDOCUMENTED).
import SwiftUI
import UIKit

@_silgen_name("apx_gap") private func gap(_ what: UnsafePointer<CChar>)

// MARK: Styles

@MainActor @preconcurrency public protocol TipViewStyle {
  associatedtype Body: View
  typealias Configuration = TipViewStyleConfiguration
  @ViewBuilder @MainActor @preconcurrency func makeBody(configuration: Self.Configuration) -> Self.Body
}

public struct TipViewStyleConfiguration {
  public let tip: any Tip
  let act: @MainActor (Tips.Action) -> Void
  let look: Look
  @MainActor @preconcurrency public var title: Text? { tip.title }
  @MainActor @preconcurrency public var message: Text? { tip.message }
  @MainActor @preconcurrency public var image: Image? { tip.image }
  // Their handlers tell the view's too.
  @MainActor @preconcurrency public var actions: [Tips.Action] { tip.actions.enumerated().map { $1.at($0) } }
}

@MainActor @preconcurrency public struct MiniTipViewStyle: TipViewStyle {
  nonisolated public init() {}
  public func makeBody(configuration: Configuration) -> some View { TipCard(configuration: configuration) }
}
extension TipViewStyle where Self == MiniTipViewStyle {
  nonisolated public static var miniTip: MiniTipViewStyle { MiniTipViewStyle() }
}

struct Look {
  var background: AnyShapeStyle?, corner: CGFloat = 13, imageSize = CGSize(width: 32, height: 32), image: AnyShapeStyle?
  var style: (any TipViewStyle)?
}
private struct LookKey: EnvironmentKey {
  nonisolated(unsafe) static let defaultValue = Look()
}
extension EnvironmentValues {
  var tipLook: Look {
    get { self[LookKey.self] }
    set { self[LookKey.self] = newValue }
  }
}

extension View {
  nonisolated public func tipBackground<S: ShapeStyle>(_ style: S) -> some View { transformEnvironment(\.tipLook) { $0.background = AnyShapeStyle(style) } }
  nonisolated public func tipCornerRadius(_ cornerRadius: CGFloat, antialiased: Bool = true) -> some View { transformEnvironment(\.tipLook) { $0.corner = cornerRadius } }
  nonisolated public func tipImageSize(_ size: CGSize) -> some View { transformEnvironment(\.tipLook) { $0.imageSize = size } }
  nonisolated public func tipViewStyle(_ style: some TipViewStyle) -> some View { transformEnvironment(\.tipLook) { $0.style = style } }
  nonisolated public func tipImageStyle<S: ShapeStyle>(_ style: S) -> some View { transformEnvironment(\.tipLook) { $0.image = AnyShapeStyle(style) } }
  nonisolated public func tipImageStyle<S1: ShapeStyle, S2: ShapeStyle>(_ primary: S1, _ secondary: S2) -> some View { tipImageStyle(primary) }
  nonisolated public func tipImageStyle<S1: ShapeStyle, S2: ShapeStyle, S3: ShapeStyle>(_ primary: S1, _ secondary: S2, _ tertiary: S3) -> some View { tipImageStyle(primary) }
}

// MARK: The card

struct TipCard: View {
  let configuration: TipViewStyleConfiguration

  var body: some View {
    let actions = configuration.actions, look = configuration.look
    VStack(alignment: .leading, spacing: 0) {
      HStack(alignment: .top, spacing: 12) {
        if let image = configuration.image {
          image.resizable().scaledToFit().frame(width: look.imageSize.width, height: look.imageSize.height)
            .foregroundStyle(look.image ?? AnyShapeStyle(.tint))
        }
        VStack(alignment: .leading, spacing: 4) {
          configuration.title?.font(.headline)
          configuration.message?.font(.subheadline).foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        Spacer(minLength: 0)
        Button {
          configuration.tip.invalidate(reason: .tipClosed)
        } label: {
          Image(systemName: "xmark").font(.footnote.weight(.semibold)).foregroundStyle(.secondary).frame(width: 24, height: 24)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Close")
      }
      .padding(EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 10))
      ForEach(actions.indices, id: \.self) { index in
        Divider().padding(.leading, 16)
        Button {
          configuration.act(actions[index])
        } label: {
          HStack {
            actions[index].label()
            Spacer(minLength: 0)
          }
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.tint)
        .padding(EdgeInsets(top: 11, leading: 16, bottom: 11, trailing: 16))
      }
    }
  }
}

@MainActor private func styled(_ tip: any Tip, _ look: Look, _ action: @escaping @MainActor (Tips.Action) -> Void) -> AnyView {
  let configuration = TipViewStyleConfiguration(tip: tip, act: { one in
    one.handler()
    action(one)
  }, look: look)
  func make<S: TipViewStyle>(_ style: S) -> AnyView { AnyView(style.makeBody(configuration: configuration)) }
  let style: any TipViewStyle = look.style ?? MiniTipViewStyle()
  return make(style)
}

private struct Pointer: Shape {
  let edge: Edge
  func path(in rect: CGRect) -> Path {
    Path { p in
      switch edge {
      case .top: p.addLines([CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.midX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.maxY)])
      case .bottom: p.addLines([CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.midX, y: rect.maxY), CGPoint(x: rect.maxX, y: rect.minY)])
      case .leading: p.addLines([CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.minX, y: rect.midY), CGPoint(x: rect.maxX, y: rect.maxY)])
      case .trailing: p.addLines([CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.midY), CGPoint(x: rect.minX, y: rect.maxY)])
      }
      p.closeSubpath()
    }
  }
}

// Tells a view when the store has changed.
@MainActor final class TipWatch: ObservableObject {
  @Published var changes = 0
  private var id: UUID?
  init() {
    id = TipStore.shared.watch { [weak self] in
      DispatchQueue.main.async { MainActor.assumeIsolated { self?.changes += 1 } }
    }
  }
  deinit { if let id { TipStore.shared.unwatch(id) } }
}

// MARK: In the page

@MainActor @preconcurrency public struct TipView<Content: Tip>: View {
  private let tip: (any Tip)?, presented: Binding<Bool>?, edge: Edge?, action: @MainActor @Sendable (Tips.Action) -> Void
  @StateObject private var watch = TipWatch()
  @Environment(\.tipLook) private var look

  public init(_ tip: (any Tip)?, arrowEdge: Edge? = nil, action: @escaping @MainActor @Sendable (Tips.Action) -> Void = { _ in }) where Content == AnyTip {
    self.init(any: tip, nil, arrowEdge, action)
  }
  public init(_ tip: (any Tip)?, isPresented: Binding<Bool>? = nil, arrowEdge: Edge? = nil,
              action: @escaping @MainActor @Sendable (Tips.Action) -> Void = { _ in }) where Content == AnyTip {
    self.init(any: tip, isPresented, arrowEdge, action)
  }
  public init<AnchorID: Hashable & Sendable>(_ tip: (any Tip)?, isPresented: Binding<Bool>? = nil, arrowEdge: Edge? = nil, anchorID: AnchorID,
                                             action: @escaping @MainActor @Sendable (Tips.Action) -> Void = { _ in }) where Content == AnyTip {
    gap("TipKit: a tip's arrow points to the middle, not to its anchor")
    self.init(any: tip, isPresented, arrowEdge, action)
  }
  private init(any tip: (any Tip)?, _ presented: Binding<Bool>?, _ edge: Edge?, _ action: @escaping @MainActor @Sendable (Tips.Action) -> Void) {
    self.tip = tip
    self.presented = presented
    self.edge = edge
    self.action = action
  }

  public var body: some View {
    let _ = watch.changes
    if let tip, presented?.wrappedValue ?? true, TipStore.shared.mayShow(tip) {
      card(tip)
        .onAppear { TipStore.shared.appeared(tip) }
        .onDisappear { TipStore.shared.disappeared(tip.id) }
        .id(tip.id)
    }
  }

  @ViewBuilder private func card(_ tip: any Tip) -> some View {
    let fill = look.background ?? AnyShapeStyle(Color(uiColor: .secondarySystemGroupedBackground))
    let inside = styled(tip, look, action).background(fill, in: RoundedRectangle(cornerRadius: look.corner))
      .clipShape(RoundedRectangle(cornerRadius: look.corner)).accessibilityElement(children: .contain)
    switch edge {
    case .top: VStack(spacing: 0) { Pointer(edge: .top).fill(fill).frame(width: 22, height: 10); inside }
    case .bottom: VStack(spacing: 0) { inside; Pointer(edge: .bottom).fill(fill).frame(width: 22, height: 10) }
    case .leading: HStack(spacing: 0) { Pointer(edge: .leading).fill(fill).frame(width: 10, height: 22); inside }
    case .trailing: HStack(spacing: 0) { inside; Pointer(edge: .trailing).fill(fill).frame(width: 10, height: 22) }
    case nil: inside
    }
  }
}

// MARK: Over the page

// Closed without its button (a touch beside it) it stays away until its view comes back, and the tip is valid still (UNDOCUMENTED).
private struct TipPopover: ViewModifier {
  let tip: (any Tip)?, presented: Binding<Bool>?, anchor: PopoverAttachmentAnchor, edge: Edge?
  let action: @MainActor @Sendable (Tips.Action) -> Void
  @StateObject private var watch = TipWatch()
  @State private var away: String?
  @State private var here = false
  @Environment(\.tipLook) private var look

  func body(content: Content) -> some View {
    let _ = watch.changes
    let shows = here && tip != nil && (presented?.wrappedValue ?? true) && away != tip?.id && TipStore.shared.mayShow(tip!)
    let isShown = Binding<Bool>(get: { shows }, set: { on in
      if !on {
        away = tip?.id
        presented?.wrappedValue = false
      }
    })
    Group {
      if let edge { content.popover(isPresented: isShown, attachmentAnchor: anchor, arrowEdge: edge) { inside } }
      else { content.popover(isPresented: isShown, attachmentAnchor: anchor) { inside } }
    }
    .onAppear {
      away = nil
      here = true
    }
  }

  @ViewBuilder private var inside: some View {
    if let tip {
      styled(tip, look, action)
        .frame(width: 300)
        .background { if let fill = look.background { Rectangle().fill(fill) } }
        .presentationCompactAdaptation(.popover)
        .onAppear { TipStore.shared.appeared(tip) }
        .onDisappear { TipStore.shared.disappeared(tip.id) }
    }
  }
}

extension View {
  @preconcurrency nonisolated public func popoverTip(_ tip: (any Tip)?, arrowEdge: Edge? = nil,
                                                     action: @escaping @MainActor @Sendable (Tips.Action) -> Void = { _ in }) -> some View {
    modifier(TipPopover(tip: tip, presented: nil, anchor: .rect(.bounds), edge: arrowEdge, action: action))
  }
  @preconcurrency nonisolated public func popoverTip(_ tip: (any Tip)?, isPresented: Binding<Bool>? = nil, attachmentAnchor: PopoverAttachmentAnchor = .rect(.bounds),
                                                     arrowEdge: Edge? = nil, action: @escaping @MainActor @Sendable (Tips.Action) -> Void = { _ in }) -> some View {
    modifier(TipPopover(tip: tip, presented: isPresented, anchor: attachmentAnchor, edge: arrowEdge, action: action))
  }
  @preconcurrency nonisolated public func popoverTip(_ tip: (any Tip)?, isPresented: Binding<Bool>? = nil, attachmentAnchor: PopoverAttachmentAnchor = .rect(.bounds),
                                                     arrowEdges: Edge.Set, action: @escaping @MainActor @Sendable (Tips.Action) -> Void = { _ in }) -> some View {
    modifier(TipPopover(tip: tip, presented: isPresented, anchor: attachmentAnchor, edge: Edge.allCases.first { arrowEdges == Edge.Set($0) }, action: action))
  }
  nonisolated public func tipAnchor<AnchorID: Hashable & Sendable>(_ id: AnchorID) -> some View { self }
  // What is beside a tip's popover can be touched or not: the popover here decides.
  nonisolated public func tipBackgroundInteraction(_ interaction: PresentationBackgroundInteraction) -> some View { self }
}

// MARK: UIKit

@MainActor private struct Hosted: View {
  let tip: any Tip, look: Look, card: Bool, edge: Edge?, action: @MainActor @Sendable (Tips.Action) -> Void
  var body: some View {
    if card { TipView(tip, arrowEdge: edge, action: action).environment(\.tipLook, look) }
    else { styled(tip, look, action).frame(width: 300).background { if let fill = look.background { Rectangle().fill(fill) } } }
  }
}

@MainActor private final class Host {
  let view: UIView, controller: UIHostingController<AnyView>
  var tip: any Tip, edge: Edge?, action: @MainActor @Sendable (Tips.Action) -> Void
  var look = Look() { didSet { update() } }

  init(_ tip: any Tip, _ edge: Edge?, _ action: @escaping @MainActor @Sendable (Tips.Action) -> Void, in container: UIView) {
    self.tip = tip
    self.edge = edge
    self.action = action
    controller = UIHostingController(rootView: AnyView(EmptyView()))
    view = controller.view
    view.backgroundColor = .clear
    view.translatesAutoresizingMaskIntoConstraints = false
    container.addSubview(view)
    NSLayoutConstraint.activate([
      view.topAnchor.constraint(equalTo: container.topAnchor), view.bottomAnchor.constraint(equalTo: container.bottomAnchor),
      view.leadingAnchor.constraint(equalTo: container.leadingAnchor), view.trailingAnchor.constraint(equalTo: container.trailingAnchor),
    ])
    update()
  }
  func update() { controller.rootView = AnyView(Hosted(tip: tip, look: look, card: true, edge: edge, action: action)) }
}

@MainActor @objc @preconcurrency public final class TipUIView: UIView {
  private var host: Host!
  public init(_ tip: any Tip, arrowEdge: Edge? = nil, actionHandler: @escaping @MainActor @Sendable (Tips.Action) -> Void = { _ in }) {
    super.init(frame: .zero)
    host = Host(tip, arrowEdge, actionHandler, in: self)
  }
  required init?(coder: NSCoder) { fatalError("TipUIView has no init(coder:)") }

  public override var backgroundColor: UIColor? {
    get { super.backgroundColor }
    set { host?.look.background = newValue.map { AnyShapeStyle(Color(uiColor: $0)) } }
  }
  public var backgroundStyle: any ShapeStyle {
    get { host.look.background ?? AnyShapeStyle(.background) }
    set { host.look.background = AnyShapeStyle(newValue) }
  }
  public var cornerRadius: CGFloat { get { host.look.corner } set { host.look.corner = newValue } }
  public var imageSize: CGSize { get { host.look.imageSize } set { host.look.imageSize = newValue } }
  public var imageStyle: (any ShapeStyle)? { get { host.look.image } set { host.look.image = newValue.map { AnyShapeStyle($0) } } }
  public var viewStyle: any TipViewStyle { get { host.look.style ?? MiniTipViewStyle() } set { host.look.style = newValue } }
}

@MainActor @objc @preconcurrency public final class TipUICollectionViewCell: UICollectionViewCell {
  private var host: Host?
  private var look = Look() { didSet { host?.look = look } }
  public override init(frame: CGRect) { super.init(frame: frame) }
  public required init?(coder: NSCoder) { super.init(coder: coder) }

  @discardableResult public func configureTip(_ tip: any Tip, arrowEdge: Edge? = nil,
                                              actionHandler: @escaping @MainActor @Sendable (Tips.Action) -> Void = { _ in }) -> Self {
    host?.view.removeFromSuperview()
    host = Host(tip, arrowEdge, actionHandler, in: contentView)
    host!.look = look
    return self
  }
  public override var backgroundColor: UIColor? {
    get { super.backgroundColor }
    set { look.background = newValue.map { AnyShapeStyle(Color(uiColor: $0)) } }
  }
  public var backgroundStyle: any ShapeStyle { get { look.background ?? AnyShapeStyle(.background) } set { look.background = AnyShapeStyle(newValue) } }
  public var cornerRadius: CGFloat { get { look.corner } set { look.corner = newValue } }
  public var imageSize: CGSize { get { look.imageSize } set { look.imageSize = newValue } }
  public var imageStyle: (any ShapeStyle)? { get { look.image } set { look.image = newValue.map { AnyShapeStyle($0) } } }
  public var viewStyle: any TipViewStyle { get { look.style ?? MiniTipViewStyle() } set { look.style = newValue } }
}

@MainActor @objc @preconcurrency public final class TipUICollectionReusableView: UICollectionReusableView {
  private var host: Host?
  private var look = Look() { didSet { host?.look = look } }
  public override init(frame: CGRect) { super.init(frame: frame) }
  public required init?(coder: NSCoder) { super.init(coder: coder) }

  @discardableResult public func configureTip(_ tip: any Tip, arrowEdge: Edge? = nil,
                                              actionHandler: @escaping @MainActor @Sendable (Tips.Action) -> Void = { _ in }) -> Self {
    host?.view.removeFromSuperview()
    host = Host(tip, arrowEdge, actionHandler, in: self)
    host!.look = look
    return self
  }
  public var backgroundStyle: any ShapeStyle { get { look.background ?? AnyShapeStyle(.background) } set { look.background = AnyShapeStyle(newValue) } }
  public var cornerRadius: CGFloat { get { look.corner } set { look.corner = newValue } }
  public var imageSize: CGSize { get { look.imageSize } set { look.imageSize = newValue } }
  public var imageStyle: (any ShapeStyle)? { get { look.image } set { look.image = newValue.map { AnyShapeStyle($0) } } }
  public var viewStyle: any TipViewStyle { get { look.style ?? MiniTipViewStyle() } set { look.style = newValue } }
}

// The app presents it when the tip is to be shown, and dismisses it when it is not any more.
@MainActor @objc @preconcurrency public final class TipUIPopoverViewController: UIViewController {
  private var tip: (any Tip)?, action: @MainActor @Sendable (Tips.Action) -> Void = { _ in }
  private var look = Look() { didSet { update() } }
  private let inside = UIHostingController(rootView: AnyView(EmptyView()))
  private let adaptation = StaysPopover()

  private final class StaysPopover: NSObject, UIPopoverPresentationControllerDelegate {
    func adaptivePresentationStyle(for controller: UIPresentationController, traitCollection: UITraitCollection) -> UIModalPresentationStyle { .none }
  }

  public convenience init(_ tip: any Tip, sourceItem: any UIPopoverPresentationControllerSourceItem,
                          actionHandler: @escaping @MainActor @Sendable (Tips.Action) -> Void = { _ in }) {
    self.init(nibName: nil, bundle: nil)
    self.tip = tip
    action = actionHandler
    self.sourceItem = sourceItem
    update()
  }
  public override init(nibName nibNameOrNil: String?, bundle nibBundleOrNil: Bundle?) {
    super.init(nibName: nibNameOrNil, bundle: nibBundleOrNil)
    modalPresentationStyle = .popover
    popoverPresentationController?.delegate = adaptation
  }
  public required init?(coder: NSCoder) { super.init(coder: coder) }

  private func update() {
    guard let tip else { return }
    inside.rootView = AnyView(Hosted(tip: tip, look: look, card: false, edge: nil, action: action))
    preferredContentSize = inside.sizeThatFits(in: CGSize(width: 300, height: CGFloat.greatestFiniteMagnitude))
  }
  public override func viewDidLoad() {
    super.viewDidLoad()
    addChild(inside)
    inside.view.frame = view.bounds
    inside.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    inside.view.backgroundColor = .clear
    view.addSubview(inside.view)
    inside.didMove(toParent: self)
  }
  public override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    if let tip { TipStore.shared.appeared(tip) }
  }
  public override func viewDidDisappear(_ animated: Bool) {
    super.viewDidDisappear(animated)
    if let tip { TipStore.shared.disappeared(tip.id) }
  }

  public var backgroundColor: UIColor? {
    get { view.backgroundColor }
    set { view.backgroundColor = newValue }
  }
  public var backgroundStyle: any ShapeStyle { get { look.background ?? AnyShapeStyle(.background) } set { look.background = AnyShapeStyle(newValue) } }
  public var imageSize: CGSize { get { look.imageSize } set { look.imageSize = newValue } }
  public var imageStyle: (any ShapeStyle)? { get { look.image } set { look.image = newValue.map { AnyShapeStyle($0) } } }
  public var viewStyle: any TipViewStyle { get { look.style ?? MiniTipViewStyle() } set { look.style = newValue } }
  public var presentationDelegate: (any UIPopoverPresentationControllerDelegate)? {
    get { popoverPresentationController?.delegate }
    set { popoverPresentationController?.delegate = newValue ?? adaptation }
  }
  public var sourceItem: (any UIPopoverPresentationControllerSourceItem)? {
    get { popoverPresentationController?.sourceItem }
    set { popoverPresentationController?.sourceItem = newValue }
  }
}
