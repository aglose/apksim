import PDFKit
import UIKit

var failures = 0
func check(_ ok: Bool, _ what: @autoclosure () -> String, line: Int = #line) {
  if !ok { failures += 1; print("FAIL line \(line): \(what())") }
}
func same<T: Equatable>(_ a: T, _ b: T, _ what: String = "", line: Int = #line) { check(a == b, "\(what) \(a) is not \(b)", line: line) }
func near(_ a: CGFloat, _ b: CGFloat, _ by: CGFloat = 0.5, _ what: String = "", line: Int = #line) { check(abs(a - b) <= by, "\(what) \(a) is not near \(b)", line: line) }

// The numbers that Xcode has for the kinds: check.py compares them with those of our header.
func numbers() {
  func say(_ name: String, _ values: [Int]) { print("NUMBERS \(name) \(values.map(String.init).joined(separator: " "))") }
  say("PDFDisplayMode", [PDFDisplayMode.singlePage, .singlePageContinuous, .twoUp, .twoUpContinuous].map(\.rawValue))
  say("PDFDisplayDirection", [PDFDisplayDirection.vertical, .horizontal].map(\.rawValue))
  say("PDFDisplayBox", [PDFDisplayBox.mediaBox, .cropBox, .bleedBox, .trimBox, .artBox].map(\.rawValue))
  say("PDFInterpolationQuality", [PDFInterpolationQuality.none, .low, .high].map(\.rawValue))
  say("PDFAreaOfInterest", [PDFAreaOfInterest.pageArea, .textArea, .annotationArea, .linkArea, .controlArea, .textFieldArea, .iconArea, .popupArea, .imageArea].map(\.rawValue))
  say("PDFDocumentPermissions", [PDFDocumentPermissions.none, .user, .owner].map(\.rawValue))
  say("PDFAccessPermissions", [PDFAccessPermissions.allowsLowQualityPrinting, .allowsHighQualityPrinting, .allowsDocumentChanges, .allowsDocumentAssembly, .allowsContentCopying, .allowsContentAccessibility, .allowsCommenting, .allowsFormFieldEntry].map { Int($0.rawValue) })
  if #available(iOS 18, *) { say("PDFSelectionGranularity", [PDFSelectionGranularity.character, .word, .line].map { Int($0.rawValue) }) }
  say("PDFThumbnailLayoutMode", [PDFThumbnailLayoutMode.vertical, .horizontal].map(\.rawValue))
  say("PDFActionNamedName", [PDFActionNamedName.none, .nextPage, .previousPage, .firstPage, .lastPage, .goBack, .goForward, .goToPage, .find, .print, .zoomIn, .zoomOut].map(\.rawValue))
  say("PDFBorderStyle", [PDFBorderStyle.solid, .dashed, .beveled, .inset, .underline].map(\.rawValue))
  say("PDFLineStyle", [PDFLineStyle.none, .square, .circle, .diamond, .openArrow, .closedArrow].map(\.rawValue))
  say("PDFMarkupType", [PDFMarkupType.highlight, .strikeOut, .underline, .redact].map(\.rawValue))
  say("PDFTextAnnotationIconType", [PDFTextAnnotationIconType.comment, .key, .note, .help, .newParagraph, .paragraph, .insert].map(\.rawValue))
  say("PDFWidgetControlType", [PDFWidgetControlType.unknownControl, .pushButtonControl, .radioButtonControl, .checkBoxControl].map(\.rawValue))
  say("PDFWidgetCellState", [PDFWidgetCellState.mixedState, .offState, .onState].map(\.rawValue))
}

let font = UIFont(name: "Helvetica", size: 20)!
func written(_ lines: [String], _ size: CGSize, _ context: UIGraphicsPDFRendererContext) {
  context.beginPage(withBounds: CGRect(origin: .zero, size: size), pageInfo: [:])
  for (i, line) in lines.enumerated() { line.draw(at: CGPoint(x: 20, y: 20 + 30 * CGFloat(i)), withAttributes: [.font: font]) }
}
let text = [["The first page", "has three lines", "of plain words"], ["Another page is", "wider than high"], ["Words at the end"]]
func sample() -> Data {
  let format = UIGraphicsPDFRendererFormat()
  format.documentInfo = [kCGPDFContextTitle as String: "A sample", kCGPDFContextAuthor as String: "Nobody"]
  return UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 300, height: 400), format: format).pdfData { c in
    written(text[0], CGSize(width: 300, height: 400), c)
    written(text[1], CGSize(width: 400, height: 300), c)
    written(text[2], CGSize(width: 300, height: 400), c)
  }
}

// A file by hand, for what the renderer does not write.
func file(_ objects: [String]) -> Data {
  var data = Data("%PDF-1.7\n".utf8), places = [Int]()
  for (i, o) in objects.enumerated() {
    places.append(data.count)
    data.append(Data("\(i + 1) 0 obj\n\(o)\nendobj\n".utf8))
  }
  let table = data.count
  data.append(Data("xref\n0 \(objects.count + 1)\n0000000000 65535 f \n".utf8))
  for p in places { data.append(Data((String(repeating: "0", count: 10 - String(p).count) + "\(p) 00000 n \n").utf8)) }
  data.append(Data("trailer << /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(table)\n%%EOF\n".utf8))
  return data
}
func stream(_ entries: String, _ body: String) -> String { "<< \(entries) /Length \(body.utf8.count) >>\nstream\n\(body)\nendstream" }
let formFile = file([
  "<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields [5 0 R 6 0 R 7 0 R 10 0 R 11 0 R 13 0 R] /DA (/Helv 12 Tf 0 0 1 rg) /DR << /Font << /Helv 4 0 R >> >> >> /PageLabels << /Nums [0 << /S /r /St 4 >>] >> /Outlines 14 0 R >>",
  "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 300 400] >>",
  "<< /Type /Page /Parent 2 0 R /CropBox [10 20 290 380] /Rotate 90 /Annots [5 0 R 6 0 R 8 0 R 9 0 R 10 0 R 11 0 R 12 0 R 13 0 R 16 0 R] >>",
  "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
  "<< /Type /Annot /Subtype /Widget /FT /Tx /T (person.name) /TU (Your name) /V (Ann) /DV (Nobody) /MaxLen 12 /Rect [20 340 200 360] /P 3 0 R /MK << /BC [0 0 0] /BG [0.9 0.9 1] >> >>",
  "<< /Type /Annot /Subtype /Widget /FT /Btn /T (agree) /AS /Off /Rect [20 300 40 320] /P 3 0 R /MK << /BC [0 0 0] >> /AP << /N << /Sure 15 0 R /Off 17 0 R >> >> >>",
  "<< /FT /Btn /Ff 49152 /T (size) /V /Small /Kids [8 0 R 9 0 R] >>",
  "<< /Type /Annot /Subtype /Widget /Parent 7 0 R /AS /Small /Rect [20 260 40 280] /P 3 0 R /MK << /BC [0 0 0] >> /AP << /N << /Small 15 0 R /Off 17 0 R >> >> >>",
  "<< /Type /Annot /Subtype /Widget /Parent 7 0 R /AS /Off /Rect [60 260 80 280] /P 3 0 R /MK << /BC [0 0 0] >> /AP << /N << /Large 15 0 R /Off 17 0 R >> >> >>",
  "<< /Type /Annot /Subtype /Widget /FT /Ch /Ff 131072 /T (colour) /Opt [[(r) (Red)] [(g) (Green)]] /V (g) /Rect [20 220 120 240] /P 3 0 R >>",
  "<< /Type /Annot /Subtype /Widget /FT /Btn /Ff 65536 /T (clear) /Rect [20 180 80 200] /P 3 0 R /MK << /CA (Clear) /BG [0.8] >> /A << /S /ResetForm >> >>",
  "<< /Type /Annot /Subtype /Link /Rect [20 140 120 160] /P 3 0 R /A << /S /URI /URI (https://example.com/a) >> /Border [0 0 0] >>",
  "<< /Type /Annot /Subtype /Widget /FT /Tx /Ff 4096 /T (remarks) /Rect [130 40 280 130] /P 3 0 R /MK << /BC [1 0 0] >> /BS << /W 2 /S /D /D [4 2] >> >>",
  "<< /Type /Outlines /Count 1 /First 18 0 R /Last 18 0 R >>",
  stream("/Type /XObject /Subtype /Form /BBox [0 0 20 20]", "0 0.6 0 rg 0 0 20 20 re f"),
  "<< /Type /Annot /Subtype /Text /Rect [220 340 240 360] /T (Bea) /Contents (Look here) /M (D:20240203040506Z) /C [1 0.5 0] /Name /Help /P 3 0 R >>",
  stream("/Type /XObject /Subtype /Form /BBox [0 0 20 20]", "0.6 0 0 rg 0 0 20 20 re f"),
  "<< /Title (Chapter) /Parent 14 0 R /Dest [3 0 R /XYZ 30 200 null] >>",
])

func pixel(_ image: UIImage, _ x: CGFloat, _ y: CGFloat) -> [Int] {  // of a point from the upper left
  var bytes = [UInt8](repeating: 0, count: 4)
  let c = CGContext(data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  let g = image.cgImage!, s = CGFloat(g.width) / image.size.width
  c.draw(g, in: CGRect(x: -x * s, y: -(image.size.height - y) * s, width: CGFloat(g.width), height: CGFloat(g.height)))
  return bytes[0..<3].map(Int.init)
}
func seen(_ page: PDFPage) -> UIImage {
  page.thumbnail(of: { let s = page.bounds(for: .cropBox).size; return page.rotation % 180 == 0 ? s : CGSize(width: s.height, height: s.width) }(), for: .cropBox)
}
func close(_ a: [Int], _ b: [Int]) -> Bool { zip(a, b).allSatisfy { abs($0 - $1) < 12 } }

func documents() {
  let d = PDFDocument(data: sample())!
  same(d.pageCount, 3)
  check(PDFDocument(data: Data("nothing".utf8)) == nil, "what is no file is no document")
  same(d.string ?? "", text.map { $0.joined(separator: "\n") }.joined(separator: "\n"), "the text")
  same(d.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String ?? "", "A sample")
  same(d.isEncrypted, false)
  same(d.isLocked, false)
  same(d.allowsCopying && d.allowsPrinting && d.allowsDocumentChanges, true)
  let p = d.page(at: 0)!, q = d.page(at: 1)!
  check(d.page(at: 0) === p, "a page is the same object each time")
  same(d.index(for: q), 1)
  check(p.document === d && p.label == "1", "its document and label \(p.label ?? "")")
  same(p.bounds(for: .mediaBox), CGRect(x: 0, y: 0, width: 300, height: 400))
  same(q.bounds(for: .cropBox).size, CGSize(width: 400, height: 300))

  // Text and where it is
  same(p.numberOfCharacters, p.string!.utf16.count)
  let first = p.characterBounds(at: 0)
  check(first.minX >= 18 && first.minX < 30 && first.minY > 350 && first.maxY < 385, "the first letter is at \(first)")
  same(p.characterIndex(at: CGPoint(x: first.midX, y: first.midY)), 0)
  same(p.characterIndex(at: CGPoint(x: 290, y: 20)), -1)
  same(p.selectionForWord(at: CGPoint(x: first.midX, y: first.midY))?.string ?? "", "The")
  same(p.selectionForLine(at: CGPoint(x: first.midX, y: first.midY))?.string ?? "", text[0][0])
  let whole = p.selection(for: p.bounds(for: .mediaBox))!
  same(whole.selectionsByLine().map { $0.string ?? "" }, text[0])
  same(p.selection(for: NSRange(location: 4, length: 5))?.string ?? "", "first")
  let s = d.selection(from: p, atCharacterIndex: 4, to: q, atCharacterIndex: 6)!
  same(s.pages.count, 2)
  check(s.string!.hasPrefix("first page") && s.string!.hasSuffix("Another"), "over two pages: \(s.string!)")
  same(s.numberOfTextRanges(on: q), 1)
  same(s.range(at: 0, on: q), NSRange(location: 0, length: 7))
  let word = p.selection(for: NSRange(location: 4, length: 5))!
  word.extend(atStart: 4)
  word.extend(atEnd: 5)
  same(word.string ?? "", text[0][0])
  same(d.selectionForEntireDocument?.pages.count ?? 0, 3)

  // To find
  same(d.findString("page", withOptions: []).count, 2)
  same(d.findString("PAGE", withOptions: .caseInsensitive).compactMap(\.pages.first).map(d.index(for:)), [0, 1])
  same(d.findString("page has", withOptions: []).count, 1, "over the end of a line")
  let one = d.findString("words", fromSelection: nil, withOptions: .caseInsensitive)!
  let two = d.findString("words", fromSelection: one, withOptions: .caseInsensitive)!
  same(d.index(for: two.pages[0]), 2)
  check(d.findString("words", fromSelection: two, withOptions: .caseInsensitive) == nil, "and no more")
  same(d.findString("words", fromSelection: two, withOptions: [.caseInsensitive, .backwards]) ?? two, one)

  // Pages come, go and change places
  let blank = PDFPage()
  d.insert(blank, at: 1)
  same(d.pageCount, 4)
  check(d.page(at: 1) === blank && blank.document === d && d.index(for: q) == 2, "a page in between")
  d.exchangePage(at: 0, withPageAt: 3)
  same(d.page(at: 0)?.string ?? "", text[2][0])
  d.removePage(at: 0)
  check(d.pageCount == 3 && d.page(at: 0) === blank && d.page(at: 2) === p, "after one is gone")
  let picture = UIGraphicsImageRenderer(size: CGSize(width: 50, height: 80)).image { c in UIColor.red.setFill(); c.fill(CGRect(x: 0, y: 0, width: 50, height: 40)) }
  let shot = PDFPage(image: picture)!
  same(shot.bounds(for: .mediaBox).size, CGSize(width: 50, height: 80))
  d.insert(shot, at: 0)
  shot.rotation = 90
  same(seen(shot).size, CGSize(width: 80, height: 50))

  // And written
  d.documentAttributes = [PDFDocumentAttribute.titleAttribute: "Ünder", PDFDocumentAttribute.keywordsAttribute: ["a", "b"], PDFDocumentAttribute.creationDateAttribute: Date(timeIntervalSince1970: 1_000_000)]
  let root = PDFOutline(), chapter = PDFOutline(), part = PDFOutline()
  chapter.label = "Chapter"
  chapter.destination = PDFDestination(page: p, at: CGPoint(x: 10, y: 300))
  part.label = "Pärt"
  part.destination = PDFDestination(page: q, at: CGPoint(x: kPDFDestinationUnspecifiedValue, y: 100))
  chapter.insertChild(part, at: 0)
  chapter.isOpen = true
  root.insertChild(chapter, at: 0)
  d.outlineRoot = root
  p.setBounds(CGRect(x: 10, y: 100, width: 200, height: 290), for: .cropBox)
  let again = PDFDocument(data: d.dataRepresentation()!)!
  same(again.pageCount, 4)
  same(again.page(at: 3)?.string ?? "", text[0].joined(separator: "\n"))
  same(again.page(at: 3)!.bounds(for: .cropBox), CGRect(x: 10, y: 100, width: 200, height: 290))
  same(again.page(at: 0)!.rotation, 90)
  check(close(pixel(seen(again.page(at: 0)!), 60, 25), [255, 0, 0]) && close(pixel(seen(again.page(at: 0)!), 20, 25), [255, 255, 255]), "the turned picture")
  same(again.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String ?? "", "Ünder")
  same(again.documentAttributes?[PDFDocumentAttribute.creationDateAttribute] as? Date ?? Date(), Date(timeIntervalSince1970: 1_000_000))
  let line = again.outlineRoot?.child(at: 0)
  same(line?.label ?? "", "Chapter")
  check(line?.isOpen == true && line?.child(at: 0)?.label == "Pärt" && line?.child(at: 0)?.parent === line, "the outline")
  check(line?.destination?.page === again.page(at: 3) && line?.destination?.point == CGPoint(x: 10, y: 300), "leads to its page")
  check(line?.child(at: 0)?.destination?.point.x == kPDFDestinationUnspecifiedValue, "what was not said")
  same(line!.destination!.compare(PDFDestination(page: again.page(at: 3)!, at: CGPoint(x: 0, y: 200))), .orderedAscending)
  same(again.outlineItem(for: again.page(at: 3)!.selection(for: NSRange(location: 25, length: 3))!)?.label ?? "none", "Pärt", "its line is above the chapter")

  // Locked
  let secret = again.dataRepresentation(options: [PDFDocumentWriteOption.userPasswordOption: "in", PDFDocumentWriteOption.ownerPasswordOption: "all"])!
  let locked = PDFDocument(data: secret)!
  check(locked.isLocked && locked.isEncrypted && locked.string == nil, "it is locked")
  same(locked.unlock(withPassword: "wrong"), false)
  same(locked.unlock(withPassword: "in"), true)
  same(locked.permissionsStatus, .user)
  same(locked.pageCount, 4)
  same(locked.page(at: 3)?.string ?? "", text[0].joined(separator: "\n"))
  let single = PDFDocument(data: again.page(at: 3)!.dataRepresentation!)!
  same(single.string ?? "", text[0].joined(separator: "\n"))
}

final class Stamp: PDFAnnotation {
  override func draw(with box: PDFDisplayBox, in context: CGContext) {
    context.setFillColor(UIColor.blue.cgColor)
    context.fill(bounds)
  }
}
func annotations() {
  let d = PDFDocument(data: sample())!, p = d.page(at: 0)!
  let mark = PDFAnnotation(bounds: CGRect(x: 100, y: 100, width: 60, height: 20), forType: .highlight, withProperties: nil)
  mark.color = .yellow
  same(mark.type ?? "", "Highlight")
  same(mark.markupType, .highlight)
  mark.quadrilateralPoints = [CGPoint(x: 0, y: 20), CGPoint(x: 30, y: 20), CGPoint(x: 0, y: 0), CGPoint(x: 30, y: 0)].map { NSValue(cgPoint: $0) }
  same(mark.value(forAnnotationKey: .quadPoints) as? [CGFloat] ?? [], [100, 120, 130, 120, 100, 100, 130, 100])
  p.addAnnotation(mark)
  check(mark.page === p && p.annotations == [mark] && p.annotation(at: CGPoint(x: 101, y: 101)) === mark, "it is on the page")

  let ink = PDFAnnotation(bounds: CGRect(x: 20, y: 200, width: 100, height: 50), forType: .ink, withProperties: nil)
  let path = UIBezierPath()
  path.move(to: CGPoint(x: 0, y: 25))
  path.addLine(to: CGPoint(x: 100, y: 25))
  ink.add(path)
  ink.color = .red
  let thick = PDFBorder()
  thick.lineWidth = 10
  ink.border = thick
  p.addAnnotation(ink)

  let line = PDFAnnotation(bounds: CGRect(x: 150, y: 200, width: 100, height: 50), forType: .line, withProperties: nil)
  line.startPoint = CGPoint(x: 10, y: 10)
  line.endPoint = CGPoint(x: 90, y: 10)
  line.endLineStyle = .closedArrow
  line.color = .black
  line.interiorColor = .green
  p.addAnnotation(line)

  let round = PDFAnnotation(bounds: CGRect(x: 200, y: 20, width: 60, height: 60), forType: .circle, withProperties: nil)
  round.interiorColor = .cyan
  round.color = .black
  p.addAnnotation(round)

  let note = PDFAnnotation(bounds: CGRect(x: 20, y: 20, width: 150, height: 40), forType: .freeText, withProperties: nil)
  note.contents = "Free words"
  note.font = UIFont(name: "Helvetica", size: 18)
  note.fontColor = .red
  note.color = .white
  note.alignment = .center
  p.addAnnotation(note)
  p.addAnnotation(Stamp(bounds: CGRect(x: 260, y: 360, width: 20, height: 20), forType: .stamp, withProperties: nil))
  let link = PDFAnnotation(bounds: CGRect(x: 20, y: 360, width: 40, height: 20), forType: .link, withProperties: nil)
  link.action = PDFActionGoTo(destination: PDFDestination(page: d.page(at: 2)!, at: CGPoint(x: 0, y: 400)))
  p.addAnnotation(link)

  func look(_ page: PDFPage, _ when: String) {
    let i = seen(page)
    func at(_ x: CGFloat, _ y: CGFloat) -> [Int] { pixel(i, x, 400 - y) }
    check(close(at(115, 110), [255, 255, 0]) && close(at(150, 110), [255, 255, 255]), "\(when): what is marked \(at(115, 110)) \(at(150, 110))")
    check(close(at(70, 228), [255, 0, 0]) && close(at(70, 235), [255, 255, 255]), "\(when): ink")
    check(at(200, 210)[0] < 140 && close(at(230, 50), [0, 255, 255]), "\(when): line and circle \(at(200, 210)) \(at(230, 50))")
    check(close(at(270, 370), [0, 0, 255]), "\(when): what a class draws \(at(270, 370))")
  }
  look(p, "new")
  let again = PDFDocument(data: d.dataRepresentation()!)!, r = again.page(at: 0)!
  look(r, "written")
  same(r.annotations.map { $0.type ?? "" }, ["Highlight", "Ink", "Line", "Circle", "FreeText", "Stamp", "Link"])
  let n = r.annotations
  check(n.allSatisfy { $0.type == "Link" || $0.hasAppearanceStream }, "all have a look")
  same(n[0].quadrilateralPoints?.map(\.cgPointValue) ?? [], [CGPoint(x: 0, y: 20), CGPoint(x: 30, y: 20), CGPoint(x: 0, y: 0), CGPoint(x: 30, y: 0)])
  same(n[1].paths?.count ?? 0, 1)
  same(n[1].border?.lineWidth ?? 0, 10)
  check(n[2].startPoint == CGPoint(x: 10, y: 10) && n[2].endLineStyle == .closedArrow && n[2].startLineStyle == PDFLineStyle.none, "the line")
  check(n[4].contents == "Free words" && n[4].alignment == .center && n[4].font?.pointSize == 18, "the words")
  check((n[6].action as? PDFActionGoTo)?.destination.page === again.page(at: 2), "the link")
  n[1].color = .green
  check(!n[1].hasAppearanceStream, "another colour, another look")
  check(close(pixel(seen(r), 70, 172), [0, 255, 0]), "in green")
  r.removeAnnotation(n[0])
  same(r.annotations.count, 6)
  let burnt = PDFDocument(data: d.dataRepresentation(options: [PDFDocumentWriteOption.burnInAnnotationsOption: true])!)!
  same(burnt.page(at: 0)!.annotations.count, 0)
  look(burnt.page(at: 0)!, "burnt in")

  let own = PDFAnnotation(bounds: .zero, forType: .square, withProperties: nil)
  check(own.setValue([1, 0, 0], forAnnotationKey: .color) && own.color == UIColor(red: 1, green: 0, blue: 0, alpha: 1), "a colour of numbers")
  check(!own.setValue("red", forAnnotationKey: .color), "a word is none")
  check(own.setRect(CGRect(x: 1, y: 2, width: 3, height: 4), forAnnotationKey: .rect) && own.bounds.width == 3, "its bounds by key")
  own.setValue("mine", forAnnotationKey: .name)
  same(own.value(forAnnotationKey: .name) as? String ?? "", "mine")
  own.removeValue(forAnnotationKey: .name)
  check(own.value(forAnnotationKey: .name) == nil, "and gone")
  same(PDFAnnotation.name(for: .openArrow), "OpenArrow")
}

func forms(_ d: PDFDocument, _ when: String) {
  let p = d.page(at: 0)!
  if when == "read" { same(p.label ?? "", "iv") }
  same(p.rotation, 90)
  same(p.bounds(for: .cropBox), CGRect(x: 10, y: 20, width: 280, height: 360))
  func field(_ name: String) -> PDFAnnotation { p.annotations.first { $0.fieldName == name } ?? PDFAnnotation(bounds: .zero, forType: .widget, withProperties: nil) }
  let name = field("person.name"), agree = field("agree"), colour = field("colour"), remarks = field("remarks"), clear = field("clear")
  check(name.widgetFieldType == .text && name.widgetStringValue == "Ann" && name.widgetDefaultStringValue == "Nobody" && name.maximumLength == 12 && !name.isMultiline, "\(when): the name")
  check(name.font?.fontName == "Helvetica" && name.font?.pointSize == 12 && name.fontColor == UIColor(red: 0, green: 0, blue: 1, alpha: 1), "\(when): how it is written \(String(describing: name.font)) \(String(describing: name.fontColor))")
  check(agree.widgetControlType == .checkBoxControl && agree.buttonWidgetStateString == "Sure" && agree.buttonWidgetState == .offState, "\(when): the box")
  let sizes = p.annotations.filter { $0.fieldName == "size" }
  same(sizes.map(\.buttonWidgetStateString), ["Small", "Large"])
  check(sizes.allSatisfy { $0.widgetControlType == .radioButtonControl && !$0.allowsToggleToOff } && sizes.map(\.buttonWidgetState) == [.onState, .offState], "\(when): the two sizes")
  check(colour.widgetFieldType == .choice && !colour.isListChoice && colour.choices == ["Red", "Green"] && colour.values == ["r", "g"] && colour.widgetStringValue == "g", "\(when): the colours")
  check(clear.widgetControlType == .pushButtonControl && clear.caption == "Clear" && clear.action is PDFActionResetForm, "\(when): the button")
  check(remarks.isMultiline && remarks.border?.style == .dashed && remarks.border?.lineWidth == 2 && remarks.border?.dashPattern as? [Int] == [4, 2], "\(when): the remarks")
  let note = p.annotations.first { $0.type == "Text" }
  check(note?.userName == "Bea" && note?.contents == "Look here" && note?.iconType == .help && note?.modificationDate == Date(timeIntervalSince1970: 1_706_933_106), "\(when): the note \(String(describing: note?.modificationDate))")
  same(p.annotations.first { $0.type == "Link" }?.url?.absoluteString ?? "", "https://example.com/a")
  same(d.outlineRoot?.child(at: 0)?.destination?.point ?? .zero, CGPoint(x: 30, y: 200))
  // Turned by 90 degrees clockwise: what is on the left is at the top
  let i = seen(p)
  same(i.size, CGSize(width: 360, height: 280))
  check(close(pixel(i, 270 - 20, 20), [0, 153, 0]) && close(pixel(i, 290, 20), [153, 0, 0]), "\(when): the looks of buttons \(pixel(i, 250, 20)) \(pixel(i, 290, 20))")
}
func allForms() {
  let d = PDFDocument(data: formFile)!
  forms(d, "read")
  let again = PDFDocument(data: d.dataRepresentation()!)!
  forms(again, "written")
  let p = again.page(at: 0)!
  p.annotations.first { $0.fieldName == "person.name" }!.widgetStringValue = "Zoë"
  p.annotations.first { $0.fieldName == "agree" }!.buttonWidgetState = .onState
  let third = PDFDocument(data: again.dataRepresentation()!)!, q = third.page(at: 0)!
  same(q.annotations.first { $0.fieldName == "person.name" }?.widgetStringValue ?? "", "Zoë")
  same(q.annotations.first { $0.fieldName == "agree" }?.buttonWidgetState ?? .offState, .onState)
  check(close(pixel(seen(q), 290, 20), [0, 153, 0]), "the box is green now")
}
// What files get wrong, and what a document must stay right after
func edges() {
  let d = PDFDocument(data: sample())!
  let first = d.page(at: 0)!, last = d.page(at: 2)!
  let link = PDFAnnotation(bounds: CGRect(x: 20, y: 355, width: 150, height: 25), forType: .link, withProperties: nil)
  link.destination = PDFDestination(page: last, at: CGPoint(x: 0, y: 400))
  first.addAnnotation(link)
  let root = PDFOutline(), line = PDFOutline()
  line.label = "End"
  line.destination = PDFDestination(page: last, at: .zero)
  root.insertChild(line, at: 0)
  d.outlineRoot = root
  let copy = d.copy() as! PDFDocument
  same(copy.pageCount, 3, "a copy's pages")
  check(copy.page(at: 0) !== first && copy.page(at: 0)?.document === copy, "which are its own")
  check(copy.page(at: 0)?.annotations.first?.destination?.page === copy.page(at: 2), "its links lead to its own pages")
  check(copy.outlineRoot?.child(at: 0)?.destination?.page === copy.page(at: 2), "and its outline")
  for _ in 0..<3 { d.removePage(at: 0) }
  same(d.pageCount, 0, "all pages gone")
  same(d.string ?? "", "")
  same(copy.string?.hasPrefix(text[0][0]) ?? false, true, "the copy has them still")
  line.removeFromParent()
  line.removeFromParent()
  same(root.numberOfChildren, 0)

  // A view with pages that come late, and one whose pages go
  let view = PDFView(frame: CGRect(x: 0, y: 0, width: 200, height: 300))
  view.usePageViewController(true)
  view.layoutIfNeeded()
  view.document = copy
  view.layoutIfNeeded()
  check(view.currentPage === copy.page(at: 0), "the first page in a pager that was there before")
  view.document = d
  view.layoutIfNeeded()
  check(view.currentPage == nil, "no page of an empty document")
  let secret = copy.dataRepresentation(options: [PDFDocumentWriteOption.userPasswordOption: "in", PDFDocumentWriteOption.ownerPasswordOption: "all"])!
  let locked = PDFDocument(data: secret)!, other = PDFView(frame: CGRect(x: 0, y: 0, width: 200, height: 300))
  other.document = locked
  other.layoutIfNeeded()
  check(locked.unlock(withPassword: "in"), "it opens")
  other.layoutIfNeeded()
  check(other.currentPage === locked.page(at: 0), "a document that is unlocked shows its pages")

  // Letters outside of the first 65536 are not cut in two
  let smile = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 300, height: 100)).pdfData { c in written(["a😀b"], CGSize(width: 300, height: 100), c) }
  let page = PDFDocument(data: smile)!.page(at: 0)!
  let found = page.string ?? ""
  if found.contains("😀") {
    let b = page.characterBounds(at: 1)
    same(page.selectionForWord(at: CGPoint(x: b.midX, y: b.midY))?.string?.contains("\u{FFFD}") ?? false, false, "a whole letter")
    check(page.selection(for: NSRange(location: 0, length: page.numberOfCharacters))?.string == found, "all of it")
  }

  // A file that is wrong on purpose, and one field with two widgets
  let deep = (0..<40).map { "<< /X [\(20 + $0) 0 R \(20 + $0) 0 R \(20 + $0) 0 R] >>" }
  var objects = [
    "<< /Type /Catalog /Pages 2 0 R /AcroForm << /Fields [4 0 R 5 0 R] /DA (/Helv 12 Tf 0 g) >> /PageLabels 10 0 R /Metadata 11 0 R >>",
    "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 300 400] >>",
    "<< /Type /Page /Parent 2 0 R /Annots [4 0 R 6 0 R 7 0 R 8 0 R 9 0 R] >>",
    "<< /Type /Annot /Subtype /Widget /FT /Tx /Ff 16777216 /T (code) /V (12) /MaxLen 2000000000 /Rect [20 340 200 360] /P 3 0 R >>",
    "<< /FT /Tx /T (twice) /V (old) /Kids [6 0 R 7 0 R] >>",
    "<< /Type /Annot /Subtype /Widget /Parent 5 0 R /Rect [20 300 100 320] /P 3 0 R >>",
    "<< /Type /Annot /Subtype /Widget /Parent 5 0 R /Rect [120 300 200 320] /P 3 0 R >>",
    "<< /Type /Annot /Subtype /Stamp /Name /NobodyKnows /Rect [20 200 40 220] /P 3 0 R /AP << /N 12 0 R >> /X 20 0 R >>",
    "<< /Type /Annot /Subtype /Highlight /Rect [100 100 160 120] /QuadPoints [100 120 130 120 100 100 130 100] /C [1 1 0] /P 3 0 R >>",
    "<< /Kids [10 0 R 10 0 R 10 0 R] /Nums [0 << /S /D /St 7 >>] >>",
    stream("/Type /Metadata /Subtype /XML", "<x>old title</x>"),
    stream("/Type /XObject /Subtype /Form /BBox [0 0 20 20]", "1 0 1 rg 0 0 20 20 re f"),
  ]
  while objects.count < 18 { objects.append("null") }
  objects += deep
  let start = Date()
  let f = PDFDocument(data: file(objects))!, p = f.page(at: 0)!, all = p.annotations
  same(all.count, 5)
  same(f.string ?? "", "")
  same(p.label ?? "", "7", "labels that lead back to themselves")
  _ = seen(p)
  let stamp = all[3], mark = all[4]
  stamp.contents = "seen by Bea"
  check(close(pixel(seen(p), 30, 190), [255, 0, 255]), "a stamp of the file's keeps its look \(pixel(seen(p), 30, 190))")
  mark.bounds = mark.bounds.offsetBy(dx: 0, dy: -50)
  all[1].widgetStringValue = "new"
  same(all[2].widgetStringValue ?? "", "new", "the other widget of the field")
  f.documentAttributes = [PDFDocumentAttribute.titleAttribute: "New title"]
  let data = f.dataRepresentation()!, g = PDFDocument(data: data)!, r = g.page(at: 0)!
  same(r.annotations.filter { $0.fieldName == "twice" }.map { $0.widgetStringValue ?? "" }, ["new", "new"], "written")
  check(data.range(of: Data("old title".utf8)) == nil, "the old title is not left in the file")
  check(close(pixel(seen(r), 30, 190), [255, 0, 255]), "the stamp's look, written")
  check(close(pixel(seen(r), 115, 340), [255, 255, 0]) && close(pixel(seen(r), 115, 290), [255, 255, 255]), "what is marked has moved \(pixel(seen(r), 115, 340)) \(pixel(seen(r), 115, 290))")
  check(Date().timeIntervalSince(start) < 8, "a file that is wrong on purpose took \(Date().timeIntervalSince(start)) s")
}
func all() {
  numbers()
  documents()
  annotations()
  allForms()
  edges()
  print("DONE \(failures) failed")
}
