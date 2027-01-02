"""What each overlay is made of, for overlays/build.py: sources of the releases that overlays/fetch.py and swift/fetch.py get, and changes."""
NEW, MID, OLD = "6.2.4/stdlib/public/Platform/", "5.4.3/stdlib/public/Darwin/", "5.2.5/stdlib/public/Darwin/"


def files(folder, names):
    return [folder + n for n in names.split()]


OSLOG = """
OSLogMessage.swift OSLogIntegerFormatting.swift OSLogStringAlignment.swift OSLogIntegerTypes.swift OSLogStringTypes.swift
OSLogNSObjectType.swift OSLogFloatingPointTypes.swift OSLogSwiftProtocols.swift OSLogPrivacy.swift OSLogFloatFormatting.swift"""
# In the order in which they need one another. `import CoreGraphics` in Swift is the overlay, which exports the framework.
MODULES = {
    "Darwin": {"sources": files(NEW, "Platform.swift TiocConstants.swift POSIXError.swift MachError.swift tgmath.swift.gyb Darwin.swift.gyb"),
               "flags": ["-DSWIFT_ENABLE_REFLECTION"]},
    "ObjectiveC": {"sources": files(MID, "ObjectiveC/ObjectiveC.swift")},
    "Dispatch": {"sources": files(MID + "Dispatch/", """Dispatch.swift Block.swift Data.swift IO.swift Private.swift Queue.swift Source.swift Time.swift
        Schedulers+DispatchQueue.swift""")},
    "CoreFoundation": {"sources": files(MID, "CoreFoundation/CoreFoundation.swift")},
    "CoreGraphics": {"sources": files(MID + "CoreGraphics/", "CoreGraphics.swift Private.swift CGFloat.swift.gyb")},
    "os": {"sources": files(OLD + "os/", "os_log.swift os_signpost.swift format.m os_trace_blob.c") + files("6.2.4/stdlib/private/OSLog/", OSLOG)},
    # Of more than the old overlay: swift/foundation.py.
    "Foundation": {"made by": "foundation"},
    "XCTest": {"concurrency": True},
    "CoreText": {},
    "CoreAudio": {"sources": files(OLD, "CoreAudio/CoreAudio.swift")},
    "CoreMedia": {"sources": files(OLD + "CoreMedia/", "CMTime.swift CMTimeRange.swift")},
    "QuartzCore": {"sources": files(OLD, "QuartzCore/NSValue.swift.gyb")},
    "CoreImage": {"sources": files(OLD, "CoreImage/CoreImage.swift")},
    "CoreLocation": {"sources": files(OLD + "CoreLocation/", "CLError.swift NSValue.swift.gyb"), "concurrency": True, "flags": ["-disable-availability-checking"]},
    "CoreData": {"sources": files(OLD + "CoreData/", "CocoaError.swift NSManagedObjectContext.swift CoreData.mm"), "concurrency": True},
    "SwiftData": {"concurrency": True, "flags": ["-disable-availability-checking"]},
    "CryptoKit": {},
    "Network": {"concurrency": True},
    "Compression": {},
    "Contacts": {"sources": files(OLD, "Contacts/CNError.swift")},
    "UniformTypeIdentifiers": {},
    "DeveloperToolsSupport": {},
    "Symbols": {},
    "Accessibility": {},
    "CoreTransferable": {"concurrency": True},
    "UIKit": {"sources": files(OLD + "UIKit/", "UIKit.swift UIKit_FoundationExtensions.swift.gyb DesignatedInitializers.mm"), "concurrency": True},
    "StoreKit": {"concurrency": True},
    "OSLog": {},
    "AuthenticationServices": {"concurrency": True},
    "ActivityKit": {"concurrency": True},
    "AppIntents": {"concurrency": True, "flags": ["-disable-availability-checking"]},
    "Intents": {},
    "AlarmKit": {"concurrency": True, "swiftui": True, "flags": ["-disable-availability-checking"]},
    "Charts": {"concurrency": True, "swiftui": True, "flags": ["-disable-availability-checking"]},
    "WidgetKit": {"concurrency": True, "swiftui": True, "flags": ["-disable-availability-checking"]},
    "HealthKit": {"concurrency": True, "flags": ["-disable-availability-checking"]},
    "TipKit": {"concurrency": True, "swiftui": True, "flags": ["-disable-availability-checking"]},
    "MetricKit": {},
    "CarPlay": {"concurrency": True},
    "ScreenCaptureKit": {},
    "Metal": {"sources": files(OLD, "Metal/Metal.swift"), "concurrency": True},
    "MapKit": {"sources": files(OLD, "MapKit/NSValue.swift.gyb")},
    "Photos": {"sources": files(OLD + "Photos/", "PHChange.swift")},
    "PhotosUI": {"concurrency": True},
    "WebKit": {"concurrency": True, "flags": ["-disable-availability-checking"]},
    "AVFAudio": {"concurrency": True},
    "AVFoundation": {"sources": files(OLD + "AVFoundation/", "AVCapturePhotoOutput.swift NSValue.swift.gyb"), "concurrency": True,
                     "flags": ["-disable-availability-checking"]},
    "Vision": {"sources": files(OLD, "Vision/Vision.swift"), "concurrency": True, "flags": ["-disable-availability-checking"]},
    "VisionKit": {"concurrency": True, "flags": ["-disable-availability-checking"]},
    "simd": {"sources": files(OLD + "simd/", "simd.swift.gyb Quaternion.swift.gyb")},
    "SceneKit": {"sources": files(OLD, "SceneKit/SceneKit.swift.gyb")},
    "ModelIO": {"sources": files(OLD, "ModelIO/ModelIO.swift")},
    "MetalKit": {"sources": files(OLD, "MetalKit/MetalKit.swift")},
    "GLKit": {"sources": files(OLD, "GLKit/GLKMath.swift.gyb")},
    "SpriteKit": {"sources": files(OLD, "SpriteKit/SpriteKit.swift")},
    "PencilKit": {"concurrency": True, "flags": ["-disable-availability-checking"]},
    # What a framework has for SwiftUI. Nobody imports these by name: a file with both imports gets them ("between").
    "_SwiftData_SwiftUI": {"concurrency": True, "swiftui": True, "between": ("SwiftData", "SwiftUI"), "flags": ["-disable-availability-checking"]},
    "_AppIntents_SwiftUI": {"concurrency": True, "swiftui": True, "between": ("AppIntents", "SwiftUI"), "flags": ["-disable-availability-checking"]},
    "_AVKit_SwiftUI": {"concurrency": True, "swiftui": True, "between": ("AVKit", "SwiftUI"), "flags": ["-disable-availability-checking"]},
    "_AuthenticationServices_SwiftUI": {"concurrency": True, "swiftui": True, "between": ("AuthenticationServices", "SwiftUI"), "flags": ["-disable-availability-checking"]},
    "_MapKit_SwiftUI": {"concurrency": True, "swiftui": True, "between": ("MapKit", "SwiftUI"), "flags": ["-disable-availability-checking"]},
    "_PassKit_SwiftUI": {"concurrency": True, "swiftui": True, "between": ("PassKit", "SwiftUI"), "flags": ["-disable-availability-checking"]},
    "_PhotosUI_SwiftUI": {"concurrency": True, "swiftui": True, "between": ("PhotosUI", "SwiftUI"), "flags": ["-disable-availability-checking"]},
    "_QuickLook_SwiftUI": {"concurrency": True, "swiftui": True, "between": ("QuickLook", "SwiftUI"), "flags": ["-disable-availability-checking"]},
    "_StoreKit_SwiftUI": {"concurrency": True, "swiftui": True, "between": ("StoreKit", "SwiftUI"), "flags": ["-disable-availability-checking"]},
    "_WebKit_SwiftUI": {"concurrency": True, "swiftui": True, "between": ("WebKit", "SwiftUI"), "flags": ["-disable-availability-checking"]},
}

# {"<Module>/<file>": [(old text, new text)]}
PATCHES = {
    # <float.h>'s are in a library of their own since, _Builtin_float, which has them under the same symbols.
    "Darwin/Darwin.swift.gyb": [("@_exported import Darwin // Clang module\n", "@_exported import Darwin // Clang module\n@_exported import _Builtin_float\n"),
                                ("//  Constants defined by <float.h>\n", "#if false\n"),
                                ("// Macros defined in bsd/sys/proc.h that", "#endif\n// Macros defined in bsd/sys/proc.h that")],
    # The initializer that newer versions of it leave in programs.
    "Dispatch/Block.swift": [("\t// Used by DispatchQueue.synchronously<T>", """\t@usableFromInline internal init(flags: DispatchWorkItemFlags, block: @escaping @convention(block) () -> Void) {
\t\t_block = _swift_dispatch_block_create_with_qos_class(
\t\t\t__dispatch_block_flags_t(rawValue: flags.rawValue), QOS_CLASS_UNSPECIFIED, 0, block)
\t}

\t// Used by DispatchQueue.synchronously<T>""")],
    "UIKit/UIKit.swift": [("import _SwiftUIKitOverlayShims\n", "")],
}
# {"<Module>/<file>": [first words of a declaration]}: what the stand-in goes without, as the framework here has nothing below it.
WITHOUT = {
    "AVFoundation/AVCapturePhotoOutput.swift": ["extension AVCapturePhotoSettings"],
    "AVFoundation/NSValue.swift.gyb": ["extension CMTimeMapping:"],
    # No tile shaders: the device answers that it has none.
    "Metal/Metal.swift": ["public func setTileBuffers", "public func setTileTextures"] + 2 * ["public func setTileSamplerStates"],
    # There are no focus engine and drag and drop here, and the forms of UIPasteConfiguration and UIPasteboard for bridged types do not compile.
    "UIKit/UIKit.swift": ["extension UIFocusEnvironment", "extension UIFocusItem", "extension UIDragDropSession", "extension UIDropSession",
                          "extension UIPasteConfiguration", "extension UIPasteboard"],
    "UIKit/UIKit_FoundationExtensions.swift.gyb": ["public var thumbnailDictionary :"],
    "CoreData/CocoaError.swift": ["public var persistentStoreSaveConflicts:"],
}
# {"<Framework>": [(old text, new text)]}: the same for API notes.
NOTES = {
    # Swift's own structure has its name and its type arguments.
    "UIKit": [("\nClasses:\n", "\nClasses:\n- Name: NSDiffableDataSourceSnapshot\n  SwiftImportAsNonGeneric: true\n")],
    # Two lists of protocols, which the compiler no longer takes: the first one goes to the second.
    "SceneKit": [("\nProtocols:\n# The below", "\n# The below"),
                 (BOUNDS := "".join(f"  - Selector: '{n}'\n    SwiftPrivate: true\n    MethodKind: Instance\n" for n in
                                    ("getBoundingBoxMin:max:", "setBoundingBoxMin:max:", "getBoundingSphereCenter:radius:")), ""),
                 ("- Name: SCNBoundingVolume\n  Methods:\n\n", "\n"),
                 ("\nProtocols:\n- Name: SCNActionable\n", "\nProtocols:\n- Name: SCNBoundingVolume\n  Methods:\n" + BOUNDS + "- Name: SCNActionable\n")],
    # The overlay has these two with a Range, over methods that Swift hides.
    "Metal": [("  - Selector: 'fillBuffer:range:value:'\n    SwiftName: fill(buffer:range:value:)\n    MethodKind: Instance\n", ""),
              ("  - Selector: 'newTextureViewWithPixelFormat:textureType:levels:slices:'\n"
               "    SwiftName: makeTextureView(pixelFormat:textureType:levels:slices:)\n    MethodKind: Instance\n", ""),
              # And three whose names were not taken as they stand there, or are others today.
              ("SwiftName: makeDefaultLibrary\n", "SwiftName: makeDefaultLibrary()\n"),
              ("SwiftName: updateFence(after:)", "SwiftName: updateFence(_:after:)"), ("SwiftName: waitForFence(before:)", "SwiftName: waitForFence(_:before:)")],
    # There is no NSPointerFunctions class here for its options to be in.
    # And three names that were changed after those notes.
    "Foundation": [("- Name: NSPointerFunctionsOptions\n  SwiftName: NSPointerFunctions.Options\n", ""), ("SwiftName: rangeAt(_:)", "SwiftName: range(at:)"),
                   ("SwiftName: resultByAdjustingRangesWithOffset(_:)", "SwiftName: adjustingRanges(offset:)"),
                   ("SwiftName: RunLoopMode\n", "SwiftName: RunLoop.Mode\n")],
}
