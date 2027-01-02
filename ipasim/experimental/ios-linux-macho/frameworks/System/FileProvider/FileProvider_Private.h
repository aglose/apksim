// What the parts of FileProvider share.
#ifndef APX_FILEPROVIDER_PRIVATE_H
#define APX_FILEPROVIDER_PRIVATE_H
#import <FileProvider/FileProvider.h>
#import "ApxSystem_Private.h"
#include <sys/stat.h>

// An item as it was when it was looked at: what a provider gave, or what is on disk.
@interface ApxFPItem : NSObject <NSFileProviderItem, NSCopying>
+ (ApxFPItem *)from:(id<NSFileProviderItem>)item;  // nil without an identifier or a name that a folder can have
+ (ApxFPItem *)at:(NSString *)path name:(NSString *)name about:(const struct stat *)s identifier:(NSString *)identifier parent:(NSString *)parent;
+ (ApxFPItem *)fromPlist:(NSDictionary *)plist;
- (NSDictionary *)plist;
@property (nonatomic, copy) NSString *itemIdentifier, *parentItemIdentifier, *filename;
@property (nonatomic, copy) UTType *contentType;
@property (nonatomic) NSFileProviderItemCapabilities capabilities;
@property (nonatomic) NSFileProviderFileSystemFlags fileSystemFlags;
@property (nonatomic) NSFileProviderContentPolicy contentPolicy;
@property (nonatomic, copy) NSNumber *documentSize, *favoriteRank;
@property (nonatomic, copy) NSDate *creationDate, *contentModificationDate, *lastUsedDate;
@property (nonatomic, copy) NSData *tagData;
@property (nonatomic, copy) NSDictionary<NSString *, NSData *> *extendedAttributes;
@property (nonatomic, strong) NSFileProviderItemVersion *itemVersion;
@property (nonatomic, copy) NSError *uploadingError, *downloadingError;
@property (nonatomic, readonly) BOOL folder;
@end
NSFileProviderItemFields ApxFPChanges(ApxFPItem *from, ApxFPItem *to);

// What the system does next for a domain. A test of the provider sees them as the protocols of their type.
@interface ApxFPOperation : NSObject <NSCopying> {
 @package
  NSError *_error;
  double _since;  // on apx_now()'s clock
  int _tries;
  NSFileProviderCreateItemOptions _create;
  NSFileProviderModifyItemOptions _modify;
}
+ (instancetype)type:(NSFileProviderTestingOperationType)type side:(NSFileProviderTestingOperationSide)side identifier:(NSString *)identifier item:(ApxFPItem *)item;
@property (nonatomic) NSFileProviderTestingOperationType type;
@property (nonatomic) NSFileProviderTestingOperationSide side;
@property (nonatomic, copy) NSString *itemIdentifier;
@property (nonatomic, strong) ApxFPItem *item;
@property (nonatomic) NSFileProviderItemFields changedFields;
@property (nonatomic, strong) NSFileProviderItemVersion *targetItemBaseVersion;
@property (nonatomic, strong) NSFileProviderDomainVersion *domainVersion;
@end

NSError *ApxFPError(NSInteger code, NSString *text);
NSFileProviderDomain *ApxFPDomain(NSString *identifier);  // as it is kept, or nil
NSURL *ApxFPStorage(void);
NSURL *ApxFPPlaceholder(NSURL *url);
NSString *ApxFPFolderName(NSString *identifier);  // of a domain: safe as a part of a path
Class ApxFPProviderClass(void);                   // of the app's extension, loaded if it has code of its own; nil without one
id ApxFPKeeper(NSFileProviderDomain *domain);     // the provider that keeps its files itself, or nil
NSArray<NSFileProviderDomain *> *ApxFPDomains(void);

@interface NSFileProviderDomain ()
@property (readwrite, getter=isDisconnected) BOOL disconnected;
@end
@interface NSFileProviderRequest ()
@property (nonatomic, readwrite, strong) NSFileProviderDomainVersion *domainVersion;
@end
@interface NSFileProviderService ()
+ (instancetype)_apxFrom:(id<NSFileProviderServiceSource>)source;
@end

// The files of one domain that the system keeps for its provider, and the work between the two.
@interface ApxFPEngine : NSObject
+ (ApxFPEngine *)of:(NSFileProviderDomain *)domain;  // nil when the app's provider keeps its files itself or is not there
+ (ApxFPEngine *)holding:(NSURL *)url inside:(NSString **)path;  // that has this file, and where under its folder
+ (void)forget:(NSFileProviderDomain *)domain mode:(NSFileProviderDomainRemovalMode)mode then:(void (^)(NSURL *preserved))done;
@property (nonatomic, readonly) id<NSFileProviderReplicatedExtension> provider;
@property (nonatomic, readonly) NSString *folder;
@property (nonatomic, readonly) NSString *domain;  // its identifier
@property BOOL disconnected;
+ (BOOL)working;  // on the queue of one
// Everything below runs on the engine's queue: `later:` puts a block there and does the work that came of it, `now:` waits for that.
- (void)later:(dispatch_block_t)block;
- (void)now:(dispatch_block_t)block;
- (void)signal:(NSString *)container;
- (void)retry;
- (void)scan;
- (void)whenStable:(dispatch_block_t)done;
- (NSString *)pathOf:(NSString *)identifier;  // nil when it is not known
- (NSString *)identifierAt:(NSString *)path;
- (ApxFPItem *)known:(NSString *)identifier;
- (void)lookUp:(NSString *)identifier;
- (NSError *)materialize:(NSString *)identifier;
- (NSError *)evict:(NSString *)identifier;
- (NSError *)modify:(NSString *)identifier fields:(NSFileProviderItemFields)fields options:(NSFileProviderModifyItemOptions)options;
- (NSError *)import:(NSString *)identifier;
- (NSArray<ApxFPItem *> *)materialized;
- (NSArray<ApxFPItem *> *)pending;
- (NSArray<ApxFPOperation *> *)operations;
- (NSDictionary *)run:(NSArray<ApxFPOperation *> *)operations;
@property (nonatomic, readonly) NSUInteger generation;  // changes with either set
@property (nonatomic, readonly) NSFileProviderDomainVersion *version;
@end
#endif
