// Measures UIImage(systemName:) dimensions, baselines, and alignmentRectInsets on Apple's iOS Simulator
// (numbers only, never artwork) to regenerate frameworks/UIKit/gfx/SymbolMetrics.inc.h.
//
// Usage on macOS with Xcode and a booted Simulator:
//   xcrun -sdk iphonesimulator swiftc -target arm64-apple-ios17.0-simulator \
//       tests/tools/measure_symbols.swift -o /tmp/measure_symbols
//   xcrun simctl spawn booted /tmp/measure_symbols names.txt > measurements.json
import Foundation
import UIKit

func measure(_ name: String, _ size: CGFloat, _ weight: UIImage.SymbolWeight, _ scale: UIImage.SymbolScale) -> [Double]? {
    let config = UIImage.SymbolConfiguration(pointSize: size, weight: weight, scale: scale)
    guard let image = UIImage(systemName: name, withConfiguration: config) else { return nil }
    let insets = image.alignmentRectInsets
    return [
        Double(image.size.width),
        Double(image.size.height),
        Double(image.baselineOffsetFromBottom ?? 0),
        Double(insets.top),
        Double(insets.left),
        Double(insets.bottom),
        Double(insets.right),
    ]
}

guard CommandLine.arguments.count == 2 else {
    fputs("Usage: measure_symbols <names.txt>\n", stderr)
    exit(1)
}
let text = try String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8)
let names = text.split(separator: "\n").map(String.init).filter { !$0.isEmpty }

var symbols: [String: [Double]] = [:]
var missing: [String] = []
for name in names {
    if let m = measure(name, 100, .regular, .medium) {
        symbols[name] = m
    } else {
        missing.append(name)
    }
}

let out: [String: Any] = [
    "ios": UIDevice.current.systemVersion,
    "symbols": symbols,
    "missing": missing,
]
let data = try JSONSerialization.data(withJSONObject: out, options: [.sortedKeys])
FileHandle.standardOutput.write(data)
FileHandle.standardOutput.write(Data([0x0a]))
