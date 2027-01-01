// PencilKit as a drawing app uses it: values, pictures and data of drawings, and a canvas with the tool picker.
import PencilKit
import UIKit

nonisolated(unsafe) var passed = 0, failed = 0
@MainActor func expect<T: Equatable>(_ got: T, _ want: T, line: Int = #line) {
    if got == want { passed += 1 } else { failed += 1; Swift.print("FAIL App.swift:\(line): got \(got), not \(want)") }
}
@MainActor func near(_ got: CGFloat, _ want: CGFloat, _ by: CGFloat = 0.01, line: Int = #line) {
    if abs(got - want) <= by { passed += 1 } else { failed += 1; Swift.print("FAIL App.swift:\(line): got \(got), not \(want)") }
}

func path(_ at: [(CGFloat, CGFloat)], width: CGFloat = 10) -> PKStrokePath {
    PKStrokePath(controlPoints: at.enumerated().map { i, p in
        PKStrokePoint(location: CGPoint(x: p.0, y: p.1), timeOffset: Double(i) * 0.1, size: CGSize(width: width, height: width), opacity: 1, force: 1, azimuth: 0,
                      altitude: .pi / 2)
    }, creationDate: Date(timeIntervalSinceReferenceDate: 1000))
}
/// Alpha, red, green and blue of a pixel, 0 to 255, not multiplied.
func pixel(_ image: UIImage, _ x: Int, _ y: Int) -> [Int] {
    var b = [UInt8](repeating: 0, count: 4)
    let c = CGContext(data: &b, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let i = image.cgImage!
    c.draw(i, in: CGRect(x: -x, y: y - i.height + 1, width: i.width, height: i.height))
    let a = Int(b[3])
    return a == 0 ? [0, 0, 0, 0] : [a] + b[0..<3].map { min(255, (Int($0) * 255 + a / 2) / a) }
}

@MainActor func values() throws {
    let line = path([(20, 50), (60, 50), (100, 50), (140, 50), (180, 50)])
    expect(line.count, 5)
    expect(line[1].location, CGPoint(x: 60, y: 50))
    near(line.interpolatedLocation(at: 0).x, 20)
    near(line.interpolatedLocation(at: 2.5).x, 120)
    near(line.interpolatedLocation(at: 4).x, 180)
    near(line.parametricValue(0, offsetBy: .distance(80)), 2, 0.05)
    near(line.parametricValue(1, offsetBy: .time(0.2)), 3, 0.05)
    expect(Array(line.interpolatedPoints(by: .distance(40))).count, 5)
    expect(line.interpolatedPoints(in: 1...3, by: .parametricStep(0.5)).map(\.location.x).count, 5)
    expect(line.map(\.timeOffset).last, 0.4)

    var stroke = PKStroke(ink: PKInk(.pen, color: .red), path: line)
    expect(stroke.renderBounds, CGRect(x: 15, y: 45, width: 170, height: 10))
    stroke.transform = CGAffineTransform(translationX: 0, y: 100)
    expect(stroke.renderBounds.minY, 145)
    expect(stroke.ink.inkType, .pen)
    var drawing = PKDrawing(strokes: [PKStroke(ink: PKInk(.pen, color: .red), path: line)])
    expect(drawing.bounds, CGRect(x: 15, y: 45, width: 170, height: 10))
    drawing.append(PKDrawing(strokes: [stroke]))
    expect(drawing.strokes.count, 2)
    expect(PKDrawing().bounds.isEmpty, true)
    expect(drawing.requiredContentVersion, .version1)
    expect(PKInkingTool(.crayon).requiredContentVersion, .version2)

    // Pictures: ink where the line is, nothing beside it.
    let image = drawing.image(from: CGRect(x: 0, y: 0, width: 200, height: 200), scale: 2)
    expect(image.size, CGSize(width: 200, height: 200))
    expect(image.scale, 2)
    expect(pixel(image, 200, 100), [255, 255, 0, 0])
    expect(pixel(image, 200, 300), [255, 255, 0, 0])
    expect(pixel(image, 200, 80), [0, 0, 0, 0])
    expect(pixel(image, 10, 100), [0, 0, 0, 0])
    expect(pixel(image, 200, 108)[0], 255)
    expect(pixel(image, 200, 112)[0], 0)
    let marker = PKDrawing(strokes: [PKStroke(ink: PKInk(.marker, color: .blue), path: path([(20, 50), (180, 50), (20, 50), (180, 50)], width: 20))])
    let see = pixel(marker.image(from: CGRect(x: 0, y: 0, width: 200, height: 100), scale: 1), 100, 50)
    expect(see[0] > 100 && see[0] < 200, true)  // and not darker for crossing itself
    let small = drawing.transformed(using: CGAffineTransform(scaleX: 0.5, y: 0.5))
    near(small.bounds.width, 85)
    expect(pixel(small.image(from: CGRect(x: 0, y: 0, width: 100, height: 100), scale: 1), 50, 25), [255, 255, 0, 0])

    // In the dark, black ink is white.
    let black = PKDrawing(strokes: [PKStroke(ink: PKInk(.pen, color: .black), path: line)])
    for (style, seen) in [(UIUserInterfaceStyle.light, 0), (.dark, 255)] {
        UITraitCollection(userInterfaceStyle: style).performAsCurrent {
            expect(pixel(black.image(from: CGRect(x: 0, y: 0, width: 200, height: 100), scale: 1), 100, 50), [255, seen, seen, seen])
        }
    }

    // A mask: only the left half shows.
    let half = PKStroke(ink: PKInk(.pen, color: .red), path: line, mask: UIBezierPath(rect: CGRect(x: 0, y: 0, width: 100, height: 100)))
    expect(half.maskedPathRanges.count, 1)
    near(half.maskedPathRanges[0].upperBound, 2, 0.1)
    let cut = PKDrawing(strokes: [half]).image(from: CGRect(x: 0, y: 0, width: 200, height: 100), scale: 1)
    expect(pixel(cut, 60, 50)[0], 255)
    expect(pixel(cut, 140, 50)[0], 0)

    // The data reads back what it was made of.
    let all = drawing.appending(PKDrawing(strokes: [half]))
    let again = try PKDrawing(data: all.dataRepresentation())
    expect(again, all)
    expect(again.strokes[2].mask?.bounds, half.mask?.bounds)
    expect(try JSONDecoder().decode([PKDrawing].self, from: JSONEncoder().encode([all])), [all])
    let archived = try NSKeyedArchiver.archivedData(withRootObject: all as NSObject, requiringSecureCoding: true)
    expect(try NSKeyedUnarchiver.unarchivedObject(ofClass: PKDrawingReference.self, from: archived).map { $0 as PKDrawing }, all)
    do { _ = try PKDrawing(data: Data("wrd\u{f0} something else".utf8)); expect("read", "an error") } catch { passed += 1 }

    // Damaged data is an error, whatever is in it. A property list has no other types than these.
    let form = Data("apksim drawing 1\n".utf8)
    func data(_ change: (inout [String: Any]) -> Void) throws -> Data {
        var list = try PropertyListSerialization.propertyList(from: all.dataRepresentation().dropFirst(form.count), format: nil) as! [[String: Any]]
        change(&list[2])
        return try form + PropertyListSerialization.data(fromPropertyList: list, format: .binary, options: 0)
    }
    expect(try PKDrawing(data: data { _ in }), all)
    var bad = [form + (try PropertyListSerialization.data(fromPropertyList: ["x"], format: .xml, options: 0)), form + Data("nonsense".utf8), form]
    for key in ["ink", "color", "transform", "points", "date", "seed"] {
        bad.append(try data { $0[key] = nil })
        bad.append(try data { $0[key] = [1] })
        bad.append(try data { $0[key] = ["a", "b", "c", "d"] })
    }
    for value in [5, "text", Data([1, 2, 3]), [String: Any]()] as [Any] {
        for key in ["mask", "points", "color", "transform"] { bad.append(try data { $0[key] = value }) }
    }
    bad.append(try data { $0["points"] = withUnsafeBytes(of: Double.nan) { Data($0) } + (($0["points"] as! Data).dropFirst(8)) })
    for (i, d) in bad.enumerated() { do { _ = try PKDrawing(data: d); expect("read", "an error for \(i)") } catch { passed += 1 } }

    // Of several erasers the one of that kind is picked, and the others stay what they are.
    let erasers = PKToolPicker(toolItems: [PKToolPickerInkingItem(type: .pen), PKToolPickerEraserItem(type: .bitmap), PKToolPickerEraserItem(type: .vector)])
    erasers.selectedTool = PKEraserTool(.vector)
    expect(erasers.selectedToolItemIdentifier, erasers.toolItems[2].identifier)
    expect((erasers.toolItems[1] as? PKToolPickerEraserItem)?.eraserTool.eraserType, .bitmap)
    erasers.selectedTool = PKEraserTool(.bitmap, width: 40)
    expect((erasers.toolItems[1] as? PKToolPickerEraserItem)?.eraserTool.width, 40)
    expect((erasers.selectedTool as? PKEraserTool)?.eraserType, .bitmap)

    var tool = PKInkingTool(.pen, color: .green, width: 5)
    tool.width = 1000
    expect(tool.width, PKInkingTool.InkType.pen.validWidthRange.upperBound)
    expect(PKInkingTool(.marker).width, PKInkingTool.InkType.marker.defaultWidth)
    expect(PKEraserTool(.vector).eraserType, .vector)
    var white: CGFloat = 0
    PKInkingTool.convertColor(.black, from: .light, to: .dark).getWhite(&white, alpha: nil)
    expect(white, 1)
}

final class Screen: UIViewController, PKCanvasViewDelegate, PKToolPickerObserver {
    let canvas = PKCanvasView(), picker = PKToolPicker(), label = UILabel(), picture = UIImageView()
    var log = "", saved = Data()

    override func viewDidLoad() {
        view.backgroundColor = .systemBackground
        label.frame = CGRect(x: 10, y: 50, width: 180, height: 24)
        label.font = .systemFont(ofSize: 14)
        canvas.frame = CGRect(x: 0, y: 120, width: view.bounds.width, height: view.bounds.height - 120)
        canvas.contentSize = CGSize(width: view.bounds.width, height: 2000)
        canvas.contentInsetAdjustmentBehavior = .never
        canvas.backgroundColor = .clear
        canvas.drawingPolicy = .anyInput
        canvas.maximumZoomScale = 3
        canvas.minimumZoomScale = 0.5
        canvas.delegate = self
        canvas.tool = PKInkingTool(.pen, color: .black, width: 6)
        view.addSubview(canvas)
        view.addSubview(label)
        picture.frame = CGRect(x: 300, y: 130, width: 80, height: 80)
        picture.layer.borderWidth = 1
        view.addSubview(picture)
        for (i, (title, action)) in [("Rub", rub), ("Whole", whole), ("Undo", undo), ("Redo", redo), ("Save", save), ("Load", load), ("Pick", pick), ("Zoom", zoom)].enumerated() {
            let b = UIButton(type: .system, primaryAction: UIAction(title: title) { _ in action() })
            b.frame = CGRect(x: 4 + i * 48, y: 78, width: 48, height: 36)
            view.addSubview(b)
        }
        for (i, (title, action)) in [("Wide", wide), ("Thin", thin), ("Out", out), ("Back", back)].enumerated() {
            let b = UIButton(type: .system, primaryAction: UIAction(title: title) { _ in action() })
            b.frame = CGRect(x: 196 + i * 48, y: 46, width: 48, height: 32)
            view.addSubview(b)
        }
        do { try values() } catch { failed += 1; Swift.print("FAIL \(error)") }
        Swift.print("DONE \(passed) passed, \(failed) failed")
        fflush(stdout)
        show()
    }
    func show() { label.text = "\(canvas.drawing.strokes.count) strokes \(log)" }
    func rub() { canvas.tool = PKEraserTool(.bitmap, width: 30) }
    func whole() { canvas.tool = PKEraserTool(.vector) }
    func undo() { canvas.undoManager?.undo() }
    func redo() { canvas.undoManager?.redo() }
    func save() {
        saved = canvas.drawing.dataRepresentation()
        picture.image = canvas.drawing.image(from: CGRect(x: 0, y: 0, width: 400, height: 400), scale: 1)
        canvas.drawing = PKDrawing()
    }
    func load() { if !saved.isEmpty { canvas.drawing = try! PKDrawing(data: saved) } }
    func pick() {
        picker.addObserver(canvas)
        picker.addObserver(self)
        picker.setVisible(true, forFirstResponder: canvas)
        canvas.becomeFirstResponder()
    }
    func zoom() {
        canvas.zoomScale = 2
        canvas.contentOffset = .zero
    }
    func wide() { canvas.tool = PKInkingTool(.pen, color: .black, width: 25) }
    func thin() { canvas.tool = PKEraserTool(.bitmap, width: 5) }
    func out() { canvas.zoomScale = 0.5 }  // the offset stays (0, 0)
    func back() {
        canvas.zoomScale = 1
        canvas.contentOffset = .zero
    }
    func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) { log += "b" }
    func canvasViewDidEndUsingTool(_ canvasView: PKCanvasView) { log += "e"; show() }
    func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) { log = String(log.suffix(6)) + "d"; show() }
    func toolPickerVisibilityDidChange(_ toolPicker: PKToolPicker) {
        log = toolPicker.isVisible && toolPicker.frameObscured(in: canvas).height > 90 ? "picker" : "no picker"
        show()
    }
    func toolPickerSelectedToolDidChange(_ toolPicker: PKToolPicker) {
        if let t = canvas.tool as? PKInkingTool { log = t.inkType == .marker ? "marker" : "other" }
        if canvas.tool is PKEraserTool { log = "eraser" }
        show()
    }
}
@main final class App: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        window = UIWindow(frame: UIScreen.main.bounds)
        window?.rootViewController = Screen()
        window?.makeKeyAndVisible()
        return true
    }
}
