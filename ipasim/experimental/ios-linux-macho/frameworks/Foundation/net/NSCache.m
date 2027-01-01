// Keys are kept, not copied. Beyond a limit the entries used longest ago go; a memory warning empties the cache.
#import "Net_Private.h"

@interface __APXEntry : NSObject {
 @public
  id _key, _value;
  NSUInteger _cost;
  // The table owns them. Each has a line of its own, as the qualifier is for the first name only.
  __unsafe_unretained __APXEntry *_older;
  __unsafe_unretained __APXEntry *_newer;
}
@end
@implementation __APXEntry
@end

@implementation NSCache {
  NSMapTable<id, __APXEntry *> *_table;
  __unsafe_unretained __APXEntry *_oldest;
  __unsafe_unretained __APXEntry *_newest;
  NSRecursiveLock *_lock;  // a delegate may use the cache
  NSUInteger _cost, _costLimit, _countLimit;
  NSString *_name;
  __unsafe_unretained id<NSCacheDelegate> _delegate;
  BOOL _evictsDiscarded;
}
- (instancetype)init {
  if ((self = [super init])) {
    _table = [NSMapTable strongToStrongObjectsMapTable];
    _lock = [[NSRecursiveLock alloc] init];
    _name = @"";
    _evictsDiscarded = YES;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(_apxLowMemory:)
                                               name:@"UIApplicationDidReceiveMemoryWarningNotification" object:nil];
  }
  return self;
}
- (void)dealloc { [NSNotificationCenter.defaultCenter removeObserver:self]; }
- (void)_apxLowMemory:(NSNotification *)n { [self removeAllObjects]; }

- (void)_apxUnlink:(__APXEntry *)e {
  if (e->_older) e->_older->_newer = e->_newer; else _oldest = e->_newer;
  if (e->_newer) e->_newer->_older = e->_older; else _newest = e->_older;
  e->_older = e->_newer = nil;
}
- (void)_apxAppend:(__APXEntry *)e {
  e->_older = _newest;
  if (_newest) _newest->_newer = e; else _oldest = e;
  _newest = e;
}
- (void)_apxEvict:(__APXEntry *)entry {
  __APXEntry *e = entry;  // alive until the end
  if ([_delegate respondsToSelector:@selector(cache:willEvictObject:)]) [_delegate cache:self willEvictObject:e->_value];
  if ([_table objectForKey:e->_key] != e) return;  // the delegate removed it
  [self _apxUnlink:e];
  _cost -= e->_cost;
  [_table removeObjectForKey:e->_key];
}
- (void)_apxTrim {
  while (_oldest && ((_countLimit && _table.count > _countLimit) || (_costLimit && _cost > _costLimit))) [self _apxEvict:_oldest];
}

- (id)objectForKey:(id)key {
  if (!key) return nil;
  [_lock lock];
  __APXEntry *e = [_table objectForKey:key];
  id value = e ? e->_value : nil;
  if (e && e != _newest) {
    [self _apxUnlink:e];
    [self _apxAppend:e];
  }
  [_lock unlock];
  return value;
}
- (void)setObject:(id)value forKey:(id)key { [self setObject:value forKey:key cost:0]; }
- (void)setObject:(id)value forKey:(id)key cost:(NSUInteger)cost {
  if (!key || !value)
    APXRaise(NSInvalidArgumentException, @"%@: attempt to insert nil %s", APXMethodName(self, _cmd), key ? "value" : "key");
  __APXEntry *e = [__APXEntry new];
  e->_key = key;
  e->_value = value;
  e->_cost = cost;
  [_lock lock];
  __APXEntry *old = [_table objectForKey:key];
  if (old) [self _apxEvict:old];
  [_table setObject:e forKey:key];
  [self _apxAppend:e];
  _cost += cost;
  [self _apxTrim];
  [_lock unlock];
}
- (void)removeObjectForKey:(id)key {
  if (!key) return;
  [_lock lock];
  __APXEntry *e = [_table objectForKey:key];
  if (e) [self _apxEvict:e];
  [_lock unlock];
}
- (void)removeAllObjects {
  [_lock lock];
  while (_oldest) [self _apxEvict:_oldest];
  [_lock unlock];
}
- (NSString *)name { return _name; }
- (void)setName:(NSString *)n { _name = [n copy]; }
- (id<NSCacheDelegate>)delegate { return _delegate; }
- (void)setDelegate:(id<NSCacheDelegate>)d { _delegate = d; }
- (NSUInteger)totalCostLimit { return _costLimit; }
- (void)setTotalCostLimit:(NSUInteger)n {
  [_lock lock];
  _costLimit = n;
  [self _apxTrim];
  [_lock unlock];
}
- (NSUInteger)countLimit { return _countLimit; }
- (void)setCountLimit:(NSUInteger)n {
  [_lock lock];
  _countLimit = n;
  [self _apxTrim];
  [_lock unlock];
}
- (BOOL)evictsObjectsWithDiscardedContent { return _evictsDiscarded; }
- (void)setEvictsObjectsWithDiscardedContent:(BOOL)v { _evictsDiscarded = v; }
@end
