"""What of swift-foundation is not used, and what has to differ from the release here, for swift/foundation.py."""
# Of swift-foundation: what stands in for a framework that Apple"s does have, and what other systems need.
NOT_USED = """Bundle+Stub Data+Stub StringProtocol+Stub Measurement+FormatStyle+Stub Date+ComponentsFormatStyle+Stub
ErrorCodes+Win32 WASILibc+Extensions WinSDK+Extensions FileManager+WindowsSearchPaths FileManager+XDGSearchPaths
FileManager+Basics FileManager+Bridge FileManager+Directories FileManager+Files FileManager+SymbolicLinks FileManager+Utilities FileOperations+Enumeration FileOperations
FileManager+DarwinSearchPaths FileManager+SearchPaths SwiftFileManager SwiftFileManagerDelegate
ProcessInfo ProcessInfo+API ProcessInfo+ObjC UUID_Wrappers""".split()

# Apple's private modules that this Foundation does without.
EVERYWHERE = [("_NSFileCompressionTypeIsSafeForMapping(pathFileSystemRep)", "true"), ("#if FOUNDATION_FRAMEWORK // FIXME: https://github.com/swiftlang/swift-foundation-icu/issues/62", "#if false"), ("internal import MachO.dyld\n", ""), ("internal import MachO_Private.dyld\n", "internal import DarwinPrivate\n"), ("internal import XPCPrivate\n", ""),
              ("internal import QuarantinePrivate\n", ""), ("internal import containermanager\n", ""), ("internal import ReflectionInternal\n", ""), ("#if canImport(ReflectionInternal)", "#if true")]
# {file: [(text, replacement)]}; each text is there once, or as often as a third number says.
PATCHES = {
    # Short NSStrings here are ordinary objects of NSTaggedPointerString.
    # Give Swift an inline value just as it would get from a tagged pointer.
    "String.swift": [("self = String(_cocoaString: cocoaString)",
                      "self = apxShortString(cocoaString) ?? String(_cocoaString: cocoaString)")],
    "BinaryInteger+NumericStringRepresentation.swift": [("internal func numericStringRepresentationForBinaryInteger(",
                                                         "package func numericStringRepresentationForBinaryInteger(")],
    "FormatterCache.swift": [("    let countLimit = 100", "    package let countLimit = 100")],
    # Let the upstream tests in the same package exercise String's own path
    # operations. NSString has different rules for trailing separators.
    "String+Path.swift": [("internal " + member, "package " + member) for member in (
        "var pathComponents:", "func deletingPathExtension()", "func appendingPathExtension(")],
    # Newer core libraries give no buffer for nothing.
    "NSDictionary.swift": [("      result = [Key : Value](_cocoaDictionary: d)\n      return\n    }\n",
                            "      result = [Key : Value](_cocoaDictionary: d)\n      return\n    }\n    if d.count == 0 {\n      result = [:]\n      return\n    }\n"),
                           ("      result = native\n      return true\n    }\n",
                            "      result = native\n      return true\n    }\n    if x.count == 0 {\n      result = [:]\n      return true\n    }\n")],
    # A range may begin or end within a character, as between a letter and its accent, and keeps its numbers.
    "NSRange.swift": [("      let lowerBound = String.Index(start, within: string),\n      let upperBound = String.Index(end, within: string)\n    else { return nil }\n\n    self = lowerBound..<upperBound",
                       "      start <= end\n    else { return nil }\n\n    self = start..<end")],
    # The compiler's optimizer fails on what copy(with:) becomes with this in it.
    "URLComponents_ObjC.swift": [("    init(components: URLComponents) {", "    @inline(never) init(components: URLComponents) {")],
    # There is a header DarwinPrivate here, but without that lock.
    "Publishers+Locking.swift": [("#if canImport(DarwinPrivate)", "#if false")],
    "String+Bridging.swift": [("extension String: CVarArg {}", "")],
    # The classes that hand these to Objective-C code hold what the superclass's own methods read, too.
    "URL_ObjC.swift": [("        self.hasPath = self.isDecomposable && (!url._parseInfo.path.isEmpty || self.hasNetLocation)\n        super.init()",
                        "        self.hasPath = self.isDecomposable && (!url._parseInfo.path.isEmpty || self.hasNetLocation)\n        super.init(apxString: url.relativeString, base: url.baseURL)"),
                       ("            if let resolveFlags = query?._queryResolveFlags(),\n               resolveFlags != 0 {\n                return fullPath._insertingPathResolveFlags(resolveFlags)\n            }\n", "")],
    "TimeZone_ObjC.swift": [("        super.init()", "        super.init(apxName: timeZone.identifier)")],
    "Locale_ObjC.swift": [("        // The superclass does not care at all what the identifier is. Avoid a potentially recursive call into the Locale cache here by just using an empty string.\n        super.init(localeIdentifier: \"\")",
                           "        super.init(localeIdentifier: locale.identifier)"),
                          ("        self.locale = Locale(identifier: string)\n        super.init(localeIdentifier: \"\")", "        self.locale = Locale(identifier: string)\n        super.init(localeIdentifier: string)"),
                          ("        // Must call a DI; this one does nothing so it's safe to call here.\n        super.init(localeIdentifier: \"\")", "        super.init(localeIdentifier: ident)"),
                          ("        let comps = CFLocaleCreateComponentsFromLocaleIdentifier(kCFAllocatorSystemDefault, CFLocaleIdentifier(string as CFString))\n        if let result = comps as? [String: String] {\n            return result\n        } else {\n            return [:]\n        }",
                            "        NSLocale.components(fromLocaleIdentifier: string)")],
    # No data protection and no sandbox: files are opened, mapped and written as elsewhere.
    # The target triple is iOS but its files live on Linux. Use swift-foundation's
    # chunked read for regular files such as /proc/self/maps with a zero stat size.
    "Data+Reading.swift": [("#if os(Linux) || os(Android)", "#if true"),
                           ("var buffer = malloc(chunkSize)!", """guard var buffer = malloc(chunkSize) else {
            throw CocoaError.errorWithFilePath(inPath, errno: ENOMEM, reading: true)
        }
        var transferred = false
        defer { if !transferred { free(buffer) } }
        let limit = maxLength ?? Int.max"""),
                           ("while true {\n            let length = try readBytesFromFileDescriptor",
                            "while totalRead < limit {\n            let length = try readBytesFromFileDescriptor"),
                           ("length: chunkSize, readUntilLength: false", "length: min(chunkSize, limit - totalRead), readUntilLength: false"),
                           ("buffer = realloc(buffer, totalRead + chunkSize)", """if totalRead == limit { break }
            guard let grown = realloc(buffer, totalRead + min(chunkSize, limit - totalRead)) else {
                throw CocoaError.errorWithFilePath(inPath, errno: ENOMEM, reading: true)
            }
            buffer = grown"""),
                           ("result = ReadBytesResult(bytes: buffer, length: totalRead, deallocator: .free)",
                            "transferred = true\n        result = ReadBytesResult(bytes: buffer, length: totalRead, deallocator: .free)"),
                           ("fcntl(fd, F_GETPROTECTIONCLASS)", "Int32(-1)"), ("fileSystemInfo.f_flags & UInt32(MNT_LOCAL) != 0", "false"), ("(fileSystemInfo.f_flags & UInt32(MNT_REMOVABLE) == 0)", "false")],
    "Data+Writing.swift": [("#if FOUNDATION_FRAMEWORK\n    // Use file protection on this platform", "#if false"), ("#if FOUNDATION_FRAMEWORK\n    if _foundation_sandbox_check", "#if false\n    if _foundation_sandbox_check"), ("            #if os(Linux)\n            // Linux returns -1", "            #if true\n            // Linux returns -1")],
    "NSPredicateConversion.swift": [("NSKeyPathExpression(operand: self, andKeyPath: NSExpression._newKeyPathExpression(for: keyPath))", "NSExpression._apxKeyPath(keyPath, of: self)")],
    "Data.swift": [("#if !FOUNDATION_FRAMEWORK\n    static func allocate(", "#if true\n    static func allocate("), ("== ERR_SUCCESS else", "== KERN_SUCCESS else")],
    # A URL is this module's own whichever object stands for it, so none is made of parts for CFURL.
    "URL_Swift.swift": [("        return _makeCFURL(from: parseInfo, baseURL: baseURL as CFURL?) as NSURL", "        return NSURL(string: parseInfo.urlString, relativeTo: baseURL) ?? NSURL()")],
    "Locale_Bridge.swift": [("CFLocaleCopyDisplayNameForPropertyValue(unsafeBitCast(_wrapped, to: CFLocale.self), .calendarIdentifier, Calendar._toNSCalendarIdentifier(calendarIdentifier).rawValue as CFString) as String?",
                             "_wrapped.displayName(forKey: .calendarIdentifier, value: Calendar._toNSCalendarIdentifier(calendarIdentifier).rawValue)")],
    "NSOrderedCollectionDifference.swift": [("(object: e,", "(object: e as AnyObject,", 2), ("NSOrderedCollectionChange", "NSOrderedCollectionChange<AnyObject>", 8), ("NSOrderedCollectionDifference", "NSOrderedCollectionDifference<AnyObject>", 7)],
    "NSCoder.swift": [("try plistEncoder.encodeToTopLevelContainer(value)", "try (PropertyListSerialization.propertyList(from: plistEncoder.encode([value]), format: nil) as! [Any])[0]")],
    "String+IO.swift": [("try writeToFile(path: ", "try Foundation.writeToFile(path: ", 2)],
    "Platform.swift": [("return kinfo.kp_eproc.e_pcred.p_svuid", "return geteuid()"), ("#if FOUNDATION_FRAMEWORK && !NO_FILESYSTEM\n        guard let cPath = _CFProcessPath()", "#if false\n        guard let cPath = _CFProcessPath()")],
}
# {file: a module whose names it needs}
IMPORTS = {"Locale.swift": "CoreFoundation_Private.CFLocale", "Platform.swift": "DarwinPrivate", "String+Path.swift": "DarwinPrivate"}
# {file: [how a declaration begins]}: what the module goes without.
WITHOUT = {
    "URL_Swift.swift": ["private static func _makeCFURL("],
    "Data+Writing.swift": ["extension NSData {"],
    # What Apple's Objective-C classes make their instances of, and what CFURL asks of them.
    "URL_ObjC.swift": ["extension NSURL {", "extension CFURLPathStyle {", "extension _NSSwiftURL {\n\n    override var _originalString"],
    "URLComponents_ObjC.swift": ["extension NSURLComponents {", "@objc extension NSURLComponents {"] + ["extension NSURLQueryItem {"],
    "Calendar_ObjC.swift": ["class func _newCalendarWithIdentifier("],
    "NSError.swift": ["public struct CocoaError :", "public extension CocoaError {", *4 * ["extension CocoaError {"], *3 * ["extension CocoaError.Code {"], "public protocol LocalizedError :", "public extension LocalizedError {", "public protocol CustomNSError :", "public extension CustomNSError {", "public extension Error where Self : CustomNSError {", "public extension Error where Self: CustomNSError, Self: RawRepresentable,", "public extension Error {",
                      "public protocol _ErrorCodeProtocol :", "extension _ErrorCodeProtocol {", "public struct POSIXError :",
                      "extension POSIXErrorCode : _ErrorCodeProtocol {", "extension POSIXError {"],
    "String+Bridging.swift": ["extension String {", "extension String : _ObjectiveCBridgeable {", "private extension NSObject {", "extension Substring : _ObjectiveCBridgeable {"],
    "String.swift": ["private extension NSObject {"],
    "NSStringAPI.swift": ["public init?<S: Sequence>(bytes:", "public init(\n    contentsOfFile path: __shared String,\n    encoding", "public init(\n    contentsOfFile path: __shared String,\n    usedEncoding",
                          "public init(\n    contentsOf url: __shared URL,\n    encoding", "public init(\n    contentsOf url: __shared URL,\n    usedEncoding", "public init?(data: __shared Data",
                          "public var capitalized:", "public var localizedCapitalized:", "public func capitalized(with", "public func components<", "public func data(",
                          "public var localizedLowercase:", "public func lowercased(with", "public var localizedUppercase:", "public func uppercased(with", "public func write<", "public func write(",
                          "public func lineRange<", "public func paragraphRange<", "public func rangeOfCharacter(", "public func completePath(", "public func enumerateLinguisticTags<", "public func linguisticTags<", "public func enumerateLinguisticTagsIn(", "public func linguisticTagsIn(", "public func completePathInto("],
    "URLSession.swift": ["public var negotiatedTLSProtocolVersion:", "public var negotiatedTLSCipherSuite:", "public var localPort:", "public var remotePort:"],
}

# The files of the old overlay for which swift-foundation has nothing.
OLD = """Boxing CharacterSet CheckClass DispatchData+DataProtocol FileManager Foundation IndexSet Measurement Notification NSArray NSCoder NSData+DataProtocol
NSDate NSDictionary NSError NSExpression NSFastEnumeration NSGeometry NSIndexSet NSItemProvider NSNumber NSObject NSOrderedCollectionDifference NSPredicate
NSRange NSSet NSSortDescriptor NSString NSStringAPI NSTextCheckingResult NSUndoManager NSURL PersonNameComponents Progress
ReferenceConvertible Scanner String URLCache URLRequest URLSession CombineTypealiases Publishers+KeyValueObserving Publishers+Locking
Publishers+NotificationCenter Publishers+Timer Publishers+URLSession Schedulers+OperationQueue Schedulers+RunLoop""".split()
