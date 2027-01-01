import SwiftUI

// The date that a test chooses, for Swift: who reads it, SwiftUI's texts and TimelineView that show it, and what only counts. The clock is set from
// check.py; CheckClock has the C and Objective-C side.

@main
struct CheckClockSwiftApp: App {
  init() { setvbuf(stdout, nil, _IOLBF, 0) }
  var body: some Scene { WindowGroup { Root() } }
}

let begin = Date(timeIntervalSince1970: 1_773_480_413)       // 2026-03-14T09:26:53Z

struct Root: View {
  @State private var isWide = false
  @State private var heard = 0
  @State private var published = 0
  private let ticks = Timer.publish(every: 60, on: .main, in: .common).autoconnect()
  var body: some View {
    VStack(spacing: 10) {
      Text(Date.now, format: .dateTime.year().month().day().hour().minute())
      TimelineView(.periodic(from: begin, by: 1)) { c in Text("timeline \(Int(c.date.timeIntervalSince(begin)))") }
      TimelineView(.everyMinute) { c in Text("minute \(Int(c.date.timeIntervalSince(begin) + 53) / 60)") }
      TimelineView(.animation) { c in Text("animation \(Int(c.date.timeIntervalSince(begin)))") }
      HStack { Text("since"); Text(begin, style: .timer) }
      HStack { Text("relative"); Text(begin.addingTimeInterval(-7200), style: .relative) }
      HStack { Text("left"); Text(timerInterval: begin ... begin.addingTimeInterval(600), countsDown: true) }
      ProgressView(timerInterval: begin ... begin.addingTimeInterval(600), countsDown: false).frame(width: 300)
      Text("heard \(heard)").onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in heard += 1 }
      Text("published \(published)").onReceive(ticks) { _ in published += 1 }
      Rectangle().fill(.blue).frame(width: isWide ? 300 : 40, height: 20)
      HStack(spacing: 20) {
        Button("Read") { read() }
        Button("Wait") { withAnimation(.linear(duration: 0.4)) { isWide.toggle() } completion: { print("TOOK animation") }; wait() }
        Button("Arm") { arm() }
      }
    }
  }
}

func ms(_ s: Double) -> Int { Int((s * 1000).rounded()) }
func read() {
  var t = timespec()
  clock_gettime(CLOCK_REALTIME, &t)
  let wall = DispatchWallTime.now()
  let components = Calendar.current.dateComponents([.hour, .minute, .second], from: .now)
  print("READ date=\(ms(Date().timeIntervalSince1970)) now=\(ms(Date.now.timeIntervalSince1970)) reference=\(ms(Date.timeIntervalSinceReferenceDate + 978_307_200))",
        "cf=\(ms(CFAbsoluteTimeGetCurrent() + kCFAbsoluteTimeIntervalSince1970)) c=\(t.tv_sec * 1000 + t.tv_nsec / 1_000_000) nsdate=\(ms(NSDate().timeIntervalSince1970))",
        "wall=\(-Int(Int64(bitPattern: wall.rawValue)) / 1_000_000)")
  print("ALSO clock=\(components.hour!):\(components.minute!):\(components.second!) today=\(Calendar.current.isDateInToday(begin))",
        "iso=\(Date.now.formatted(.iso8601))")
}
/// What counts and does not ask for the date.
func wait() {
  let start = ContinuousClock.now, suspending = SuspendingClock.now
  Task {
    try? await Task.sleep(for: .milliseconds(300))
    print("TOOK sleep \(start.duration(to: .now) >= .milliseconds(290)) \(suspending.duration(to: .now) >= .milliseconds(290))")
  }
  DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { print("TOOK after") }
  Timer.scheduledTimer(withTimeInterval: 0.3, repeats: false) { _ in print("TOOK timer") }
}
func arm() {
  DispatchQueue.main.asyncAfter(wallDeadline: .now() + 60) { print("FIRED wall") }
  DispatchQueue.main.asyncAfter(deadline: .now() + 60) { print("FIRED uptime") }
  Timer.scheduledTimer(withTimeInterval: 60, repeats: false) { _ in print("FIRED timer") }
  Task { try? await Task.sleep(for: .seconds(60)); print("FIRED sleep") }
  print("ARMED")
}
