// Trails: a list of walks whose tips come one by one, as TipKit's documentation tells apps to do it.
import SwiftUI
import TipKit

struct FavoriteTip: Tip {
  var title: Text { Text("Save as a favorite") }
  var message: Text? { Text("Your favorite trails are always at the top of the list.") }
  var image: Image? { Image(systemName: "star") }
  var actions: [Action] {
    Action(id: "learn", title: "Learn more")
    Action(id: "settings", title: "Open settings") { Trails.said = " settings" }
  }
}

struct FilterTip: Tip {
  static let opened = Event(id: "opened")
  static let signedIn = Tips.Parameter(FilterTip.self, "signedIn", false)
  var title: Text { Text("Filter the trails") }
  var message: Text? { Text("Show only those that are open.") }
  // #Rule and @Parameter are macros of Xcode's: these are what they stand for here (Tips.swift).
  var rules: [Rule] {
    Rule(Self.opened) { $0.donations.donatedWithin(.week).count >= 3 }
    Rule(Self.signedIn) { $0 }
  }
}

struct NewsTip: Tip {
  let number: Int
  var id: String { "NewsTip-\(number)" }
  var title: Text { Text("News \(number)") }
  var options: [any TipOption] { MaxDisplayCount(2) }
}

struct FirstTip: Tip { var title: Text { Text("First of two") } }
struct SecondTip: Tip { var title: Text { Text("Second of two") } }

@main struct Trails: App {
  nonisolated(unsafe) static var said = ""
  init() { try? Tips.configure([.displayFrequency(.immediate), .datastoreLocation(.applicationDefault)]) }
  var body: some Scene {
    WindowGroup {
      TabView {
        Walks().tabItem { Label("Trails", systemImage: "map") }
        News().tabItem { Label("News", systemImage: "newspaper") }
        Pair().tabItem { Label("Pair", systemImage: "square.on.square") }
        Old().tabItem { Label("Old", systemImage: "clock") }
      }
    }
  }
}

struct Walks: View {
  @State private var status = ""
  @State private var did = "nothing"
  private let filter = FilterTip()
  var body: some View {
    NavigationStack {
      List {
        TipView(FavoriteTip(), arrowEdge: .bottom) { action in did = "\(action.id) \(action.index ?? -1)\(Trails.said)" }
          .listRowBackground(Color.clear)
        Text("Did \(did)")
        Text("Filter is \(status)")
        Button("Open a trail") { FilterTip.opened.sendDonation() }
        Button("Sign in") { FilterTip.signedIn.wrappedValue = true }
        Button("Only open ones") { filter.invalidate(reason: .actionPerformed) }.popoverTip(filter, arrowEdge: .top)
      }
      .navigationTitle("Trails")
      .task {
        for await now in filter.statusUpdates {
          switch now {
          case .pending: status = "pending"
          case .available: status = "available"
          case .invalidated(let reason): status = "over: \(reason)"
          }
        }
      }
    }
  }
}

struct News: View {
  @State private var number = 1
  var body: some View {
    VStack(spacing: 20) {
      TipView(NewsTip(number: number)).tipBackground(Color.yellow.opacity(0.3)).tipCornerRadius(4)
      Text("Number \(number)")
      Button("Next") { number += 1 }
    }
    .padding()
  }
}

struct Pair: View {
  @State private var tips = TipGroup(.ordered) {
    FirstTip()
    SecondTip()
  }
  var body: some View {
    VStack(spacing: 20) {
      TipView(tips.currentTip as? FirstTip)
      TipView(tips.currentTip as? SecondTip) { _ in }.tipViewStyle(Plain())
      Text(tips.currentTip == nil ? "No more" : "More")
      if tips.currentTip is SecondTip { Button("Enough") { SecondTip().invalidate(reason: .actionPerformed) } }
    }
    .padding()
  }
}

struct Plain: TipViewStyle {
  func makeBody(configuration: Configuration) -> some View {
    HStack { configuration.title; Text("in a style of ours") }.padding()
  }
}

// TipKit in UIKit.
struct Old: UIViewControllerRepresentable {
  func makeUIViewController(context: Context) -> OldController { OldController() }
  func updateUIViewController(_ controller: OldController, context: Context) {}
}

struct OldTip: Tip {
  var title: Text { Text("Hold to sort") }
  var image: Image? { Image(systemName: "hand.tap") }
}
struct OverTip: Tip { var title: Text { Text("Tap here for more") } }

final class OldController: UIViewController {
  private var watching: Task<Void, Never>?, over: Task<Void, Never>?
  private var card: TipUIView?, popover: TipUIPopoverViewController?
  private let stack = UIStackView(), button = UIButton(type: .system)

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .systemGroupedBackground
    stack.axis = .vertical
    stack.spacing = 16
    stack.translatesAutoresizingMaskIntoConstraints = false
    button.setTitle("More", for: .normal)
    button.addAction(UIAction { _ in OverTip().invalidate(reason: .actionPerformed) }, for: .touchUpInside)
    stack.addArrangedSubview(button)
    view.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.centerYAnchor.constraint(equalTo: view.centerYAnchor), stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
      stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
    ])
  }
  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    watching = watching ?? Task { @MainActor in
      for await shows in OldTip().shouldDisplayUpdates {
        if shows, card == nil {
          let card = TipUIView(OldTip())
          stack.insertArrangedSubview(card, at: 0)
          self.card = card
        } else if !shows {
          card?.removeFromSuperview()
          card = nil
        }
      }
    }
    over = over ?? Task { @MainActor in
      for await shows in OverTip().shouldDisplayUpdates {
        if shows, popover == nil {
          let popover = TipUIPopoverViewController(OverTip(), sourceItem: button)
          present(popover, animated: true)
          self.popover = popover
        } else if !shows {
          if presentedViewController === popover { popover?.dismiss(animated: true) }
          popover = nil
        }
      }
    }
  }
}
