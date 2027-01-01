// Generic helpers, property wrappers, an actor with async networking, Core Data, location, pickers, the camera, queues.
import AVFoundation
import Contacts
import ContactsUI
import CoreData
import CoreLocation
import CoreMotion
import EventKit
import Foundation
import LocalAuthentication
import MessageUI
import Photos
import PhotosUI
import StoreKit
import UIKit
import UniformTypeIdentifiers
import os.log

// Protocol-oriented and generic code around the SDK.
protocol Reusable: AnyObject { static var id: String { get } }
extension Reusable { static var id: String { String(describing: self) } }
extension UITableViewCell: Reusable {}
extension UICollectionReusableView: Reusable {}
extension UITableView {
  func register<T: UITableViewCell>(_ t: T.Type) { register(t, forCellReuseIdentifier: t.id) }
  func dequeue<T: UITableViewCell>(_ t: T.Type = T.self, for i: IndexPath) -> T { dequeueReusableCell(withIdentifier: t.id, for: i) as! T }
}
extension UICollectionView {
  func register<T: UICollectionViewCell>(_ t: T.Type) { register(t, forCellWithReuseIdentifier: t.id) }
  func header<T: UICollectionReusableView>(for i: IndexPath) -> T {
    dequeueReusableSupplementaryView(ofKind: UICollectionView.elementKindSectionHeader, withReuseIdentifier: T.id, for: i) as! T
  }
}
extension UIColor {
  convenience init(hex: UInt32, alpha: CGFloat = 1) {
    self.init(
      red: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255, blue: CGFloat(hex & 0xff) / 255, alpha: alpha)
  }
  var hex: String {
    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
    getRed(&r, green: &g, blue: &b, alpha: &a)
    return String(format: "#%02X%02X%02X", Int(r * 255), Int(g * 255), Int(b * 255))
  }
  static let brand = UIColor { $0.userInterfaceStyle == .dark ? .white : .black }
}
extension UIView {
  func fill(_ other: UIView, insets: NSDirectionalEdgeInsets = .zero) {
    translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      leadingAnchor.constraint(equalTo: other.leadingAnchor, constant: insets.leading),
      topAnchor.constraint(equalTo: other.safeAreaLayoutGuide.topAnchor),
      other.trailingAnchor.constraint(greaterThanOrEqualTo: trailingAnchor),
      other.bottomAnchor.constraint(equalToSystemSpacingBelow: bottomAnchor, multiplier: 1),
    ])
    NSLayoutConstraint.activate(
      NSLayoutConstraint.constraints(withVisualFormat: "H:|[v]|", options: [.alignAllTop], metrics: nil, views: ["v": self]))
    let c = NSLayoutConstraint(
      item: self, attribute: .width, relatedBy: .equal, toItem: nil, attribute: .notAnAttribute, multiplier: 1, constant: 10)
    c.priority = UILayoutPriority(rawValue: 999)
    c.priority = .defaultHigh - 1
    c.isActive = true
  }
  var snapshot: UIImage { UIGraphicsImageRenderer(bounds: bounds).image { layer.render(in: $0.cgContext) } }
  var parent: UIViewController? {
    sequence(first: self as UIResponder, next: { $0.next }).first { $0 is UIViewController } as? UIViewController
  }
}
@propertyWrapper struct Default<T> {
  let key: String, value: T
  var wrappedValue: T {
    get { UserDefaults.standard.object(forKey: key) as? T ?? value }
    set { UserDefaults.standard.set(newValue, forKey: key) }
  }
}
enum APIError: LocalizedError {
  case status(Int), bad
  var errorDescription: String? {
    switch self {
    case .status(let c): return HTTPURLResponse.localizedString(forStatusCode: c);
    case .bad: return NSLocalizedString("bad", comment: "")
    }
  }
}
struct User: Codable, Hashable, Identifiable {
  let id: Int; var name: String; var at: Date?; var url: URL?
  enum CodingKeys: String, CodingKey { case id, name, at = "created_at", url }
}
actor Store {
  private var users: [Int: User] = [:]
  func load(_ session: URLSession = .shared) async throws -> [User] {
    var c = URLComponents(string: "https://example.com/users")!
    c.queryItems = [URLQueryItem(name: "page", value: "1")]
    var r = URLRequest(url: c.url!)
    r.allHTTPHeaderFields = ["Accept": "application/json"]
    let (data, response) = try await session.data(for: r)
    guard let h = response as? HTTPURLResponse, 200..<300 ~= h.statusCode else { throw APIError.bad }
    let d = JSONDecoder()
    d.dateDecodingStrategy = .iso8601
    d.keyDecodingStrategy = .convertFromSnakeCase
    let list = try d.decode([User].self, from: data)
    for u in list { users[u.id] = u }
    try await Task.sleep(nanoseconds: 1)
    return try await withThrowingTaskGroup(of: User.self) { g in
      list.forEach { u in g.addTask { u } }; return try await g.reduce(into: []) { $0.append($1) }
    }
  }
}
@MainActor final class ViewModel: NSObject, CLLocationManagerDelegate {
  private let manager = CLLocationManager()
  @Default(key: "a", value: 1) var count: Int
  var changed: (() -> Void)?
  override init() {
    super.init(); manager.delegate = self; manager.desiredAccuracy = kCLLocationAccuracyBest; manager.requestWhenInUseAuthorization()
  }
  nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
    guard let l = locations.last, l.horizontalAccuracy >= 0 else { return }
    CLGeocoder().reverseGeocodeLocation(l) { marks, error in print(marks?.first?.locality ?? "", (error as? CLError)?.code == .network) }
    Task { @MainActor in
      self.count += 1; self.changed?()
    }
  }
  nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    switch manager.authorizationStatus {
    case .authorizedAlways, .authorizedWhenInUse: manager.startUpdatingLocation();
    case .denied, .restricted: break;
    case .notDetermined: break;
    @unknown default: break
    }
  }
  nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
    os_log("%{public}@", log: .default, type: .error, error.localizedDescription)
  }
}
final class Stack {
  static let shared = Stack()
  lazy var container: NSPersistentContainer = {
    let c = NSPersistentContainer(name: "Model")
    c.persistentStoreDescriptions.first?.shouldMigrateStoreAutomatically = true
    c.loadPersistentStores { description, error in if let error = error as NSError? { fatalError("\(error), \(error.userInfo)") } }
    c.viewContext.automaticallyMergesChangesFromParent = true
    c.viewContext.mergePolicy = NSMergeByPropertyObjectTrumpMergePolicy
    return c
  }()
  func save() { let c = container.viewContext; guard c.hasChanges else { return }; do { try c.save() } catch { c.rollback() } }
  func add() async throws {
    try await container.performBackgroundTask { c in
      let o = NSEntityDescription.insertNewObject(forEntityName: "A", into: c); o.setValue(1, forKey: "x"); try c.save()
    }
  }
  func controller(_ d: NSFetchedResultsControllerDelegate) throws -> NSFetchedResultsController<NSManagedObject> {
    let r = NSFetchRequest<NSManagedObject>(entityName: "A")
    r.sortDescriptors = [NSSortDescriptor(key: "x", ascending: true)]
    r.predicate = NSPredicate(format: "x > %@", NSNumber(value: 1))
    r.fetchBatchSize = 20
    let c = NSFetchedResultsController(
      fetchRequest: r, managedObjectContext: container.viewContext, sectionNameKeyPath: nil, cacheName: nil)
    c.delegate = d
    try c.performFetch()
    return c
  }
}
@MainActor
final class Pick: UIViewController, PHPickerViewControllerDelegate, UIImagePickerControllerDelegate, UINavigationControllerDelegate,
  CNContactPickerDelegate, MFMailComposeViewControllerDelegate, SKPaymentTransactionObserver, NSFetchedResultsControllerDelegate,
  UIAdaptivePresentationControllerDelegate
{
  func show() {
    var c = PHPickerConfiguration(photoLibrary: .shared()); c.filter = .any(of: [.images, .videos]); c.selectionLimit = 0
    let p = PHPickerViewController(configuration: c); p.delegate = self; p.presentationController?.delegate = self;
    present(p, animated: true)
    let i = UIImagePickerController(); i.sourceType = .camera; i.mediaTypes = [UTType.image.identifier]; i.allowsEditing = true;
    i.delegate = self
    if MFMailComposeViewController.canSendMail() {
      let m = MFMailComposeViewController(); m.setToRecipients(["a"]); m.setMessageBody("x", isHTML: false); m.mailComposeDelegate = self
    }
    SKPaymentQueue.default().add(self)
    let context = LAContext(); var e: NSError?
    if context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &e), context.biometryType == .faceID {
      context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "a") { ok, error in
        DispatchQueue.main.async { print(ok, (error as? LAError)?.code == .userCancel) }
      }
    }
    PHPhotoLibrary.requestAuthorization(for: .readWrite) { s in print(s == .limited) }
    PHPhotoLibrary.shared().performChanges(
      { PHAssetChangeRequest.creationRequestForAsset(from: UIImage()) }, completionHandler: { _, _ in })
    let o = PHFetchOptions(); o.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
    PHAsset.fetchAssets(with: .image, options: o).enumerateObjects { asset, index, stop in
      PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: 1, height: 1), contentMode: .aspectFill, options: nil) {
        image, info in _ = image?.size
      }
    }
    EKEventStore().requestAccess(to: .event) { granted, error in }
    let motion = CMMotionManager(); motion.accelerometerUpdateInterval = 0.1
    motion.startAccelerometerUpdates(to: .main) { data, error in _ = data?.acceleration.x }
    AVCaptureDevice.requestAccess(for: .video) { granted in }
  }
  func capture() throws -> AVCaptureSession {
    let s = AVCaptureSession(); s.beginConfiguration(); s.sessionPreset = .photo
    guard let d = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else { throw APIError.bad }
    let input = try AVCaptureDeviceInput(device: d); if s.canAddInput(input) { s.addInput(input) }
    s.commitConfiguration(); let l = AVCaptureVideoPreviewLayer(session: s); l.videoGravity = .resizeAspectFill
    return s
  }
  func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
    picker.dismiss(animated: true)
    for r in results where r.itemProvider.canLoadObject(ofClass: UIImage.self) {
      r.itemProvider.loadObject(ofClass: UIImage.self) { object, error in _ = object as? UIImage }
    }
  }
  func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any])
  { _ = info[.editedImage] as? UIImage ?? info[.originalImage] as? UIImage }
  func contactPicker(_ picker: CNContactPickerViewController, didSelect contact: CNContact) {
    _ = contact.phoneNumbers.first?.value.stringValue; _ = CNContactFormatter.string(from: contact, style: .fullName)
  }
  func mailComposeController(_ controller: MFMailComposeViewController, didFinishWith result: MFMailComposeResult, error: Error?) {
    if result == .sent { controller.dismiss(animated: true) }
  }
  func paymentQueue(_ queue: SKPaymentQueue, updatedTransactions transactions: [SKPaymentTransaction]) {
    for t in transactions {
      switch t.transactionState {
      case .purchased, .restored: queue.finishTransaction(t);
      case .failed: print((t.error as? SKError)?.code == .paymentCancelled);
      default: break
      }
    }
  }
  func controller(
    _ c: NSFetchedResultsController<NSFetchRequestResult>, didChange o: Any, at i: IndexPath?, for type: NSFetchedResultsChangeType,
    newIndexPath n: IndexPath?
  ) {
    switch type {
    case .insert, .delete, .move, .update: break;
    @unknown default: break
    }
  }
  func controllerDidChangeContent(_ controller: NSFetchedResultsController<NSFetchRequestResult>) {}
  func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {}
}
func loops() {
  let group = DispatchGroup(), q = DispatchQueue.global(qos: .userInitiated), s = DispatchSemaphore(value: 1)
  group.enter(); q.async(group: group) { group.leave() }; group.notify(queue: .main) {}; _ = group.wait(timeout: .now() + .milliseconds(5));
  s.wait(); s.signal()
  let t = DispatchSource.makeTimerSource(queue: q); t.schedule(deadline: .now(), repeating: .seconds(1), leeway: .milliseconds(10));
  t.setEventHandler {}; t.resume(); t.cancel()
  let w = DispatchWorkItem {}; q.asyncAfter(deadline: .now() + 0.3, execute: w); w.cancel(); q.sync(flags: .barrier) {};
  DispatchQueue.concurrentPerform(iterations: 2) { _ in }
  dispatchPrecondition(condition: .notOnQueue(.main)); let k = DispatchSpecificKey<Int>(); q.setSpecific(key: k, value: 1);
  _ = DispatchQueue.getSpecific(key: k)
  let log = Logger(subsystem: Bundle.main.bundleIdentifier!, category: "a");
  log.info("x \(1, privacy: .public) \("s", align: .left(columns: 3))"); os_signpost(.begin, log: .default, name: "a")
  for await_ in stride(from: 0, to: 1, by: 1) { _ = await_ }
  Task { for await n in NotificationCenter.default.notifications(named: UIApplication.didBecomeActiveNotification) { print(n.name) } }
  Task.detached(priority: .background) { await MainActor.run { UIApplication.shared.applicationIconBadgeNumber = 0 } }
}
