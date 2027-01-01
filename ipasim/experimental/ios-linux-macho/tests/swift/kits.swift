// The other frameworks around an ordinary app: caches, the keychain, images, the network, web and map views, players, keyboards.
import AVFoundation
import AVKit
import CommonCrypto
import CoreData
import CoreGraphics
import CoreImage
import CoreText
import Foundation
import ImageIO
import MapKit
import SafariServices
import Security
import SystemConfiguration
import UIKit
import UserNotifications
import WebKit
import os

final class ImageCache {
  static let shared = ImageCache()
  private let cache = NSCache<NSString, UIImage>()
  private let queue = DispatchQueue(label: "cache", qos: .utility, attributes: .concurrent)
  private var lock = os_unfair_lock()
  init() {
    cache.countLimit = 100
    cache.totalCostLimit = 1024 * 1024
    NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) {
      [weak self] _ in
      self?.cache.removeAllObjects()
    }
  }
  subscript(key: String) -> UIImage? {
    get { cache.object(forKey: key as NSString) }
    set {
      if let image = newValue {
        cache.setObject(image, forKey: key as NSString, cost: Int(image.size.width * image.scale))
      } else {
        cache.removeObject(forKey: key as NSString)
      }
    }
  }
  func locked<T>(_ body: () throws -> T) rethrows -> T {
    os_unfair_lock_lock(&lock); defer { os_unfair_lock_unlock(&lock) }; return try body()
  }
}

func sha256(_ data: Data) -> String {
  var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
  data.withUnsafeBytes { _ = CC_SHA256($0.baseAddress, CC_LONG(data.count), &digest) }
  return digest.map { String(format: "%02x", $0) }.joined()
}

func keychain(service: String, account: String, data: Data) -> Data? {
  let query: [String: Any] = [
    kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account,
    kSecValueData as String: data, kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
  ]
  SecItemDelete(query as CFDictionary)
  guard SecItemAdd(query as CFDictionary, nil) == errSecSuccess else { return nil }
  var item: CFTypeRef?
  let status = SecItemCopyMatching(
    [kSecClass: kSecClassGenericPassword, kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne] as CFDictionary, &item)
  return status == errSecSuccess ? item as? Data : nil
}

func downsample(_ url: URL, to size: CGSize) -> UIImage? {
  let options = [kCGImageSourceShouldCache: false] as CFDictionary
  guard let source = CGImageSourceCreateWithURL(url as CFURL, options) else { return nil }
  let thumb =
    [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: max(size.width, size.height)] as CFDictionary
  return CGImageSourceCreateThumbnailAtIndex(source, 0, thumb).map { UIImage(cgImage: $0) }
}

func blur(_ image: UIImage) -> UIImage? {
  guard let input = CIImage(image: image), let filter = CIFilter(name: "CIGaussianBlur") else { return nil }
  filter.setValue(input, forKey: kCIInputImageKey)
  filter.setValue(8, forKey: kCIInputRadiusKey)
  guard let output = filter.outputImage, let cg = CIContext(options: nil).createCGImage(output, from: input.extent) else { return nil }
  return UIImage(cgImage: cg, scale: image.scale, orientation: image.imageOrientation)
}

func reachable() -> Bool {
  var address = sockaddr_in()
  address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
  address.sin_family = sa_family_t(AF_INET)
  guard
    let r = withUnsafePointer(
      to: &address, { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { SCNetworkReachabilityCreateWithAddress(nil, $0) } })
  else { return false }
  var flags: SCNetworkReachabilityFlags = []
  return SCNetworkReachabilityGetFlags(r, &flags) && flags.contains(.reachable) && !flags.contains(.connectionRequired)
}

func machine() -> String {
  var info = utsname()
  uname(&info)
  return withUnsafePointer(to: &info.machine) { $0.withMemoryRebound(to: CChar.self, capacity: 1) { String(cString: $0) } }
}

func textSize(_ text: NSAttributedString, width: CGFloat) -> CGSize {
  let setter = CTFramesetterCreateWithAttributedString(text)
  let size = CTFramesetterSuggestFrameSizeWithConstraints(
    setter, CFRange(location: 0, length: text.length), nil, CGSize(width: width, height: .greatestFiniteMagnitude), nil)
  let frame = CTFramesetterCreateFrame(setter, CFRangeMake(0, 0), CGPath(rect: CGRect(origin: .zero, size: size), transform: nil), nil)
  let lines = CTFrameGetLines(frame) as! [CTLine]
  var origins = [CGPoint](repeating: .zero, count: lines.count)
  CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)
  return CGSize(width: ceil(size.width), height: ceil(size.height))
}

final class Web: UIViewController, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
  private lazy var web: WKWebView = {
    let configuration = WKWebViewConfiguration()
    configuration.allowsInlineMediaPlayback = true
    configuration.userContentController.add(self, name: "native")
    configuration.userContentController.addUserScript(WKUserScript(source: "1", injectionTime: .atDocumentEnd, forMainFrameOnly: true))
    let w = WKWebView(frame: .zero, configuration: configuration)
    w.navigationDelegate = self
    w.uiDelegate = self
    return w
  }()
  private var observation: NSKeyValueObservation?
  override func loadView() { view = web }
  override func viewDidLoad() {
    super.viewDidLoad()
    observation = web.observe(\.estimatedProgress, options: [.new]) { web, change in print(web.estimatedProgress, change.newValue ?? 0) }
    web.load(URLRequest(url: URL(string: "https://example.com")!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10))
    web.evaluateJavaScript("document.title") { result, error in print(result as? String ?? "", error?.localizedDescription ?? "") }
  }
  func webView(
    _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
    decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
  ) {
    guard let url = navigationAction.request.url, navigationAction.navigationType == .linkActivated else { return decisionHandler(.allow) }
    present(SFSafariViewController(url: url), animated: true)
    decisionHandler(.cancel)
  }
  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {}
  func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {}
  func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
    print(message.name, message.body)
  }
}

final class Map: UIViewController, MKMapViewDelegate {
  let map = MKMapView()
  override func viewDidLoad() {
    super.viewDidLoad()
    map.delegate = self
    map.register(MKMarkerAnnotationView.self, forAnnotationViewWithReuseIdentifier: MKMapViewDefaultAnnotationViewReuseIdentifier)
    let center = CLLocationCoordinate2D(latitude: 1, longitude: 2)
    map.setRegion(MKCoordinateRegion(center: center, latitudinalMeters: 500, longitudinalMeters: 500), animated: true)
    let pin = MKPointAnnotation()
    pin.coordinate = center
    pin.title = "Here"
    map.addAnnotation(pin)
  }
  func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
    guard !(annotation is MKUserLocation) else { return nil }
    let v =
      mapView.dequeueReusableAnnotationView(withIdentifier: "pin") as? MKMarkerAnnotationView
      ?? MKMarkerAnnotationView(annotation: annotation, reuseIdentifier: "pin")
    v.canShowCallout = true
    v.rightCalloutAccessoryView = UIButton(type: .detailDisclosure)
    return v
  }
}

final class Player: UIViewController {
  private var player: AVPlayer?
  private var token: Any?
  func play(_ url: URL) {
    let p = AVPlayer(url: url)
    token = p.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: CMTimeScale(NSEC_PER_SEC)), queue: .main) {
      print($0.seconds)
    }
    NotificationCenter.default.addObserver(self, selector: #selector(ended(_:)), name: .AVPlayerItemDidPlayToEndTime, object: p.currentItem)
    let layer = AVPlayerLayer(player: p)
    layer.videoGravity = .resizeAspectFill
    view.layer.addSublayer(layer)
    try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [.mixWithOthers])
    try? AVAudioSession.sharedInstance().setActive(true, options: .notifyOthersOnDeactivation)
    let c = AVPlayerViewController()
    c.player = p
    present(c, animated: true) { p.play() }
    player = p
  }
  @objc private func ended(_ n: Notification) { player?.seek(to: .zero) }
}

func notifications() async throws {
  let center = UNUserNotificationCenter.current()
  guard try await center.requestAuthorization(options: [.alert, .badge, .sound]) else { return }
  let content = UNMutableNotificationContent()
  content.title = "a"
  content.sound = .default
  content.userInfo = ["id": 1]
  var at = DateComponents()
  at.hour = 9
  try await center.add(
    UNNotificationRequest(
      identifier: UUID().uuidString, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: at, repeats: true)))
  print(await center.notificationSettings().authorizationStatus == .authorized, await center.pendingNotificationRequests().count)
}

@MainActor final class Keyboard: UIViewController, UITextFieldDelegate, UIScrollViewDelegate, UIPickerViewDataSource, UIPickerViewDelegate {
  let scroll = UIScrollView(), field = UITextField(), picker = UIPickerView()
  override func viewDidLoad() {
    super.viewDidLoad()
    NotificationCenter.default.addObserver(
      self, selector: #selector(change(_:)), name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
    field.inputView = picker
    field.inputAccessoryView = {
      let t = UIToolbar();
      t.items = [
        UIBarButtonItem(barButtonSystemItem: .flexibleSpace, target: nil, action: nil),
        UIBarButtonItem(title: "Done", style: .done, target: self, action: #selector(done)),
      ]; t.sizeToFit(); return t
    }()
    field.attributedPlaceholder = NSAttributedString(string: "a", attributes: [.foregroundColor: UIColor.placeholderText])
    field.addTarget(self, action: #selector(done), for: [.editingDidEndOnExit, .editingChanged])
    navigationItem.rightBarButtonItem = editButtonItem
    navigationController?.navigationBar.prefersLargeTitles = true
    navigationController?.interactivePopGestureRecognizer?.delegate = nil
  }
  @objc func done() { view.endEditing(true) }
  @objc func change(_ n: Notification) {
    guard let frame = (n.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue,
      let time = n.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double,
      let curve = n.userInfo?[UIResponder.keyboardAnimationCurveUserInfoKey] as? UInt
    else { return }
    UIView.animate(withDuration: time, delay: 0, options: UIView.AnimationOptions(rawValue: curve << 16)) {
      self.scroll.contentInset.bottom = self.view.bounds.intersection(self.view.convert(frame, from: nil)).height
      self.scroll.verticalScrollIndicatorInsets.bottom = self.scroll.contentInset.bottom
    }
  }
  func textField(_ textField: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String) -> Bool {
    let text = (textField.text ?? "") as NSString
    return text.replacingCharacters(in: range, with: string).count < 20
  }
  func numberOfComponents(in pickerView: UIPickerView) -> Int { 1 }
  func pickerView(_ pickerView: UIPickerView, numberOfRowsInComponent component: Int) -> Int { 3 }
  func pickerView(_ pickerView: UIPickerView, titleForRow row: Int, forComponent component: Int) -> String? { "\(row)" }
  func scrollViewWillEndDragging(
    _ scrollView: UIScrollView, withVelocity velocity: CGPoint, targetContentOffset: UnsafeMutablePointer<CGPoint>
  ) { targetContentOffset.pointee.x = 0 }
}

final class Slide: NSObject, UIViewControllerAnimatedTransitioning, UIViewControllerTransitioningDelegate {
  func transitionDuration(using transitionContext: UIViewControllerContextTransitioning?) -> TimeInterval { 0.3 }
  func animateTransition(using transitionContext: UIViewControllerContextTransitioning) {
    guard let to = transitionContext.view(forKey: .to), let vc = transitionContext.viewController(forKey: .to) else {
      return transitionContext.completeTransition(false)
    }
    transitionContext.containerView.addSubview(to)
    to.frame = transitionContext.finalFrame(for: vc).offsetBy(dx: 0, dy: 100)
    let a = UIViewPropertyAnimator(duration: transitionDuration(using: transitionContext), dampingRatio: 0.8) { to.transform = .identity }
    a.addCompletion { _ in transitionContext.completeTransition(!transitionContext.transitionWasCancelled) }
    a.startAnimation()
  }
  func animationController(forPresented presented: UIViewController, presenting: UIViewController, source: UIViewController)
    -> UIViewControllerAnimatedTransitioning?
  { self }
  func presentationController(forPresented presented: UIViewController, presenting: UIViewController?, source: UIViewController)
    -> UIPresentationController?
  {
    UIPresentationController(presentedViewController: presented, presenting: presenting)
  }
}

@MainActor func layers(view: UIView) {
  let g = CAGradientLayer()
  g.colors = [UIColor.red.cgColor, UIColor.clear.cgColor]
  g.locations = [0, 1]
  g.type = .axial
  view.layer.insertSublayer(g, at: 0)
  let shape = CAShapeLayer()
  shape.path =
    UIBezierPath(roundedRect: view.bounds, byRoundingCorners: [.topLeft, .topRight], cornerRadii: CGSize(width: 8, height: 8)).cgPath
  shape.lineCap = .round
  shape.fillRule = .evenOdd
  view.layer.mask = shape
  let a = CABasicAnimation(keyPath: #keyPath(CAShapeLayer.strokeEnd))
  a.fromValue = 0; a.toValue = 1
  a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
  a.fillMode = .forwards
  a.isRemovedOnCompletion = false
  shape.add(a, forKey: "a")
  CATransaction.begin(); CATransaction.setDisableActions(true); CATransaction.setCompletionBlock {}; CATransaction.commit()
  let link = CADisplayLink(target: view, selector: #selector(UIView.setNeedsDisplay as (UIView) -> () -> Void))
  link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
  link.add(to: .main, forMode: .common)
  view.layer.shadowColor = UIColor.black.cgColor
  view.layer.shadowOpacity = 0.2
}

@MainActor func share(from c: UIViewController, button: UIBarButtonItem) {
  let a = UIActivityViewController(activityItems: ["x", URL(string: "https://example.com")!], applicationActivities: nil)
  a.popoverPresentationController?.barButtonItem = button
  a.excludedActivityTypes = [.airDrop, .print]
  a.completionWithItemsHandler = { type, done, items, error in print(type?.rawValue ?? "", done) }
  c.present(a, animated: true)
  UIPasteboard.general.string = "x"
  UIImpactFeedbackGenerator(style: .medium).impactOccurred()
  UINotificationFeedbackGenerator().notificationOccurred(.success)
  if let sheet = c.sheetPresentationController {
    sheet.detents = [.medium(), .large()]; sheet.prefersGrabberVisible = true;
    sheet.animateChanges { sheet.selectedDetentIdentifier = .large }
  }
  UIApplication.shared.isIdleTimerDisabled = true
  let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
  _ = scene?.windows.first(where: \.isKeyWindow)?.rootViewController
  UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
}
