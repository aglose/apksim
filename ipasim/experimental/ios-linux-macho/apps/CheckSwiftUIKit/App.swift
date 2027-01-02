// UIKit from Swift, through the names that Swift gives it: closures as actions, diffable data sources, cell registrations, menus,
// configurations, tasks that a view controller starts, asynchronous URLSession, loggers. check.py drives the screens; what needs no
// touch is asserted in Assertions.swift.
import UIKit
import os

let logger = Logger(subsystem: "dev.apksim.CheckSwiftUIKit", category: "app")

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
  var window: UIWindow?
  let menu = MenuController(style: .insetGrouped)

  func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
    let window = UIWindow(frame: UIScreen.main.bounds)
    window.rootViewController = UINavigationController(rootViewController: menu)
    window.makeKeyAndVisible()
    self.window = window
    logger.info("launched with \(options?.count ?? 0) options, bounds \(window.bounds.width, format: .fixed(precision: 1))")
    return true
  }

  func application(_ app: UIApplication, open url: URL, options: [UIApplication.OpenURLOptionsKey: Any] = [:]) -> Bool {
    let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
    menu.server = items?.first { $0.name == "server" }?.value.flatMap { URL(string: $0) }
    return menu.server != nil
  }
}

/// A list of the screens, itself a diffable data source over an enumeration.
final class MenuController: UITableViewController {
  enum Screen: String, CaseIterable, Hashable {
    case actions = "Actions", table = "Table", grid = "Grid", network = "Network", assertions = "Assertions"
  }
  var server: URL?
  private lazy var source = UITableViewDiffableDataSource<Int, Screen>(tableView: tableView) { table, path, screen in
    let cell = table.dequeueReusableCell(withIdentifier: "screen", for: path)
    var content = cell.defaultContentConfiguration()
    content.text = screen.rawValue
    content.secondaryText = "screen \(path.row + 1)"
    cell.contentConfiguration = content
    return cell
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    title = "Swift"
    tableView.register(UITableViewCell.self, forCellReuseIdentifier: "screen")
    var snapshot = NSDiffableDataSourceSnapshot<Int, Screen>()
    snapshot.appendSections([0])
    snapshot.appendItems(Screen.allCases)
    source.apply(snapshot, animatingDifferences: false)
  }

  override func tableView(_ tableView: UITableView, didSelectRowAt path: IndexPath) {
    guard let screen = source.itemIdentifier(for: path) else { return }
    let next: UIViewController
    switch screen {
    case .actions: next = ActionsController()
    case .table: next = TableController()
    case .grid: next = GridController()
    case .network: next = NetworkController(server: server)
    case .assertions: next = AssertionsController()
    }
    next.title = screen.rawValue
    navigationController?.pushViewController(next, animated: true)
  }
}

extension UIView {
  /// The views, below each other from the top.
  func stack(_ views: UIView...) {
    let stack = UIStackView(arrangedSubviews: views)
    stack.axis = .vertical
    stack.spacing = 12
    stack.alignment = .leading
    stack.translatesAutoresizingMaskIntoConstraints = false
    addSubview(stack)
    NSLayoutConstraint.activate([
      stack.topAnchor.constraint(equalTo: safeAreaLayoutGuide.topAnchor, constant: 12),
      stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
      stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -16),
    ])
  }
}

/// UIAction, menus, button configurations, gesture recognizers, alerts, timers and tasks.
final class ActionsController: UIViewController {
  private let status = UILabel(), loaded = UILabel()
  private var count = 0 { didSet { status.text = "Count \(count)" } }
  private var loading: Task<Void, Never>?

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .systemBackground
    status.text = "Count 0"
    loaded.text = "Loading"

    let add = UIButton(type: .system, primaryAction: UIAction(title: "Add") { [weak self] action in
      self?.count += 1
      precondition(action.sender is UIButton)
    })
    var configuration = UIButton.Configuration.filled()
    configuration.title = "Ten"
    configuration.subtitle = "at once"
    configuration.cornerStyle = .capsule
    let ten = UIButton(configuration: configuration, primaryAction: nil)
    ten.addAction(UIAction { [unowned self] _ in count += 10 }, for: .touchUpInside)

    let options = UIButton(type: .system)
    options.setTitle("Options", for: .normal)
    options.showsMenuAsPrimaryAction = true
    options.menu = UIMenu(title: "", children: [
      UIAction(title: "Reset", image: UIImage(systemName: "arrow.counterclockwise")) { [weak self] _ in self?.count = 0 },
      UIAction(title: "Ask", attributes: .destructive) { [weak self] _ in self?.ask() },
    ])

    let toggle = UISwitch()
    toggle.addAction(UIAction { [weak self] in self?.status.text = ($0.sender as! UISwitch).isOn ? "On" : "Off" }, for: .valueChanged)
    toggle.accessibilityLabel = "Toggle"
    let field = UITextField()
    field.placeholder = "Name"
    field.borderStyle = .roundedRect
    field.addTarget(self, action: #selector(edited(_:)), for: .editingChanged)
    view.stack(status, loaded, add, ten, options, toggle, field)

    // Started on the main actor, on which it goes on after each wait.
    loading = Task {
      let words = await withTaskGroup(of: (Int, String).self) { group in
        for (i, w) in ["loaded", "in", "a", "group"].enumerated() {
          group.addTask { try? await Task.sleep(nanoseconds: UInt64(4 - i) * 10_000_000); return (i, w) }
        }
        return await group.reduce(into: [String](repeating: "", count: 4)) { $0[$1.0] = $1.1 }
      }
      dispatchPrecondition(condition: .onQueue(.main))
      loaded.text = words.joined(separator: " ").capitalized
      logger.debug("\(words.count, privacy: .public) words")
    }
  }

  override func viewWillDisappear(_ animated: Bool) {
    super.viewWillDisappear(animated)
    loading?.cancel()
  }

  @objc private func edited(_ field: UITextField) { status.text = "Hello \(field.text ?? "")" }

  private func ask() {
    let alert = UIAlertController(title: "Sure?", message: nil, preferredStyle: .alert)
    alert.addAction(UIAlertAction(title: "Yes", style: .destructive) { [weak self] _ in
      DispatchQueue.global(qos: .userInitiated).async {
        let sum = (1...100).reduce(0, +)
        DispatchQueue.main.async { self?.count = sum }
      }
    })
    alert.addAction(UIAlertAction(title: "No", style: .cancel))
    present(alert, animated: true)
  }
}

struct City: Hashable, Identifiable {
  let id: Int
  var name: String
  var visited = false
}

/// A table whose rows are values: sections with titles, moves, deletions by a swipe, changes of one row.
final class TableController: UIViewController, UITableViewDelegate {
  enum Section: String, CaseIterable { case planned = "Planned", visited = "Visited" }
  final class Source: UITableViewDiffableDataSource<Section, City.ID> {
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? { sectionIdentifier(for: section)?.rawValue }
    override func tableView(_ tableView: UITableView, canEditRowAt indexPath: IndexPath) -> Bool { true }
  }
  private let table = UITableView(frame: .zero, style: .grouped)
  private var cities = [City(id: 1, name: "Lima"), City(id: 2, name: "Oslo"), City(id: 3, name: "Pune"), City(id: 4, name: "Quito", visited: true)]
  private var nextCityID: City.ID = 5
  private var source: Source!

  override func viewDidLoad() {
    super.viewDidLoad()
    table.frame = view.bounds
    table.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    table.delegate = self
    view.addSubview(table)
    table.register(UITableViewCell.self, forCellReuseIdentifier: "city")
    source = Source(tableView: table) { [unowned self] table, path, id in
      let cell = table.dequeueReusableCell(withIdentifier: "city", for: path)
      var content = UIListContentConfiguration.subtitleCell()
      let city = cities.first { $0.id == id }!
      content.text = city.name
      content.secondaryText = city.visited ? "been there" : "not yet"
      cell.contentConfiguration = content
      cell.accessoryType = city.visited ? .checkmark : .none
      return cell
    }
    navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .add, primaryAction: UIAction { [unowned self] _ in
      cities.insert(City(id: nextCityID, name: "Rome"), at: 0)
      nextCityID += 1
      update()
    })
    update()
  }

  private func update(reconfigure: [City.ID] = []) {
    var snapshot = NSDiffableDataSourceSnapshot<Section, City.ID>()
    snapshot.appendSections(Section.allCases)
    snapshot.appendItems(cities.filter { !$0.visited }.map(\.id), toSection: .planned)
    snapshot.appendItems(cities.filter(\.visited).map(\.id), toSection: .visited)
    snapshot.reconfigureItems(reconfigure)
    source.apply(snapshot, animatingDifferences: true) { [weak self] in
      guard let self else { return }
      title = "\(source.snapshot().numberOfItems) cities"
    }
  }

  func tableView(_ tableView: UITableView, didSelectRowAt path: IndexPath) {
    tableView.deselectRow(at: path, animated: true)
    guard let id = source.itemIdentifier(for: path), let i = cities.firstIndex(where: { $0.id == id }) else { return }
    cities[i].visited.toggle()
    update(reconfigure: [id])
  }

  func tableView(_ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt path: IndexPath) -> UISwipeActionsConfiguration? {
    let remove = UIContextualAction(style: .destructive, title: "Remove") { [unowned self] _, _, done in
      let id = source.itemIdentifier(for: path)
      cities.removeAll { $0.id == id }
      update()
      done(true)
    }
    return UISwipeActionsConfiguration(actions: [remove])
  }
}

/// A collection view with registrations and a compositional layout.
final class GridController: UIViewController, UICollectionViewDelegate {
  private var source: UICollectionViewDiffableDataSource<Int, Int>!
  private let chosen = UILabel()

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .systemBackground
    let layout = UICollectionViewCompositionalLayout { _, _ in
      let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .fractionalWidth(1 / 3), heightDimension: .fractionalHeight(1)))
      item.contentInsets = .init(top: 4, leading: 4, bottom: 4, trailing: 4)
      let group = NSCollectionLayoutGroup.horizontal(layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .absolute(80)), subitems: [item])
      return NSCollectionLayoutSection(group: group)
    }
    let grid = UICollectionView(frame: view.bounds.inset(by: UIEdgeInsets(top: 0, left: 0, bottom: 100, right: 0)), collectionViewLayout: layout)
    grid.delegate = self
    view.addSubview(grid)
    chosen.text = "Nothing chosen"
    chosen.frame = CGRect(x: 16, y: view.bounds.height - 90, width: 300, height: 30)
    view.addSubview(chosen)
    let registration = UICollectionView.CellRegistration<UICollectionViewCell, Int> { cell, path, number in
      var content = UIListContentConfiguration.cell()
      content.text = "№\(number)"
      cell.contentConfiguration = content
      cell.backgroundConfiguration = .listGroupedCell()
    }
    source = UICollectionViewDiffableDataSource(collectionView: grid) { grid, path, number in
      grid.dequeueConfiguredReusableCell(using: registration, for: path, item: number)
    }
    var snapshot = NSDiffableDataSourceSectionSnapshot<Int>()
    snapshot.append(Array(1...7))
    source.apply(snapshot, to: 0, animatingDifferences: false)
  }

  func collectionView(_ collectionView: UICollectionView, didSelectItemAt path: IndexPath) {
    chosen.text = "Chose \(source.itemIdentifier(for: path)!)"
  }
}

/// What a request of the asynchronous URLSession gives, decoded, on the main actor.
final class NetworkController: UIViewController {
  struct Answer: Codable, Equatable { var name: String, tags: [String], at: Date? }
  enum Failure: LocalizedError {
    case status(Int)
    var errorDescription: String? { if case .status(let code) = self { return "The server said \(code)" } else { return nil } }
  }
  private let server: URL?
  private let label = UILabel()

  init(server: URL?) { self.server = server; super.init(nibName: nil, bundle: nil) }
  required init?(coder: NSCoder) { fatalError() }

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .systemBackground
    label.numberOfLines = 0
    view.stack(label)
    Task {
      do {
        let (first, second) = try await (load("one"), load("two"))
        label.text = "\(first.name): \(first.tags.joined(separator: ","))"
        logger.log("got \(second.name, privacy: .public)")
        _ = try await load("missing")
      } catch {
        label.text = [label.text, second(error)].compactMap { $0 }.joined(separator: " | ")
      }
      await refused()
    }
  }
  private func second(_ error: Error) -> String { error.localizedDescription }

  private nonisolated func load(_ path: String) async throws -> Answer {
    guard let server else { throw URLError(.badURL) }
    var request = URLRequest(url: server.appendingPathComponent(path))
    request.httpMethod = "POST"
    request.httpBody = try JSONEncoder().encode(Answer(name: path, tags: ["x"], at: nil))
    let (data, response) = try await URLSession.shared.data(for: request)
    guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { throw Failure.status((response as! HTTPURLResponse).statusCode) }
    return try JSONDecoder().decode(Answer.self, from: data)
  }

  private func refused() async {
    do { _ = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:9/")!) } catch let error as URLError {
      label.text! += " | \(error.code == .cannotConnectToHost)"
    } catch { label.text! += " | \(error)" }
  }
}
