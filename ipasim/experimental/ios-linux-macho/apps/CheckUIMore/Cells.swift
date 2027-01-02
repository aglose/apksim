// SwiftUI in cells of UIKit, and its colors as UIKit's.
import SwiftUI
import UIKit

struct Growing: View {
  let number: Int
  @State private var isOpen = false
  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Button("row \(number)") { isOpen.toggle() }
      if isOpen { Text("more of \(number)").frame(height: 100) }
    }
  }
}
struct Table: UIViewControllerRepresentable {
  final class List: UITableViewController {
    private var marks = 0
    override func viewDidLoad() {
      super.viewDidLoad()
      tableView.register(UITableViewCell.self, forCellReuseIdentifier: "cell")
      let named = UIColor(Color.red), half = UIColor(Color.blue.opacity(0.5)), scheme = UIColor(Color(UIColor { $0.userInterfaceStyle == .dark ? .white : .black }))
      var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
      named.getRed(&r, green: &g, blue: &b, alpha: &a)
      print("red \(r > 0.8 && b < 0.5 && a == 1)")
      half.getRed(&r, green: &g, blue: &b, alpha: &a)
      print("half blue \(b > 0.8 && a == 0.5)")
      let light = scheme.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light)), dark = scheme.resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark))
      light.getWhite(&r, alpha: &a); dark.getWhite(&g, alpha: &a)
      print("by scheme \(r) \(g)")
    }
    override func tableView(_ t: UITableView, numberOfRowsInSection s: Int) -> Int { 5 }
    override func tableView(_ t: UITableView, cellForRowAt p: IndexPath) -> UITableViewCell {
      let c = t.dequeueReusableCell(withIdentifier: "cell", for: p)
      switch p.row {
      case 0, 1: c.contentConfiguration = UIHostingConfiguration { Growing(number: p.row) }.margins(.vertical, 5)
      case 2: c.contentConfiguration = UIHostingConfiguration { Text("tall").frame(height: 80) }.margins(.all, 0).background(Color.green)
      case 3: c.contentConfiguration = UIHostingConfiguration { Text("least").font(.caption2) }.margins(.all, 0).minSize(height: 70).background { Color.yellow }
      default: c.contentConfiguration = UIHostingConfiguration { HStack { Text("marks \(marks)"); Spacer(); Text("end") } }
      }
      return c
    }
    override func tableView(_ t: UITableView, didSelectRowAt p: IndexPath) {
      print("selected \(p.row)")
      marks += 1
      t.reconfigureRows(at: [IndexPath(row: 4, section: 0)])
    }
  }
  func makeUIViewController(context: Context) -> List { List() }
  func updateUIViewController(_ c: List, context: Context) {}
}

struct Collection: UIViewControllerRepresentable {
  final class Grid: UICollectionViewController {
    init() {
      let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(30))
      super.init(collectionViewLayout: UICollectionViewCompositionalLayout(section: NSCollectionLayoutSection(group: .vertical(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)]))))
    }
    required init?(coder: NSCoder) { fatalError() }
    private let cell = UICollectionView.CellRegistration<UICollectionViewCell, Int> { c, _, n in
      c.contentConfiguration = UIHostingConfiguration { Growing(number: n) }.margins(.all, 20)
    }
    override func collectionView(_ v: UICollectionView, numberOfItemsInSection s: Int) -> Int { 3 }
    override func collectionView(_ v: UICollectionView, cellForItemAt p: IndexPath) -> UICollectionViewCell { v.dequeueConfiguredReusableCell(using: cell, for: p, item: p.item) }
  }
  func makeUIViewController(context: Context) -> Grid { Grid() }
  func updateUIViewController(_ c: Grid, context: Context) {}
}
