#ifndef APX_NSURL_H
#define APX_NSURL_H
#include <Foundation/NSCharacterSet.h>
#include <Foundation/NSDictionary.h>
#include <Foundation/NSString.h>
@class NSNumber, NSError, NSData;
NS_ASSUME_NONNULL_BEGIN
typedef NSString *NSURLResourceKey NS_TYPED_EXTENSIBLE_ENUM NS_SWIFT_NAME(URLResourceKey);
FOUNDATION_EXPORT NSString *const NSURLFileScheme;
FOUNDATION_EXPORT NSURLResourceKey const NSURLNameKey, NSURLLocalizedNameKey, NSURLIsRegularFileKey, NSURLIsDirectoryKey,
    NSURLIsSymbolicLinkKey, NSURLIsPackageKey, NSURLIsHiddenKey, NSURLIsReadableKey, NSURLIsWritableKey,
    NSURLCreationDateKey, NSURLContentModificationDateKey, NSURLFileSizeKey, NSURLPathKey, NSURLParentDirectoryURLKey,
    NSURLIsExcludedFromBackupKey, NSURLTotalFileAllocatedSizeKey, NSURLFileAllocatedSizeKey, NSURLTypeIdentifierKey,
    NSURLVolumeAvailableCapacityKey, NSURLVolumeAvailableCapacityForImportantUsageKey, NSURLVolumeTotalCapacityKey,
    NSURLIsExecutableKey, NSURLContentAccessDateKey, NSURLAttributeModificationDateKey, NSURLIsVolumeKey,
    NSURLFileResourceTypeKey, NSURLContentTypeKey;
// Known here, but without a value for any file.
FOUNDATION_EXPORT NSURLResourceKey const NSURLIsApplicationKey, NSURLApplicationIsScriptableKey,
    NSURLIsSystemImmutableKey, NSURLIsUserImmutableKey, NSURLHasHiddenExtensionKey, NSURLLinkCountKey, NSURLVolumeURLKey,
    NSURLLocalizedTypeDescriptionKey, NSURLLabelNumberKey, NSURLLocalizedLabelKey, NSURLFileResourceIdentifierKey,
    NSURLVolumeIdentifierKey, NSURLPreferredIOBlockSizeKey, NSURLFileSecurityKey, NSURLTagNamesKey, NSURLCanonicalPathKey,
    NSURLIsMountTriggerKey, NSURLGenerationIdentifierKey, NSURLDocumentIdentifierKey, NSURLAddedToDirectoryDateKey,
    NSURLQuarantinePropertiesKey, NSURLVolumeLocalizedFormatDescriptionKey,
    NSURLVolumeAvailableCapacityForOpportunisticUsageKey, NSURLVolumeResourceCountKey,
    NSURLVolumeSupportsPersistentIDsKey, NSURLVolumeSupportsSymbolicLinksKey, NSURLVolumeSupportsHardLinksKey,
    NSURLVolumeSupportsJournalingKey, NSURLVolumeIsJournalingKey, NSURLVolumeSupportsSparseFilesKey,
    NSURLVolumeSupportsZeroRunsKey, NSURLVolumeSupportsCaseSensitiveNamesKey, NSURLVolumeSupportsCasePreservedNamesKey,
    NSURLVolumeSupportsRootDirectoryDatesKey, NSURLVolumeSupportsVolumeSizesKey, NSURLVolumeSupportsRenamingKey,
    NSURLVolumeSupportsAdvisoryFileLockingKey, NSURLVolumeSupportsExtendedSecurityKey, NSURLVolumeIsBrowsableKey,
    NSURLVolumeMaximumFileSizeKey, NSURLVolumeIsEjectableKey, NSURLVolumeIsRemovableKey, NSURLVolumeIsInternalKey,
    NSURLVolumeIsAutomountedKey, NSURLVolumeIsLocalKey, NSURLVolumeIsReadOnlyKey, NSURLVolumeCreationDateKey,
    NSURLVolumeURLForRemountingKey, NSURLVolumeUUIDStringKey, NSURLVolumeNameKey, NSURLVolumeLocalizedNameKey,
    NSURLVolumeIsEncryptedKey, NSURLVolumeIsRootFileSystemKey, NSURLVolumeSupportsCompressionKey,
    NSURLVolumeSupportsFileCloningKey, NSURLVolumeSupportsSwapRenamingKey, NSURLVolumeSupportsExclusiveRenamingKey,
    NSURLVolumeSupportsImmutableFilesKey, NSURLVolumeSupportsAccessPermissionsKey, NSURLIsUbiquitousItemKey,
    NSURLUbiquitousItemHasUnresolvedConflictsKey, NSURLUbiquitousItemIsDownloadingKey, NSURLUbiquitousItemIsUploadedKey,
    NSURLUbiquitousItemIsUploadingKey, NSURLUbiquitousItemDownloadingStatusKey, NSURLUbiquitousItemDownloadingErrorKey,
    NSURLUbiquitousItemUploadingErrorKey, NSURLUbiquitousItemDownloadRequestedKey,
    NSURLUbiquitousItemContainerDisplayNameKey, NSURLUbiquitousItemIsSharedKey,
    NSURLUbiquitousSharedItemCurrentUserRoleKey, NSURLUbiquitousSharedItemCurrentUserPermissionsKey,
    NSURLUbiquitousSharedItemOwnerNameComponentsKey, NSURLUbiquitousSharedItemMostRecentEditorNameComponentsKey,
    NSURLFileProtectionKey, NSURLTotalFileSizeKey, NSURLIsAliasFileKey, NSURLFileIdentifierKey,
    NSURLFileContentIdentifierKey, NSURLMayHaveExtendedAttributesKey, NSURLIsPurgeableKey, NSURLIsSparseKey,
    NSURLMayShareFileContentKey, NSURLDirectoryEntryCountKey, NSURLUbiquitousItemIsExcludedFromSyncKey,
    NSURLVolumeTypeNameKey, NSURLVolumeSubtypeKey, NSURLVolumeMountFromLocationKey;
typedef NSString *NSURLUbiquitousItemDownloadingStatus NS_TYPED_ENUM NS_SWIFT_NAME(URLUbiquitousItemDownloadingStatus);
typedef NSString *NSURLUbiquitousSharedItemRole NS_TYPED_ENUM NS_SWIFT_NAME(URLUbiquitousSharedItemRole);
typedef NSString *NSURLUbiquitousSharedItemPermissions NS_TYPED_ENUM NS_SWIFT_NAME(URLUbiquitousSharedItemPermissions);
FOUNDATION_EXPORT NSURLUbiquitousItemDownloadingStatus const NSURLUbiquitousItemDownloadingStatusNotDownloaded,
    NSURLUbiquitousItemDownloadingStatusDownloaded, NSURLUbiquitousItemDownloadingStatusCurrent;
FOUNDATION_EXPORT NSURLUbiquitousSharedItemRole const NSURLUbiquitousSharedItemRoleOwner,
    NSURLUbiquitousSharedItemRoleParticipant;
FOUNDATION_EXPORT NSURLUbiquitousSharedItemPermissions const NSURLUbiquitousSharedItemPermissionsReadOnly,
    NSURLUbiquitousSharedItemPermissionsReadWrite;
typedef NSString *NSURLFileResourceType NS_TYPED_ENUM NS_SWIFT_NAME(URLFileResourceType);
typedef NSString *NSURLFileProtectionType NS_TYPED_ENUM NS_SWIFT_NAME(URLFileProtection);
FOUNDATION_EXPORT NSURLFileResourceType const NSURLFileResourceTypeRegular, NSURLFileResourceTypeDirectory,
    NSURLFileResourceTypeSymbolicLink, NSURLFileResourceTypeUnknown;
typedef NS_OPTIONS(NSUInteger, NSURLBookmarkCreationOptions) {
  NSURLBookmarkCreationMinimalBookmark = 1UL << 9,
  NSURLBookmarkCreationSuitableForBookmarkFile = 1UL << 10,
};
typedef NS_OPTIONS(NSUInteger, NSURLBookmarkResolutionOptions) {
  NSURLBookmarkResolutionWithoutUI = 1UL << 8,
  NSURLBookmarkResolutionWithoutMounting = 1UL << 9,
};
// Of a file, for NSURLFileSecurityKey; the public interface of it is CoreFoundation's.
@interface NSFileSecurity : NSObject <NSCopying, NSSecureCoding>
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_DESIGNATED_INITIALIZER;
@end
@interface NSURL : NSObject <NSSecureCoding, NSCopying>
- (instancetype)initFileURLWithPath:(NSString *)path
                        isDirectory:(BOOL)isDir
                      relativeToURL:(nullable NSURL *)baseURL;
- (instancetype)initFileURLWithPath:(NSString *)path relativeToURL:(nullable NSURL *)baseURL;
- (instancetype)initFileURLWithPath:(NSString *)path isDirectory:(BOOL)isDir;
- (instancetype)initFileURLWithPath:(NSString *)path;
- (instancetype)initFileURLWithFileSystemRepresentation:(const char *)path
                                            isDirectory:(BOOL)isDir
                                          relativeToURL:(nullable NSURL *)baseURL;
+ (NSURL *)fileURLWithFileSystemRepresentation:(const char *)path
                                   isDirectory:(BOOL)isDir
                                 relativeToURL:(nullable NSURL *)baseURL;
+ (NSURL *)fileURLWithPath:(NSString *)path isDirectory:(BOOL)isDir relativeToURL:(nullable NSURL *)baseURL;
+ (NSURL *)fileURLWithPath:(NSString *)path relativeToURL:(nullable NSURL *)baseURL;
+ (NSURL *)fileURLWithPath:(NSString *)path isDirectory:(BOOL)isDir;
+ (NSURL *)fileURLWithPath:(NSString *)path;
+ (NSURL *)fileURLWithPathComponents:(NSArray<NSString *> *)components;
- (nullable instancetype)initWithString:(NSString *)URLString;
- (nullable instancetype)initWithString:(NSString *)URLString relativeToURL:(nullable NSURL *)baseURL;
- (nullable instancetype)initWithString:(NSString *)URLString encodingInvalidCharacters:(BOOL)encodingInvalidCharacters;
+ (nullable instancetype)URLWithString:(NSString *)URLString;
+ (nullable instancetype)URLWithString:(NSString *)URLString relativeToURL:(nullable NSURL *)baseURL;
+ (nullable instancetype)URLWithString:(NSString *)URLString encodingInvalidCharacters:(BOOL)encodingInvalidCharacters;
@property(nullable, readonly, copy) NSString *absoluteString;
@property(readonly, copy) NSString *relativeString;
@property(nullable, readonly, copy) NSURL *baseURL;
@property(nullable, readonly, copy) NSURL *absoluteURL;
@property(nullable, readonly, copy) NSString *scheme;
@property(nullable, readonly, copy) NSString *resourceSpecifier;
@property(nullable, readonly, copy) NSString *host;
@property(nullable, readonly, copy) NSNumber *port;
@property(nullable, readonly, copy) NSString *user;
@property(nullable, readonly, copy) NSString *password;
@property(nullable, readonly, copy) NSString *path;
@property(nullable, readonly, copy) NSString *fragment;
@property(nullable, readonly, copy) NSString *parameterString;
@property(nullable, readonly, copy) NSString *query;
@property(nullable, readonly, copy) NSString *relativePath;
@property(readonly) BOOL hasDirectoryPath;
@property(readonly) const char *fileSystemRepresentation NS_RETURNS_INNER_POINTER;
- (BOOL)getFileSystemRepresentation:(char *)buffer maxLength:(NSUInteger)maxBufferLength;
@property(readonly, getter=isFileURL) BOOL fileURL;
@property(nullable, readonly, copy) NSURL *standardizedURL;
@property(nullable, readonly, copy) NSURL *filePathURL;
- (BOOL)checkResourceIsReachableAndReturnError:(NSError **)error __attribute__((swift_error(none)));
- (nullable NSURL *)fileReferenceURL;
+ (NSURL *)URLWithDataRepresentation:(NSData *)data relativeToURL:(nullable NSURL *)baseURL;
+ (NSURL *)absoluteURLWithDataRepresentation:(NSData *)data relativeToURL:(nullable NSURL *)baseURL;
- (instancetype)initWithDataRepresentation:(NSData *)data relativeToURL:(nullable NSURL *)baseURL;
- (instancetype)initAbsoluteURLWithDataRepresentation:(NSData *)data relativeToURL:(nullable NSURL *)baseURL;
@property(readonly, copy) NSData *dataRepresentation;
- (BOOL)getResourceValue:(out id _Nullable *_Nonnull)value forKey:(NSURLResourceKey)key error:(out NSError **)error;
- (nullable NSDictionary<NSURLResourceKey, id> *)resourceValuesForKeys:(NSArray<NSURLResourceKey> *)keys
                                                                 error:(NSError **)error;
- (BOOL)setResourceValue:(nullable id)value forKey:(NSURLResourceKey)key error:(NSError **)error;
- (BOOL)setResourceValues:(NSDictionary<NSURLResourceKey, id> *)keyedValues error:(NSError **)error;
- (void)removeCachedResourceValueForKey:(NSURLResourceKey)key;
- (void)removeAllCachedResourceValues;
- (void)setTemporaryResourceValue:(nullable id)value forKey:(NSURLResourceKey)key;
- (BOOL)isFileReferenceURL;
- (BOOL)checkPromisedItemIsReachableAndReturnError:(NSError **)error __attribute__((swift_error(none)));
- (nullable NSDictionary<NSURLResourceKey, id> *)promisedItemResourceValuesForKeys:(NSArray<NSURLResourceKey> *)keys
                                                                             error:(NSError **)error;
+ (nullable NSDictionary<NSURLResourceKey, id> *)resourceValuesForKeys:(NSArray<NSURLResourceKey> *)keys
                                                      fromBookmarkData:(NSData *)bookmarkData;
+ (BOOL)writeBookmarkData:(NSData *)bookmarkData
                    toURL:(NSURL *)bookmarkFileURL
                  options:(NSUInteger)options
                    error:(NSError **)error;
+ (nullable instancetype)URLByResolvingAliasFileAtURL:(NSURL *)url options:(NSURLBookmarkResolutionOptions)options error:(NSError **)error;
+ (nullable NSData *)bookmarkDataWithContentsOfURL:(NSURL *)bookmarkFileURL error:(NSError **)error;
- (nullable NSData *)bookmarkDataWithOptions:(NSURLBookmarkCreationOptions)options
              includingResourceValuesForKeys:(nullable NSArray<NSURLResourceKey> *)keys
                               relativeToURL:(nullable NSURL *)relativeURL
                                       error:(NSError **)error;
- (nullable instancetype)initByResolvingBookmarkData:(NSData *)bookmarkData
                                             options:(NSURLBookmarkResolutionOptions)options
                                       relativeToURL:(nullable NSURL *)relativeURL
                                 bookmarkDataIsStale:(BOOL *_Nullable)isStale
                                               error:(NSError **)error;
+ (nullable instancetype)URLByResolvingBookmarkData:(NSData *)bookmarkData
                                            options:(NSURLBookmarkResolutionOptions)options
                                      relativeToURL:(nullable NSURL *)relativeURL
                                bookmarkDataIsStale:(BOOL *_Nullable)isStale
                                              error:(NSError **)error;
- (BOOL)startAccessingSecurityScopedResource;
- (void)stopAccessingSecurityScopedResource;
@end
@interface NSURL (NSURLPathUtilities)
@property(nullable, readonly, copy) NSArray<NSString *> *pathComponents;
@property(nullable, readonly, copy) NSString *lastPathComponent;
@property(nullable, readonly, copy) NSString *pathExtension;
- (nullable NSURL *)URLByAppendingPathComponent:(NSString *)pathComponent;
- (nullable NSURL *)URLByAppendingPathComponent:(NSString *)pathComponent isDirectory:(BOOL)isDirectory;
@property(nullable, readonly, copy) NSURL *URLByDeletingLastPathComponent;
- (nullable NSURL *)URLByAppendingPathExtension:(NSString *)pathExtension;
@property(nullable, readonly, copy) NSURL *URLByDeletingPathExtension;
@property(nullable, readonly, copy) NSURL *URLByStandardizingPath;
@property(nullable, readonly, copy) NSURL *URLByResolvingSymlinksInPath;
@end
@interface NSString (NSURLUtilities)
- (nullable NSString *)stringByAddingPercentEncodingWithAllowedCharacters:(NSCharacterSet *)allowedCharacters;
@property(nullable, readonly, copy) NSString *stringByRemovingPercentEncoding;
- (nullable NSString *)stringByAddingPercentEscapesUsingEncoding:(NSStringEncoding)enc;
- (nullable NSString *)stringByReplacingPercentEscapesUsingEncoding:(NSStringEncoding)enc;
@end
@interface NSURLQueryItem : NSObject <NSSecureCoding, NSCopying>
- (instancetype)initWithName:(NSString *)name value:(nullable NSString *)value NS_DESIGNATED_INITIALIZER;
+ (instancetype)queryItemWithName:(NSString *)name value:(nullable NSString *)value;
@property(readonly) NSString *name;
@property(nullable, readonly) NSString *value;
@end
@interface NSURLComponents : NSObject <NSCopying>
- (instancetype)init;
- (nullable instancetype)initWithURL:(NSURL *)url resolvingAgainstBaseURL:(BOOL)resolve;
+ (nullable instancetype)componentsWithURL:(NSURL *)url resolvingAgainstBaseURL:(BOOL)resolve;
- (nullable instancetype)initWithString:(NSString *)URLString;
+ (nullable instancetype)componentsWithString:(NSString *)URLString;
- (nullable instancetype)initWithString:(NSString *)URLString encodingInvalidCharacters:(BOOL)encodingInvalidCharacters;
+ (nullable instancetype)componentsWithString:(NSString *)URLString encodingInvalidCharacters:(BOOL)encodingInvalidCharacters;
@property(nullable, readonly, copy) NSURL *URL;
- (nullable NSURL *)URLRelativeToURL:(nullable NSURL *)baseURL;
@property(nullable, readonly, copy) NSString *string;
@property(nullable, copy) NSString *scheme;
@property(nullable, copy) NSString *user;
@property(nullable, copy) NSString *password;
@property(nullable, copy) NSString *host;
@property(nullable, copy) NSNumber *port;
@property(nullable, copy) NSString *path;
@property(nullable, copy) NSString *query;
@property(nullable, copy) NSString *fragment;
@property(nullable, copy) NSString *percentEncodedUser;
@property(nullable, copy) NSString *percentEncodedPassword;
@property(nullable, copy) NSString *percentEncodedHost;
@property(nullable, copy) NSString *encodedHost;
@property(nullable, copy) NSString *percentEncodedPath;
@property(nullable, copy) NSString *percentEncodedQuery;
@property(nullable, copy) NSString *percentEncodedFragment;
@property(readonly) NSRange rangeOfScheme;
@property(readonly) NSRange rangeOfUser;
@property(readonly) NSRange rangeOfPassword;
@property(readonly) NSRange rangeOfHost;
@property(readonly) NSRange rangeOfPort;
@property(readonly) NSRange rangeOfPath;
@property(readonly) NSRange rangeOfQuery;
@property(readonly) NSRange rangeOfFragment;
@property(nullable, copy) NSArray<NSURLQueryItem *> *queryItems;
@property(nullable, copy) NSArray<NSURLQueryItem *> *percentEncodedQueryItems;
@end
NS_ASSUME_NONNULL_END
#endif
