// How the probe looks at types and values. Nothing here needs SwiftUI or UIKit.
//
// Everything that touches a type T is `@_transparent`: the compiler then puts it into the caller, where T is a real type, and for
// a type whose layout is part of the interface (`@frozen`) it writes the size, the fields and the copying into THIS app. What the
// app prints about such a type does not depend on the library that it runs with. Everything else comes from the library's metadata.
import Foundation

/// An object of ours whose references can be counted.
final class Marker { var number = 0 }

enum Phase { case sizes, values, copies }

/// Which steps are done. A step may end the app (a library that has not everything, a layout that does not fit). The next start leaves out
/// the step at which it ended, so a few starts get through all of them.
enum Progress {
    static var phase = Phase.sizes
    static var folder = NSHomeDirectory() + "/Documents/"
    private static var number = 0, first = 0
    private static var file: Int32 = -1, lines: Int32 = -1
    private(set) static var steps = 0, ended = 0, dropped = 0

    static func start() {
        mkdir(folder, 0o755)
        let old = (try? String(contentsOfFile: folder + "step.txt", encoding: .utf8)) ?? ""
        let parts = old.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: false)
        lines = open(folder + "layouts.txt", O_WRONLY | O_CREAT | O_APPEND, 0o644)
        if parts.count == 2, let last = Int(parts[0]) {
            first = last + 1
            ended += 1
            say("ended \(parts[1].split(separator: "\n").first ?? "")")
        } else {
            ftruncate(lines, 0)
        }
        file = open(folder + "step.txt", O_WRONLY | O_CREAT, 0o644)
    }

    /// Whether to do this step now. Its name is in the file before it begins.
    @inline(never) static func begin(_ name: String) -> Bool {
        number += 1
        guard number >= first else { return false }
        let text = Array("\(number) \(name)\n".utf8)
        ftruncate(file, 0)
        pwrite(file, text, text.count, 0)
        steps += 1
        return true
    }

    /// In place of a step that this Xcode did not compile (../build.py takes it out).
    @inline(never) static func dropped(_ name: String) {
        if phase == .sizes, begin(name) { dropped += 1; say("dropped \(name)") }
    }

    static func finish() {
        close(file)
        unlink(folder + "step.txt")
        say("done")
        close(lines)
    }

    /// To standard output and to a file that has the lines of all starts.
    @inline(never) static func say(_ line: String) {
        let text = Array((line + "\n").utf8)
        write(1, text, text.count)
        write(lines, text, text.count)
    }
}

func dropped(_ name: String) { Progress.dropped(name) }

// MARK: Types

/// "type NAME size 24 stride 24 align 8 optional 25 trivial 0 movable 1", and in the last phase a line "copy NAME retains word 2" for each
/// word of a T that is a reference, found by copying one that holds an object of ours in that word and zeros elsewhere. Of an enum that
/// shows the case which zeros mean. "ended copy NAME word 0" is what a field of type `Any` does, whose zeros are no value.
@MainActor @_transparent func type<T>(_ name: String, _ type: T.Type) {
    if Progress.phase == .sizes, Progress.begin(name) {
        Lines.type(name, MemoryLayout<T>.size, MemoryLayout<T>.stride, MemoryLayout<T>.alignment, MemoryLayout<T?>.size,
                   _isPOD(T.self), _isBitwiseTakable(T.self))
    }
    if Progress.phase == .copies, !_isPOD(T.self) {
        var i = 0
        while i < Copying.words(MemoryLayout<T>.size) {
            if Progress.begin(Copying.begins(name, i)) {
                let from = Copying.zeros(MemoryLayout<T>.size, i)
                Copying.target(MemoryLayout<T>.size).assumingMemoryBound(to: T.self).initialize(to: from.assumingMemoryBound(to: T.self).pointee)
                Copying.look(i)
            }
            i += 1
        }
    }
}

// MARK: Values

/// A value made by the closure, which shows it with `bytes`.
@MainActor func value(_ name: String, _ make: @MainActor () -> Void) {
    if Progress.phase == .values, Progress.begin("value " + name) {
        Lines.current = name
        make()
    }
}

/// "value NAME: 2 11.0 ptr 0x1------- ..." a word (8 bytes) at a time: a number, "ptr" for an address, bytes from the lowest up with
/// "--" for one that no field of the value has. Then "  retains word 1" for each reference that a copy of this very value keeps.
@MainActor @_transparent func bytes<T>(_ made: T) {
    let a = Copying.filled(0xAA), b = Copying.filled(0x55)
    a.assumingMemoryBound(to: T.self).initialize(to: made)
    b.assumingMemoryBound(to: T.self).initialize(to: made)
    var i = Copying.show(a, b, MemoryLayout<T>.size)
    while i >= 0 {
        let from = Copying.marked(a, MemoryLayout<T>.size, i)
        Copying.target(MemoryLayout<T>.size).assumingMemoryBound(to: T.self).initialize(to: from.assumingMemoryBound(to: T.self).pointee)
        Copying.look(i)
        i = Copying.next(after: i)
    }
}

enum Lines {
    static var current = ""

    @inline(never) static func type(_ name: String, _ size: Int, _ stride: Int, _ align: Int, _ optional: Int, _ pod: Bool, _ movable: Bool) {
        Progress.say("type \(name) size \(size) stride \(stride) align \(align) optional \(optional) trivial \(pod ? 1 : 0) movable \(movable ? 1 : 0)")
    }

    static func hex(_ byte: UInt8) -> String { (byte < 16 ? "0" : "") + String(byte, radix: 16) }

    /// 11 and 0.25, but not the 4.9e-324 that a small integer would be as a floating point number.
    static func telling(_ x: Double) -> Bool { x.isInfinite || (abs(x) >= 1.0 / 4096 && abs(x) <= 1e7 && x * 4096 == (x * 4096).rounded()) }

    static func isAddress(_ word: UInt64) -> Bool {
        let low = word & 0x00ff_ffff_ffff_ffff, high = word >> 56
        return low >= 0x10_0000 && low < 0x1_0000_0000_0000 && (high == 0 || high >= 0x80)
    }

    static func word(_ a: UnsafeRawPointer, _ b: UnsafeRawPointer, _ n: Int) -> String {
        let x = a.load(as: UInt64.self), y = b.load(as: UInt64.self)
        func whole(_ from: Int, _ to: Int) -> Bool { (from ..< to).allSatisfy { a.load(fromByteOffset: $0, as: UInt8.self) == b.load(fromByteOffset: $0, as: UInt8.self) } }
        if n == 8, whole(0, 8), x == y {
            if x < 0x1_0000 { return String(x) }
            if isAddress(x) { return x >> 56 == 0 ? "ptr" : "ptr+0x" + String(x >> 56, radix: 16) }
            let d = Double(bitPattern: x)
            if telling(d) { return "\(d)" }
        }
        var out: [String] = [], i = 0
        while i < n {
            let step = min(4, n - i)
            let f = a.load(fromByteOffset: i, as: UInt32.self)
            if step == 4, whole(i, i + 4), f > 0xffff, telling(Double(Float(bitPattern: f))) {
                out.append("\(Float(bitPattern: f))f")
            } else if (i ..< i + step).allSatisfy({ a.load(fromByteOffset: $0, as: UInt8.self) == 0xAA && b.load(fromByteOffset: $0, as: UInt8.self) == 0x55 }) {
                out.append(String(repeating: "--", count: step))
            } else {
                out.append((i ..< i + step).map { j -> String in
                    let p = a.load(fromByteOffset: j, as: UInt8.self)
                    return p == b.load(fromByteOffset: j, as: UInt8.self) ? hex(p) : "--"
                }.joined())
            }
            i += step
        }
        return out.count == 1 ? (out[0].hasSuffix("f") && n == 4 && out[0].contains(".") ? out[0] : "0x" + out[0]) : "[" + out.joined(separator: " ") + "]"
    }
}

/// Memory to copy from and to. It is never given back: what is in it is no proper value.
enum Copying {
    private static var marker = Marker()
    private static var addresses: [Int] = [], what = ""

    static func memory(_ size: Int, _ byte: UInt8) -> UnsafeMutableRawPointer {
        let p = UnsafeMutableRawPointer.allocate(byteCount: max(size, 16) + 16, alignment: 16)
        p.initializeMemory(as: UInt8.self, repeating: byte, count: max(size, 16) + 16)
        return p
    }

    @inline(never) static func words(_ size: Int) -> Int { size > 1024 ? 0 : size / 8 }
    @inline(never) static func begins(_ name: String, _ word: Int) -> String {
        what = "copy \(name)"
        return "\(what) word \(word)"
    }
    @inline(never) static func target(_ size: Int) -> UnsafeMutableRawPointer { memory(size, 0) }
    /// Large enough for any value here: a value's size is not known before it is made.
    @inline(never) static func filled(_ byte: UInt8) -> UnsafeMutableRawPointer { memory(4096, byte) }

    @inline(never) static func zeros(_ size: Int, _ word: Int) -> UnsafeMutableRawPointer {
        let p = memory(size, 0)
        marker = Marker()
        p.storeBytes(of: UInt(bitPattern: Unmanaged.passUnretained(marker).toOpaque()), toByteOffset: word * 8, as: UInt.self)
        return p
    }

    /// A copy of the value in which our object stands in place of an address; the bits above the address stay, since they can say which case it is.
    @inline(never) static func marked(_ value: UnsafeMutableRawPointer, _ size: Int, _ word: Int) -> UnsafeMutableRawPointer {
        let p = memory(size, 0)
        p.copyMemory(from: value, byteCount: size)
        marker = Marker()
        let old = value.load(fromByteOffset: word * 8, as: UInt64.self)
        p.storeBytes(of: UInt64(UInt(bitPattern: Unmanaged.passUnretained(marker).toOpaque())) | old & 0xff00_0000_0000_0000, toByteOffset: word * 8, as: UInt64.self)
        return p
    }

    @inline(never) static func look(_ word: Int) {
        if !isKnownUniquelyReferenced(&marker) { Progress.say("\(what) retains word \(word)") }
    }

    /// Prints the value and says at which word there is an address; -1 when nowhere.
    @inline(never) static func show(_ a: UnsafeMutableRawPointer, _ b: UnsafeMutableRawPointer, _ size: Int) -> Int {
        addresses = []
        what = " "
        var out: [String] = [], i = 0
        while i < size {
            out.append(Lines.word(a + i, b + i, min(8, size - i)))
            if out.last!.hasPrefix("ptr") { addresses.append(i / 8) }
            i += 8
        }
        Progress.say("value \(Lines.current) size \(size): \(out.isEmpty ? "nothing" : out.joined(separator: " "))")
        return addresses.first ?? -1
    }

    @inline(never) static func next(after word: Int) -> Int { addresses.first { $0 > word } ?? -1 }
}
