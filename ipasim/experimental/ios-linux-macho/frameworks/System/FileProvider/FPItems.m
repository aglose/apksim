// Items as the system keeps them, the steps of its work, and the versions of a domain.
#import "FileProvider_Private.h"

// ---- Versions of a domain: a number that only this file sees ----
@interface NSFileProviderDomainVersion () { @package uint64_t _number; }
@end
@implementation NSFileProviderDomainVersion
+ (BOOL)supportsSecureCoding { return YES; }
- (NSFileProviderDomainVersion *)next {
  NSFileProviderDomainVersion *v = [NSFileProviderDomainVersion new];
  v->_number = _number + 1;
  return v;
}
- (void)encodeWithCoder:(NSCoder *)c { [c encodeInt64:(int64_t)_number forKey:@"number"]; }
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super init])) _number = (uint64_t)[c decodeInt64ForKey:@"number"];
  return self;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (BOOL)isEqual:(id)o { return [o isKindOfClass:[NSFileProviderDomainVersion class]] && ((NSFileProviderDomainVersion *)o)->_number == _number; }
- (NSUInteger)hash { return (NSUInteger)_number; }
- (NSComparisonResult)_apxCompare:(NSFileProviderDomainVersion *)o { return _number < o->_number ? NSOrderedAscending : _number > o->_number ? NSOrderedDescending : NSOrderedSame; }
- (NSString *)description { return [NSString stringWithFormat:@"<NSFileProviderDomainVersion: %llu>", (unsigned long long)_number]; }
@end

// ---- Items ----
@implementation ApxFPItem
- (BOOL)folder { return [_contentType conformsToType:UTTypeFolder]; }
- (NSString *)typeIdentifier { return _contentType.identifier ?: UTTypeData.identifier; }
static NSString *text(id v) { return [v isKindOfClass:[NSString class]] && [v length] ? v : nil; }
+ (ApxFPItem *)from:(id<NSFileProviderItem>)o {
  ApxFPItem *i = [self new];
  i.itemIdentifier = text(o.itemIdentifier), i.parentItemIdentifier = text(o.parentItemIdentifier) ?: NSFileProviderRootContainerItemIdentifier, i.filename = text(o.filename);
  if (!i.itemIdentifier || !i.filename || [i.filename isEqual:@"."] || [i.filename isEqual:@".."] || [i.filename containsString:@"\0"] ||
      [i.filename lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > 240)  // with room for the name of its placeholder
    return nil;
#define HAS(name) [o respondsToSelector:@selector(name)]
  if (HAS(contentType)) i.contentType = o.contentType;
  if (!i.contentType && HAS(typeIdentifier)) i.contentType = [UTType typeWithIdentifier:o.typeIdentifier ?: @""];
  if (!i.contentType) i.contentType = [UTType typeWithFilenameExtension:i.filename.pathExtension] ?: UTTypeData;
  i.capabilities = HAS(capabilities) ? o.capabilities : NSFileProviderItemCapabilitiesAllowsAll;
  i.fileSystemFlags = HAS(fileSystemFlags) ? o.fileSystemFlags : NSFileProviderFileSystemUserReadable | NSFileProviderFileSystemUserWritable;
  if (HAS(contentPolicy)) i.contentPolicy = o.contentPolicy;
  if (HAS(documentSize)) i.documentSize = o.documentSize;
  if (HAS(favoriteRank)) i.favoriteRank = o.favoriteRank;
  if (HAS(creationDate)) i.creationDate = o.creationDate;
  if (HAS(contentModificationDate)) i.contentModificationDate = o.contentModificationDate;
  if (HAS(lastUsedDate)) i.lastUsedDate = o.lastUsedDate;
  if (HAS(tagData)) i.tagData = o.tagData;
  if (HAS(extendedAttributes)) i.extendedAttributes = o.extendedAttributes;
  if (HAS(itemVersion)) i.itemVersion = o.itemVersion;
  if (!i.itemVersion) {
    NSData *one = HAS(versionIdentifier) ? o.versionIdentifier : nil;
    if (!one) one = [[NSString stringWithFormat:@"%@ %@", i.contentModificationDate, i.documentSize] dataUsingEncoding:NSUTF8StringEncoding];
    i.itemVersion = [[NSFileProviderItemVersion alloc] initWithContentVersion:one metadataVersion:one];
  }
  return i;
}
+ (ApxFPItem *)at:(NSString *)path name:(NSString *)name about:(const struct stat *)s identifier:(NSString *)identifier parent:(NSString *)parent {
  ApxFPItem *i = [self new];
  i.itemIdentifier = identifier, i.parentItemIdentifier = parent, i.filename = name;
  i.contentType = S_ISDIR(s->st_mode) ? UTTypeFolder : [UTType typeWithFilenameExtension:name.pathExtension] ?: UTTypeData;
  i.capabilities = NSFileProviderItemCapabilitiesAllowsAll;
  i.fileSystemFlags = NSFileProviderFileSystemUserReadable | NSFileProviderFileSystemUserWritable | (s->st_mode & S_IXUSR ? NSFileProviderFileSystemUserExecutable : 0);
  if (!S_ISDIR(s->st_mode)) i.documentSize = @((long long)s->st_size);
  NSDictionary *a = [[NSFileManager defaultManager] attributesOfItemAtPath:path error:NULL];
  i.creationDate = a.fileCreationDate, i.contentModificationDate = a.fileModificationDate;
  NSData *never = NSFileProviderItemVersion.beforeFirstSyncComponent;
  i.itemVersion = [[NSFileProviderItemVersion alloc] initWithContentVersion:never metadataVersion:never];
  return i;
}
- (id)copyWithZone:(NSZone *)zone {
  ApxFPItem *i = [ApxFPItem new];
  i.itemIdentifier = _itemIdentifier, i.parentItemIdentifier = _parentItemIdentifier, i.filename = _filename, i.contentType = _contentType;
  i.capabilities = _capabilities, i.fileSystemFlags = _fileSystemFlags, i.contentPolicy = _contentPolicy, i.documentSize = _documentSize, i.favoriteRank = _favoriteRank;
  i.creationDate = _creationDate, i.contentModificationDate = _contentModificationDate, i.lastUsedDate = _lastUsedDate, i.tagData = _tagData;
  i.extendedAttributes = _extendedAttributes, i.itemVersion = _itemVersion;
  i.uploadingError = _uploadingError, i.downloadingError = _downloadingError;
  return i;
}
- (NSDictionary *)plist {
  NSMutableDictionary *d = [@{@"id" : _itemIdentifier, @"in" : _parentItemIdentifier, @"name" : _filename, @"type" : self.typeIdentifier, @"can" : @(_capabilities),
                              @"flags" : @(_fileSystemFlags), @"policy" : @(_contentPolicy), @"content" : _itemVersion.contentVersion ?: [NSData data],
                              @"metadata" : _itemVersion.metadataVersion ?: [NSData data]} mutableCopy];
  d[@"size"] = _documentSize, d[@"rank"] = _favoriteRank, d[@"created"] = _creationDate, d[@"modified"] = _contentModificationDate, d[@"used"] = _lastUsedDate;
  d[@"tag"] = _tagData, d[@"attributes"] = _extendedAttributes;
  return d;
}
+ (ApxFPItem *)fromPlist:(NSDictionary *)d {
  if (![d isKindOfClass:[NSDictionary class]]) return nil;
#define AS(type, key) ([d[key] isKindOfClass:[type class]] ? d[key] : nil)
  ApxFPItem *i = [self new];
  i.itemIdentifier = AS(NSString, @"id"), i.parentItemIdentifier = AS(NSString, @"in"), i.filename = AS(NSString, @"name");
  if (!i.itemIdentifier || !i.parentItemIdentifier || !i.filename) return nil;
  i.contentType = [UTType typeWithIdentifier:AS(NSString, @"type") ?: @""] ?: UTTypeData;
  i.capabilities = [AS(NSNumber, @"can") unsignedIntegerValue], i.fileSystemFlags = [AS(NSNumber, @"flags") unsignedIntegerValue], i.contentPolicy = [AS(NSNumber, @"policy") integerValue];
  i.itemVersion = [[NSFileProviderItemVersion alloc] initWithContentVersion:AS(NSData, @"content") metadataVersion:AS(NSData, @"metadata")];
  i.documentSize = AS(NSNumber, @"size"), i.favoriteRank = AS(NSNumber, @"rank"), i.creationDate = AS(NSDate, @"created"), i.contentModificationDate = AS(NSDate, @"modified");
  i.lastUsedDate = AS(NSDate, @"used"), i.tagData = AS(NSData, @"tag"), i.extendedAttributes = AS(NSDictionary, @"attributes");
  return i;
}
- (NSString *)description { return [NSString stringWithFormat:@"<%@ \"%@\" in %@>", _itemIdentifier, _filename, _parentItemIdentifier]; }
@end
NSFileProviderItemFields ApxFPChanges(ApxFPItem *a, ApxFPItem *b) {
  NSFileProviderItemFields f = 0;
#define DIFFERS(name, field) if (a.name != b.name && ![a.name isEqual:b.name]) f |= field
  if (!b.folder) DIFFERS(itemVersion.contentVersion, NSFileProviderItemContents);
  DIFFERS(filename, NSFileProviderItemFilename);
  DIFFERS(parentItemIdentifier, NSFileProviderItemParentItemIdentifier);
  DIFFERS(lastUsedDate, NSFileProviderItemLastUsedDate);
  DIFFERS(tagData, NSFileProviderItemTagData);
  DIFFERS(favoriteRank, NSFileProviderItemFavoriteRank);
  DIFFERS(creationDate, NSFileProviderItemCreationDate);
  DIFFERS(contentModificationDate, NSFileProviderItemContentModificationDate);
  DIFFERS(extendedAttributes, NSFileProviderItemExtendedAttributes);
  if (a.fileSystemFlags != b.fileSystemFlags) f |= NSFileProviderItemFileSystemFlags;
  return f;
}

// ---- Operations: of each type a class, as a test may ask for its protocol ----
@interface ApxFPIngestion : ApxFPOperation <NSFileProviderTestingIngestion>
@end
@interface ApxFPLookup : ApxFPOperation <NSFileProviderTestingLookup>
@end
@interface ApxFPCreation : ApxFPOperation <NSFileProviderTestingCreation>
@end
@interface ApxFPModification : ApxFPOperation <NSFileProviderTestingModification>
@end
@interface ApxFPDeletion : ApxFPOperation <NSFileProviderTestingDeletion>
@end
@interface ApxFPContentFetch : ApxFPOperation <NSFileProviderTestingContentFetch>
@end
@interface ApxFPChildrenEnumeration : ApxFPOperation <NSFileProviderTestingChildrenEnumeration>
@end
@interface ApxFPCollisionResolution : ApxFPOperation <NSFileProviderTestingCollisionResolution>
@end
@implementation ApxFPOperation
+ (instancetype)type:(NSFileProviderTestingOperationType)type side:(NSFileProviderTestingOperationSide)side identifier:(NSString *)identifier item:(ApxFPItem *)item {
  Class classes[] = {[ApxFPIngestion class], [ApxFPLookup class], [ApxFPCreation class], [ApxFPModification class], [ApxFPDeletion class], [ApxFPContentFetch class],
                     [ApxFPChildrenEnumeration class], [ApxFPCollisionResolution class]};
  ApxFPOperation *o = [classes[type & 7] new];
  o.type = type, o.side = side, o.itemIdentifier = identifier ?: item.itemIdentifier, o.item = item;
  o->_since = apx_now();
  return o;
}
- (id)copyWithZone:(NSZone *)zone { return self; }  // the key of what became of it
- (NSFileProviderTestingOperationSide)targetSide { return _side; }
- (NSString *)sourceItemIdentifier { return _itemIdentifier; }
- (NSString *)targetItemIdentifier { return _itemIdentifier; }
- (NSString *)description {
  static NSString *const names[] = {@"ingestion", @"lookup", @"creation", @"modification", @"deletion", @"content fetch", @"children enumeration", @"collision resolution"};
  return [NSString stringWithFormat:@"<%@ of %@ (%@)>", names[_type & 7], _item ?: (id)_itemIdentifier, _side == NSFileProviderTestingOperationSideDisk ? @"disk" : @"provider"];
}
@end
@implementation ApxFPIngestion
@dynamic type, side, itemIdentifier, item;
@end
@implementation ApxFPLookup
@dynamic type, side, itemIdentifier;
@end
@implementation ApxFPCreation
@dynamic type, domainVersion, targetSide;
- (id<NSFileProviderItem>)sourceItem { return self.item; }
@end
@implementation ApxFPModification
@dynamic type, domainVersion, targetSide, changedFields, targetItemIdentifier, targetItemBaseVersion;
- (id<NSFileProviderItem>)sourceItem { return self.item; }
@end
@implementation ApxFPDeletion
@dynamic type, domainVersion, targetSide, sourceItemIdentifier, targetItemIdentifier, targetItemBaseVersion;
@end
@implementation ApxFPContentFetch
@dynamic type, side, itemIdentifier;
@end
@implementation ApxFPChildrenEnumeration
@dynamic type, side, itemIdentifier;
@end
@implementation ApxFPCollisionResolution
@dynamic type, side;
- (id<NSFileProviderItem>)renamedItem { return self.item; }
@end
