#ifndef APX_UNIFORMTYPEIDENTIFIERS_H
#define APX_UNIFORMTYPEIDENTIFIERS_H
#include <Foundation/NSItemProvider.h>
#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
FOUNDATION_EXPORT NS_REFINED_FOR_SWIFT NSString *const UTTagClassFilenameExtension, *const UTTagClassMIMEType;
// In Swift, UTType is a structure that the overlay has.
NS_SWIFT_NAME(UTTypeReference)
__attribute__((swift_bridge("UniformTypeIdentifiers.UTType")))
@interface UTType : NSObject <NSCopying, NSSecureCoding>
+ (nullable instancetype)typeWithIdentifier:(NSString *)identifier NS_SWIFT_NAME(init(_:));
+ (nullable instancetype)typeWithFilenameExtension:(NSString *)filenameExtension NS_SWIFT_NAME(init(filenameExtension:));
+ (nullable instancetype)typeWithFilenameExtension:(NSString *)filenameExtension conformingToType:(UTType *)supertype
    NS_SWIFT_NAME(init(filenameExtension:conformingTo:));
+ (nullable instancetype)typeWithMIMEType:(NSString *)mimeType NS_SWIFT_NAME(init(mimeType:));
+ (nullable instancetype)typeWithMIMEType:(NSString *)mimeType conformingToType:(UTType *)supertype
    NS_SWIFT_NAME(init(mimeType:conformingTo:));
+ (nullable instancetype)typeWithTag:(NSString *)tag
                            tagClass:(NSString *)tagClass
                    conformingToType:(nullable UTType *)supertype NS_SWIFT_NAME(init(tag:tagClass:conformingTo:));
+ (NSArray<UTType *> *)typesWithTag:(NSString *)tag
                           tagClass:(NSString *)tagClass
                   conformingToType:(nullable UTType *)supertype NS_REFINED_FOR_SWIFT;
// The app's own types, from UTExportedTypeDeclarations and UTImportedTypeDeclarations.
+ (UTType *)exportedTypeWithIdentifier:(NSString *)identifier NS_REFINED_FOR_SWIFT;
+ (UTType *)exportedTypeWithIdentifier:(NSString *)identifier conformingToType:(UTType *)parentType NS_REFINED_FOR_SWIFT;
+ (UTType *)importedTypeWithIdentifier:(NSString *)identifier NS_REFINED_FOR_SWIFT;
+ (UTType *)importedTypeWithIdentifier:(NSString *)identifier conformingToType:(UTType *)parentType NS_REFINED_FOR_SWIFT;
@property (readonly) NSString *identifier;
@property (readonly, nullable) NSString *preferredFilenameExtension;
@property (readonly, nullable) NSString *preferredMIMEType;
@property (readonly, nullable) NSString *localizedDescription;
@property (readonly, nullable) NSNumber *version;
@property (readonly, nullable) NSURL *referenceURL;
@property (readonly, getter=isDynamic) BOOL dynamic;
@property (readonly, getter=isDeclared) BOOL declared;
@property (readonly, getter=isPublicType) BOOL publicType NS_SWIFT_NAME(isPublic);
@property (readonly) NSDictionary<NSString *, NSArray<NSString *> *> *tags;
@property (readonly) NSSet<UTType *> *supertypes;
- (BOOL)conformsToType:(UTType *)type;
- (BOOL)isSupertypeOfType:(UTType *)type;
- (BOOL)isSubtypeOfType:(UTType *)type;
@end
FOUNDATION_EXPORT NS_REFINED_FOR_SWIFT UTType
    *const UTTypeItem, *const UTTypeContent, *const UTTypeCompositeContent, *const UTTypeData, *const UTTypeDirectory,
    *const UTTypeFolder, *const UTTypeVolume, *const UTTypeSymbolicLink, *const UTTypeResolvable,
    *const UTTypePackage, *const UTTypeBundle, *const UTTypeApplication, *const UTTypeApplicationBundle,
    *const UTTypeFramework, *const UTTypeExecutable, *const UTTypeContact, *const UTTypeMessage,
    *const UTTypeArchive, *const UTTypeText, *const UTTypePlainText, *const UTTypeUTF8PlainText,
    *const UTTypeUTF16PlainText, *const UTTypeUTF16ExternalPlainText, *const UTTypeUTF8TabSeparatedText,
    *const UTTypeDelimitedText, *const UTTypeCommaSeparatedText, *const UTTypeTabSeparatedText, *const UTTypeRTF,
    *const UTTypeRTFD, *const UTTypeFlatRTFD, *const UTTypeHTML, *const UTTypeXML, *const UTTypeYAML,
    *const UTTypeCSS, *const UTTypeSourceCode, *const UTTypeScript, *const UTTypeShellScript,
    *const UTTypePythonScript, *const UTTypeSwiftSource, *const UTTypeCSource, *const UTTypeObjectiveCSource,
    *const UTTypeCHeader, *const UTTypeJavaScript, *const UTTypeJSON, *const UTTypePropertyList,
    *const UTTypeXMLPropertyList, *const UTTypeBinaryPropertyList, *const UTTypePDF, *const UTTypeX509Certificate, *const UTTypeURL,
    *const UTTypeFileURL, *const UTTypeVCard, *const UTTypeEmailMessage, *const UTTypeCalendarEvent,
    *const UTTypeToDoItem, *const UTTypeImage, *const UTTypeJPEG, *const UTTypePNG, *const UTTypeGIF,
    *const UTTypeTIFF, *const UTTypeHEIC, *const UTTypeHEIF, *const UTTypeWebP, *const UTTypeBMP, *const UTTypeICO,
    *const UTTypeICNS, *const UTTypeSVG, *const UTTypeRAWImage, *const UTTypeLivePhoto,
    *const UTTypeAudiovisualContent, *const UTTypeMovie, *const UTTypeVideo, *const UTTypeQuickTimeMovie,
    *const UTTypeMPEG, *const UTTypeMPEG2Video, *const UTTypeMPEG2TransportStream, *const UTTypeMPEG4Movie,
    *const UTTypeAVI, *const UTTypeAudio, *const UTTypeMP3, *const UTTypeMPEG4Audio,
    *const UTTypeAppleProtectedMPEG4Audio, *const UTTypeWAV, *const UTTypeAIFF, *const UTTypeMIDI,
    *const UTTypePlaylist, *const UTTypeM3UPlaylist, *const UTTypeZIP, *const UTTypeGZIP, *const UTTypeBZ2,
    *const UTTypeEPUB, *const UTTypeSpreadsheet, *const UTTypePresentation, *const UTTypeDatabase, *const UTTypeFont,
    *const UTTypeBookmark, *const UTTypeInternetLocation, *const UTTypeLog, *const UTType3DContent,
    *const UTTypeUSDZ, *const UTTypeDiskImage,
    *const UTTypeAliasFile, *const UTTypeMountPoint, *const UTTypeURLBookmarkData, *const UTTypeCPlusPlusSource,
    *const UTTypeObjectiveCPlusPlusSource, *const UTTypeCPlusPlusHeader, *const UTTypeAssemblyLanguageSource,
    *const UTTypeMakefile, *const UTTypePerlScript, *const UTTypeRubyScript, *const UTTypePHPScript,
    *const UTTypeAppleScript, *const UTTypeOSAScript, *const UTTypeOSAScriptBundle, *const UTTypeWebArchive,
    *const UTTypeUSD, *const UTTypeRealityFile, *const UTTypeSceneKitScene, *const UTTypeARReferenceObject,
    *const UTTypeAHAP, *const UTTypeAppleProtectedMPEG4Video, *const UTTypeAppleArchive, *const UTTypeInternetShortcut,
    *const UTTypePKCS12, *const UTTypePluginBundle, *const UTTypeSpotlightImporter,
    *const UTTypeQuickLookGenerator, *const UTTypeXPCService, *const UTTypeApplicationExtension,
    *const UTTypeUnixExecutable, *const UTTypeEXE, *const UTTypeSystemPreferencesPane;
@interface NSString (UTAdditions)
- (NSString *)stringByAppendingPathComponent:(NSString *)partialName conformingToType:(UTType *)contentType NS_REFINED_FOR_SWIFT;
- (NSString *)stringByAppendingPathExtensionForType:(UTType *)contentType NS_REFINED_FOR_SWIFT;
@end
@interface NSURL (UTAdditions)
- (NSURL *)URLByAppendingPathComponent:(NSString *)partialName conformingToType:(UTType *)contentType NS_REFINED_FOR_SWIFT;
- (NSURL *)URLByAppendingPathExtensionForType:(UTType *)contentType NS_REFINED_FOR_SWIFT;
@end
@interface NSItemProvider (UTType)
- (instancetype)initWithContentsOfURL:(NSURL *)fileURL
                          contentType:(nullable UTType *)contentType
                          openInPlace:(BOOL)openInPlace
                          coordinated:(BOOL)coordinated
                           visibility:(NSItemProviderRepresentationVisibility)visibility NS_REFINED_FOR_SWIFT;
@property (copy, readonly) NSArray<UTType *> *registeredContentTypes;
@property (copy, readonly) NSArray<UTType *> *registeredContentTypesForOpenInPlace;
- (NSArray<UTType *> *)registeredContentTypesConformingToContentType:(UTType *)contentType
    NS_SWIFT_NAME(registeredContentTypes(conformingTo:));
- (void)registerDataRepresentationForContentType:(UTType *)contentType
                                      visibility:(NSItemProviderRepresentationVisibility)visibility
                                     loadHandler:(NSProgress *_Nullable (^)(void (^completionHandler)(NSData *_Nullable data, NSError *_Nullable error)))loadHandler
    NS_REFINED_FOR_SWIFT;
- (void)registerFileRepresentationForContentType:(UTType *)contentType
                                      visibility:(NSItemProviderRepresentationVisibility)visibility
                                     openInPlace:(BOOL)openInPlace
                                     loadHandler:(NSProgress *_Nullable (^)(void (^completionHandler)(NSURL *_Nullable url, BOOL coordinated, NSError *_Nullable error)))loadHandler
    NS_REFINED_FOR_SWIFT;
- (NSProgress *)loadDataRepresentationForContentType:(UTType *)contentType
                                   completionHandler:(void (^)(NSData *_Nullable data, NSError *_Nullable error))completionHandler NS_REFINED_FOR_SWIFT;
- (NSProgress *)loadFileRepresentationForContentType:(UTType *)contentType
                                         openInPlace:(BOOL)openInPlace
                                   completionHandler:(void (^)(NSURL *_Nullable url, BOOL openedInPlace, NSError *_Nullable error))completionHandler NS_REFINED_FOR_SWIFT;
@end
NS_ASSUME_NONNULL_END
#endif
