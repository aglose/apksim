// The examples of the documentation for UIArrangementViewController, and the shadow of a background and the bars that shrink as values.
import AVFoundation
import ScreenCaptureKit
import UIKit

@MainActor func arrangements(_ controller: UIViewController) {
  guard controller.view.window != nil else { return }  // random input went on to another screen meanwhile
  let two = UIArrangementViewController(), first = UIViewController(), second = UIViewController()
  controller.addChild(two)
  two.view.frame = CGRect(x: 0, y: 0, width: 600, height: 300)
  controller.view.addSubview(two.view)
  two.didMove(toParent: controller)
  defer {
    two.willMove(toParent: nil)
    two.view.removeFromSuperview()
    two.removeFromParent()
  }
  two.setViewController(first, for: .primary)
  two.setViewController(second, for: .secondary)
  expect(two.viewController(for: .primary) === first, true)
  expect(two.placement(for: second), .secondary)
  expect(two.placement(for: controller) == nil, true)

  two.updateArrangement(.overlay)
  two.view.layoutIfNeeded()
  expect(two.state(for: .primary)?.splitAxis, UIAxis([]))
  expect((two.state(for: .primary)?.zIndex ?? 0) > (two.state(for: .secondary)?.zIndex ?? 0), true)
  expect(first.view.frame.size, second.view.frame.size)

  var split = UISplitArrangement.split
  var properties = split.defaultViewProperties
  var range = UISplitArrangement.DimensionRange()
  range.minimum = .absolute(100)
  range.preferred = .fractional(0.25)
  properties.width = range
  split.setViewProperties(properties, for: .primary)
  two.updateArrangement(split.axes(.horizontal))
  two.view.layoutIfNeeded()
  expect(two.state(for: .primary)?.splitAxis, .horizontal)
  expect(abs(first.view.frame.width - 150) < 12, true)
  expect(second.view.frame.width > 400, true)
  two.updateArrangement(.split.axes(.vertical))  // the room is wide, so there is no split
  two.view.layoutIfNeeded()
  expect(two.state(for: .secondary)?.isHidden, true)
  two.updateArrangement(.overlay.axes(.vertical))
  two.view.layoutIfNeeded()
  expect(two.state(for: .secondary)?.isHidden, true)
  expect(two.state(for: .primary)?.isHidden, false)
  var overlay = UIOverlayArrangement.overlay
  var edge = overlay.defaultViewProperties
  edge.edge = .leading
  overlay.setViewProperties(edge, for: .primary)
  two.updateArrangement(overlay, animated: false)
  two.view.layoutIfNeeded()
  expect(two.state(for: .secondary)?.isHidden, false)

  let plain = UIBackgroundConfiguration.clear()
  var shaded = plain
  shaded.shadowProperties.radius = 4
  shaded.shadowProperties.opacity = 0.5
  shaded.shadowProperties.offset = CGSize(width: 1, height: 2)
  expect(shaded.shadowProperties.radius, 4)
  expect(shaded.shadowProperties.offset.height, 2)
  expect(plain.shadowProperties.radius, 0)
  expect(plain == shaded, false)

  var small = UIBarMinimization()
  small.minimizationBehavior = .onScrollDown
  let item = UINavigationItem(title: "a")
  expect(item.navigationBarMinimization, UIBarMinimization())
  item.navigationBarMinimization = small
  expect(item.navigationBarMinimization.minimizationBehavior, .onScrollDown)

  let session = AVAudioSession.sharedInstance()
  expect(session.preferredInput == nil, true)
  expect(session.inputLatency >= 0 && session.maximumOutputNumberOfChannels > 0, true)
  expect(session.isEchoCancelledInputEnabled, false)
}

/// The metrics of a player's item as sequences, with the example of Apple's talk about them; and what an app wants of the picker of ScreenCaptureKit.
@available(iOS 18.0, *)
@MainActor func metrics() async {
  let rate = 8000, bytes = rate * 2
  var wave = Data("RIFF".utf8)
  func add<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { wave.append(contentsOf: $0) } }
  add(UInt32(36 + bytes)); wave += Data("WAVEfmt ".utf8); add(UInt32(16)); add(UInt16(1)); add(UInt16(1))
  add(UInt32(rate)); add(UInt32(rate * 2)); add(UInt16(2)); add(UInt16(16)); wave += Data("data".utf8); add(UInt32(bytes))
  wave += Data(count: bytes)
  let url = FileManager.default.temporaryDirectory.appendingPathComponent("metrics.wav")
  guard (try? wave.write(to: url)) != nil else { return expect("no file", "a file") }
  let item = AVPlayerItem(url: url), player = AVPlayer(playerItem: item)
  let rates = item.metrics(forType: AVMetricPlayerItemRateChangeEvent.self)
  var one = rates.makeAsyncIterator()
  let seeks = item.metrics(forType: AVMetricPlayerItemSeekEvent.self), errors = item.metrics(forType: AVMetricErrorEvent.self)
  // By a name first: Swift 6.2.4 does not find the types when a merged one, whose pack has a class as its bound, is used where it is made.
  let two = rates.chronologicalMerge(with: seeks), more = rates.chronologicalMerge(with: seeks, errors)
  var both = two.makeAsyncIterator(), three = more.makeAsyncIterator()
  player.play()
  if let (event, publisher) = await one.next() {
    expect(event.rate, 1)
    expect(publisher === item, true)
  } else { expect("no event", "an event") }
  let first = await both.next()
  expect(first?.0 is AVMetricPlayerItemRateChangeEvent && first?.1 === item, true)
  // A seek is a change of the rate too, by its class. It comes once.
  _ = await item.seek(to: CMTime(seconds: 0.2, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
  var heard: [AVMetricEvent] = []
  while !(heard.last is AVMetricPlayerItemSeekDidCompleteEvent), heard.count < 20, let e = await both.next()?.0 { heard.append(e) }
  expect(heard.filter { $0 is AVMetricPlayerItemSeekEvent }.count, 1)
  expect(Set(heard.map(ObjectIdentifier.init)).count, heard.count)
  let same = await three.next()
  expect(same?.0 is AVMetricPlayerItemRateChangeEvent, true)
  // Who is cancelled gets the end instead of waiting for good.
  let waits = Task { @MainActor in
    for await _ in item.metrics(forType: AVMetricErrorEvent.self) { return false }
    return true
  }
  await Task.yield()
  waits.cancel()
  expect(await waits.value, true)
  player.pause()

  var wish = SCContentSharingPickerConfiguration()
  wish.showsMicrophoneControl = true
  let picker = SCContentSharingPicker.shared
  expect(picker.configuration == nil, true)
  picker.configuration = wish
  expect(picker.configuration?.showsMicrophoneControl, true)
  expect(picker.defaultConfiguration.showsMicrophoneControl, false)
  expect(picker.isAvailable, false)
}
