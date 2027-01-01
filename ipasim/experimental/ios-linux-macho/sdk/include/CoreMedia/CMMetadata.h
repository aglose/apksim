#ifndef APX_CMMETADATA_H
#define APX_CMMETADATA_H
#include <CoreMedia/CoreMedia.h>
// What a track of metadata says of itself: names of its values, their kinds, and the short numbers by which its samples call them.
typedef CMFormatDescriptionRef CMMetadataFormatDescriptionRef;
typedef FourCharCode CMMetadataFormatType;
typedef CFStringRef CMMetadataDescriptionFlavor CF_TYPED_EXTENSIBLE_ENUM;
// UNDOCUMENTED: all numbers but that of boxed metadata, which the QuickTime file format has. The errors are numbered in the order of their names.
enum { kCMMetadataFormatType_Boxed = 'mebx', kCMMetadataFormatType_ID3 = 'id3 ', kCMMetadataFormatType_ICY = 'icy ', kCMMetadataFormatType_EMSG = 'emsg' };
enum {
  kCMMetadataIdentifierError_AllocationFailed = -16300, kCMMetadataIdentifierError_BadIdentifier = -16301, kCMMetadataIdentifierError_BadKey = -16302,
  kCMMetadataIdentifierError_BadKeyLength = -16303, kCMMetadataIdentifierError_BadKeySpace = -16304, kCMMetadataIdentifierError_BadKeyType = -16305,
  kCMMetadataIdentifierError_BadNumberKey = -16306, kCMMetadataIdentifierError_NoKeyValueAvailable = -16307, kCMMetadataIdentifierError_RequiredParameterMissing = -16308,
};
enum {
  kCMMetadataDataTypeRegistryError_AllocationFailed = -16310, kCMMetadataDataTypeRegistryError_BadDataTypeIdentifier = -16311,
  kCMMetadataDataTypeRegistryError_DataTypeAlreadyRegistered = -16312, kCMMetadataDataTypeRegistryError_MultipleConformingBaseTypes = -16313,
  kCMMetadataDataTypeRegistryError_RequiredParameterMissing = -16314, kCMMetadataDataTypeRegistryError_RequiresConformingBaseType = -16315,
};
CF_ASSUME_NONNULL_BEGIN
CF_EXTERN_C_BEGIN
extern const CFStringRef kCMFormatDescriptionExtensionKey_MetadataKeyTable;
extern const CFStringRef kCMMetadataKeySpace_QuickTimeUserData, kCMMetadataKeySpace_ISOUserData, kCMMetadataKeySpace_QuickTimeMetadata,
    kCMMetadataKeySpace_iTunes, kCMMetadataKeySpace_ID3, kCMMetadataKeySpace_Icy, kCMMetadataKeySpace_HLSDateRange;
extern const CFStringRef kCMMetadataBaseDataType_RawData, kCMMetadataBaseDataType_UTF8, kCMMetadataBaseDataType_UTF16, kCMMetadataBaseDataType_GIF,
    kCMMetadataBaseDataType_JPEG, kCMMetadataBaseDataType_PNG, kCMMetadataBaseDataType_BMP, kCMMetadataBaseDataType_Float32,
    kCMMetadataBaseDataType_Float64, kCMMetadataBaseDataType_SInt8, kCMMetadataBaseDataType_SInt16, kCMMetadataBaseDataType_SInt32,
    kCMMetadataBaseDataType_SInt64, kCMMetadataBaseDataType_UInt8, kCMMetadataBaseDataType_UInt16, kCMMetadataBaseDataType_UInt32,
    kCMMetadataBaseDataType_UInt64, kCMMetadataBaseDataType_PointF32, kCMMetadataBaseDataType_DimensionsF32, kCMMetadataBaseDataType_RectF32,
    kCMMetadataBaseDataType_AffineTransformF64, kCMMetadataBaseDataType_PerspectiveTransformF64, kCMMetadataBaseDataType_PolygonF32,
    kCMMetadataBaseDataType_PolylineF32, kCMMetadataBaseDataType_JSON, kCMMetadataBaseDataType_RasterRectangleValue,
    kCMMetadataBaseDataType_ExtendedRasterRectangleValue, kCMMetadataBaseDataType_ISOLatin1, kCMMetadataBaseDataType_MacRoman;
extern const CFStringRef kCMMetadataDataType_QuickTimeMetadataLocation_ISO6709, kCMMetadataDataType_QuickTimeMetadataDirection;
extern const CFStringRef kCMMetadataIdentifier_QuickTimeMetadataLocation_ISO6709, kCMMetadataIdentifier_QuickTimeMetadataDirection_Facing,
    kCMMetadataIdentifier_QuickTimeMetadataPreferredAffineTransform, kCMMetadataIdentifier_QuickTimeMetadataVideoOrientation,
    kCMMetadataIdentifier_QuickTimeMetadataLivePhotoStillImageTransform,
    kCMMetadataIdentifier_QuickTimeMetadataLivePhotoStillImageTransformReferenceDimensions, kCMMetadataIdentifier_QuickTimeMetadataSegmentIdentifier,
    kCMMetadataIdentifier_QuickTimeMetadataSceneIlluminance;
// Of an entry of the key table. UNDOCUMENTED: Namespace, DataTypeNamespace and LocalID are numbers, Value, DataType and SetupData bytes as in the file, the others text.
extern const CFStringRef kCMMetadataFormatDescriptionKey_Namespace, kCMMetadataFormatDescriptionKey_Value, kCMMetadataFormatDescriptionKey_LocalID,
    kCMMetadataFormatDescriptionKey_DataType, kCMMetadataFormatDescriptionKey_DataTypeNamespace, kCMMetadataFormatDescriptionKey_ConformingDataTypes,
    kCMMetadataFormatDescriptionKey_LanguageTag, kCMMetadataFormatDescriptionKey_StructuralDependency, kCMMetadataFormatDescriptionKey_SetupData,
    kCMMetadataFormatDescriptionKey_HumanReadableString;
extern const CFStringRef kCMMetadataFormatDescriptionMetadataSpecificationKey_Identifier,
    kCMMetadataFormatDescriptionMetadataSpecificationKey_DataType, kCMMetadataFormatDescriptionMetadataSpecificationKey_ExtendedLanguageTag,
    kCMMetadataFormatDescriptionMetadataSpecificationKey_StructuralDependency, kCMMetadataFormatDescriptionMetadataSpecificationKey_SetupData,
    kCMMetadataFormatDescriptionMetadataSpecificationKey_HumanReadableString;
extern const CFStringRef kCMMetadataFormatDescription_StructuralDependencyKey_DependencyIsInvalidFlag;

#define APX_OUT CF_RETURNS_RETAINED _Nullable *_Nonnull
OSStatus CMMetadataCreateIdentifierForKeyAndKeySpace(CFAllocatorRef _Nullable allocator, CFTypeRef key, CFStringRef keySpace, CFStringRef APX_OUT identifierOut);
OSStatus CMMetadataCreateKeyFromIdentifier(CFAllocatorRef _Nullable allocator, CFStringRef identifier, CFTypeRef APX_OUT keyOut);
OSStatus CMMetadataCreateKeyFromIdentifierAsCFData(CFAllocatorRef _Nullable allocator, CFStringRef identifier, CFDataRef APX_OUT keyOut);
OSStatus CMMetadataCreateKeySpaceFromIdentifier(CFAllocatorRef _Nullable allocator, CFStringRef identifier, CFStringRef APX_OUT keySpaceOut);

OSStatus CMMetadataDataTypeRegistryRegisterDataType(CFStringRef dataType, CFStringRef description, CFArrayRef conformingDataTypes);
Boolean CMMetadataDataTypeRegistryDataTypeIsRegistered(CFStringRef dataType);
CFStringRef CMMetadataDataTypeRegistryGetDataTypeDescription(CFStringRef dataType);
CFArrayRef CMMetadataDataTypeRegistryGetConformingDataTypes(CFStringRef dataType);
Boolean CMMetadataDataTypeRegistryDataTypeConformsToDataType(CFStringRef dataType, CFStringRef conformsToDataType);
CFArrayRef _Nullable CMMetadataDataTypeRegistryGetBaseDataTypes(void);
Boolean CMMetadataDataTypeRegistryDataTypeIsBaseDataType(CFStringRef dataType);
CFStringRef CMMetadataDataTypeRegistryGetBaseDataTypeForConformingDataType(CFStringRef dataType);

OSStatus CMMetadataFormatDescriptionCreateWithKeys(CFAllocatorRef _Nullable allocator, CMMetadataFormatType metadataType, CFArrayRef _Nullable keys,
                                                   CMMetadataFormatDescriptionRef APX_OUT formatDescriptionOut);
OSStatus CMMetadataFormatDescriptionCreateWithMetadataSpecifications(CFAllocatorRef _Nullable allocator, CMMetadataFormatType metadataType,
                                                                     CFArrayRef metadataSpecifications, CMMetadataFormatDescriptionRef APX_OUT formatDescriptionOut);
OSStatus CMMetadataFormatDescriptionCreateWithMetadataFormatDescriptionAndMetadataSpecifications(CFAllocatorRef _Nullable allocator,
                                                                                                 CMMetadataFormatDescriptionRef sourceDescription, CFArrayRef metadataSpecifications,
                                                                                                 CMMetadataFormatDescriptionRef APX_OUT formatDescriptionOut);
OSStatus CMMetadataFormatDescriptionCreateByMergingMetadataFormatDescriptions(CFAllocatorRef _Nullable allocator, CMMetadataFormatDescriptionRef sourceDescription,
                                                                              CMMetadataFormatDescriptionRef otherSourceDescription,
                                                                              CMMetadataFormatDescriptionRef APX_OUT formatDescriptionOut);
CFDictionaryRef _Nullable CMMetadataFormatDescriptionGetKeyWithLocalID(CMMetadataFormatDescriptionRef desc, OSType localKeyID);
CFArrayRef _Nullable CMMetadataFormatDescriptionGetIdentifiers(CMMetadataFormatDescriptionRef desc);
OSStatus CMMetadataFormatDescriptionCreateFromBigEndianMetadataDescriptionData(CFAllocatorRef _Nullable allocator, const uint8_t *metadataDescriptionData, size_t size,
                                                                               CMMetadataDescriptionFlavor _Nullable flavor,
                                                                               CMMetadataFormatDescriptionRef APX_OUT formatDescriptionOut);
OSStatus CMMetadataFormatDescriptionCreateFromBigEndianMetadataDescriptionBlockBuffer(CFAllocatorRef _Nullable allocator, CMBlockBufferRef metadataDescriptionBlockBuffer,
                                                                                      CMMetadataDescriptionFlavor _Nullable flavor,
                                                                                      CMMetadataFormatDescriptionRef APX_OUT formatDescriptionOut);
OSStatus CMMetadataFormatDescriptionCopyAsBigEndianMetadataDescriptionBlockBuffer(CFAllocatorRef _Nullable allocator, CMMetadataFormatDescriptionRef metadataFormatDescription,
                                                                                  CMMetadataDescriptionFlavor _Nullable flavor, CMBlockBufferRef APX_OUT blockBufferOut);
#undef APX_OUT
CF_EXTERN_C_END
CF_ASSUME_NONNULL_END
#endif
