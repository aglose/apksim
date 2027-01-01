// Attributed strings, fonts, images, drawing and layers.
import CoreText
import ImageIO
import UIKit

func attributed(_ text: String) -> NSAttributedString {
  let paragraph = NSMutableParagraphStyle()
  paragraph.alignment = .center
  paragraph.lineSpacing = 4
  paragraph.lineBreakMode = .byTruncatingTail
  let attributes: [NSAttributedString.Key: Any] = [
    .font: UIFont.preferredFont(forTextStyle: .body), .foregroundColor: UIColor.label, .paragraphStyle: paragraph, .kern: 0.5,
    .underlineStyle: NSUnderlineStyle.single.rawValue, .link: URL(string: "https://example.com")!,
  ]
  let string = NSMutableAttributedString(string: text, attributes: attributes)
  string.addAttribute(.backgroundColor, value: UIColor.yellow, range: NSRange(location: 0, length: 1))
  string.append(NSAttributedString(string: "!"))
  string.enumerateAttribute(.font, in: NSRange(location: 0, length: string.length), options: []) { value, range, stop in
    if (value as? UIFont)?.fontDescriptor.symbolicTraits.contains(.traitBold) == true { stop.pointee = true }
    _ = range.location
  }
  let attachment = NSTextAttachment()
  attachment.image = UIImage(systemName: "star.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .bold))
  attachment.bounds = CGRect(x: 0, y: -2, width: 12, height: 12)
  string.append(NSAttributedString(attachment: attachment))
  let size = string.boundingRect(with: CGSize(width: 200, height: CGFloat.greatestFiniteMagnitude),
                                 options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).size
  _ = (text as NSString).size(withAttributes: [.font: UIFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)])
  print(size.height.rounded(.up))
  return string
}

func html(_ data: Data) throws -> NSAttributedString {
  try NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.html,
                                               .characterEncoding: String.Encoding.utf8.rawValue], documentAttributes: nil)
}

func fonts() -> UIFont {
  let metrics = UIFontMetrics(forTextStyle: .title1)
  let descriptor = UIFontDescriptor.preferredFontDescriptor(withTextStyle: .headline).withSymbolicTraits(.traitItalic)
  let base = UIFont(name: "Helvetica-Bold", size: 20) ?? UIFont(descriptor: descriptor ?? UIFontDescriptor(), size: 0)
  return metrics.scaledFont(for: base, maximumPointSize: 40)
}

func image(_ size: CGSize) -> UIImage {
  let format = UIGraphicsImageRendererFormat.default()
  format.scale = 2
  format.opaque = false
  let renderer = UIGraphicsImageRenderer(size: size, format: format)
  return renderer.image { context in
    UIColor.systemTeal.setFill()
    context.fill(CGRect(origin: .zero, size: size))
    let cg = context.cgContext
    cg.saveGState()
    cg.setLineWidth(2)
    cg.setLineCap(.round)
    cg.setStrokeColor(UIColor.black.cgColor)
    cg.move(to: .zero)
    cg.addLine(to: CGPoint(x: size.width, y: size.height))
    cg.strokePath()
    cg.addArc(center: CGPoint(x: 10, y: 10), radius: 5, startAngle: 0, endAngle: 2 * .pi, clockwise: true)
    cg.fillPath(using: .evenOdd)
    cg.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
    cg.setBlendMode(.multiply)
    let colors = [UIColor.red.cgColor, UIColor.clear.cgColor] as CFArray
    if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
      cg.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: size.height), options: .drawsAfterEndLocation)
    }
    cg.restoreGState()
    let path = UIBezierPath(roundedRect: CGRect(x: 0, y: 0, width: 20, height: 20), byRoundingCorners: [.topLeft, .topRight],
                            cornerRadii: CGSize(width: 4, height: 4))
    path.addCurve(to: .zero, controlPoint1: .zero, controlPoint2: CGPoint(x: 1, y: 1))
    path.stroke()
    ("text" as NSString).draw(at: .zero, withAttributes: nil)
    UIImage(named: "logo")?.draw(in: CGRect(x: 0, y: 0, width: 5, height: 5), blendMode: .normal, alpha: 1)
  }
}

final class Ring: UIView {
  override class var layerClass: AnyClass { CAShapeLayer.self }
  private var shape: CAShapeLayer { layer as! CAShapeLayer }
  var progress: CGFloat = 0 { didSet { setNeedsLayout() } }

  override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: 44) }
  override func layoutSubviews() {
    super.layoutSubviews()
    shape.path = UIBezierPath(arcCenter: CGPoint(x: bounds.midX, y: bounds.midY), radius: bounds.width / 2, startAngle: -.pi / 2,
                              endAngle: progress * 2 * .pi, clockwise: true).cgPath
    shape.fillColor = nil
    shape.strokeColor = tintColor.cgColor
    shape.lineCap = .round
    shape.strokeEnd = progress
    layer.shadowOffset = CGSize(width: 0, height: 2)
    layer.shadowPath = CGPath(rect: bounds, transform: nil)
  }
  override func draw(_ rect: CGRect) {
    guard let context = UIGraphicsGetCurrentContext() else { return }
    context.setFillColor(UIColor(red: 0.5, green: 0.25, blue: 1, alpha: 1).cgColor)
    context.fill(rect.insetBy(dx: 2, dy: 2).integral)
  }
  override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? { super.hitTest(point, with: event) }
  override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
    super.touchesBegan(touches, with: event)
    if let point = touches.first?.location(in: self), bounds.contains(point) { print(point.x) }
  }
  override func sizeThatFits(_ size: CGSize) -> CGSize { CGSize(width: min(size.width, 100), height: 44) }
}

func pixels(_ image: UIImage) -> [UInt8]? {
  guard let cgImage = image.cgImage else { return nil }
  let width = cgImage.width, height = cgImage.height
  var data = [UInt8](repeating: 0, count: width * height * 4)
  let made: Bool = data.withUnsafeMutableBytes { buffer in
    guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
    else { return false }
    context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
    return context.makeImage() != nil
  }
  return made ? data : nil
}

func thumbnail(_ url: URL) -> UIImage? {
  let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 200]
  guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
        let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
  let result = UIImage(cgImage: image, scale: UIScreen.main.scale, orientation: .up)
  let jpeg: Data? = result.jpegData(compressionQuality: 0.8)
  return jpeg.flatMap { UIImage(data: $0) }?.resizableImage(withCapInsets: .zero, resizingMode: .stretch)
}

func lines(_ string: NSAttributedString, in path: CGPath) -> Int {
  let setter = CTFramesetterCreateWithAttributedString(string)
  let frame = CTFramesetterCreateFrame(setter, CFRange(location: 0, length: 0), path, nil)
  return (CTFrameGetLines(frame) as! [CTLine]).count
}
