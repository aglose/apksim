@_exported import UniformTypeIdentifiers
import Foundation

/// A type of data, as a file or on a pasteboard: UTType's value in Swift.
public struct UTType {
  private let reference: UTTypeReference
  fileprivate init(reference: UTTypeReference) { self.reference = reference }

  public init?(_ identifier: String) {
    guard let made = UTTypeReference(identifier) else { return nil }
    reference = made
  }
  public init?(filenameExtension: String, conformingTo supertype: UTType = .data) {
    guard let made = UTTypeReference(filenameExtension: filenameExtension, conformingTo: supertype) else { return nil }
    reference = made
  }
  public init?(mimeType: String, conformingTo supertype: UTType = .data) {
    guard let made = UTTypeReference(mimeType: mimeType, conformingTo: supertype) else { return nil }
    reference = made
  }
  public init?(tag: String, tagClass: UTTagClass, conformingTo supertype: UTType?) {
    guard let made = UTTypeReference(tag: tag, tagClass: tagClass.rawValue, conformingTo: supertype) else { return nil }
    reference = made
  }
  public init(exportedAs identifier: String, conformingTo parentType: UTType? = nil) {
    reference = (parentType.map { UTTypeReference.__exportedType(withIdentifier: identifier, conformingTo: $0) }
      ?? UTTypeReference.__exportedType(withIdentifier: identifier)).reference
  }
  public init(importedAs identifier: String, conformingTo parentType: UTType? = nil) {
    reference = (parentType.map { UTTypeReference.__importedType(withIdentifier: identifier, conformingTo: $0) }
      ?? UTTypeReference.__importedType(withIdentifier: identifier)).reference
  }
  public static func types(tag: String, tagClass: UTTagClass, conformingTo supertype: UTType?) -> [UTType] {
    UTTypeReference.__types(withTag: tag, tagClass: tagClass.rawValue, conformingTo: supertype)
  }

  public var identifier: String { reference.identifier }
  public var preferredFilenameExtension: String? { reference.preferredFilenameExtension }
  public var preferredMIMEType: String? { reference.preferredMIMEType }
  public var localizedDescription: String? { reference.localizedDescription }
  public var version: Int? { reference.version?.intValue }
  public var referenceURL: URL? { reference.referenceURL }
  public var isDynamic: Bool { reference.isDynamic }
  public var isDeclared: Bool { reference.isDeclared }
  public var isPublic: Bool { reference.isPublic }
  public var tags: [UTTagClass: [String]] {
    Dictionary(uniqueKeysWithValues: reference.tags.map { (UTTagClass(rawValue: $0.key), $0.value) })
  }
  public var supertypes: Set<UTType> { reference.supertypes }
  public func conforms(to type: UTType) -> Bool { reference.conforms(to: type) }
  public func isSupertype(of type: UTType) -> Bool { reference.isSupertype(of: type) }
  public func isSubtype(of type: UTType) -> Bool { reference.isSubtype(of: type) }
}

extension UTType: Hashable, @unchecked Sendable, CustomStringConvertible, CustomDebugStringConvertible, Codable {
  public static func == (a: UTType, b: UTType) -> Bool { a.reference.isEqual(b.reference) }
  public func hash(into hasher: inout Hasher) { hasher.combine(reference) }
  public var description: String { identifier }
  public var debugDescription: String { reference.debugDescription }
  public init(from decoder: Decoder) throws {
    let container = try decoder.singleValueContainer()
    let identifier = try container.decode(String.self)
    guard let made = UTType(identifier) else {
      throw DecodingError.dataCorruptedError(in: container, debugDescription: "There is no type \(identifier).")
    }
    self = made
  }
  public func encode(to encoder: Encoder) throws {
    var container = encoder.singleValueContainer()
    try container.encode(identifier)
  }
}

extension UTType: ReferenceConvertible {
  public typealias ReferenceType = UTTypeReference
  public func _bridgeToObjectiveC() -> UTTypeReference { reference }
  public static func _forceBridgeFromObjectiveC(_ source: UTTypeReference, result: inout UTType?) { result = UTType(reference: source) }
  public static func _conditionallyBridgeFromObjectiveC(_ source: UTTypeReference, result: inout UTType?) -> Bool {
    result = UTType(reference: source)
    return true
  }
  public static func _unconditionallyBridgeFromObjectiveC(_ source: UTTypeReference?) -> UTType { UTType(reference: source!) }
}

/// What a tag is: a file name's extension or a MIME type.
public struct UTTagClass: RawRepresentable, Hashable, Codable, CustomStringConvertible, CustomDebugStringConvertible, Sendable {
  public var description: String { rawValue }
  public var debugDescription: String { rawValue }
  public let rawValue: String
  public init(rawValue: String) { self.rawValue = rawValue }
  public static var filenameExtension: UTTagClass { UTTagClass(rawValue: __UTTagClassFilenameExtension) }
  public static var mimeType: UTTagClass { UTTagClass(rawValue: __UTTagClassMIMEType) }
}

extension URLResourceValues {
  public var contentType: UTType? { allValues[.contentTypeKey] as? UTType }
}

extension URL {
  public func appendingPathComponent(_ partialName: String, conformingTo contentType: UTType) -> URL {
    (self as NSURL).__appendingPathComponent(partialName, conformingTo: contentType)
  }
  public mutating func appendPathComponent(_ partialName: String, conformingTo contentType: UTType) {
    self = appendingPathComponent(partialName, conformingTo: contentType)
  }
  public func appendingPathExtension(for contentType: UTType) -> URL { (self as NSURL).__appendingPathExtension(for: contentType) }
  public mutating func appendPathExtension(for contentType: UTType) { self = appendingPathExtension(for: contentType) }
}

extension NSItemProvider {
  @nonobjc public convenience init(contentsOf fileURL: URL, contentType: UTType?, openInPlace: Bool = false, coordinated: Bool = false,
                                   visibility: NSItemProviderRepresentationVisibility = .all) {
    self.init()
    suggestedName = fileURL.lastPathComponent  // UNDOCUMENTED here; as with a file without its type
    registerFileRepresentation(for: contentType ?? UTType(filenameExtension: fileURL.pathExtension) ?? .data, visibility: visibility, openInPlace: openInPlace) { done in
      done(fileURL, coordinated, nil)
      return nil
    }
  }
  @nonobjc public func registerDataRepresentation(for contentType: UTType, visibility: NSItemProviderRepresentationVisibility = .all,
                                                  loadHandler: @escaping @Sendable (@escaping (Data?, (any Error)?) -> Void) -> Progress?) {
    registerDataRepresentation(forTypeIdentifier: contentType.identifier, visibility: visibility, loadHandler: loadHandler)
  }
  @nonobjc public func registerFileRepresentation(for contentType: UTType, visibility: NSItemProviderRepresentationVisibility = .all, openInPlace: Bool = false,
                                                  loadHandler: @escaping @Sendable (@escaping (URL?, Bool, (any Error)?) -> Void) -> Progress?) {
    registerFileRepresentation(forTypeIdentifier: contentType.identifier, fileOptions: openInPlace ? .openInPlace : [], visibility: visibility, loadHandler: loadHandler)
  }
  @nonobjc public func loadDataRepresentation(for contentType: UTType, completionHandler: @escaping @Sendable (Data?, (any Error)?) -> Void) -> Progress {
    loadDataRepresentation(forTypeIdentifier: contentType.identifier, completionHandler: completionHandler)
  }
  @nonobjc public func loadFileRepresentation(for contentType: UTType, openInPlace: Bool = false, completionHandler: @escaping @Sendable (URL?, Bool, (any Error)?) -> Void) -> Progress {
    if openInPlace { return loadInPlaceFileRepresentation(forTypeIdentifier: contentType.identifier, completionHandler: completionHandler) }
    return loadFileRepresentation(forTypeIdentifier: contentType.identifier) { completionHandler($0, false, $1) }
  }
}

extension NSString {
  @nonobjc public func appendingPathComponent(_ partialName: String, conformingTo contentType: UTType) -> String {
    __appendingPathComponent(partialName, conformingTo: contentType)
  }
  @nonobjc public func appendingPathExtension(for contentType: UTType) -> String { __appendingPathExtension(for: contentType) }
}

extension UTType {
  public static var item: UTType { UTType(reference: __UTTypeItem) }
  public static var content: UTType { UTType(reference: __UTTypeContent) }
  public static var compositeContent: UTType { UTType(reference: __UTTypeCompositeContent) }
  public static var data: UTType { UTType(reference: __UTTypeData) }
  public static var directory: UTType { UTType(reference: __UTTypeDirectory) }
  public static var folder: UTType { UTType(reference: __UTTypeFolder) }
  public static var volume: UTType { UTType(reference: __UTTypeVolume) }
  public static var symbolicLink: UTType { UTType(reference: __UTTypeSymbolicLink) }
  public static var resolvable: UTType { UTType(reference: __UTTypeResolvable) }
  public static var package: UTType { UTType(reference: __UTTypePackage) }
  public static var bundle: UTType { UTType(reference: __UTTypeBundle) }
  public static var application: UTType { UTType(reference: __UTTypeApplication) }
  public static var applicationBundle: UTType { UTType(reference: __UTTypeApplicationBundle) }
  public static var framework: UTType { UTType(reference: __UTTypeFramework) }
  public static var executable: UTType { UTType(reference: __UTTypeExecutable) }
  public static var contact: UTType { UTType(reference: __UTTypeContact) }
  public static var message: UTType { UTType(reference: __UTTypeMessage) }
  public static var archive: UTType { UTType(reference: __UTTypeArchive) }
  public static var text: UTType { UTType(reference: __UTTypeText) }
  public static var plainText: UTType { UTType(reference: __UTTypePlainText) }
  public static var utf8PlainText: UTType { UTType(reference: __UTTypeUTF8PlainText) }
  public static var utf16PlainText: UTType { UTType(reference: __UTTypeUTF16PlainText) }
  public static var utf16ExternalPlainText: UTType { UTType(reference: __UTTypeUTF16ExternalPlainText) }
  public static var utf8TabSeparatedText: UTType { UTType(reference: __UTTypeUTF8TabSeparatedText) }
  public static var delimitedText: UTType { UTType(reference: __UTTypeDelimitedText) }
  public static var commaSeparatedText: UTType { UTType(reference: __UTTypeCommaSeparatedText) }
  public static var tabSeparatedText: UTType { UTType(reference: __UTTypeTabSeparatedText) }
  public static var rtf: UTType { UTType(reference: __UTTypeRTF) }
  public static var rtfd: UTType { UTType(reference: __UTTypeRTFD) }
  public static var flatRTFD: UTType { UTType(reference: __UTTypeFlatRTFD) }
  public static var html: UTType { UTType(reference: __UTTypeHTML) }
  public static var xml: UTType { UTType(reference: __UTTypeXML) }
  public static var yaml: UTType { UTType(reference: __UTTypeYAML) }
  public static var css: UTType { UTType(reference: __UTTypeCSS) }
  public static var sourceCode: UTType { UTType(reference: __UTTypeSourceCode) }
  public static var script: UTType { UTType(reference: __UTTypeScript) }
  public static var shellScript: UTType { UTType(reference: __UTTypeShellScript) }
  public static var pythonScript: UTType { UTType(reference: __UTTypePythonScript) }
  public static var swiftSource: UTType { UTType(reference: __UTTypeSwiftSource) }
  public static var cSource: UTType { UTType(reference: __UTTypeCSource) }
  public static var objectiveCSource: UTType { UTType(reference: __UTTypeObjectiveCSource) }
  public static var cHeader: UTType { UTType(reference: __UTTypeCHeader) }
  public static var javaScript: UTType { UTType(reference: __UTTypeJavaScript) }
  public static var json: UTType { UTType(reference: __UTTypeJSON) }
  public static var propertyList: UTType { UTType(reference: __UTTypePropertyList) }
  public static var xmlPropertyList: UTType { UTType(reference: __UTTypeXMLPropertyList) }
  public static var binaryPropertyList: UTType { UTType(reference: __UTTypeBinaryPropertyList) }
  public static var pdf: UTType { UTType(reference: __UTTypePDF) }
  public static var x509Certificate: UTType { UTType(reference: __UTTypeX509Certificate) }
  public static var url: UTType { UTType(reference: __UTTypeURL) }
  public static var fileURL: UTType { UTType(reference: __UTTypeFileURL) }
  public static var vCard: UTType { UTType(reference: __UTTypeVCard) }
  public static var emailMessage: UTType { UTType(reference: __UTTypeEmailMessage) }
  public static var calendarEvent: UTType { UTType(reference: __UTTypeCalendarEvent) }
  public static var toDoItem: UTType { UTType(reference: __UTTypeToDoItem) }
  public static var image: UTType { UTType(reference: __UTTypeImage) }
  public static var jpeg: UTType { UTType(reference: __UTTypeJPEG) }
  public static var png: UTType { UTType(reference: __UTTypePNG) }
  public static var gif: UTType { UTType(reference: __UTTypeGIF) }
  public static var tiff: UTType { UTType(reference: __UTTypeTIFF) }
  public static var heic: UTType { UTType(reference: __UTTypeHEIC) }
  public static var heif: UTType { UTType(reference: __UTTypeHEIF) }
  public static var webP: UTType { UTType(reference: __UTTypeWebP) }
  public static var bmp: UTType { UTType(reference: __UTTypeBMP) }
  public static var ico: UTType { UTType(reference: __UTTypeICO) }
  public static var icns: UTType { UTType(reference: __UTTypeICNS) }
  public static var svg: UTType { UTType(reference: __UTTypeSVG) }
  public static var rawImage: UTType { UTType(reference: __UTTypeRAWImage) }
  public static var livePhoto: UTType { UTType(reference: __UTTypeLivePhoto) }
  public static var audiovisualContent: UTType { UTType(reference: __UTTypeAudiovisualContent) }
  public static var movie: UTType { UTType(reference: __UTTypeMovie) }
  public static var video: UTType { UTType(reference: __UTTypeVideo) }
  public static var quickTimeMovie: UTType { UTType(reference: __UTTypeQuickTimeMovie) }
  public static var mpeg: UTType { UTType(reference: __UTTypeMPEG) }
  public static var mpeg2Video: UTType { UTType(reference: __UTTypeMPEG2Video) }
  public static var mpeg2TransportStream: UTType { UTType(reference: __UTTypeMPEG2TransportStream) }
  public static var mpeg4Movie: UTType { UTType(reference: __UTTypeMPEG4Movie) }
  public static var avi: UTType { UTType(reference: __UTTypeAVI) }
  public static var audio: UTType { UTType(reference: __UTTypeAudio) }
  public static var mp3: UTType { UTType(reference: __UTTypeMP3) }
  public static var mpeg4Audio: UTType { UTType(reference: __UTTypeMPEG4Audio) }
  public static var appleProtectedMPEG4Audio: UTType { UTType(reference: __UTTypeAppleProtectedMPEG4Audio) }
  public static var wav: UTType { UTType(reference: __UTTypeWAV) }
  public static var aiff: UTType { UTType(reference: __UTTypeAIFF) }
  public static var midi: UTType { UTType(reference: __UTTypeMIDI) }
  public static var playlist: UTType { UTType(reference: __UTTypePlaylist) }
  public static var m3uPlaylist: UTType { UTType(reference: __UTTypeM3UPlaylist) }
  public static var zip: UTType { UTType(reference: __UTTypeZIP) }
  public static var gzip: UTType { UTType(reference: __UTTypeGZIP) }
  public static var bz2: UTType { UTType(reference: __UTTypeBZ2) }
  public static var epub: UTType { UTType(reference: __UTTypeEPUB) }
  public static var spreadsheet: UTType { UTType(reference: __UTTypeSpreadsheet) }
  public static var presentation: UTType { UTType(reference: __UTTypePresentation) }
  public static var database: UTType { UTType(reference: __UTTypeDatabase) }
  public static var font: UTType { UTType(reference: __UTTypeFont) }
  public static var bookmark: UTType { UTType(reference: __UTTypeBookmark) }
  public static var internetLocation: UTType { UTType(reference: __UTTypeInternetLocation) }
  public static var log: UTType { UTType(reference: __UTTypeLog) }
  public static var threeDContent: UTType { UTType(reference: __UTType3DContent) }
  public static var usdz: UTType { UTType(reference: __UTTypeUSDZ) }
  public static var diskImage: UTType { UTType(reference: __UTTypeDiskImage) }
  public static var aliasFile: UTType { UTType(reference: __UTTypeAliasFile) }
  public static var mountPoint: UTType { UTType(reference: __UTTypeMountPoint) }
  public static var urlBookmarkData: UTType { UTType(reference: __UTTypeURLBookmarkData) }
  public static var cPlusPlusSource: UTType { UTType(reference: __UTTypeCPlusPlusSource) }
  public static var objectiveCPlusPlusSource: UTType { UTType(reference: __UTTypeObjectiveCPlusPlusSource) }
  public static var cPlusPlusHeader: UTType { UTType(reference: __UTTypeCPlusPlusHeader) }
  public static var assemblyLanguageSource: UTType { UTType(reference: __UTTypeAssemblyLanguageSource) }
  public static var makefile: UTType { UTType(reference: __UTTypeMakefile) }
  public static var perlScript: UTType { UTType(reference: __UTTypePerlScript) }
  public static var rubyScript: UTType { UTType(reference: __UTTypeRubyScript) }
  public static var phpScript: UTType { UTType(reference: __UTTypePHPScript) }
  public static var appleScript: UTType { UTType(reference: __UTTypeAppleScript) }
  public static var osaScript: UTType { UTType(reference: __UTTypeOSAScript) }
  public static var osaScriptBundle: UTType { UTType(reference: __UTTypeOSAScriptBundle) }
  public static var webArchive: UTType { UTType(reference: __UTTypeWebArchive) }
  public static var usd: UTType { UTType(reference: __UTTypeUSD) }
  public static var realityFile: UTType { UTType(reference: __UTTypeRealityFile) }
  public static var sceneKitScene: UTType { UTType(reference: __UTTypeSceneKitScene) }
  public static var arReferenceObject: UTType { UTType(reference: __UTTypeARReferenceObject) }
  public static var ahap: UTType { UTType(reference: __UTTypeAHAP) }
  public static var appleProtectedMPEG4Video: UTType { UTType(reference: __UTTypeAppleProtectedMPEG4Video) }
  public static var appleArchive: UTType { UTType(reference: __UTTypeAppleArchive) }
  public static var internetShortcut: UTType { UTType(reference: __UTTypeInternetShortcut) }
  public static var pkcs12: UTType { UTType(reference: __UTTypePKCS12) }
  public static var pluginBundle: UTType { UTType(reference: __UTTypePluginBundle) }
  public static var spotlightImporter: UTType { UTType(reference: __UTTypeSpotlightImporter) }
  public static var quickLookGenerator: UTType { UTType(reference: __UTTypeQuickLookGenerator) }
  public static var xpcService: UTType { UTType(reference: __UTTypeXPCService) }
  public static var applicationExtension: UTType { UTType(reference: __UTTypeApplicationExtension) }
  public static var unixExecutable: UTType { UTType(reference: __UTTypeUnixExecutable) }
  public static var exe: UTType { UTType(reference: __UTTypeEXE) }
  public static var systemPreferencesPane: UTType { UTType(reference: __UTTypeSystemPreferencesPane) }
}
