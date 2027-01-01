#import "NibDecoder_Private.h"
#import "apx.h"

UINibOptionsKey const UINibExternalObjects = @"UINibExternalObjects";

@implementation NSObject (UINibLoadingAdditions)
- (void)awakeFromNib {}
- (void)prepareForInterfaceBuilder {}
@end

// A nib may be a folder with one file for each system from which its content differs.
static NSString *file_of(NSString *path) {
  BOOL folder = NO;
  NSFileManager *files = [NSFileManager defaultManager];
  if (!path || ![files fileExistsAtPath:path isDirectory:&folder]) return nil;
  if (!folder) return path;
  NSString *best = nil;
  double most = 0, now = [UIDevice currentDevice].systemVersion.doubleValue;
  for (NSString *name in [files contentsOfDirectoryAtPath:path error:NULL]) {
    if (![name hasPrefix:@"objects-"] || ![name hasSuffix:@"+.nib"]) continue;
    double from = [name substringFromIndex:8].doubleValue;
    if (from <= now && from > most) most = from, best = name;
  }
  for (NSString *name in @[ @"runtime.nib", @"objects.nib" ])
    if (!best && [files fileExistsAtPath:[path stringByAppendingPathComponent:name]]) best = name;
  return best ? [path stringByAppendingPathComponent:best] : nil;
}

NSString *apx_nib_path(NSString *name, NSBundle *bundle, NSString *folder) {
  if (!name.length) return nil;
  if ([name hasSuffix:@".nib"]) name = name.stringByDeletingPathExtension;
  if (folder) return file_of([[folder stringByAppendingPathComponent:name] stringByAppendingPathExtension:@"nib"]);
  NSString *in = name.stringByDeletingLastPathComponent;
  return file_of([bundle ?: [NSBundle mainBundle] pathForResource:name.lastPathComponent ofType:@"nib"
                                                      inDirectory:in.length ? in : nil]);
}

@implementation UINib {
  NSString *_name;
  NSData *_data;
  BOOL _failed;
}
- (void)_apxLoad:(NSData *)data {
  _data = data;
  _file = [ApxNibFile fileWithData:data];
  if (_file) return;
  _failed = YES;
  BOOL old = data.length > 8 && !memcmp(data.bytes, "bplist00", 8);
  apx_gap([NSString stringWithFormat:@"nib \"%@\": %s", _name, old ? "keyed archives of old Xcode versions" : "damaged"]
              .UTF8String);
}
+ (UINib *)_apxNibAtPath:(NSString *)path bundle:(NSBundle *)bundle table:(NSString *)table {
  NSData *data = path ? [NSData dataWithContentsOfFile:path] : nil;
  if (!data) return nil;
  UINib *nib = [[UINib alloc] init];
  nib->_name = [path.lastPathComponent copy];
  nib->_bundle = bundle ?: [NSBundle mainBundle];
  nib->_table = [table copy];
  [nib _apxLoad:data];
  return nib;
}
+ (UINib *)nibWithNibName:(NSString *)name bundle:(NSBundle *)bundle {
  // As on iOS, a name without a file fails when the nib is used.
  UINib *nib = [self _apxNibAtPath:apx_nib_path(name, bundle, nil) bundle:bundle table:name.lastPathComponent];
  if (nib) return nib;
  nib = [[UINib alloc] init];
  nib->_name = [name copy];
  nib->_bundle = bundle ?: [NSBundle mainBundle];
  return nib;
}
+ (UINib *)nibWithData:(NSData *)data bundle:(NSBundle *)bundle {
  UINib *nib = [[UINib alloc] init];
  nib->_name = @"(data)";
  nib->_bundle = bundle ?: [NSBundle mainBundle];
  [nib _apxLoad:[data copy]];
  return nib;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super init])) {
    // The nib of a prototype cell, inside the nib of its table.
    ApxNibDecoder *d = [c isKindOfClass:[ApxNibDecoder class]] ? (ApxNibDecoder *)c : nil;
    __block NSData *bytes = [c decodeObjectForKey:@"archiveData"];
    [d eachObject:^(NSString *key, id value) {
      if (!bytes && [value isKindOfClass:[NSData class]]) bytes = value;
    }];
    _name = @"(prototype)";
    _bundle = d ? d->_bundle : [NSBundle mainBundle];
    _table = d ? d->_table : nil;
    [self _apxLoad:bytes];
  }
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c { [c encodeObject:_data forKey:@"archiveData"]; }  // UNDOCUMENTED: the key, one that nibs have
- (void)_apxKeepObjects:(NSDictionary<NSString *, id> *)externals {
  _near = [NSMapTable strongToWeakObjectsMapTable];
  _kept = [NSMutableDictionary dictionary];
  for (NSString *name in externals) {
    id o = externals[name];
    if ([o isKindOfClass:[UIResponder class]]) [_near setObject:o forKey:name];
    else _kept[name] = o;
  }
}

- (NSArray *)_apxInstantiate:(id)owner
                   externals:(NSDictionary<NSString *, id> *)externals
                  storyboard:(UIStoryboard *)storyboard
                     creator:(UIStoryboardViewControllerCreator)creator {
  if (!_file) {
    if (_failed) return @[];
    [NSException raise:NSInternalInconsistencyException
                format:@"Could not load NIB in bundle: '%@' with name '%@'", _bundle, _name];
  }
  NSArray *top;
  @autoreleasepool {
    ApxNibDecoder *d = [[ApxNibDecoder alloc] initWithFile:_file bundle:_bundle table:_table];
    d->_owner = owner;
    d->_storyboard = storyboard;
    NSMutableDictionary *near = [NSMutableDictionary dictionaryWithDictionary:_kept ?: @{}];
    for (NSString *name in _near) {
      id o = [_near objectForKey:name];
      if (o) near[name] = o;
    }
    if (externals) [near addEntriesFromDictionary:externals];
    if (storyboard) near[@"UIStoryboardPlaceholder"] = storyboard;
    d->_externals = near;
    if (creator) {
      d->_creatorObject = [d destinationOfOutlet:@"sceneViewController"];
      d->_creator = creator;
    }
    top = [d rootObjectsForKey:@"UINibTopLevelObjectsKey"];
    NSArray *objects = [d rootObjectsForKey:@"UINibObjectsKey"];
    for (UIRuntimeConnection *k in [d rootObjectsForKey:@"UINibConnectionsKey"])
      if ([k isKindOfClass:[UIRuntimeConnection class]]) [k connect];
    for (UINibKeyValuePair *p in [d rootObjectsForKey:@"UINibKeyValuePairsKey"])
      if ([p isKindOfClass:[UINibKeyValuePair class]]) [p apply];
    for (UIRuntimeAccessibilityConfiguration *a in [d rootObjectsForKey:@"UINibAccessibilityConfigurationsKey"])
      if ([a isKindOfClass:[UIRuntimeAccessibilityConfiguration class]]) [a apply];
    for (_UITraitStorageList *t in [d rootObjectsForKey:@"UINibTraitStorageListsKey"])
      if ([t isKindOfClass:[_UITraitStorageList class]]) [t follow];
    for (NSObject *o in objects) [o awakeFromNib];
    for (UIWindow *w in [d rootObjectsForKey:@"UINibVisibleWindowsKey"])
      if ([w isKindOfClass:[UIWindow class]]) w.hidden = NO;
  }
  return top;
}
- (NSArray *)instantiateWithOwner:(id)owner options:(NSDictionary<UINibOptionsKey, id> *)options {
  return [self _apxInstantiate:owner externals:options[UINibExternalObjects] storyboard:nil creator:nil];
}
@end

@implementation NSBundle (UINibLoadingAdditions)
- (NSArray *)loadNibNamed:(NSString *)name owner:(id)owner options:(NSDictionary<UINibOptionsKey, id> *)options {
  return [[UINib nibWithNibName:name bundle:self] instantiateWithOwner:owner options:options];
}
@end
