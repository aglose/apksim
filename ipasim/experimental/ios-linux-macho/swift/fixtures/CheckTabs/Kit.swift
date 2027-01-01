import UIKit

@available(iOS 18, *)
final class Kit: UITabBarController, UITabBarControllerDelegate, UITabBarController.Sidebar.Delegate {
  private var log = ""
  private func tell(_ s: String) { print("tabs: \(s)") }
  init() {
    super.init(nibName: nil, bundle: nil)
    delegate = self
    sidebar.delegate = self
    mode = .tabSidebar
    customizationIdentifier = "check"
    func leaf(_ n: String, _ image: String, _ id: String? = nil) -> UITab { UITab(title: n, image: UIImage(systemName: image), identifier: id ?? n.lowercased()) { _ in Page(n) } }
    let home = leaf("Home", "house"), inbox = leaf("Inbox", "tray"), search = UISearchTab { _ in
      let p = Page("Find")
      p.navigationItem.searchController = UISearchController(searchResultsController: nil)
      return UINavigationController(rootViewController: p)
    }
    home.preferredPlacement = .fixed
    inbox.badgeValue = "3"; inbox.subtitle = "New mail"
    #if compiler(>=6.2)
    if #available(iOS 26, *) { search.automaticallyActivatesSearch = true; tell("search opens") }
    #endif
    let kinds = ["Fruit", "Bread", "Milk"].map { leaf($0, "cart") }
    kinds[2].preferredPlacement = .optional; kinds[2].allowsHiding = true
    let shelf = UITabGroup(title: "Shelf", image: UIImage(systemName: "books.vertical"), identifier: "shelf", children: kinds) { _ in Page("Shelf") }
    shelf.allowsReordering = true
    shelf.managingNavigationController = UINavigationController()
    shelf.sidebarActions = [UIAction(title: "Add a kind", image: UIImage(systemName: "plus")) { [weak self] _ in self?.tell("add") }]
    let more = UITabGroup(title: "Rest", image: nil, identifier: "rest", children: [leaf("Old", "clock"), leaf("Older", "clock")])
    // Newer than what the app is made for, and than some SDKs that it is built with.
    if more.responds(to: NSSelectorFromString("setCollapsedByDefault:")) { more.setValue(true, forKey: "collapsedByDefault") }  // iOS 26.1
    tabs = [home, inbox, shelf, more, search]
    var c = UIListContentConfiguration.sidebarHeader(); c.text = "The shop"
    sidebar.headerContentConfiguration = c
    var f = UIListContentConfiguration.cell(); f.text = "All rights"
    sidebar.footerContentConfiguration = f
    let b = UILabel(); b.text = "Account"; b.textAlignment = .center
    sidebar.bottomBarView = b
  }
  required init?(coder: NSCoder) { fatalError() }

  func does(_ what: String) {
    switch what {
    case "state": tell("at \(selectedTab?.identifier ?? "none") index \(selectedIndex) side \(sidebar.isHidden ? "hidden" : "shown") \(sidebar.value(forKey: "isAvailable") as? Bool ?? false) made \(viewControllers?.count ?? -1)")
    case "guide":
      #if compiler(>=6.2)  // the SDK of iOS 26
      if #available(iOS 26, *) {
        let f = contentLayoutGuide
        view.layoutIfNeeded()
        return tell("guide \(Int(f.layoutFrame.minX)) \(Int(f.layoutFrame.minY)) \(Int(f.layoutFrame.width))")
      }
      #endif
      tell("guide none")
    case "bread": selectedTab = tab(forIdentifier: "bread")
    case "push": (tab(forIdentifier: "shelf") as? UITabGroup)?.managingNavigationController?.pushViewController(Page("Slice"), animated: false)
    case "pop": (tab(forIdentifier: "shelf") as? UITabGroup)?.managingNavigationController?.popViewController(animated: false)
    case "slide":  // away and back, both to be seen
      setTabBarHidden(true, animated: true)
      DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.setTabBarHidden(false, animated: true); self.tell("slid") }
    case "blink":  // the other way before the first one is over: it ends visible each time
      setTabBarHidden(true, animated: true)
      setTabBarHidden(false, animated: true)
      setTabBarHidden(true, animated: true)
      setTabBarHidden(false, animated: false)
      DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.tell("blinked \(self.isTabBarHidden) \(self.tabBar.alpha)") }
    case "hide": setTabBarHidden(true, animated: false)
    case "show": setTabBarHidden(false, animated: false)
    case "rename":
      let change: @convention(block) () -> Void = { self.tab(forIdentifier: "home")!.title = "House"; self.tab(forIdentifier: "inbox")!.badgeValue = nil }
      let batch = NSSelectorFromString("performBatchUpdates:")  // iOS 27
      if responds(to: batch) { perform(batch, with: change) } else { change() }
    case "numbers":
      func say(_ n: String, _ v: [Int]) { print("NUMBERS \(n) \(v.map(String.init).joined(separator: " "))") }
      say("UITabPlacement", [UITab.Placement.automatic, .default, .optional, .movable, .pinned, .fixed, .sidebarOnly].map(\.rawValue))
      say("UITabBarControllerMode", [UITabBarController.Mode.automatic, .tabBar, .tabSidebar].map(\.rawValue))
      say("UITabBarControllerSidebarLayout", [UITabBarController.Sidebar.Layout.automatic, .overlap, .tile].map(\.rawValue))
      say("UITabGroupSidebarAppearance", [UITabGroup.SidebarAppearance.automatic, .inline, .rootSection].map { Int($0.rawValue) })
      tell("numbers told")
    case "scroll": sidebar.scroll(to: .footer, animated: false)
    default: tell("what is \(what)?")
    }
  }
  func tabBarController(_ c: UITabBarController, shouldSelectTab tab: UITab) -> Bool { tab.identifier != "older" }
  func tabBarController(_ c: UITabBarController, didSelectTab tab: UITab, previousTab: UITab?) { tell("picked \(tab.identifier) after \(previousTab?.identifier ?? "none")") }
  func tabBarControllerWillBeginEditing(_ c: UITabBarController) { tell("editing") }
  func tabBarControllerDidEndEditing(_ c: UITabBarController) { tell("edited") }
  func tabBarController(_ c: UITabBarController, visibilityDidChangeFor tabs: [UITab]) { tell("visibility \(tabs.map { "\($0.identifier) \($0.isHidden)" })") }
  func tabBarController(_ c: UITabBarController, displayOrderDidChangeFor group: UITabGroup) { tell("order \(group.displayOrderIdentifiers)") }
  func tabBarController(_ c: UITabBarController, sidebarVisibilityWillChange s: UITabBarController.Sidebar, animator: any UITabBarController.Sidebar.Animating) {
    animator.addCompletion { [weak self] in self?.tell("side \(s.isHidden ? "hidden" : "shown")") }
  }
  func tabBarController(_ c: UITabBarController, sidebar: UITabBarController.Sidebar, update item: UITabSidebarItem) {
    guard case .tab(let t) = item.content, t.identifier == "bread" else { return }
    var c = item.defaultContentConfiguration()
    c.secondaryText = item.configurationState.isSelected ? "warm" : "cold"
    item.contentConfiguration = c
  }
  func tabBarController(_ c: UITabBarController, sidebar: UITabBarController.Sidebar, contextMenuConfigurationFor tab: UITab) -> UIContextMenuConfiguration? {
    UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in UIMenu(children: [UIAction(title: "Eat \(tab.title)") { [weak self] _ in self?.tell("eat \(tab.identifier)") }]) }
  }
  func tabBarController(_ c: UITabBarController, sidebar: UITabBarController.Sidebar, trailingSwipeActionsConfigurationFor tab: UITab) -> UISwipeActionsConfiguration? {
    UISwipeActionsConfiguration(actions: [UIContextualAction(style: .destructive, title: "Drop") { [weak self] _, _, done in self?.tell("drop \(tab.identifier)"); done(true) }])
  }
}
