#import "Placeholders_Private.h"
#import "../controls/ListUpdates_Private.h"

@implementation ApxHolder
@end
@interface ApxStandIn : NSObject <UITableViewDataSource, UICollectionViewDataSource, UITableViewDelegate, UICollectionViewDelegateFlowLayout> {
 @public
  __weak id _real;
  __weak ApxHolders *_holders;
}
@end
@interface ApxHolders ()
- (NSInteger)in:(NSInteger)section;
- (ApxHolder *)at:(NSIndexPath *)path;
@end

@implementation ApxStandIn
- (BOOL)respondsToSelector:(SEL)s {
  // The height of a placeholder is its own, whether the delegate has heights or not.
  if (s == @selector(tableView:heightForRowAtIndexPath:)) return YES;
  return [_real respondsToSelector:s];
}
- (BOOL)isKindOfClass:(Class)c { return [_real isKindOfClass:c]; }
- (BOOL)conformsToProtocol:(Protocol *)p { return [_real conformsToProtocol:p]; }
- (BOOL)isEqual:(id)other { return other == self || other == _real; }
- (NSUInteger)hash { return [_real hash]; }

- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return [_real tableView:t numberOfRowsInSection:s] + [_holders in:s]; }
- (NSInteger)collectionView:(UICollectionView *)c numberOfItemsInSection:(NSInteger)s { return [_real collectionView:c numberOfItemsInSection:s] + [_holders in:s]; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)path {
  ApxHolder *h = [_holders at:path];
  if (!h) return [_real tableView:t cellForRowAtIndexPath:[_holders known:path]];
  UITableViewCell *cell = [t dequeueReusableCellWithIdentifier:h->_reuse forIndexPath:path];
  if (h->_update) h->_update(cell);
  return cell;
}
- (UICollectionViewCell *)collectionView:(UICollectionView *)c cellForItemAtIndexPath:(NSIndexPath *)path {
  ApxHolder *h = [_holders at:path];
  if (!h) return [_real collectionView:c cellForItemAtIndexPath:[_holders known:path]];
  UICollectionViewCell *cell = [c dequeueReusableCellWithReuseIdentifier:h->_reuse forIndexPath:path];
  if (h->_update) h->_update(cell);
  return cell;
}
- (CGFloat)tableView:(UITableView *)t heightForRowAtIndexPath:(NSIndexPath *)path {
  ApxHolder *h = [_holders at:path];
  if (h) return h->_height;
  return [_real respondsToSelector:_cmd] ? [_real tableView:t heightForRowAtIndexPath:[_holders known:path]] : t.rowHeight;
}
- (CGFloat)tableView:(UITableView *)t estimatedHeightForRowAtIndexPath:(NSIndexPath *)path {
  ApxHolder *h = [_holders at:path];
  return h ? h->_height : [_real tableView:t estimatedHeightForRowAtIndexPath:[_holders known:path]];
}
- (CGSize)collectionView:(UICollectionView *)c layout:(UICollectionViewLayout *)layout sizeForItemAtIndexPath:(NSIndexPath *)path {
  if (![_holders at:path]) return [_real collectionView:c layout:layout sizeForItemAtIndexPath:[_holders known:path]];
  return [layout isKindOfClass:UICollectionViewFlowLayout.class] ? ((UICollectionViewFlowLayout *)layout).itemSize : CGSizeMake(50, 50);
}

// Everything else is told to the app with its own paths. What is asked about a placeholder has no answer: it cannot be edited, chosen or moved.
- (NSMethodSignature *)methodSignatureForSelector:(SEL)s {
  return [_real methodSignatureForSelector:s] ?: [NSMethodSignature signatureWithObjCTypes:"v@:"];
}
- (void)forwardInvocation:(NSInvocation *)i {
  id real = _real;
  ApxHolders *holders = _holders;
  NSMethodSignature *types = i.methodSignature;
  if (!real) return;
  if ([NSStringFromSelector(i.selector) rangeOfString:@"Supplementary"].location == NSNotFound) {  // whose paths name a section
    for (NSUInteger n = 2; n < types.numberOfArguments; n++) {
      if ([types getArgumentTypeAtIndex:n][0] != '@') continue;
      __unsafe_unretained id argument = nil;
      [i getArgument:&argument atIndex:n];
      if (![argument isKindOfClass:NSIndexPath.class] || [argument length] != 2) continue;
      if ([holders at:argument]) return;
      [i retainArguments];
      NSIndexPath *known = [holders known:argument];
      CFAutorelease(CFBridgingRetain(known));
      __unsafe_unretained id to = known;
      [i setArgument:&to atIndex:n];
    }
  }
  [i invokeWithTarget:real];
  if (types.methodReturnType[0] != '@') return;
  __unsafe_unretained id result = nil;
  [i getReturnValue:&result];
  if (![result isKindOfClass:NSIndexPath.class] || [result length] != 2) return;
  NSIndexPath *shown = [holders shown:result];
  CFAutorelease(CFBridgingRetain(shown));
  __unsafe_unretained id to = shown;
  [i setReturnValue:&to];
}
@end

@implementation ApxHolders {
  __weak UIScrollView *_list;
  NSMutableArray<ApxHolder *> *_all;
  ApxStandIn *_source, *_delegate;
  BOOL _own;  // the update that runs is about a placeholder
}
- (instancetype)initWithList:(UIScrollView *)list {
  if ((self = [super init])) {
    _list = list;
    _all = [NSMutableArray array];
  }
  return self;
}
- (UITableView *)table { return [_list isKindOfClass:UITableView.class] ? (UITableView *)_list : nil; }
- (UICollectionView *)collection { return [_list isKindOfClass:UICollectionView.class] ? (UICollectionView *)_list : nil; }

- (NSInteger)in:(NSInteger)section {
  NSInteger n = 0;
  for (ApxHolder *h in _all) n += h->_path.section == section;
  return n;
}
- (ApxHolder *)at:(NSIndexPath *)path {
  for (ApxHolder *h in _all) if ([h->_path isEqual:path]) return h;
  return nil;
}
- (NSIndexPath *)known:(NSIndexPath *)path {
  if (path.length != 2 || !_all.count) return path;
  NSInteger before = 0;
  for (ApxHolder *h in _all) before += h->_path.section == path.section && h->_path.item < path.item;
  return before ? [NSIndexPath indexPathForItem:path.item - before inSection:path.section] : path;
}
- (NSIndexPath *)shown:(NSIndexPath *)path {
  if (path.length != 2 || !_all.count) return path;
  NSInteger item = path.item;
  for (ApxHolder *h in [_all sortedArrayUsingComparator:^NSComparisonResult(ApxHolder *a, ApxHolder *b) { return [a->_path compare:b->_path]; }])
    if (h->_path.section == path.section && h->_path.item <= item) item++;
  return [NSIndexPath indexPathForItem:item inSection:path.section];
}

// ---- Standing in ----
static void setDelegate(UIScrollView *list, id delegate) {  // as it is, without what a table does for a new one
  static IMP set;
  if (!set) set = [UIScrollView instanceMethodForSelector:@selector(setDelegate:)];
  ((void (*)(id, SEL, id))set)(list, @selector(setDelegate:), delegate);
}
- (void)standIn {
  if (_source) return;
  UIScrollView *list = _list;
  _source = [ApxStandIn new];
  _source->_real = self.table._apxSource ?: self.collection._apxSource;
  _source->_holders = self;
  _delegate = [ApxStandIn new];
  _delegate->_real = list.delegate;
  _delegate->_holders = self;
  if (self.table) [self.table _apxHold:self source:_source];
  else [self.collection _apxHold:self source:_source];
  setDelegate(list, _delegate);
}
- (void)standAside {
  if (_all.count || !_source) return;
  UIScrollView *list = _list;
  // The app may have set others since.
  id now = self.table._apxSource ?: self.collection._apxSource, source = now == _source ? _source->_real : now;
  if (self.table) [self.table _apxHold:nil source:source];
  else [self.collection _apxHold:nil source:source];
  if ((id)list.delegate == _delegate) setDelegate(list, _delegate->_real);
  // Updates that are still under way have the stand-ins in their hands.
  ApxStandIn *a = _source, *b = _delegate;
  _source = _delegate = nil;
  dispatch_async(dispatch_get_main_queue(), ^{ (void)a, (void)b; });
}

// ---- Changes ----
- (void)update:(void(NS_NOESCAPE ^)(void))change {
  _own = YES;
  if (self.table) {
    [self.table performBatchUpdates:change completion:nil];
  } else [self.collection performBatchUpdates:change completion:nil];
  _own = NO;
}
- (void)shift:(NSIndexPath *)path by:(NSInteger)by {
  for (ApxHolder *h in _all) {
    if (h->_path.section == path.section && h->_path.item >= path.item) h->_path = [NSIndexPath indexPathForItem:h->_path.item + by inSection:path.section];
  }
}
- (void)add:(ApxHolder *)holder {
  NSIndexPath *path = holder->_path;
  [self standIn];
  [self update:^{
    [self shift:path by:1];
    [self->_all addObject:holder];
    if (self.table) [self.table insertRowsAtIndexPaths:@[ path ] withRowAnimation:UITableViewRowAnimationAutomatic];
    else [self.collection insertItemsAtIndexPaths:@[ path ]];
  }];
}
- (BOOL)remove:(ApxHolder *)holder {
  NSIndexPath *path = holder->_path;
  if (!path) return NO;
  [self update:^{
    [self->_all removeObjectIdenticalTo:holder];
    holder->_path = nil;
    [self shift:path by:-1];
    if (self.table) [self.table deleteRowsAtIndexPaths:@[ path ] withRowAnimation:UITableViewRowAnimationAutomatic];
    else [self.collection deleteItemsAtIndexPaths:@[ path ]];
  }];
  [self standAside];
  return YES;
}
- (BOOL)commit:(ApxHolder *)holder updates:(void(NS_NOESCAPE ^)(NSIndexPath *))updates {
  NSIndexPath *path = holder->_path;
  if (!path) return NO;
  [self update:^{
    if (updates) updates([self known:path]);
    [self->_all removeObjectIdenticalTo:holder];
    holder->_path = nil;
    if (self.table) [self.table reloadRowsAtIndexPaths:@[ path ] withRowAnimation:UITableViewRowAnimationAutomatic];
    else [self.collection reloadItemsAtIndexPaths:@[ path ]];
  }];
  [self standAside];
  return YES;
}
- (void)dress:(ApxHolder *)holder {
  if (!holder->_path || !holder->_update) return;
  UIView *cell = self.table ? [self.table cellForRowAtIndexPath:holder->_path] : [self.collection cellForItemAtIndexPath:holder->_path];
  if (cell) holder->_update(cell);
}
- (void)forget {
  for (ApxHolder *h in _all) h->_path = nil;
  [_all removeAllObjects];
  [self standAside];
}
- (void)changed:(ApxListUpdates *)updates {
  if (_own) return;
  for (ApxHolder *h in _all) h->_path = [updates pathAfter:h->_path] ?: h->_path;
}
@end

// ---- What an app makes ----
@implementation UICollectionViewPlaceholder
- (instancetype)initWithInsertionIndexPath:(NSIndexPath *)path reuseIdentifier:(NSString *)reuse {
  if ((self = [super init])) _apxPath = path, _apxReuse = [reuse copy];
  return self;
}
@end
@implementation UICollectionViewDropPlaceholder
@end
@implementation UITableViewPlaceholder
- (instancetype)initWithInsertionIndexPath:(NSIndexPath *)path reuseIdentifier:(NSString *)reuse rowHeight:(CGFloat)height {
  if ((self = [super init])) _apxPath = path, _apxReuse = [reuse copy], _apxHeight = height;
  return self;
}
@end
@implementation UITableViewDropPlaceholder
@end
