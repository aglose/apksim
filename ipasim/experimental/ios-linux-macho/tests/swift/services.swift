// Core Data, Core Location, maps, photos, the web, the camera, purchases, contacts and the keychain.
import AVFoundation
import AVKit
import Contacts
import CoreData
import CoreImage
import CoreLocation
import LocalAuthentication
import MapKit
import Photos
import PhotosUI
import SafariServices
import Security
import StoreKit
import UIKit
import UniformTypeIdentifiers
import WebKit

@objc(Note) final class Note: NSManagedObject {
  @NSManaged var title: String?
  @NSManaged var created: Date
}

final class Store: NSObject, NSFetchedResultsControllerDelegate {
  lazy var container: NSPersistentContainer = {
    let container = NSPersistentContainer(name: "Model")
    container.loadPersistentStores { description, error in
      if let error = error as NSError? { fatalError("\(description.url as Any) \(error.userInfo)") }
    }
    container.viewContext.automaticallyMergesChangesFromParent = true
    container.viewContext.mergePolicy = NSMergeByPropertyObjectTrumpMergePolicy
    return container
  }()

  func notes() throws -> [Note] {
    let request = NSFetchRequest<Note>(entityName: "Note")
    request.sortDescriptors = [NSSortDescriptor(key: "created", ascending: false), NSSortDescriptor(keyPath: \Note.title, ascending: true)]
    request.predicate = NSPredicate(format: "title != nil")
    request.fetchLimit = 20
    let context = container.viewContext
    let count = try context.count(for: request)
    let results = NSFetchedResultsController(fetchRequest: request, managedObjectContext: context, sectionNameKeyPath: nil, cacheName: nil)
    results.delegate = self
    try results.performFetch()
    print(results.fetchedObjects?.count ?? count, results.sections?[0].numberOfObjects ?? 0)
    return try context.fetch(request)
  }
  func add() {
    container.performBackgroundTask { context in
      let note = Note(context: context)
      note.title = "New"
      if context.hasChanges { try? context.save() }
      context.delete(note)
      context.perform { context.reset() }
      context.performAndWait { context.rollback() }
    }
  }
  func controller(_ controller: NSFetchedResultsController<NSFetchRequestResult>, didChange anObject: Any, at indexPath: IndexPath?,
                  for type: NSFetchedResultsChangeType, newIndexPath: IndexPath?) {
    switch type {
    case .insert, .delete, .move, .update: break
    @unknown default: break
    }
  }
}

final class Place: NSObject, CLLocationManagerDelegate, MKMapViewDelegate, MKAnnotation {
  let manager = CLLocationManager()
  var coordinate = CLLocationCoordinate2D(latitude: 37.3, longitude: -122)
  let title: String? = "Place"

  func start(_ map: MKMapView) {
    manager.delegate = self
    manager.desiredAccuracy = kCLLocationAccuracyBest
    manager.distanceFilter = 10
    manager.requestWhenInUseAuthorization()
    manager.startUpdatingLocation()
    map.delegate = self
    map.showsUserLocation = true
    map.setRegion(MKCoordinateRegion(center: coordinate, latitudinalMeters: 500, longitudinalMeters: 500), animated: true)
    map.addAnnotation(self)
  }
  func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
    guard let last = locations.last else { return }
    print(last.coordinate.latitude, last.distance(from: CLLocation(latitude: 0, longitude: 0)), last.horizontalAccuracy)
    CLGeocoder().reverseGeocodeLocation(last) { placemarks, error in print(placemarks?.first?.locality ?? "", error as Any) }
  }
  func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
    if (error as? CLError)?.code == .denied { manager.stopUpdatingLocation() }
  }
  func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    switch manager.authorizationStatus {
    case .authorizedAlways, .authorizedWhenInUse: break
    case .notDetermined, .restricted, .denied: break
    @unknown default: break
    }
  }
  func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
    let view = mapView.dequeueReusableAnnotationView(withIdentifier: "pin") as? MKMarkerAnnotationView
      ?? MKMarkerAnnotationView(annotation: annotation, reuseIdentifier: "pin")
    view.canShowCallout = true
    return view
  }
}

final class Web: UIViewController, WKNavigationDelegate, WKScriptMessageHandler, PHPickerViewControllerDelegate,
  UIImagePickerControllerDelegate, UINavigationControllerDelegate {
  override func viewDidLoad() {
    super.viewDidLoad()
    let configuration = WKWebViewConfiguration()
    configuration.userContentController.add(self, name: "app")
    configuration.allowsInlineMediaPlayback = true
    let web = WKWebView(frame: view.bounds, configuration: configuration)
    web.navigationDelegate = self
    web.load(URLRequest(url: URL(string: "https://example.com")!))
    web.loadHTMLString("<p>", baseURL: nil)
    web.evaluateJavaScript("document.title") { result, error in print(result as Any, error as Any) }
    view.addSubview(web)
  }
  func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
               decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
    decisionHandler(navigationAction.navigationType == .linkActivated ? .cancel : .allow)
  }
  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {}
  func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {}
  func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
    print(message.name, message.body)
  }
  func pick() {
    var configuration = PHPickerConfiguration(photoLibrary: .shared())
    configuration.filter = .images
    configuration.selectionLimit = 0
    let picker = PHPickerViewController(configuration: configuration)
    picker.delegate = self
    present(picker, animated: true)
    present(SFSafariViewController(url: URL(string: "https://example.com")!), animated: true)
    guard UIImagePickerController.isSourceTypeAvailable(.camera) else { return }
    let camera = UIImagePickerController()
    camera.sourceType = .camera
    camera.mediaTypes = [UTType.image.identifier]
    camera.delegate = self
  }
  func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
    picker.dismiss(animated: true)
    guard let provider = results.first?.itemProvider, provider.canLoadObject(ofClass: UIImage.self) else { return }
    provider.loadObject(ofClass: UIImage.self) { object, error in print(object as? UIImage as Any, error as Any) }
  }
  func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
    print(info[.originalImage] as? UIImage as Any)
  }
}

func photos() {
  PHPhotoLibrary.requestAuthorization { status in
    guard status == .authorized || status == .limited else { return }
    let options = PHFetchOptions()
    options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
    let assets = PHAsset.fetchAssets(with: .image, options: options)
    assets.enumerateObjects { asset, index, stop in
      PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: 100, height: 100), contentMode: .aspectFill, options: nil) {
        image, info in print(image as Any, info as Any, index)
      }
      stop.pointee = true
    }
  }
}

final class Media: NSObject, AVAudioPlayerDelegate, AVCaptureMetadataOutputObjectsDelegate, SKPaymentTransactionObserver, SKProductsRequestDelegate {
  let player = AVPlayer(url: URL(string: "https://example.com/a.mp4")!)
  let session = AVCaptureSession()

  func play(in view: UIView) throws {
    try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [.mixWithOthers])
    try AVAudioSession.sharedInstance().setActive(true)
    let sound = try AVAudioPlayer(contentsOf: URL(fileURLWithPath: "/a.mp3"))
    sound.delegate = self
    sound.play()
    let layer = AVPlayerLayer(player: player)
    layer.videoGravity = .resizeAspectFill
    view.layer.addSublayer(layer)
    player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 1, preferredTimescale: 600), queue: .main) { time in print(time.seconds) }
    player.seek(to: .zero)
    player.play()
    let controller = AVPlayerViewController()
    controller.player = player
    NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: player.currentItem, queue: nil) { _ in }
    guard let device = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: device),
          session.canAddInput(input) else { return }
    session.addInput(input)
    let output = AVCaptureMetadataOutput()
    session.addOutput(output)
    output.setMetadataObjectsDelegate(self, queue: .main)
    output.metadataObjectTypes = [.qr]
    let preview = AVCaptureVideoPreviewLayer(session: session)
    preview.videoGravity = .resizeAspectFill
    session.startRunning()
    AVCaptureDevice.requestAccess(for: .video) { granted in print(granted) }
  }
  func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection) {
    print((metadataObjects.first as? AVMetadataMachineReadableCodeObject)?.stringValue ?? "")
  }
  func speak() {
    let utterance = AVSpeechUtterance(string: "Hello")
    utterance.voice = AVSpeechSynthesisVoice(language: "en-US")
    AVSpeechSynthesizer().speak(utterance)
  }
  func buy() {
    let request = SKProductsRequest(productIdentifiers: ["a"])
    request.delegate = self
    request.start()
    SKPaymentQueue.default().add(self)
  }
  func productsRequest(_ request: SKProductsRequest, didReceive response: SKProductsResponse) {
    if let product = response.products.first, SKPaymentQueue.canMakePayments() {
      print(product.price, product.priceLocale)
      SKPaymentQueue.default().add(SKPayment(product: product))
    }
  }
  func paymentQueue(_ queue: SKPaymentQueue, updatedTransactions transactions: [SKPaymentTransaction]) {
    for transaction in transactions where transaction.transactionState == .purchased { queue.finishTransaction(transaction) }
  }
}

func keychain(_ data: Data) -> Data? {
  let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: "user", kSecValueData as String: data]
  SecItemDelete(query as CFDictionary)
  guard SecItemAdd(query as CFDictionary, nil) == errSecSuccess else { return nil }
  var item: CFTypeRef?
  let status = SecItemCopyMatching(query as CFDictionary, &item)
  return status == errSecSuccess ? item as? Data : nil
}

func faceID() async throws -> Bool {
  let context = LAContext()
  var error: NSError?
  guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) else { return false }
  return try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Sign in")
}

func contacts() throws {
  let store = CNContactStore()
  store.requestAccess(for: .contacts) { _, _ in }
  let keys = [CNContactGivenNameKey, CNContactPhoneNumbersKey] as [CNKeyDescriptor]
  try store.enumerateContacts(with: CNContactFetchRequest(keysToFetch: keys)) { contact, stop in
    print(contact.givenName, contact.phoneNumbers.first?.value.stringValue ?? "")
  }
}

func filtered(_ image: UIImage) -> UIImage? {
  guard let input = CIImage(image: image), let filter = CIFilter(name: "CISepiaTone") else { return nil }
  filter.setValue(input, forKey: kCIInputImageKey)
  filter.setValue(0.8, forKey: kCIInputIntensityKey)
  guard let output = filter.outputImage?.cropped(to: input.extent), let made = CIContext().createCGImage(output, from: output.extent) else { return nil }
  return UIImage(cgImage: made)
}
