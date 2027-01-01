import Foundation

func checkAsync() async {
  let before = passed + failed
  do {
    let folder = FileManager.default.temporaryDirectory, file = folder.appendingPathComponent("lines-\(UUID().uuidString)")
    try Data("one\ntwo\r\n\nthrée".utf8).write(to: file); defer { try? FileManager.default.removeItem(at: file) }
    var lines: [String] = []; for try await line in file.lines { lines.append(line) }; expect(lines, ["one", "two", "thrée"])
    var count = 0; for try await _ in file.resourceBytes { count += 1 }; expect(count, 16)
    let handle = try FileHandle(forReadingFrom: file); var text = ""; for try await c in handle.bytes.characters { text.append(c) }; expect(text, "one\ntwo\r\n\nthrée")

    let center = NotificationCenter(), name = Notification.Name("ping")
    let task = Task { () -> [Int] in
      var got: [Int] = []
      for await n in center.notifications(named: name) { got.append(n.userInfo?["i"] as? Int ?? -1); if got.count == 3 { break } }
      return got
    }
    try await Task.sleep(nanoseconds: 200_000_000); for i in 1...3 { center.post(name: name, object: nil, userInfo: ["i": i]) }; let got = await task.value; expect(got, [1, 2, 3])

    let url = URL(string: "data:text/plain;base64,SGk=")!; let (data, response) = try await URLSession.shared.data(from: url)
    expect(String(decoding: data, as: UTF8.self), "Hi"); expect(response.mimeType, "text/plain")
    let (saved, _) = try await URLSession.shared.download(from: url); expect(try Data(contentsOf: saved).count, 2)
    do { _ = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:1/")!); fail("connected") } catch let e as URLError { expect(e.code, .cannotConnectToHost) }
    let started = Date(); try await Task.sleep(nanoseconds: 50_000_000); expect(Date().timeIntervalSince(started) >= 0.05)
  } catch { fail("Async threw \(error)") }
  print("Async: \(passed + failed - before)")
}
