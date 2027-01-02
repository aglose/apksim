#ifndef APX_NSFILEMANAGER_H
#define APX_NSFILEMANAGER_H
#include <Foundation/NSDictionary.h>
#include <Foundation/NSEnumerator.h>
#include <Foundation/NSPathUtilities.h>
#include <Foundation/NSURL.h>
@class NSData, NSDate, NSError, NSNumber;
@protocol NSFileManagerDelegate;
NS_ASSUME_NONNULL_BEGIN
typedef NSString *NSFileAttributeKey NS_TYPED_EXTENSIBLE_ENUM NS_SWIFT_NAME(FileAttributeKey);
typedef NSString *NSFileAttributeType NS_TYPED_EXTENSIBLE_ENUM NS_SWIFT_NAME(FileAttributeType);
typedef NSString *NSFileProtectionType NS_TYPED_EXTENSIBLE_ENUM NS_SWIFT_NAME(FileProtectionType);
typedef NS_OPTIONS(NSUInteger, NSDirectoryEnumerationOptions) {
  NSDirectoryEnumerationSkipsSubdirectoryDescendants = 1UL << 0,
  NSDirectoryEnumerationSkipsPackageDescendants = 1UL << 1,
  NSDirectoryEnumerationSkipsHiddenFiles = 1UL << 2,
  NSDirectoryEnumerationIncludesDirectoriesPostOrder = 1UL << 3,
  NSDirectoryEnumerationProducesRelativePathURLs = 1UL << 4,
};
typedef NS_OPTIONS(NSUInteger, NSFileManagerItemReplacementOptions) {
  NSFileManagerItemReplacementUsingNewMetadataOnly = 1UL << 0,
  NSFileManagerItemReplacementWithoutDeletingBackupItem = 1UL << 1
};
@class NSDirectoryEnumerator<ObjectType>;
@interface NSFileManager : NSObject
@property(class, readonly, strong) NSFileManager *defaultManager;
@property(nullable, assign) id<NSFileManagerDelegate> delegate;
- (BOOL)setAttributes:(NSDictionary<NSFileAttributeKey, id> *)attributes
         ofItemAtPath:(NSString *)path
                error:(NSError **)error;
- (BOOL)createDirectoryAtPath:(NSString *)path
    withIntermediateDirectories:(BOOL)createIntermediates
                     attributes:(nullable NSDictionary<NSFileAttributeKey, id> *)attributes
                          error:(NSError **)error;
- (nullable NSArray<NSString *> *)contentsOfDirectoryAtPath:(NSString *)path error:(NSError **)error;
- (nullable NSArray<NSString *> *)subpathsOfDirectoryAtPath:(NSString *)path error:(NSError **)error;
- (nullable NSArray<NSString *> *)subpathsAtPath:(NSString *)path;
- (nullable NSDictionary<NSFileAttributeKey, id> *)attributesOfItemAtPath:(NSString *)path error:(NSError **)error;
- (nullable NSDictionary<NSFileAttributeKey, id> *)attributesOfFileSystemForPath:(NSString *)path
                                                                           error:(NSError **)error;
- (BOOL)createSymbolicLinkAtPath:(NSString *)path withDestinationPath:(NSString *)destPath error:(NSError **)error;
- (nullable NSString *)destinationOfSymbolicLinkAtPath:(NSString *)path error:(NSError **)error;
- (BOOL)copyItemAtPath:(NSString *)srcPath toPath:(NSString *)dstPath error:(NSError **)error;
- (BOOL)moveItemAtPath:(NSString *)srcPath toPath:(NSString *)dstPath error:(NSError **)error;
- (BOOL)linkItemAtPath:(NSString *)srcPath toPath:(NSString *)dstPath error:(NSError **)error;
- (BOOL)removeItemAtPath:(NSString *)path error:(NSError **)error;
- (BOOL)copyItemAtURL:(NSURL *)srcURL toURL:(NSURL *)dstURL error:(NSError **)error;
- (BOOL)moveItemAtURL:(NSURL *)srcURL toURL:(NSURL *)dstURL error:(NSError **)error;
- (BOOL)linkItemAtURL:(NSURL *)srcURL toURL:(NSURL *)dstURL error:(NSError **)error;
- (BOOL)removeItemAtURL:(NSURL *)URL error:(NSError **)error;
@property(readonly, copy) NSString *currentDirectoryPath;
- (BOOL)changeCurrentDirectoryPath:(NSString *)path;
- (BOOL)fileExistsAtPath:(NSString *)path;
- (BOOL)fileExistsAtPath:(NSString *)path isDirectory:(nullable BOOL *)isDirectory;
- (BOOL)isReadableFileAtPath:(NSString *)path;
- (BOOL)isWritableFileAtPath:(NSString *)path;
- (BOOL)isExecutableFileAtPath:(NSString *)path;
- (BOOL)isDeletableFileAtPath:(NSString *)path;
- (BOOL)contentsEqualAtPath:(NSString *)path1 andPath:(NSString *)path2;
- (NSString *)displayNameAtPath:(NSString *)path;
- (nullable NSDirectoryEnumerator<NSString *> *)enumeratorAtPath:(NSString *)path;
- (nullable NSDirectoryEnumerator<NSURL *> *)enumeratorAtURL:(NSURL *)url
                                  includingPropertiesForKeys:(nullable NSArray<NSURLResourceKey> *)keys
                                                     options:(NSDirectoryEnumerationOptions)mask
                                                errorHandler:(nullable BOOL (^)(NSURL *url, NSError *error))handler;
- (nullable NSData *)contentsAtPath:(NSString *)path;
- (BOOL)createFileAtPath:(NSString *)path
                contents:(nullable NSData *)data
              attributes:(nullable NSDictionary<NSFileAttributeKey, id> *)attr;
- (const char *)fileSystemRepresentationWithPath:(NSString *)path NS_RETURNS_INNER_POINTER;
- (NSString *)stringWithFileSystemRepresentation:(const char *)str length:(NSUInteger)len;
- (nullable NSArray<NSURL *> *)contentsOfDirectoryAtURL:(NSURL *)url
                             includingPropertiesForKeys:(nullable NSArray<NSURLResourceKey> *)keys
                                                options:(NSDirectoryEnumerationOptions)mask
                                                  error:(NSError **)error;
@property (readonly, copy) NSURL *temporaryDirectory;
- (NSArray<NSURL *> *)URLsForDirectory:(NSSearchPathDirectory)directory inDomains:(NSSearchPathDomainMask)domainMask;
- (nullable NSURL *)URLForDirectory:(NSSearchPathDirectory)directory
                           inDomain:(NSSearchPathDomainMask)domain
                  appropriateForURL:(nullable NSURL *)url
                             create:(BOOL)shouldCreate
                              error:(NSError **)error;
- (BOOL)createDirectoryAtURL:(NSURL *)url
    withIntermediateDirectories:(BOOL)createIntermediates
                     attributes:(nullable NSDictionary<NSFileAttributeKey, id> *)attributes
                          error:(NSError **)error;
- (BOOL)replaceItemAtURL:(NSURL *)originalItemURL
           withItemAtURL:(NSURL *)newItemURL
          backupItemName:(nullable NSString *)backupItemName
                 options:(NSFileManagerItemReplacementOptions)options
        resultingItemURL:(NSURL *_Nullable *_Nullable)resultingURL
                   error:(NSError **)error;
- (nullable NSURL *)containerURLForSecurityApplicationGroupIdentifier:(NSString *)groupIdentifier;
@property(nullable, readonly, copy) id<NSObject, NSCopying, NSCoding> ubiquityIdentityToken;
- (nullable NSURL *)URLForUbiquityContainerIdentifier:(nullable NSString *)containerIdentifier;
@end
@protocol NSFileManagerDelegate <NSObject>
@optional
- (BOOL)fileManager:(NSFileManager *)fileManager shouldCopyItemAtPath:(NSString *)srcPath toPath:(NSString *)dstPath;
- (BOOL)fileManager:(NSFileManager *)fileManager shouldCopyItemAtURL:(NSURL *)srcURL toURL:(NSURL *)dstURL;
- (BOOL)fileManager:(NSFileManager *)fileManager
    shouldProceedAfterError:(NSError *)error
          copyingItemAtPath:(NSString *)srcPath
                     toPath:(NSString *)dstPath;
- (BOOL)fileManager:(NSFileManager *)fileManager
    shouldProceedAfterError:(NSError *)error
           copyingItemAtURL:(NSURL *)srcURL
                      toURL:(NSURL *)dstURL;
- (BOOL)fileManager:(NSFileManager *)fileManager shouldMoveItemAtPath:(NSString *)srcPath toPath:(NSString *)dstPath;
- (BOOL)fileManager:(NSFileManager *)fileManager shouldMoveItemAtURL:(NSURL *)srcURL toURL:(NSURL *)dstURL;
- (BOOL)fileManager:(NSFileManager *)fileManager
    shouldProceedAfterError:(NSError *)error
           movingItemAtPath:(NSString *)srcPath
                     toPath:(NSString *)dstPath;
- (BOOL)fileManager:(NSFileManager *)fileManager
    shouldProceedAfterError:(NSError *)error
            movingItemAtURL:(NSURL *)srcURL
                      toURL:(NSURL *)dstURL;
- (BOOL)fileManager:(NSFileManager *)fileManager shouldLinkItemAtPath:(NSString *)srcPath toPath:(NSString *)dstPath;
- (BOOL)fileManager:(NSFileManager *)fileManager shouldLinkItemAtURL:(NSURL *)srcURL toURL:(NSURL *)dstURL;
- (BOOL)fileManager:(NSFileManager *)fileManager
    shouldProceedAfterError:(NSError *)error
          linkingItemAtPath:(NSString *)srcPath
                     toPath:(NSString *)dstPath;
- (BOOL)fileManager:(NSFileManager *)fileManager
    shouldProceedAfterError:(NSError *)error
           linkingItemAtURL:(NSURL *)srcURL
                      toURL:(NSURL *)dstURL;
- (BOOL)fileManager:(NSFileManager *)fileManager shouldRemoveItemAtPath:(NSString *)path;
- (BOOL)fileManager:(NSFileManager *)fileManager shouldRemoveItemAtURL:(NSURL *)URL;
- (BOOL)fileManager:(NSFileManager *)fileManager shouldProceedAfterError:(NSError *)error removingItemAtPath:(NSString *)path;
- (BOOL)fileManager:(NSFileManager *)fileManager shouldProceedAfterError:(NSError *)error removingItemAtURL:(NSURL *)URL;
@end
@interface NSDirectoryEnumerator<ObjectType> : NSEnumerator<ObjectType>
@property(nullable, readonly, copy) NSDictionary<NSFileAttributeKey, id> *fileAttributes;
@property(nullable, readonly, copy) NSDictionary<NSFileAttributeKey, id> *directoryAttributes;
- (void)skipDescendents;
- (void)skipDescendants;
@property(readonly) NSUInteger level;
@end
FOUNDATION_EXPORT NSFileAttributeKey const NSFileType, NSFileSize, NSFileModificationDate, NSFileReferenceCount,
    NSFileDeviceIdentifier, NSFileOwnerAccountName, NSFileGroupOwnerAccountName, NSFilePosixPermissions,
    NSFileSystemNumber, NSFileSystemFileNumber, NSFileExtensionHidden, NSFileCreationDate, NSFileOwnerAccountID,
    NSFileGroupOwnerAccountID, NSFileProtectionKey, NSFileSystemSize, NSFileSystemFreeSize, NSFileSystemNodes,
    NSFileSystemFreeNodes, NSFileImmutable, NSFileAppendOnly, NSFileBusy, NSFileHFSCreatorCode, NSFileHFSTypeCode;
FOUNDATION_EXPORT NSFileAttributeType const NSFileTypeDirectory, NSFileTypeRegular, NSFileTypeSymbolicLink,
    NSFileTypeSocket, NSFileTypeCharacterSpecial, NSFileTypeBlockSpecial, NSFileTypeUnknown;
FOUNDATION_EXPORT NSFileProtectionType const NSFileProtectionNone, NSFileProtectionComplete,
    NSFileProtectionCompleteUnlessOpen, NSFileProtectionCompleteUntilFirstUserAuthentication;
@interface NSDictionary<KeyType, ObjectType> (NSFileAttributes)
- (unsigned long long)fileSize;
- (nullable NSDate *)fileModificationDate;
- (nullable NSString *)fileType;
- (NSUInteger)filePosixPermissions;
- (nullable NSDate *)fileCreationDate;
@end

// The channels that a file provider opens for apps (FileProvider/FileProvider.h)
@class NSXPCConnection;
typedef NSString *NSFileProviderServiceName NS_EXTENSIBLE_STRING_ENUM;
@interface NSFileProviderService : NSObject
@property(copy, readonly) NSFileProviderServiceName name;
- (void)getFileProviderConnectionWithCompletionHandler:(void (^)(NSXPCConnection *_Nullable connection, NSError *_Nullable error))completionHandler;
@end
@interface NSFileManager (ApxFileProvider)
- (void)getFileProviderServicesForItemAtURL:(NSURL *)url
                          completionHandler:(void (^)(NSDictionary<NSFileProviderServiceName, NSFileProviderService *> *_Nullable services, NSError *_Nullable error))completionHandler;
@end
NS_ASSUME_NONNULL_END
#endif
