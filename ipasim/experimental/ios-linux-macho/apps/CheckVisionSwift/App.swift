// Vision's Swift API of iOS 18 beside the older one, and VisionKit on a device that can do none of it.
import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit
import Vision
import VisionKit

nonisolated(unsafe) var passed = 0, failed = 0
@MainActor func expect<T: Equatable>(_ got: T, _ want: T, line: Int = #line) {
    if got == want { passed += 1 } else { failed += 1; Swift.print("FAIL main.swift:\(line): got \(got), not \(want)") }
}
@MainActor func expectError(_ what: String, line: Int = #line, _ body: () async throws -> Void) async {
    do { try await body(); expect("no error", what, line: line) } catch { expect(String(String(describing: error).prefix(what.count)), what, line: line) }
}

func code(_ text: String, side: CGFloat) -> CGImage {
    let f = CIFilter.qrCodeGenerator()
    (f.message, f.correctionLevel) = (Data(text.utf8), "M")
    let small = f.outputImage!, k = side / small.extent.width
    return CIContext().createCGImage(small.transformed(by: CGAffineTransform(scaleX: k, y: k)), from: CGRect(x: 0, y: 0, width: side, height: side))!
}
/// A code at the top left, one at the bottom right.
@MainActor func sheet() -> CGImage {
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    return UIGraphicsImageRenderer(size: CGSize(width: 400, height: 600), format: format).image { c in
        UIColor.white.setFill()
        c.fill(CGRect(x: 0, y: 0, width: 400, height: 600))
        UIImage(cgImage: code("first", side: 150)).draw(at: CGPoint(x: 20, y: 20))
        UIImage(cgImage: code("second", side: 150)).draw(at: CGPoint(x: 230, y: 430))
    }.cgImage!
}
/// Paper on a table.
@MainActor func paper() -> CGImage {
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    return UIGraphicsImageRenderer(size: CGSize(width: 400, height: 400), format: format).image { c in
        UIColor.darkGray.setFill()
        c.fill(CGRect(x: 0, y: 0, width: 400, height: 400))
        UIColor.white.setFill()
        c.fill(CGRect(x: 100, y: 50, width: 200, height: 280))
    }.cgImage!
}

@MainActor func geometry() {
    let r = NormalizedRect(x: 0.25, y: 0.5, width: 0.5, height: 0.25), size = CGSize(width: 400, height: 200)
    expect(r.toImageCoordinates(size), CGRect(x: 100, y: 100, width: 200, height: 50))
    expect(r.toImageCoordinates(size, origin: .upperLeft), CGRect(x: 100, y: 50, width: 200, height: 50))
    expect(r.verticallyFlipped(), NormalizedRect(x: 0.25, y: 0.25, width: 0.5, height: 0.25))
    expect(NormalizedRect(imageRect: CGRect(x: 100, y: 100, width: 200, height: 50), in: size), r)
    expect(NormalizedRect.fullImage.toImageCoordinates(from: r, imageSize: size), CGRect(x: 100, y: 100, width: 200, height: 50))
    let p = NormalizedPoint(x: 0.5, y: 0.5)
    expect(p.toImageCoordinates(from: r, imageSize: size), CGPoint(x: 200, y: 125))
    expect(p.toImageCoordinates(from: r, imageSize: size, origin: .upperLeft), CGPoint(x: 200, y: 75))
    expect(NormalizedPoint(imagePoint: CGPoint(x: 200, y: 125), in: size, normalizedTo: r), p)
    expect(try! JSONDecoder().decode(NormalizedRect.self, from: JSONEncoder().encode(r)), r)
}

@MainActor func modern() async throws {
    let image = sheet()
    var request = DetectBarcodesRequest()
    expect(request.supportedSymbologies.contains(.qr), true)
    expect(request.supportedSymbologies.contains(.pdf417), true)
    expect(request.supportedSymbologies.contains(.dataMatrix), true)
    expect(request.supportedSymbologies.contains(.microPDF417), false)
    request.symbologies = [.qr]
    let found = try await request.perform(on: image).sorted { $0.topLeft.y > $1.topLeft.y }
    expect(found.map(\.payloadString), ["first", "second"])
    expect(found.map(\.symbology), [.qr, .qr])
    let box = found[0].boundingBox.toImageCoordinates(CGSize(width: 400, height: 600), origin: .upperLeft)
    expect(box.minX > 20 && box.maxX < 170 && box.minY > 20 && box.maxY < 170 && box.width > 100, true)
    expect(found[0].originatingRequestDescriptor, .detectBarcodesRequest(.revision4))
    expect(try JSONDecoder().decode([BarcodeObservation].self, from: JSONEncoder().encode(found)), found)
    request.regionOfInterest = NormalizedRect(x: 0.5, y: 0, width: 0.5, height: 0.5)
    expect(try await request.perform(on: UIImage(cgImage: image).pngData()!).map(\.payloadString), ["second"])
    expect(try await request.perform(on: CIImage(cgImage: image), orientation: .up).count, 1)

    var rectangles = DetectRectanglesRequest()
    rectangles.minimumAspectRatio = 0.3
    let table = ImageRequestHandler(paper())
    let (sheets, codes) = try await table.perform(rectangles, DetectBarcodesRequest())
    expect(codes, [])
    let corner = sheets.first?.topLeft.toImageCoordinates(CGSize(width: 400, height: 400), origin: .upperLeft) ?? .zero
    expect(abs(corner.x - 100) < 3 && abs(corner.y - 50) < 3, true)

    // Text is not read: an error, and the others of the same call still answer.
    await expectError("") { _ = try await RecognizeTextRequest().perform(on: image) }
    do { _ = try await RecognizeTextRequest().perform(on: image); expect("no error", "unsupportedRequest") } catch VisionError.unsupportedRequest { passed += 1 }
    do { _ = try await DetectBarcodesRequest().perform(on: Data("no picture".utf8)); expect("no error", "invalidImage") } catch VisionError.invalidImage { passed += 1 }
    // So with everything that needs a trained model: each names itself, and the app goes on.
    let old = VNRectangleObservation(requestRevision: 1, topLeft: CGPoint(x: 0, y: 1), topRight: CGPoint(x: 1, y: 1), bottomRight: CGPoint(x: 1, y: 0), bottomLeft: .zero)
    let refused: [any VisionRequest] = [
        CalculateImageAestheticsScoresRequest(), ClassifyImageRequest(), DetectAnimalBodyPoseRequest(), DetectContoursRequest(), DetectDocumentSegmentationRequest(),
        DetectFaceCaptureQualityRequest(), DetectFaceLandmarksRequest(), DetectHorizonRequest(), DetectHumanBodyPose3DRequest(), DetectHumanBodyPoseRequest(),
        DetectHumanHandPoseRequest(), DetectHumanRectanglesRequest(), DetectTextRectanglesRequest(), DetectTrajectoriesRequest(trajectoryLength: 6),
        GenerateAttentionBasedSaliencyImageRequest(), GenerateForegroundInstanceMaskRequest(), GenerateImageFeaturePrintRequest(), GenerateObjectnessBasedSaliencyImageRequest(),
        GeneratePersonInstanceMaskRequest(), GeneratePersonSegmentationRequest(), RecognizeAnimalsRequest(), TrackHomographicImageRegistrationRequest(),
        TrackObjectRequest(detectedObject: DetectedObjectObservation(boundingBox: .fullImage)), TrackOpticalFlowRequest(),
        TrackRectangleRequest(detectedRectangle: RectangleObservation(old)), TrackTranslationalImageRegistrationRequest(),
    ]
    var refusals = 0
    for await answer in ImageRequestHandler(image).performAll(refused) {
        guard case .error(let r, VisionError.unsupportedRequest(let why)) = answer else { expect("\(answer)", "a refusal"); continue }
        expect(r.description, refused[refusals].description)
        expect(why.contains("VN"), true)
        refusals += 1
    }
    expect(refusals, 26)
    do { _ = try await DetectHumanBodyPoseRequest().perform(on: image).first?.joint(for: .leftWrist); expect("no error", "unsupportedRequest") } catch VisionError.unsupportedRequest { passed += 1 }
    let pair = TargetedImageRequestHandler(source: image, target: image)
    do { _ = try await pair.perform(TrackOpticalFlowRequest()); expect("no error", "unsupportedRequest") } catch VisionError.unsupportedRequest { passed += 1 }
    var contours = DetectContoursRequest()
    contours.regionOfInterest = NormalizedRect(x: 0.5, y: 0.5, width: 1, height: 1)
    do { _ = try await contours.perform(on: image); expect("no error", "invalidArgument") } catch VisionError.invalidArgument { passed += 1 }

    var answers: [String] = []
    let both: [any VisionRequest] = [DetectBarcodesRequest(), DetectFaceRectanglesRequest()]
    for await answer in ImageRequestHandler(image).performAll(both) {
        switch answer {
        case .detectBarcodes(_, let o): answers.append("\(o.count) codes")
        case .error(let r as DetectFaceRectanglesRequest, VisionError.unsupportedRequest): answers.append("no faces, \(r.revision)")
        default: answers.append("\(answer)")
        }
    }
    expect(answers, ["2 codes", "no faces, revision3"])
}

@MainActor func classic() throws {
    var heard: [String] = []
    let request = VNDetectBarcodesRequest { r, e in heard = (r.results as? [VNBarcodeObservation] ?? []).compactMap(\.payloadStringValue).sorted() }
    request.symbologies = [.qr, .ean13]
    try VNImageRequestHandler(cgImage: sheet(), orientation: .up, options: [:]).perform([request])
    expect(heard, ["first", "second"])
    expect(request.results?.first.map { BarcodeObservation($0).symbology }, .qr)
    do { try VNImageRequestHandler(cgImage: sheet()).perform([VNRecognizeTextRequest()]) } catch {
        expect((error as NSError).domain, VNErrorDomain)
        expect((error as NSError).code, VNErrorCode.unsupportedRequest.rawValue)
    }
}

@MainActor func kit() async {
    expect(DataScannerViewController.isSupported, false)
    expect(DataScannerViewController.isAvailable, false)
    expect(VNDocumentCameraViewController.isSupported, false)
    expect(ImageAnalyzer.isSupported, false)
    expect(Set([DataScannerViewController.RecognizedDataType.barcode(symbologies: [.qr]), .barcode(symbologies: [.qr]), .text()]).count, 2)
    let scanner = DataScannerViewController(recognizedDataTypes: [.barcode()], isHighlightingEnabled: true)
    expect(scanner.qualityLevel, .balanced)
    expect(scanner.isHighlightingEnabled && !scanner.isScanning, true)
    await expectError("unsupported") { try scanner.startScanning() }
    let analyzer = ImageAnalyzer()
    do { _ = try await analyzer.analyze(UIImage(cgImage: paper()), configuration: .init([.text, .machineReadableCode])); expect(false, true) } catch {
        expect(error.localizedDescription, "Image analysis is not supported on this device.")
    }
    let view = UIImageView(), interaction = ImageAnalysisInteraction()
    interaction.preferredInteractionTypes = [.automatic, .visualLookUp]
    view.addInteraction(interaction)
    expect(interaction.view === view, true)
    expect(interaction.activeInteractionTypes.isEmpty && !interaction.hasText(at: .zero), true)
}

/// As apps do it: they ask first, and one that does not is told that it failed.
final class Screen: UIViewController, @preconcurrency VNDocumentCameraViewControllerDelegate {
    let label = UILabel()
    override func viewDidLoad() {
        view.backgroundColor = .systemBackground
        label.text = DataScannerViewController.isSupported ? "Scan" : "No scanner on this device"
        label.frame = CGRect(x: 20, y: 80, width: 350, height: 40)
        let button = UIButton(type: .system, primaryAction: UIAction(title: "Scan paper") { [unowned self] _ in
            let camera = VNDocumentCameraViewController()
            camera.delegate = self
            present(camera, animated: false)
        })
        button.frame = CGRect(x: 20, y: 140, width: 350, height: 44)
        view.addSubview(label)
        view.addSubview(button)
        Task {
            geometry()
            do { try classic(); try await modern() } catch { failed += 1; Swift.print("FAIL \(error)") }
            await kit()
            Swift.print("DONE \(passed) passed, \(failed) failed")
            fflush(stdout)  // a pipe is written in blocks, and the app goes on
        }
    }
    func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: any Error) {
        controller.dismiss(animated: false)
        label.text = "Paper: \((error as NSError).code == VNErrorCode.dataUnavailable.rawValue)"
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
