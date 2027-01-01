// AVFoundation as Swift code uses it, and SwiftUI's VideoPlayer. Every line that begins with "ok" or "FAIL" is a check; those with "note" say what
// is not documented, to compare a device's log with the runner's.
import AVFoundation
import AVKit
import SwiftUI

@MainActor func check(_ ok: Bool, _ what: String) { print(ok ? "ok \(what)" : "FAIL \(what)") }

/// What observers were told. A class, as their closures may not change a variable of a function.
@MainActor final class Diary { var said: [String] = [] }

@MainActor enum Checks {
  static let url = FileManager.default.temporaryDirectory.appendingPathComponent("film.mp4")

  static func all() async {
    do {
      try Data(base64Encoded: clip, options: .ignoreUnknownCharacters)!.write(to: url)
      try await assets()
      try await metadata()
      await failures()
      await pictures()
      await player()
    } catch {
      print("FAIL \(error)")
    }
    print("DONE")
  }

  static func assets() async throws {
    let asset = AVURLAsset(url: url)
    if case .notYetLoaded = asset.status(of: .duration) { print("ok nothing is loaded yet") } else { print("FAIL loaded already") }
    let duration = try await asset.load(.duration)
    check(abs(duration.seconds - 3) < 0.05, "duration")
    if case .loaded(let same) = asset.status(of: .duration) { check(same == duration, "status(of:)") } else { print("FAIL status(of:)") }
    let (tracks, playable) = try await asset.load(.tracks, .isPlayable)
    check(tracks.count == 2 && playable, "two at once")
    let (locked, rate, volume, transform) = try await asset.load(.hasProtectedContent, .preferredRate, .preferredVolume, .preferredTransform)
    check(!locked && rate == 1 && volume == 1 && transform.isIdentity, "four at once")

    let video = try await asset.loadTracks(withMediaType: .video).first!
    let (size, frames, formats, range) = try await video.load(.naturalSize, .nominalFrameRate, .formatDescriptions, .timeRange)
    check(size == CGSize(width: 160, height: 90) && abs(frames - 25) < 0.01, "size and frame rate")
    check(CMFormatDescriptionGetMediaSubType(formats[0]) == kCMVideoCodecType_H264 && abs(range.duration.seconds - 3) < 0.05, "format and time range")
    let audio = try await asset.loadTracks(withMediaCharacteristic: .audible)
    check(audio.count == 1, "audible tracks")
    let language = try await audio[0].load(.languageCode)
    check(language == "deu", "language")
    let characteristics = try await asset.load(.availableMediaCharacteristicsWithMediaSelectionOptions)
    print("note characteristics with options: \(characteristics.map(\.rawValue))")
    let group = try await asset.loadMediaSelectionGroup(for: .audible)
    check(group == nil && asset.mediaSelectionGroup(forMediaCharacteristic: .audible) == nil, "no choice of sounds")
    let absent = try await asset.loadTrack(withTrackID: 77), there = try await asset.loadTrack(withTrackID: audio[0].trackID)
    check(absent == nil && there == audio[0], "tracks by their number")
  }

  static func metadata() async throws {
    let asset = AVURLAsset(url: url)
    let common = try await asset.load(.commonMetadata)
    let title = AVMetadataItem.metadataItems(from: common, filteredByIdentifier: .commonIdentifierTitle).first
    let text = try await title?.load(.stringValue)
    check(text == "A Small Film", "title")
    let artist = AVMetadataItem.metadataItems(from: common, filteredByIdentifier: .commonIdentifierArtist).first
    let (name, value) = try await (artist?.load(.stringValue), artist?.load(.value))
    check(name == "Nobody" && value as? String == "Nobody", "artist")
    let itunes = try await asset.loadMetadata(for: .iTunesMetadata)
    check(itunes.count >= 2 && itunes.count == asset.metadata(forFormat: .iTunesMetadata).count, "metadata of one format")
  }

  static func failures() async {
    let asset = AVURLAsset(url: url.appendingPathExtension("absent"))
    do {
      _ = try await asset.load(.duration)
      print("FAIL a file that is not there has a duration")
    } catch {
      print("ok no file, no duration")
      print("note an absent file: \((error as NSError).domain) \((error as NSError).code)")
    }
    if case .failed = asset.status(of: .duration) { print("ok it has failed") } else { print("FAIL it has not failed") }
  }

  /// With a decoder there are pictures; without one each request has to fail by itself.
  static func pictures() async {
    let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
    let times = [0, 1, 2].map { CMTime(value: $0, timescale: 1) }
    var asked: [Double] = [], made = 0
    for await one in generator.images(for: times) {
      asked.append(one.requestedTime.seconds)
      if let image = try? one.image, let actual = try? one.actualTime { made += image.width == 160 && actual.isValid ? 1 : 0 }
    }
    check(asked.sorted() == [0, 1, 2], "an answer for each time")
    do {
      let one = try await generator.image(at: .zero)
      check(one.image.width == 160 && made == 3, "pictures")
    } catch {
      check((error as? AVError)?.code == .decoderNotFound && made == 0, "no decoder")
    }
  }

  static func player() async {
    let item = AVPlayerItem(url: url), player = AVPlayer(playerItem: item)
    let diary = Diary()
    var kept: [NSKeyValueObservation] = []
    kept.append(item.observe(\.status, options: [.new]) { i, _ in MainActor.assumeIsolated { diary.said.append("item.status \(i.status.rawValue)") } })
    kept.append(player.observe(\.timeControlStatus, options: [.new]) { p, _ in MainActor.assumeIsolated { diary.said.append("timeControlStatus \(p.timeControlStatus.rawValue)") } })
    kept.append(player.observe(\.rate, options: [.new]) { p, _ in MainActor.assumeIsolated { diary.said.append("rate \(p.rate)") } })
    let sought = await player.seek(to: CMTime(value: 2, timescale: 1), toleranceBefore: .zero, toleranceAfter: .zero)
    check(sought && abs(player.currentTime().seconds - 2) < 0.01, "seek")
    player.play()
    for await _ in NotificationCenter.default.notifications(named: .AVPlayerItemDidPlayToEndTime, object: item).map({ _ in 0 }) { break }
    check(abs(player.currentTime().seconds - 3) < 0.1, "it plays to its end")
    try? await Task.sleep(nanoseconds: 200_000_000)
    check(player.timeControlStatus == .paused && player.rate == 0, "and stops there")
    check(["item.status 1", "rate 1.0", "rate 0.0", "timeControlStatus 0"].allSatisfy(diary.said.contains), "observers")
    print("note the order: \(diary.said.joined(separator: ", "))")
    kept.removeAll()

    // A film that goes away in the middle of a seek, or before it was ready: the call comes back all the same.
    for ready in [true, false] {
      let short = AVPlayer(url: url)
      while ready && short.currentItem?.status != .readyToPlay { try? await Task.sleep(nanoseconds: 10_000_000) }
      let seek = Task { await short.seek(to: CMTime(value: 1, timescale: 1)) }
      while short.currentTime().seconds != 1 { await Task.yield() }  // it has begun
      short.replaceCurrentItem(with: nil)
      _ = await seek.value
      check(short.currentItem == nil, "a seek that is given up, \(ready ? "ready" : "early")")
    }
  }
}

@main
struct CheckMediaApp: App {
  init() { setvbuf(stdout, nil, _IOLBF, 0) }
  var body: some Scene { WindowGroup { Pages() } }
}

struct Pages: View {
  @State private var player: AVPlayer?
  var body: some View {
    VStack(spacing: 20) {
      if let player {
        VideoPlayer(player: player) { Text("over the film").foregroundStyle(.white).frame(maxHeight: .infinity, alignment: .top) }
          .frame(height: 300)
        Button("Remove") { player.pause(); self.player = nil }
      } else {
        Text("no film")
      }
    }
    .task {
      await Checks.all()
      let one = AVPlayer(url: Checks.url)
      one.defaultRate = 0.1  // half a minute, for check.py to find its buttons in
      player = one
    }
  }
}
