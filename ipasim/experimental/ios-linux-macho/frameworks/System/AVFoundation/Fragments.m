// Files that grow by fragments while they are open: a minder reads their headers again every now and then.
#import "Movies.h"

#pragma clang diagnostic ignored "-Wincomplete-implementation"  // what only has narrower types here is AVAsset's
@interface AVAsset (ApxMinded)
- (AVURLAsset *)_apxAgain;  // the same file, not read so far
@end
@implementation AVFragmentedAssetTrack
@end
@implementation AVFragmentedMovieTrack
@end
@implementation AVFragmentedAsset {
 @package
  int _minders;
}
@dynamic tracks;
+ (instancetype)fragmentedAssetWithURL:(NSURL *)url options:(NSDictionary *)options { return [[self alloc] initWithURL:url options:options]; }
- (Class)_apxKind { return AVFragmentedAssetTrack.class; }
- (BOOL)isAssociatedWithFragmentMinder { return _minders > 0; }
- (AVURLAsset *)_apxAgain { return [[AVURLAsset alloc] initWithURL:self.URL options:self._apxOptions]; }
- (void)_apxMinds:(int)more { _minders += more; }
@end
@implementation AVFragmentedMovie {
 @package
  int _minders;
}
@dynamic tracks;
- (AVURLAsset *)_apxHomeAt:(NSURL *)url options:(NSDictionary *)options { return [[AVURLAsset alloc] initWithURL:url options:options]; }  // as it is by now
- (Class)_apxKind { return AVFragmentedMovieTrack.class; }
- (BOOL)isAssociatedWithFragmentMinder { return _minders > 0; }
- (AVURLAsset *)_apxAgain { return self.URL ? [[AVURLAsset alloc] initWithURL:self.URL options:_home._apxOptions] : nil; }
- (void)_apxMinds:(int)more { _minders += more; }
- (void)_apxRenew:(AVAsset *)fresh {
  if (![self _apxWait]) return;
  _home = (AVURLAsset *)fresh;
  [super _apxRenew:fresh];
  for (AVMovieTrack *t in self.tracks) t->_home = fresh;
}
@end
@protocol ApxMinded
- (void)_apxMinds:(int)more;
- (AVURLAsset *)_apxAgain;
@end

@implementation AVFragmentedAssetMinder {
  NSMutableArray<AVAsset<AVFragmentMinding> *> *_all;
  dispatch_source_t _timer;
  BOOL _looks;
}
+ (instancetype)fragmentedAssetMinderWithAsset:(AVAsset<AVFragmentMinding> *)asset mindingInterval:(NSTimeInterval)seconds { return [[self alloc] initWithAsset:asset mindingInterval:seconds]; }
- (instancetype)init {
  if ((self = [super init])) {
    _all = [NSMutableArray array];
    _mindingInterval = 10;
  }
  return self;
}
- (instancetype)initWithAsset:(AVAsset<AVFragmentMinding> *)asset mindingInterval:(NSTimeInterval)seconds {
  if ((self = [self init])) {
    if (seconds > 0) _mindingInterval = seconds;
    if (asset) [self addFragmentedAsset:asset];
  }
  return self;
}
- (void)dealloc {
  if (_timer) dispatch_source_cancel(_timer);
  for (id<ApxMinded> a in _all) [a _apxMinds:-1];
}
- (NSArray *)assets {
  @synchronized(self) {
    return [_all copy];
  }
}
- (void)setMindingInterval:(NSTimeInterval)seconds {
  if (!(seconds > 0)) return;
  @synchronized(self) {
    _mindingInterval = seconds;
    [self _apxTime];
  }
}
- (void)_apxTime {
  if (_timer) dispatch_source_cancel(_timer);
  _timer = nil;
  if (!_all.count) return;
  double each = MIN(86400, MAX(0.05, _mindingInterval));
  _timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
  dispatch_source_set_timer(_timer, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(each * NSEC_PER_SEC)), (uint64_t)(each * NSEC_PER_SEC), (uint64_t)(each * NSEC_PER_SEC / 10));
  __weak AVFragmentedAssetMinder *weak = self;
  dispatch_source_set_event_handler(_timer, ^{ [weak _apxLook]; });
  dispatch_resume(_timer);
}
- (void)addFragmentedAsset:(AVAsset<AVFragmentMinding> *)asset {
  if (![asset conformsToProtocol:@protocol(AVFragmentMinding)]) [NSException raise:NSInvalidArgumentException format:@"*** -[%@ addFragmentedAsset:]: the asset cannot be minded", self.class];
  @synchronized(self) {
    if ([_all indexOfObjectIdenticalTo:asset] != NSNotFound) return;
    [_all addObject:asset];
    [(id<ApxMinded>)asset _apxMinds:1];
    if (_all.count == 1) [self _apxTime];
  }
}
- (void)removeFragmentedAsset:(AVAsset<AVFragmentMinding> *)asset {
  @synchronized(self) {
    if ([_all indexOfObjectIdenticalTo:asset] == NSNotFound) return;
    [_all removeObjectIdenticalTo:asset];
    [(id<ApxMinded>)asset _apxMinds:-1];
    if (!_all.count) [self _apxTime];
  }
}
- (void)_apxLook {  // on the main thread. Files are read elsewhere, and only what is loaded already is told as a change
  if (_looks) return;  // it takes longer than the interval
  dispatch_group_t all = dispatch_group_create();
  for (AVAsset *a in self.assets) {
    if ([a statusOfValueForKey:@"duration" error:NULL] != AVKeyValueStatusLoaded) continue;
    AVURLAsset *fresh = [(id<ApxMinded>)a _apxAgain];
    if (!fresh) continue;
    dispatch_group_enter(all);
    [fresh _apxLoad:^{
      dispatch_async(dispatch_get_main_queue(), ^{
        if ([fresh statusOfValueForKey:@"duration" error:NULL] == AVKeyValueStatusLoaded && ((id<AVFragmentMinding>)a).associatedWithFragmentMinder) [a _apxRenew:fresh];
        dispatch_group_leave(all);
      });
    }];
  }
  _looks = YES;
  dispatch_group_notify(all, dispatch_get_main_queue(), ^{ self->_looks = NO; });
}
@end
@implementation AVFragmentedMovieMinder
+ (instancetype)fragmentedMovieMinderWithMovie:(AVFragmentedMovie *)movie mindingInterval:(NSTimeInterval)seconds { return [[self alloc] initWithMovie:movie mindingInterval:seconds]; }
- (instancetype)initWithMovie:(AVFragmentedMovie *)movie mindingInterval:(NSTimeInterval)seconds { return [self initWithAsset:movie mindingInterval:seconds]; }
- (NSArray *)movies { return (id)self.assets; }
- (void)addFragmentedMovie:(AVFragmentedMovie *)movie { [self addFragmentedAsset:movie]; }
- (void)removeFragmentedMovie:(AVFragmentedMovie *)movie { [self removeFragmentedAsset:movie]; }
@end
