import SwiftUI
import UIKit

struct PageViewController<Page: View>: UIViewControllerRepresentable {
    let pages: [Page]
    @Binding var page: Int

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> UIPageViewController {
        let controller = UIPageViewController(transitionStyle: .scroll, navigationOrientation: .horizontal)
        controller.dataSource = context.coordinator
        controller.delegate = context.coordinator
        controller.view.backgroundColor = .clear
        return controller
    }

    func updateUIViewController(_ controller: UIPageViewController, context: Context) {
        let coordinator = context.coordinator
        coordinator.update(self)
        guard coordinator.controllers.indices.contains(page) else { return }
        let target = coordinator.controllers[page]
        let shown = controller.viewControllers?.first.flatMap { coordinator.controllers.firstIndex(of: $0) }
        guard shown != page else { return }
        controller.setViewControllers([target], direction: page >= shown ?? 0 ? .forward : .reverse, animated: shown != nil)
    }

    final class Coordinator: NSObject, UIPageViewControllerDataSource, UIPageViewControllerDelegate {
        private(set) var parent: PageViewController
        private(set) var controllers: [UIViewController] = []

        init(_ parent: PageViewController) {
            self.parent = parent
            super.init()
            controllers = parent.pages.map { UIHostingController(rootView: $0) }
        }

        func update(_ new: PageViewController) {
            parent = new
            for (controller, page) in zip(controllers, new.pages) { (controller as? UIHostingController<Page>)?.rootView = page }
        }

        func pageViewController(_ pageViewController: UIPageViewController, viewControllerBefore controller: UIViewController) -> UIViewController? {
            controllers.firstIndex(of: controller).flatMap { $0 > 0 ? controllers[$0 - 1] : nil }
        }

        func pageViewController(_ pageViewController: UIPageViewController, viewControllerAfter controller: UIViewController) -> UIViewController? {
            controllers.firstIndex(of: controller).flatMap { $0 + 1 < controllers.count ? controllers[$0 + 1] : nil }
        }

        func pageViewController(_ pageViewController: UIPageViewController, didFinishAnimating finished: Bool,
                                previousViewControllers: [UIViewController], transitionCompleted completed: Bool) {
            guard completed, let shown = pageViewController.viewControllers?.first, let i = controllers.firstIndex(of: shown) else { return }
            parent.page = i
        }
    }
}

/// A collection view of the app's older days, whose cells are SwiftUI by now.
final class JournalCollectionController: UICollectionViewController {
    private var source: UICollectionViewDiffableDataSource<Int, Place.ID>!
    private var items: [Place.ID: JournalModel.Item] = [:]
    var open: (Place.ID) -> Void = { _ in }

    init() {
        super.init(collectionViewLayout: UICollectionViewCompositionalLayout.list(using: UICollectionLayoutListConfiguration(appearance: .insetGrouped)))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        let cell = UICollectionView.CellRegistration<UICollectionViewListCell, Place.ID> { [weak self] cell, _, id in
            guard let item = self?.items[id] else { return }
            cell.contentConfiguration = UIHostingConfiguration {
                VStack(alignment: .leading) {
                    Text(item.place.name).font(.headline)
                    if item.entry.note.isEmpty { Text("journal.noNote").italic() } else { Text(verbatim: item.entry.note).lineLimit(2) }
                }
            }
            cell.accessories = [.disclosureIndicator()]
        }
        source = UICollectionViewDiffableDataSource(collectionView: collectionView) { view, path, id in
            view.dequeueConfiguredReusableCell(using: cell, for: path, item: id)
        }
    }

    func show(_ new: [JournalModel.Item]) {
        loadViewIfNeeded()
        let changed = new.filter { items[$0.id]?.entry != $0.entry && items[$0.id] != nil }.map(\.id)
        items = Dictionary(uniqueKeysWithValues: new.map { ($0.id, $0) })
        var snapshot = NSDiffableDataSourceSnapshot<Int, Place.ID>()
        snapshot.appendSections([0])
        snapshot.appendItems(new.map(\.id))
        snapshot.reconfigureItems(changed)
        source.apply(snapshot, animatingDifferences: view.window != nil)
    }

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        if let id = source.itemIdentifier(for: indexPath) { open(id) }
    }
}

struct JournalCollection: UIViewControllerRepresentable {
    let items: [JournalModel.Item]
    let open: (Place.ID) -> Void

    func makeUIViewController(context: Context) -> JournalCollectionController { JournalCollectionController() }

    func updateUIViewController(_ controller: JournalCollectionController, context: Context) {
        controller.open = open
        controller.show(items)
    }
}
