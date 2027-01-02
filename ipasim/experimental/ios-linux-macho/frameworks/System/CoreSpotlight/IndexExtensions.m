// What the system asks of an app's index: to fill it again, and to say what is in a file. No index is ever lost here and no file is looked at by
// itself, so the control command `spotlight` asks. The app's extensions run inside the app.
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "Spotlight_Private.h"

@implementation CSIndexExtensionRequestHandler
- (void)beginRequestWithExtensionContext:(NSExtensionContext *)context {}
- (void)searchableIndex:(CSSearchableIndex *)index reindexAllSearchableItemsWithAcknowledgementHandler:(void (^)(void))done { done(); }
- (void)searchableIndex:(CSSearchableIndex *)index reindexSearchableItemsWithIdentifiers:(NSArray *)identifiers acknowledgementHandler:(void (^)(void))done {
  done();
}
@end
@implementation CSImportExtension
- (void)beginRequestWithExtensionContext:(NSExtensionContext *)context {}
- (BOOL)updateAttributes:(CSSearchableItemAttributeSet *)attributes forFileAtURL:(NSURL *)url error:(NSError **)error {
  if (error) *error = nil;
  return YES;
}
@end
@implementation CSSearchableIndexDescription
- (id)copyWithZone:(NSZone *)zone { return self; }
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)c { [c encodeObject:_protectionClass forKey:@"protection"]; }
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super init])) _protectionClass = [c decodeObjectOfClass:[NSString class] forKey:@"protection"];
  return self;
}
- (BOOL)isEqual:(id)o {
  NSString *other = [o isKindOfClass:[CSSearchableIndexDescription class]] ? [o protectionClass] : @"";
  return other == _protectionClass || [other isEqual:_protectionClass];
}
- (NSUInteger)hash { return _protectionClass.hash; }
@end

static NSString *reindex(NSArray<NSString *> *identifiers) {
  CSSearchableIndex *index = [CSSearchableIndex defaultSearchableIndex];
  id<CSSearchableIndexDelegate> who = index.indexDelegate;  // the app itself, as it runs; its extension is for when it does not
  if (!who) who = ApxExtensionPrincipal(@"spotlight.index", ^(Class c) { return [c isSubclassOfClass:[CSIndexExtensionRequestHandler class]]; });
  if (!who) return @"error: the index has no delegate, and the app no extension for it";
  BOOL answered = ApxExtensionAnswered(^(dispatch_block_t done) {
    if (identifiers.count) [who searchableIndex:index reindexSearchableItemsWithIdentifiers:identifiers acknowledgementHandler:done];
    else [who searchableIndex:index reindexAllSearchableItemsWithAcknowledgementHandler:done];
  });
  return answered ? @"ok" : @"error: nobody acknowledged";
}
// The extension's Info.plist says which types it knows. UNDOCUMENTED: that a type below one of those counts too, and what an item of a file is called.
static NSString *import(NSString *path) {
  NSURL *url = [NSURL fileURLWithPath:[path hasPrefix:@"/"] ? path : [NSHomeDirectory() stringByAppendingPathComponent:path]];
  if (![[NSFileManager defaultManager] isReadableFileAtPath:url.path]) return @"error: there is no such file";
  CSImportExtension *importer = ApxExtensionPrincipal(@"spotlight.import", ^(Class c) { return [c isSubclassOfClass:[CSImportExtension class]]; });
  if (!importer) return @"error: the app has no extension that imports files";
  NSDictionary *about = ApxExtensionBundle(@"spotlight.import").infoDictionary[@"NSExtension"];
  NSDictionary *attributes = [about isKindOfClass:[NSDictionary class]] ? about[@"NSExtensionAttributes"] : nil;
  NSArray *known = [attributes isKindOfClass:[NSDictionary class]] ? attributes[@"CSSupportedContentTypes"] : nil;
  UTType *type = url.pathExtension.length ? [UTType typeWithFilenameExtension:url.pathExtension] : nil;
  BOOL fits = NO;
  for (NSString *one in [known isKindOfClass:[NSArray class]] ? known : @[]) {
    UTType *t = [one isKindOfClass:[NSString class]] ? [UTType typeWithIdentifier:one] : nil;
    fits = fits || (type && t && [type conformsToType:t]);
  }
  if (!fits) return [NSString stringWithFormat:@"error: the extension does not know files of the type %@", type.identifier ?: @"-"];
  CSSearchableItemAttributeSet *set = [[CSSearchableItemAttributeSet alloc] initWithContentType:type];
  set.contentURL = url;
  set.displayName = url.lastPathComponent;
  __block NSError *error;
  __block BOOL fine = NO;
  BOOL answered = ApxExtensionAnswered(^(dispatch_block_t done) {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{  // as documented on any queue
      NSError *e = nil;
      fine = [importer updateAttributes:set forFileAtURL:url error:&e];
      error = e;
      done();
    });
  });
  if (!answered) return @"error: the extension did not answer";
  if (!fine) return [@"error: " stringByAppendingString:error.localizedDescription ?: @"the extension refused the file"];
  CSSearchableItem *item = [[CSSearchableItem alloc] initWithUniqueIdentifier:url.path domainIdentifier:nil attributeSet:set];
  __block NSError *kept;
  ApxExtensionAnswered(^(dispatch_block_t done) {
    [[CSSearchableIndex defaultSearchableIndex] indexSearchableItems:@[ item ] completionHandler:^(NSError *e) {
      kept = e;
      done();
    }];
  });
  return kept ? [@"error: " stringByAppendingString:kept.localizedDescription] : @"ok";
}
char *ApxSpotlightCommand(const char *arguments) {
  NSString *all = [@(arguments ?: "") ?: @"" stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]], *answer = nil;
  NSArray *words = [all componentsSeparatedByString:@" "];
  if ([words[0] isEqual:@"reindex"]) answer = reindex([words subarrayWithRange:NSMakeRange(1, words.count - 1)]);
  else if ([all hasPrefix:@"import "]) answer = import([all substringFromIndex:7]);
  return strdup((answer ?: @"error: spotlight reindex [ID...]|import FILE").UTF8String);
}
