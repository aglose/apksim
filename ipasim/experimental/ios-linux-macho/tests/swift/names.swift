// Names of Swift 4.2 and later that differ from what the Objective-C ones would give.
import AVFoundation
import CoreData
import MapKit
import UIKit
import UIKit.UIGestureRecognizerSubclass

final class HoldRecognizer: UIGestureRecognizer {
  override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) { state = .began }
  override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { state = .ended }
}

@MainActor func controls(in view: UIView, scene: UIWindowScene) {
  let spinner = UIActivityIndicatorView(style: .medium)
  spinner.style = .large
  view.addSubview(spinner)
  UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.5)
  let blur = UIBlurEffect(style: .systemMaterial)
  view.addSubview(UIVisualEffectView(effect: UIVibrancyEffect(blurEffect: blur, style: .label)))
  _ = UIVibrancyEffect(blurEffect: blur)
  scene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait))
  scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscape)) { error in print(error.localizedDescription) }
}

@MainActor func search(on map: MKMapView, line: MKPolyline) {
  map.addOverlay(line)
  map.addOverlay(line, level: .aboveLabels)
  map.addOverlays([line])
  map.removeOverlay(line)
  map.removeOverlays(map.overlays)
  let request = MKLocalSearch.Request()
  request.naturalLanguageQuery = "coffee"
  MKLocalSearch(request: request).start { (response: MKLocalSearch.Response?, error) in print(response?.mapItems.count ?? 0, error ?? "") }
}

final class Scanner: NSObject, AVCapturePhotoCaptureDelegate, AVCaptureMetadataOutputObjectsDelegate, AVCaptureVideoDataOutputSampleBufferDelegate {
  // Under another name than the protocol's the compiler would only warn, and the method would never be called.
  static let photo: (AVCapturePhotoCaptureDelegate) -> ((AVCapturePhotoOutput, AVCapturePhoto, Error?) -> Void)? =
    { $0.photoOutput(_:didFinishProcessingPhoto:error:) }
  static let codes: (AVCaptureMetadataOutputObjectsDelegate) -> ((AVCaptureMetadataOutput, [AVMetadataObject], AVCaptureConnection) -> Void)? =
    { $0.metadataOutput(_:didOutput:from:) }
  static let frames: (AVCaptureVideoDataOutputSampleBufferDelegate) -> ((AVCaptureOutput, CMSampleBuffer, AVCaptureConnection) -> Void)? =
    { $0.captureOutput(_:didOutput:from:) }

  func observe() {
    let center = NotificationCenter.default
    center.addObserver(self, selector: #selector(interrupted), name: AVAudioSession.interruptionNotification, object: nil)
    center.addObserver(self, selector: #selector(interrupted), name: AVAudioSession.routeChangeNotification, object: nil)
    center.addObserver(self, selector: #selector(interrupted), name: AVAudioSession.mediaServicesWereResetNotification, object: nil)
  }
  @objc private func interrupted(_ note: Notification) {}
}

@MainActor func show(_ reference: NSDiffableDataSourceSnapshotReference, in source: UITableViewDiffableDataSource<String, NSManagedObjectID>) {
  let snapshot = reference as NSDiffableDataSourceSnapshot<String, NSManagedObjectID>
  source.apply(snapshot, animatingDifferences: true)
  _ = snapshot as NSDiffableDataSourceSnapshotReference
}

/// The limits of C, which are macros.
func limits() -> [Any] {
  let whole: (UInt32, Int32, Int64, UInt64, UInt) = (UINT32_MAX, INT32_MIN, INT64_MIN, UINT64_MAX, SIZE_MAX)
  return [whole, INTPTR_MAX, UINT8_MAX, INT16_MIN, INT_MAX, LONG_MAX, CHAR_BIT, RAND_MAX, PATH_MAX, DBL_MAX, FLT_EPSILON, DBL_DIG, M_PI]
}
