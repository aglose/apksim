// PDFKit: what the classes say (Checks.swift), and then the view, which check.py drives.
import PDFKit
import UIKit

@main final class App: UIResponder, UIApplicationDelegate {
  var window: UIWindow?
  func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
    setvbuf(stdout, nil, _IOLBF, 0)
    all()
    window = UIWindow(frame: UIScreen.main.bounds)
    window?.rootViewController = Pages()
    window?.makeKeyAndVisible()
    return true
  }
}

final class Pages: UIViewController, PDFViewDelegate, PDFDocumentDelegate, PDFPageOverlayViewProvider {
  let pdf = PDFView(), small = PDFThumbnailView(), status = UILabel()
  let sample = PDFDocument(data: CheckPDFKit.sample())!, form = PDFDocument(data: formFile)!
  var found = [PDFSelection](), hits = 0, link = ""

  func button(_ title: String, _ does: @escaping () -> Void) -> UIButton {
    let b = UIButton(type: .system, primaryAction: UIAction(title: title) { [unowned self] _ in does(); say() })
    b.titleLabel?.adjustsFontSizeToFitWidth = true
    return b
  }
  override func viewDidLoad() {
    view.backgroundColor = .white
    let rows = [
      [button("Next") { [unowned self] in pdf.goToNextPage(nil) }, button("Previous") { [unowned self] in pdf.goToPreviousPage(nil) }, button("Last") { [unowned self] in pdf.goToLastPage(nil) }, button("Back") { [unowned self] in pdf.goBack(nil) }, button("Forward") { [unowned self] in pdf.goForward(nil) }],
      [button("Larger") { [unowned self] in pdf.zoomIn(nil) }, button("Fit") { [unowned self] in pdf.autoScales = true }, button("Single") { [unowned self] in pdf.displayMode = .singlePage }, button("Double") { [unowned self] in pdf.displayMode = .twoUpContinuous }, button("Column") { [unowned self] in pdf.displayMode = .singlePageContinuous }],
      [button("Search") { [unowned self] in found = []; sample.beginFindString("page", withOptions: .caseInsensitive) }, button("Form") { [unowned self] in pdf.document = form }, button("Sample") { [unowned self] in pdf.document = sample }, button("Swipe") { [unowned self] in pdf.usePageViewController(!pdf.isUsingPageViewController); pdf.displayDirection = pdf.isUsingPageViewController ? .horizontal : .vertical }, button("Find") { [unowned self] in pdf.findInteraction.presentFindNavigator(showingReplace: false) }],
    ].map { row -> UIStackView in
      let s = UIStackView(arrangedSubviews: row)
      s.distribution = .fillEqually
      return s
    }
    status.font = .systemFont(ofSize: 12)
    status.numberOfLines = 2
    small.heightAnchor.constraint(equalToConstant: 70).isActive = true
    small.layoutMode = .horizontal
    status.heightAnchor.constraint(equalToConstant: 32).isActive = true
    let column = UIStackView(arrangedSubviews: rows + [status, pdf, small])
    column.axis = .vertical
    column.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(column)
    let g = view.safeAreaLayoutGuide
    NSLayoutConstraint.activate([column.topAnchor.constraint(equalTo: g.topAnchor), column.bottomAnchor.constraint(equalTo: g.bottomAnchor), column.leadingAnchor.constraint(equalTo: g.leadingAnchor), column.trailingAnchor.constraint(equalTo: g.trailingAnchor)])
    pdf.accessibilityIdentifier = "pages"
    pdf.autoScales = true
    pdf.delegate = self
    pdf.pageOverlayViewProvider = self
    pdf.isFindInteractionEnabled = true
    sample.delegate = self
    let link = PDFAnnotation(bounds: CGRect(x: 20, y: 355, width: 150, height: 25), forType: .link, withProperties: nil)
    link.destination = PDFDestination(page: sample.page(at: 2)!, at: CGPoint(x: 0, y: 400))
    sample.page(at: 0)!.addAnnotation(link)
    pdf.document = sample
    small.pdfView = pdf
    for n in [Notification.Name.PDFViewPageChanged, .PDFViewScaleChanged, .PDFViewSelectionChanged, .PDFViewDocumentChanged, .PDFViewDisplayModeChanged, .PDFViewVisiblePagesChanged, .PDFViewChangedHistory] {
      NotificationCenter.default.addObserver(forName: n, object: pdf, queue: nil) { [unowned self] _ in say() }
    }
    NotificationCenter.default.addObserver(forName: .PDFViewAnnotationHit, object: pdf, queue: nil) { [unowned self] n in
      if n.userInfo?["PDFAnnotationHit"] is PDFAnnotation { hits += 1 }
      DispatchQueue.main.async { self.say() }
    }
  }
  override func viewDidAppear(_ animated: Bool) { say() }
  func say() {
    let d = pdf.document
    let fields = d === form ? form.page(at: 0)!.annotations.filter { $0.type == "Widget" }.map { $0.widgetControlType == .unknownControl ? $0.widgetStringValue ?? "-" : $0.buttonWidgetState == .onState ? "on" : "off" }.joined(separator: ",") : ""
    let selected = (pdf.currentSelection?.string ?? "nothing").replacingOccurrences(of: "\n", with: "/")
    let scale = Int((pdf.scaleFactor * 100).rounded())
    status.text = "page \(pdf.currentPage?.label ?? "?") of \(d?.pageCount ?? 0), \(scale)%, \(selected), found \(found.count), hits \(hits) \(pdf.canGoBack ? "back" : "")\(pdf.canGoForward ? "forward" : "") \(fields)\(link)"
  }
  func pdfViewWillClick(onLink sender: PDFView, with url: URL) { link = "link \(url.absoluteString)" }
  func didMatchString(_ instance: PDFSelection) {
    found.append(instance)
    pdf.highlightedSelections = found
    pdf.setCurrentSelection(instance, animate: true)
    say()
  }
  func pdfView(_ view: PDFView, overlayViewFor page: PDFPage) -> UIView? {
    guard page.document === sample, sample.index(for: page) == 1 else { return nil }
    let v = UIButton(type: .system, primaryAction: UIAction(title: "Above") { [unowned self] _ in status.text = "pressed above" })
    return v
  }
}
