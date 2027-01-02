// What swift-foundation asks of types at run time: the fields of an attribute scope, and the generic arguments of the
// expressions in an archived predicate. Written from the layout of metadata in the Swift project's include/swift/ABI.
@_spi(Reflection) import Swift

@_silgen_name("swift_getTypeByMangledNameInContext")
private func typeByName(_ name: UnsafeRawPointer, _ length: Int, _ context: UnsafeRawPointer?, _ arguments: UnsafeRawPointer?) -> Any.Type?
@_silgen_name("_apx_genericMetadata")  // under its own name the compiler has it already, with another type
private func instance(_ request: Int, _ arguments: UnsafeRawPointer, _ descriptor: UnsafeRawPointer) -> (Any.Type, Int)
@_silgen_name("swift_conformsToProtocol")
private func conformance(_ type: Any.Type, _ protocolDescriptor: UnsafeRawPointer) -> UnsafeRawPointer?

private extension UnsafeRawPointer {
    /// What a relative pointer at this place points to.
    var target: UnsafeRawPointer { self + Int(loadUnaligned(as: Int32.self)) }
    /// The same when its lowest bit says that the pointer is to a place with the address.
    var indirectTarget: UnsafeRawPointer {
        let offset = Int(loadUnaligned(as: Int32.self))
        return offset & 1 == 0 ? self + offset : (self + (offset & ~1)).load(as: UnsafeRawPointer.self)
    }
}

enum GenericArgument {
    case type(Type)
    case pack([Type])
}

struct Type: Hashable, @unchecked Sendable {
    let swiftType: Any.Type

    init(_ type: Any.Type) { swiftType = type }
    init(_ value: some Any) { swiftType = Swift.type(of: value) }

    static func == (a: Self, b: Self) -> Bool { a.swiftType == b.swiftType }
    func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(swiftType)) }

    private var metadata: UnsafeRawPointer { unsafeBitCast(swiftType, to: UnsafeRawPointer.self) }

    /// The descriptor of a struct, enumeration or class, and where its generic arguments are.
    private var nominal: (descriptor: UnsafeRawPointer, arguments: UnsafeRawPointer)? {
        let kind = metadata.load(as: UInt.self)
        switch kind {
        case 0x200, 0x201, 0x202:
            return (metadata.load(fromByteOffset: 8, as: UnsafeRawPointer.self), metadata + 16)
        case 0, 0x800...:
            // Swift marks its classes in the low bits of the word that Objective-C has the class's data in.
            guard metadata.load(fromByteOffset: 32, as: UInt.self) & 2 != 0,
                  let descriptor = metadata.load(fromByteOffset: 64, as: UnsafeRawPointer?.self) else { return nil }
            let flags = descriptor.load(as: UInt32.self) >> 16
            guard flags & (1 << 13) == 0 else { return nil }  // a resilient superclass: where they are is known at run time only
            let words = flags & (1 << 12) != 0 ? -Int(descriptor.load(fromByteOffset: 24, as: UInt32.self))
                : Int(descriptor.load(fromByteOffset: 28, as: UInt32.self)) - Int(descriptor.load(fromByteOffset: 32, as: UInt32.self))
            return (descriptor, metadata + words * 8)
        default:
            return nil
        }
    }

    /// The type without its arguments, if it has any.
    var partial: PartialType? {
        guard let descriptor = nominal?.descriptor, descriptor.load(as: UInt32.self) & 0x80 != 0 else { return nil }
        return PartialType(descriptor: descriptor)
    }

    var genericArguments2: [GenericArgument] {
        guard let nominal, let partial else { return [] }
        let parameters = partial.parameters
        var at = nominal.arguments
        let shapes = (0 ..< partial.shapeClasses).map { nominal.arguments.load(fromByteOffset: $0 * 8, as: Int.self) }
        at += shapes.count * 8
        var pack = 0
        return parameters.compactMap { isPack in
            defer { at += 8 }
            guard isPack else { return .type(Type(at.load(as: Any.Type.self))) }
            let address = at.load(as: UInt.self) & ~1  // the bit says that the pack is not on a stack
            let count = shapes[partial.shapeOfPack(pack)]
            pack += 1
            guard count > 0, let types = UnsafeRawPointer(bitPattern: address) else { return .pack([]) }
            return .pack((0 ..< count).map { Type(types.load(fromByteOffset: $0 * 8, as: Any.Type.self)) })
        }
    }

    var genericArguments: [Type] {
        genericArguments2.compactMap { if case .type(let t) = $0 { t } else { nil } }
    }

    struct Field { let name: String; let type: Type }

    var fields: [Field] {
        var out: [Field] = []
        _forEachField(of: swiftType) { name, _, type, _ in
            out.append(Field(name: String(cString: name), type: Type(type)))
            return true
        }
        return out
    }
}

/// A generic type without its arguments.
struct PartialType: Hashable, @unchecked Sendable {
    fileprivate let descriptor: UnsafeRawPointer

    var name: String {
        var names: [String] = [], at: UnsafeRawPointer? = descriptor
        while let context = at {
            let kind = context.load(as: UInt32.self) & 0x1f
            if kind == 0 || kind >= 16 { names.insert(String(cString: (context + 8).target.assumingMemoryBound(to: CChar.self)), at: 0) }
            at = context.load(fromByteOffset: 4, as: Int32.self) == 0 ? nil : (context + 4).indirectTarget
        }
        return names.joined(separator: ".")
    }

    /// The generic context: after the descriptor's own fields and two pointers of the runtime.
    private var header: UnsafeRawPointer {
        let kind = descriptor.load(as: UInt32.self) & 0x1f
        return descriptor + (kind == 16 ? 44 : 28) + 8
    }
    private var parameterCount: Int { Int(header.load(as: UInt16.self)) }
    private var requirementCount: Int { Int(header.load(fromByteOffset: 2, as: UInt16.self)) }
    private var afterParameters: UnsafeRawPointer { header + 8 + (parameterCount + 3) & ~3 }
    private var packHeader: UnsafeRawPointer? {
        header.load(fromByteOffset: 6, as: UInt16.self) & 1 != 0 ? afterParameters + requirementCount * 12 : nil
    }

    /// For each parameter that has an argument of its own, whether it is a pack.
    fileprivate var parameters: [Bool] {
        (0 ..< parameterCount).compactMap {
            let flags = header.load(fromByteOffset: 8 + $0, as: UInt8.self)
            return flags & 0x80 == 0 ? nil : flags & 0x3f == 1
        }
    }
    fileprivate var shapeClasses: Int { packHeader.map { Int($0.load(fromByteOffset: 2, as: UInt16.self)) } ?? 0 }
    /// Which of the lengths is that of a pack.
    fileprivate func shapeOfPack(_ index: Int) -> Int { Int(packHeader!.load(fromByteOffset: 4 + index * 8 + 4, as: UInt16.self)) }

    func create2(with arguments: [GenericArgument]) -> Type? {
        guard arguments.count == parameters.count else { return nil }
        var words = [UnsafeRawPointer?](repeating: nil, count: shapeClasses), pack = 0
        for (argument, isPack) in zip(arguments, parameters) {
            switch argument {
            case .type(let type):
                guard !isPack else { return nil }
                words.append(unsafeBitCast(type.swiftType, to: UnsafeRawPointer.self))
            case .pack(let types):
                guard isPack else { return nil }
                words[shapeOfPack(pack)] = UnsafeRawPointer(bitPattern: types.count)
                pack += 1
                // The runtime makes a copy of its own of a pack without this bit.
                let list = UnsafeMutablePointer<Any.Type>.allocate(capacity: max(types.count, 1))
                for (n, type) in types.enumerated() { (list + n).initialize(to: type.swiftType) }
                words.append(UnsafeRawPointer(list))
            }
        }
        defer {
            var at = shapeClasses
            for isPack in parameters {
                if isPack { words[at]?.deallocate() }
                at += 1
            }
        }
        // The witness tables that the arguments have to bring, in the order of the requirements.
        for n in 0 ..< requirementCount {
            let requirement = afterParameters + n * 12, flags = requirement.load(as: UInt32.self)
            guard flags & 0x80 != 0, flags & 0x1f == 0 else { continue }
            guard flags & 0x20 == 0 else { return nil }  // one for each type of a pack
            let name = (requirement + 4).target
            guard let type = words.withUnsafeBytes({ typeByName(name, Self.length(of: name), descriptor, $0.baseAddress) }),
                  let table = conformance(type, (requirement + 8).indirectTarget) else { return nil }
            words.append(table)
        }
        return words.withUnsafeBytes { Type(instance(0, $0.baseAddress!, descriptor).0) }
    }

    /// The length of a mangled name, in which the bytes 1 to 0x1f begin references to other things.
    private static func length(of name: UnsafeRawPointer) -> Int {
        var n = 0
        while true {
            switch name.load(fromByteOffset: n, as: UInt8.self) {
            case 0: return n
            case 1 ... 0x17: n += 5
            case 0x18 ... 0x1f: n += 9
            default: n += 1
            }
        }
    }
}
