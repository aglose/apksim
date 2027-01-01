import UIKit

final class ArticleCell: UITableViewCell {
    static let identifier = "ArticleCell"
    private let titleLabel = UILabel()
    private let detailLabel = UILabel()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        titleLabel.font = .preferredFont(forTextStyle: .headline)
        titleLabel.numberOfLines = 0
        detailLabel.font = .preferredFont(forTextStyle: .subheadline)
        detailLabel.textColor = .secondaryLabel
        let stack = UIStackView(arrangedSubviews: [titleLabel, detailLabel])
        stack.axis = .vertical
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 10),
            stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -10),
            stack.leadingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.trailingAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not made from a nib") }

    func show(_ article: Article, read: Bool, dates: DateFormatter) {
        titleLabel.text = article.title
        titleLabel.textColor = read ? .secondaryLabel : .label
        detailLabel.text = "\(article.author.name), \(dates.string(from: article.published))"
        accessoryType = .disclosureIndicator
    }
}

final class ListController: UITableViewController {
    private enum Section { case main }
    private let client: FeedClient
    private var articles: [Article] = []
    private var nextPage: Int? = 1
    private var loading = false
    private var read = ReadList()
    private var query = ""
    private var source: UITableViewDiffableDataSource<Section, Article>!
    private lazy var dates: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeZone = TimeZone(secondsFromGMT: 0)
        return f
    }()

    init(client: FeedClient) {
        self.client = client
        super.init(style: .plain)
        title = "Feed"
    }

    required init?(coder: NSCoder) { fatalError("not made from a storyboard") }

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.register(ArticleCell.self, forCellReuseIdentifier: ArticleCell.identifier)
        source = UITableViewDiffableDataSource(tableView: tableView) { [unowned self] table, path, article in
            let cell = table.dequeueReusableCell(withIdentifier: ArticleCell.identifier, for: path) as! ArticleCell
            cell.show(article, read: read.ids.contains(article.id), dates: dates)
            return cell
        }
        let refresh = UIRefreshControl()
        refresh.addAction(UIAction { [weak self] _ in self?.reload() }, for: .valueChanged)
        refreshControl = refresh
        let search = UISearchController(searchResultsController: nil)
        search.searchResultsUpdater = self
        search.obscuresBackgroundDuringPresentation = false
        navigationItem.searchController = search
        navigationItem.hidesSearchBarWhenScrolling = false
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "Reload", style: .plain, target: self, action: #selector(reload))
        NotificationCenter.default.addObserver(forName: .readListChanged, object: nil, queue: .main) { [weak self] note in
            guard let count = note.userInfo?["count"] as? Int else { return }
            self?.navigationItem.prompt = "\(count) read"
        }
    }

    func open(server: URL) {
        client.base = server
        reload()
    }

    @objc private func reload() {
        articles = []
        nextPage = 1
        loadMore()
    }

    private func loadMore() {
        guard let page = nextPage, !loading else { return }
        loading = true
        client.load(page: page) { [weak self] result in
            guard let self else { return }
            loading = false
            refreshControl?.endRefreshing()
            switch result {
            case .success(let page):
                articles += page.articles
                nextPage = page.next
                update()
            case .failure(let error):
                show(error)
            }
        }
    }

    private func update() {
        var snapshot = NSDiffableDataSourceSnapshot<Section, Article>()
        snapshot.appendSections([.main])
        snapshot.appendItems(articles.filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) })
        source.apply(snapshot, animatingDifferences: false)
    }

    private func show(_ error: Error) {
        let alert = UIAlertController(title: "Not Loaded", message: error.localizedDescription, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Try Again", style: .default) { [weak self] _ in self?.reload() })
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        present(alert, animated: true)
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        guard let article = source.itemIdentifier(for: indexPath) else { return }
        read.insert(article.id)
        var snapshot = source.snapshot()
        snapshot.reloadItems([article])
        source.apply(snapshot, animatingDifferences: false)
        navigationController?.pushViewController(ArticleController(article: article), animated: true)
    }

    override func tableView(_ tableView: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath) {
        if indexPath.row == articles.count - 1 { loadMore() }
    }
}

extension ListController: UISearchResultsUpdating {
    func updateSearchResults(for searchController: UISearchController) {
        query = searchController.searchBar.text ?? ""
        if source.snapshot().numberOfSections > 0 { update() }
    }
}

final class ArticleController: UIViewController {
    private let article: Article

    init(article: Article) {
        self.article = article
        super.init(nibName: nil, bundle: nil)
        title = article.author.name
    }

    required init?(coder: NSCoder) { fatalError("not made from a storyboard") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        let text = UITextView()
        text.isEditable = false
        let body = NSMutableAttributedString(string: article.title + "\n\n", attributes: [.font: UIFont.boldSystemFont(ofSize: 24)])
        body.append(NSAttributedString(string: article.body, attributes: [.font: UIFont.systemFont(ofSize: 17), .foregroundColor: UIColor.label]))
        text.attributedText = body
        text.frame = view.bounds
        text.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(text)
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: article.isLong ? "Long read" : "Short read", style: .plain, target: nil, action: nil)
    }
}
