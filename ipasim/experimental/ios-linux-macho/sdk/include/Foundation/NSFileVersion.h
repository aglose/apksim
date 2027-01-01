#ifndef APX_FOUNDATION_NSFILEVERSION_H
#define APX_FOUNDATION_NSFILEVERSION_H
#include <Foundation/NSArray.h>
#include <Foundation/NSDate.h>
#include <Foundation/NSString.h>
#include <Foundation/NSURL.h>
@class NSError, NSPersonNameComponents;
NS_ASSUME_NONNULL_BEGIN
typedef NS_OPTIONS(NSUInteger, NSFileVersionAddingOptions) { NSFileVersionAddingByMoving = 1 << 0 };
typedef NS_OPTIONS(NSUInteger, NSFileVersionReplacingOptions) { NSFileVersionReplacingByMoving = 1 << 0 };
// A file as it is. Others come from iCloud's conflicts, which there are none of.
@interface NSFileVersion : NSObject
+ (nullable NSFileVersion *)currentVersionOfItemAtURL:(NSURL *)url;
+ (nullable NSArray<NSFileVersion *> *)otherVersionsOfItemAtURL:(NSURL *)url;
+ (nullable NSArray<NSFileVersion *> *)unresolvedConflictVersionsOfItemAtURL:(NSURL *)url;
+ (void)getNonlocalVersionsOfItemAtURL:(NSURL *)url
                     completionHandler:(void (^)(NSArray<NSFileVersion *> *_Nullable nonlocalFileVersions, NSError *_Nullable error))completionHandler;
+ (nullable NSFileVersion *)versionOfItemAtURL:(NSURL *)url forPersistentIdentifier:(id)persistentIdentifier;
@property(readonly, copy) NSURL *URL;
@property(nullable, readonly, copy) NSString *localizedName;
@property(nullable, readonly, copy) NSString *localizedNameOfSavingComputer;
@property(nullable, readonly, copy) NSPersonNameComponents *originatorNameComponents;
@property(nullable, readonly, copy) NSDate *modificationDate;
@property(readonly, retain) id<NSCoding> persistentIdentifier;
@property(readonly, getter=isConflict) BOOL conflict;
@property(getter=isResolved) BOOL resolved;
@property(readonly) BOOL hasLocalContents;
@property(readonly) BOOL hasThumbnail;
- (nullable NSURL *)replaceItemAtURL:(NSURL *)url options:(NSFileVersionReplacingOptions)options error:(NSError **)error;
- (BOOL)removeAndReturnError:(NSError **)outError;
+ (BOOL)removeOtherVersionsOfItemAtURL:(NSURL *)url error:(NSError **)outError;
@end
NS_ASSUME_NONNULL_END
#endif
