// Content, background and button configurations, and registrations (iOS 14 and 15).
import UIKit

struct Mail: Hashable { var subject: String; var unread: Bool }

final class MailList: UIViewController {
  private var collectionView: UICollectionView!
  private var dataSource: UICollectionViewDiffableDataSource<Int, Mail>!

  override func viewDidLoad() {
    super.viewDidLoad()
    var list = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
    list.showsSeparators = true
    list.headerMode = .supplementary
    list.backgroundColor = .systemGroupedBackground
    list.trailingSwipeActionsConfigurationProvider = { indexPath in
      UISwipeActionsConfiguration(actions: [UIContextualAction(style: .normal, title: "\(indexPath.item)") { _, _, done in done(true) }])
    }
    collectionView = UICollectionView(frame: view.bounds, collectionViewLayout: UICollectionViewCompositionalLayout.list(using: list))

    let cell = UICollectionView.CellRegistration<UICollectionViewListCell, Mail> { cell, indexPath, mail in
      var content = cell.defaultContentConfiguration()
      content.text = mail.subject
      content.secondaryText = "Row \(indexPath.item)"
      content.image = UIImage(systemName: mail.unread ? "envelope.badge" : "envelope")
      content.imageProperties.tintColor = .systemBlue
      content.textProperties.font = .preferredFont(forTextStyle: .headline)
      content.textProperties.numberOfLines = 1
      content.imageToTextPadding = 12
      cell.contentConfiguration = content
      cell.accessories = [.disclosureIndicator(), .checkmark(displayed: .whenEditing)]
      var background = UIBackgroundConfiguration.listGroupedCell()
      background.cornerRadius = 8
      background.backgroundColorTransformer = UIConfigurationColorTransformer { $0.withAlphaComponent(0.8) }
      cell.backgroundConfiguration = background
      cell.configurationUpdateHandler = { cell, state in
        cell.alpha = state.isHighlighted || state.isSelected ? 0.7 : 1
      }
    }
    let header = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(
      elementKind: UICollectionView.elementKindSectionHeader) { view, kind, indexPath in
      var content = UIListContentConfiguration.groupedHeader()
      content.text = "Section \(indexPath.section) \(kind)"
      view.contentConfiguration = content
    }
    dataSource = UICollectionViewDiffableDataSource<Int, Mail>(collectionView: collectionView) { collectionView, indexPath, mail in
      collectionView.dequeueConfiguredReusableCell(using: cell, for: indexPath, item: mail)
    }
    dataSource.supplementaryViewProvider = { collectionView, _, indexPath in
      collectionView.dequeueConfiguredReusableSupplementary(using: header, for: indexPath)
    }
    var section = NSDiffableDataSourceSectionSnapshot<Mail>()
    section.append([Mail(subject: "Hello", unread: true)])
    dataSource.apply(section, to: 0, animatingDifferences: true)
  }
}

func buttons() -> [UIButton] {
  var filled = UIButton.Configuration.filled()
  filled.title = "Continue"
  filled.subtitle = "Now"
  filled.image = UIImage(systemName: "arrow.right")
  filled.imagePlacement = .trailing
  filled.imagePadding = 8
  filled.cornerStyle = .capsule
  filled.buttonSize = .large
  filled.baseBackgroundColor = .systemIndigo
  filled.baseForegroundColor = .white
  filled.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 24, bottom: 12, trailing: 24)
  filled.background.strokeWidth = 1
  filled.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
    var outgoing = incoming
    outgoing.font = UIFont.boldSystemFont(ofSize: 17)
    return outgoing
  }
  let first = UIButton(configuration: filled, primaryAction: UIAction { _ in print("tapped") })
  first.configurationUpdateHandler = { button in
    button.configuration?.showsActivityIndicator = button.state.contains(.disabled)
  }
  let second = UIButton(type: .system, primaryAction: UIAction(title: "Plain") { _ in })
  second.setTitle("Plain", for: .normal)
  second.configuration = .tinted()
  second.menu = UIMenu(children: [UIAction(title: "One", state: .on) { _ in }])
  second.showsMenuAsPrimaryAction = true
  return [first, second]
}

struct BadgeConfiguration: UIContentConfiguration, Hashable {
  var count = 0
  func makeContentView() -> UIView & UIContentView { BadgeView(self) }
  func updated(for state: UIConfigurationState) -> BadgeConfiguration {
    guard let state = state as? UICellConfigurationState, state.isSelected else { return self }
    var updated = self
    updated.count += 1
    return updated
  }
}

final class BadgeView: UIView, UIContentView {
  var configuration: UIContentConfiguration
  init(_ configuration: BadgeConfiguration) {
    self.configuration = configuration
    super.init(frame: .zero)
  }
  required init?(coder: NSCoder) { nil }
}

func table(_ cell: UITableViewCell) {
  var content = cell.defaultContentConfiguration()
  content.text = "Text"
  content.directionalLayoutMargins.leading = 20
  cell.contentConfiguration = content
  cell.backgroundConfiguration = .clear()
  let bar = UIBarButtonItem(systemItem: .add, primaryAction: UIAction { _ in }, menu: nil)
  bar.title = nil
  _ = UIBarButtonItem(title: "Edit", image: nil, primaryAction: nil, menu: UIMenu(title: "Menu", children: []))
}
