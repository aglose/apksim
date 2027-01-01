#ifndef APX_MOBILECORESERVICES_H
#define APX_MOBILECORESERVICES_H
#include <CoreFoundation/CoreFoundation.h>
CF_EXTERN_C_BEGIN
extern const CFStringRef kUTTagClassFilenameExtension, kUTTagClassMIMEType;
extern const CFStringRef
    kUTTypeItem, kUTTypeContent, kUTTypeCompositeContent, kUTTypeData, kUTTypeDirectory, kUTTypeFolder, kUTTypeVolume,
    kUTTypeSymLink, kUTTypeResolvable, kUTTypePackage, kUTTypeBundle, kUTTypeApplication, kUTTypeApplicationBundle,
    kUTTypeFramework, kUTTypeExecutable, kUTTypeContact, kUTTypeMessage, kUTTypeArchive, kUTTypeText,
    kUTTypePlainText, kUTTypeUTF8PlainText, kUTTypeUTF16PlainText, kUTTypeUTF16ExternalPlainText,
    kUTTypeUTF8TabSeparatedText, kUTTypeDelimitedText, kUTTypeCommaSeparatedText, kUTTypeTabSeparatedText,
    kUTTypeRTF, kUTTypeRTFD, kUTTypeFlatRTFD, kUTTypeHTML, kUTTypeXML, kUTTypeSourceCode, kUTTypeScript,
    kUTTypeShellScript, kUTTypePythonScript, kUTTypeSwiftSource, kUTTypeCSource, kUTTypeObjectiveCSource,
    kUTTypeCHeader, kUTTypeJavaScript, kUTTypeJSON, kUTTypePropertyList, kUTTypeXMLPropertyList,
    kUTTypeBinaryPropertyList, kUTTypePDF, kUTTypeURL, kUTTypeFileURL, kUTTypeVCard, kUTTypeEmailMessage,
    kUTTypeCalendarEvent, kUTTypeToDoItem, kUTTypeImage, kUTTypeJPEG, kUTTypePNG, kUTTypeGIF, kUTTypeTIFF,
    kUTTypeBMP, kUTTypeICO, kUTTypeAppleICNS, kUTTypeScalableVectorGraphics, kUTTypeRawImage, kUTTypeLivePhoto,
    kUTTypeAudiovisualContent, kUTTypeMovie, kUTTypeVideo, kUTTypeQuickTimeMovie, kUTTypeMPEG, kUTTypeMPEG2Video,
    kUTTypeMPEG2TransportStream, kUTTypeMPEG4, kUTTypeAVIMovie, kUTTypeAudio, kUTTypeMP3, kUTTypeMPEG4Audio,
    kUTTypeAppleProtectedMPEG4Audio, kUTTypeWaveformAudio, kUTTypeAudioInterchangeFileFormat, kUTTypeMIDIAudio,
    kUTTypePlaylist, kUTTypeM3UPlaylist, kUTTypeZipArchive, kUTTypeGNUZipArchive, kUTTypeBzip2Archive,
    kUTTypeElectronicPublication, kUTTypeSpreadsheet, kUTTypePresentation, kUTTypeDatabase, kUTTypeFont,
    kUTTypeBookmark, kUTTypeInternetLocation, kUTTypeLog, kUTType3DContent, kUTTypeDiskImage,
    kUTTypeAliasFile, kUTTypeMountPoint, kUTTypeURLBookmarkData, kUTTypeCPlusPlusSource,
    kUTTypeObjectiveCPlusPlusSource, kUTTypeCPlusPlusHeader, kUTTypeAssemblyLanguageSource, kUTTypePerlScript,
    kUTTypeRubyScript, kUTTypePHPScript, kUTTypeAppleScript, kUTTypeOSAScript, kUTTypeOSAScriptBundle,
    kUTTypeWebArchive, kUTTypeAppleProtectedMPEG4Video, kUTTypePKCS12, kUTTypeX509Certificate, kUTTypePluginBundle,
    kUTTypeSpotlightImporter, kUTTypeQuickLookGenerator, kUTTypeXPCService, kUTTypeUnixExecutable,
    kUTTypeSystemPreferencesPane, kUTTypeWindowsExecutable, kUTTypeJavaSource, kUTTypeJavaClass, kUTTypeJavaArchive,
    kUTTypeJPEG2000, kUTTypeQuickTimeImage, kUTTypeAliasRecord, kUTTypeTXNTextAndMultimediaData;
Boolean UTTypeEqual(CFStringRef type1, CFStringRef type2);
Boolean UTTypeConformsTo(CFStringRef type, CFStringRef conformsToType);
CFStringRef UTTypeCreatePreferredIdentifierForTag(CFStringRef tagClass, CFStringRef tag, CFStringRef conformingToType);
CFArrayRef UTTypeCreateAllIdentifiersForTag(CFStringRef tagClass, CFStringRef tag, CFStringRef conformingToType);
CFStringRef UTTypeCopyPreferredTagWithClass(CFStringRef type, CFStringRef tagClass);
CFArrayRef UTTypeCopyAllTagsWithClass(CFStringRef type, CFStringRef tagClass);
CFStringRef UTTypeCopyDescription(CFStringRef type);
Boolean UTTypeIsDynamic(CFStringRef type);
Boolean UTTypeIsDeclared(CFStringRef type);
CF_EXTERN_C_END
#endif
