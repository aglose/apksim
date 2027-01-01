import SwiftUI
import AVFoundation
import UIKit
import UserNotifications

// The app that the UI tests beside it drive: tabs, a page that is pushed, a form, a long list, alerts and a page in SwiftUI.
@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        let tabs = UITabBarController()
        let pages: [(UIViewController, String, String)] = [
            (HomeController(), "Home", "house"), (NamesController(), "Names", "list.bullet"),
            (FormController(), "Form", "square.and.pencil"), (UIHostingController(rootView: SwiftPage()), "Swift", "swift")]
        tabs.viewControllers = pages.map { page, title, image in
            page.title = title
            let shown = page is UIHostingController<SwiftPage> ? page : UINavigationController(rootViewController: page)
            shown.tabBarItem = UITabBarItem(title: title, image: UIImage(systemName: image), selectedImage: nil)
            return shown
        }
        window = UIWindow(frame: UIScreen.main.bounds)
        window?.rootViewController = ProcessInfo.processInfo.arguments.contains("--watch-location") ? LocationController() : tabs
        window?.makeKeyAndVisible()
        return true
    }

    func applicationWillTerminate(_ application: UIApplication) {
        UserDefaults.standard.set(true, forKey: "toldOfItsEnd")
    }
}

/// Labels and controls in a column that scrolls.
class ColumnController: UIViewController {
    let column = UIStackView()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        column.axis = .vertical
        column.spacing = 10
        column.alignment = .leading
        column.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(column)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor), scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            column.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 12),
            column.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -12),
            column.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor, constant: 20),
            column.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor, constant: -20)])
    }

    @discardableResult
    func label(_ text: String, _ identifier: String) -> UILabel {
        let label = UILabel()
        label.text = text
        label.accessibilityIdentifier = identifier
        column.addArrangedSubview(label)
        return label
    }

    @discardableResult
    func button(_ title: String, _ action: @escaping () -> Void) -> UIButton {
        let button = UIButton(type: .system, primaryAction: UIAction(title: title) { _ in action() })
        column.addArrangedSubview(button)
        return button
    }
}

final class HomeController: ColumnController {
    private var status: UILabel!
    private var late: UILabel?

    override func viewDidLoad() {
        super.viewDidLoad()
        if ProcessInfo.processInfo.arguments.contains("--check-clipping") {
            for clips in [true, false] {
                let group = UIView()
                group.clipsToBounds = clips
                group.widthAnchor.constraint(equalToConstant: 60).isActive = true
                group.heightAnchor.constraint(equalToConstant: 44).isActive = true
                let child = UIButton(frame: CGRect(x: 80, y: 0, width: 12, height: 12))
                child.accessibilityIdentifier = clips ? "clipped" : "outside"
                child.setTitle("Go", for: .normal)
                group.addSubview(child)
                column.addArrangedSubview(group)
            }
            return
        }
        status = label("Ready", "status")
        let given = ProcessInfo.processInfo
        label("Arguments: " + given.arguments.dropFirst().filter { $0.hasPrefix("--") }.joined(separator: " "), "arguments")
        label("Mode: " + (given.environment["FIXTURE_MODE"] ?? "none"), "mode")
        let launches = UserDefaults.standard.integer(forKey: "launches") + 1
        if given.arguments.contains("--reset") {
            UserDefaults.standard.removeObject(forKey: "toldOfItsEnd")
            UserDefaults.standard.set(1, forKey: "launches")
        } else {
            UserDefaults.standard.set(launches, forKey: "launches")
        }
        label("Launch \(UserDefaults.standard.integer(forKey: "launches"))", "launches")
        label(UserDefaults.standard.bool(forKey: "toldOfItsEnd") ? "Told of its end" : "Not told of its end", "end")
        let camera = { [unowned self] in status.text = "Camera \(AVCaptureDevice.authorizationStatus(for: .video).rawValue)" }
        if given.arguments.contains("--say-camera") { camera() }
        if given.arguments.contains("--ask-camera") { AVCaptureDevice.requestAccess(for: .video) { _ in DispatchQueue.main.async(execute: camera) } }

        button("Show Details") { [unowned self] in navigationController?.pushViewController(DetailsController(), animated: true) }
        button("Show Alert") { [unowned self] in
            let alert = UIAlertController(title: "Delete the item?", message: "This cannot be undone.", preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in self.status.text = "Kept" })
            alert.addAction(UIAlertAction(title: "Delete", style: .destructive) { _ in self.status.text = "Deleted" })
            present(alert, animated: true)
        }
        button("Ask Permission") {
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { granted, _ in
                DispatchQueue.main.async { self.status.text = granted ? "Allowed" : "Not allowed" }
            }
        }
        button("Come Later") { [unowned self] in
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.late = self.label("Here now", "late") }
        }
        button("Go Later") { [unowned self] in
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.late?.removeFromSuperview() }
        }
        button("More Controls") { [unowned self] in navigationController?.pushViewController(ControlsController(), animated: true) }
        button("Locked") {}.isEnabled = false
        button("Twin") { [unowned self] in status.text = "First twin" }
        button("Twin") { [unowned self] in status.text = "Second twin" }

        let toggle = UISwitch(frame: .zero, primaryAction: UIAction { [unowned self] in
            status.text = ($0.sender as! UISwitch).isOn ? "Switched on" : "Switched off"
        })
        toggle.accessibilityIdentifier = "power"
        toggle.accessibilityLabel = "Power"
        column.addArrangedSubview(toggle)
        let sizes = UISegmentedControl(items: ["Small", "Large"])
        sizes.selectedSegmentIndex = 0
        sizes.addAction(UIAction { [unowned self] in
            let c = $0.sender as! UISegmentedControl
            status.text = "Size " + (c.titleForSegment(at: c.selectedSegmentIndex) ?? "")
        }, for: .valueChanged)
        column.addArrangedSubview(sizes)

        let pad = UILabel()
        pad.text = "Pad"
        pad.accessibilityIdentifier = "pad"
        pad.isUserInteractionEnabled = true
        pad.backgroundColor = .systemYellow
        pad.widthAnchor.constraint(equalToConstant: 200).isActive = true
        pad.heightAnchor.constraint(equalToConstant: 44).isActive = true
        let twice = UITapGestureRecognizer(target: self, action: #selector(tappedTwice))
        twice.numberOfTapsRequired = 2
        pad.addGestureRecognizer(twice)
        pad.addGestureRecognizer(UILongPressGestureRecognizer(target: self, action: #selector(held)))
        column.addArrangedSubview(pad)
    }

    @objc private func tappedTwice() { status.text = "Tapped twice" }
    @objc private func held(_ g: UIGestureRecognizer) { if g.state == .began { status.text = "Held" } }
}

final class DetailsController: ColumnController {
    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Details"
        label("All about it", "about")
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "Mark", primaryAction: UIAction { [unowned self] _ in label("Marked", "marked") })
        done = label("Nothing yet", "done")
        let wheel = UIPickerView()
        wheel.dataSource = self
        wheel.delegate = self
        let canvas = Canvas()
        canvas.isAccessibilityElement = true
        canvas.accessibilityIdentifier = "canvas"
        canvas.backgroundColor = .systemTeal
        canvas.addGestureRecognizer(UIPinchGestureRecognizer(target: self, action: #selector(pinched)))
        canvas.addGestureRecognizer(UIRotationGestureRecognizer(target: self, action: #selector(turned)))
        let two = UITapGestureRecognizer(target: self, action: #selector(touched))
        two.numberOfTouchesRequired = 2
        canvas.addGestureRecognizer(two)
        for (view, height) in [(wheel, 160), (canvas, 200)] as [(UIView, CGFloat)] {
            view.widthAnchor.constraint(equalToConstant: 260).isActive = true
            view.heightAnchor.constraint(equalToConstant: height).isActive = true
            column.addArrangedSubview(view)
        }
        button("Crash") { fatalError("As the test asked") }
    }
    private var done: UILabel!
    @objc private func pinched(_ g: UIPinchGestureRecognizer) { if g.state == .ended { done.text = g.scale > 1.3 ? "Larger" : g.scale < 0.8 ? "Smaller" : "As it was" } }
    @objc private func turned(_ g: UIRotationGestureRecognizer) { if g.state == .ended, abs(g.rotation) > 0.5 { done.text = g.rotation > 0 ? "Turned right" : "Turned left" } }
    @objc private func touched() { done.text = "Two fingers" }
}

/// Says where the last finger went down and up, how long after, and how fast it was at the end.
final class Canvas: UIView {
    private var path: [(TimeInterval, CGPoint)] = []
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) { path = []; touchesMoved(touches, with: event) }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) { if let t = touches.first { path.append((t.timestamp, t.location(in: self))) } }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        touchesMoved(touches, with: event)
        guard let a = path.first, let b = path.last else { return }
        let near = path.last { b.0 - $0.0 >= 0.05 } ?? a
        let speed = hypot(b.1.x - near.1.x, b.1.y - near.1.y) / max(0.001, b.0 - near.0)
        accessibilityValue = String(format: "%.0f %.0f to %.0f %.0f in %.0f ms, %.0f pt/s", a.1.x, a.1.y, b.1.x, b.1.y, (b.0 - a.0) * 1000, speed)
    }
}

extension DetailsController: UIPickerViewDataSource, UIPickerViewDelegate {
    func numberOfComponents(in pickerView: UIPickerView) -> Int { 1 }
    func pickerView(_ pickerView: UIPickerView, numberOfRowsInComponent component: Int) -> Int { 20 }
    func pickerView(_ pickerView: UIPickerView, titleForRow row: Int, forComponent component: Int) -> String? { "Choice \(row)" }
    func pickerView(_ pickerView: UIPickerView, didSelectRow row: Int, inComponent component: Int) { done.text = "Picked \(row)" }
}

final class NamesController: UITableViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.accessibilityIdentifier = "names"
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "name")
    }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { 60 }
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "name", for: indexPath)
        var content = cell.defaultContentConfiguration()
        content.text = "Name \(indexPath.row)"
        cell.contentConfiguration = content
        return cell
    }
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: false)
        title = "Chose \(indexPath.row)"
    }
}

final class FormController: ColumnController, UITextFieldDelegate {
    private let name = UITextField(), secret = UITextField()

    override func viewDidLoad() {
        super.viewDidLoad()
        for (field, hint) in [(name, "Your name"), (secret, "Password")] {
            field.placeholder = hint
            field.borderStyle = .roundedRect
            field.autocorrectionType = .no
            field.autocapitalizationType = .none
            field.spellCheckingType = .no
            field.delegate = self
            field.widthAnchor.constraint(equalToConstant: 260).isActive = true
            column.addArrangedSubview(field)
        }
        name.accessibilityIdentifier = "name"
        name.enablesReturnKeyAutomatically = ProcessInfo.processInfo.arguments.contains("--automatic-return")
        if ProcessInfo.processInfo.arguments.contains("--disable-after-edit") {
            name.addAction(UIAction { [unowned self] _ in name.isEnabled = false }, for: .editingChanged)
        }
        secret.isSecureTextEntry = true
        secret.textContentType = .oneTimeCode  // no offer to keep a password
        let greeting = label("Nobody", "greeting")
        button("Greet") { [unowned self] in greeting.text = "Hello, \(name.text ?? "")! \(secret.text?.count ?? 0) secret letters" }
    }
    func textFieldShouldReturn(_ field: UITextField) -> Bool { field.resignFirstResponder() }
}

/// One of most kinds of control, which UI tests find by their type.
final class ControlsController: ColumnController, UICollectionViewDataSource {
    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Controls"
        let slider = UISlider()
        slider.accessibilityIdentifier = "volume"
        slider.value = 0.5
        let stepper = UIStepper()
        stepper.accessibilityIdentifier = "amount"
        let progress = UIProgressView(progressViewStyle: .default)
        progress.accessibilityIdentifier = "progress"
        progress.progress = 0.25
        let busy = UIActivityIndicatorView(style: .medium)
        busy.accessibilityIdentifier = "busy"
        busy.hidesWhenStopped = false
        let pages = UIPageControl()
        pages.accessibilityIdentifier = "pages"
        pages.numberOfPages = 3
        let text = UITextView()
        text.accessibilityIdentifier = "letter"
        text.text = "Dear reader"
        let search = UISearchBar()
        search.accessibilityIdentifier = "search"
        search.placeholder = "Find"
        let star = UIImageView(image: UIImage(systemName: "star"))
        star.accessibilityIdentifier = "star"
        let badge = UIView()
        badge.accessibilityIdentifier = "badge"
        badge.backgroundColor = .systemGreen
        let link = UILabel()
        link.text = "Terms"
        link.accessibilityTraits = .link
        let box = UIView()
        box.isAccessibilityElement = true
        box.accessibilityLabel = "Drawing"
        box.accessibilityIdentifier = "drawing"
        let inside = UILabel(frame: CGRect(x: 0, y: 0, width: 24, height: 12))
        inside.text = "Inside"
        box.addSubview(inside)
        let layout = UICollectionViewFlowLayout()
        layout.itemSize = CGSize(width: 90, height: 40)
        let grid = UICollectionView(frame: .zero, collectionViewLayout: layout)
        grid.accessibilityIdentifier = "grid"
        grid.register(UICollectionViewListCell.self, forCellWithReuseIdentifier: "tile")
        grid.dataSource = self
        for (view, width, height) in [(slider, 200, 30), (stepper, 94, 32), (progress, 200, 4), (busy, 20, 20), (pages, 120, 26), (text, 200, 36),
                                      (search, 300, 44), (star, 24, 24), (badge, 24, 12), (link, 60, 20), (box, 24, 12), (grid, 300, 90)] as [(UIView, CGFloat, CGFloat)] {
            view.widthAnchor.constraint(equalToConstant: width).isActive = true
            view.heightAnchor.constraint(equalToConstant: height).isActive = true
            column.addArrangedSubview(view)
        }
        button("Show Sheet") { [unowned self] in
            let sheet = SheetController()
            sheet.sheetPresentationController?.detents = [.medium()]
            present(sheet, animated: true)
        }
        button("Show Choices") { [unowned self] in
            let choices = UIAlertController(title: "What now?", message: nil, preferredStyle: .actionSheet)
            for title in ["Copy", "Move"] { choices.addAction(UIAlertAction(title: title, style: .default)) }
            choices.addAction(UIAlertAction(title: "Never Mind", style: .cancel))
            present(choices, animated: true)
        }
        button("In SwiftUI") { [unowned self] in navigationController?.pushViewController(UIHostingController(rootView: SwiftControls()), animated: true) }
    }
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { 40 }
    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "tile", for: indexPath) as! UICollectionViewListCell
        var content = cell.defaultContentConfiguration()
        content.text = "T\(indexPath.item)"
        cell.contentConfiguration = content
        return cell
    }
}

final class SheetController: ColumnController {
    override func viewDidLoad() {
        super.viewDidLoad()
        label("In the sheet", "sheet")
        button("Done") { [unowned self] in dismiss(animated: true) }
    }
}

struct SwiftControls: View {
    @State private var level = 0.5
    @State private var amount = 1
    @State private var size = "Small"
    @State private var secret = ""
    @State private var tapped = false

    var body: some View {
        List {
            Section("Controls") {
                Slider(value: $level) { Text("Level") }
                Stepper("Amount \(amount)", value: $amount)
                Picker("Size", selection: $size) { ForEach(["Small", "Large"], id: \.self) { Text($0) } }
                SecureField("Secret", text: $secret)
                ProgressView(value: 0.25)
                Link("Site", destination: URL(string: "https://example.com")!)
                Label("Starred", systemImage: "star")
                Image(systemName: "heart").accessibilityLabel("Loved")
                Text(tapped ? "Was tapped" : "Tap me").onTapGesture { tapped = true }
                HStack { Text("Left"); Text("Right") }.accessibilityElement(children: .combine)
            }
            Section("Rows") { ForEach(0..<40) { Text("Row \($0)") } }
        }
        .navigationTitle("Swift Controls")
    }
}

struct SwiftPage: View {
    @State private var count = 0
    @State private var bright = false
    @State private var note = ""

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Text("Count \(count)").accessibilityIdentifier("count")
                Button("Add One") { count += 1 }
                Toggle("Bright", isOn: $bright)
                Text(bright ? "It is bright" : "It is dark")
                TextField("A note", text: $note).textFieldStyle(.roundedBorder).autocorrectionDisabled().textInputAutocapitalization(.never)
                Text("Note: \(note)").accessibilityIdentifier("note")
                Button { count = 0 } label: { VStack(alignment: .leading) { Text("Begin"); Text("Again") } }
                VStack(alignment: .leading) { Text("One"); Text("Two") }.accessibilityIdentifier("pair")
                Button { count = 9 } label: { Image(systemName: "trash") }
                Button("Save", systemImage: "folder") { count = 7 }
                NavigationLink("Further") { Text("The end of it").navigationTitle("Further On") }
                Spacer()
            }
            .padding()
            .navigationTitle("Swift Page")
        }
    }
}
