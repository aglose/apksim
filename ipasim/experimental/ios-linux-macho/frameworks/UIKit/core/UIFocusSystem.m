// Focus on an iPad, moved by the keys of a keyboard: Tab goes to the next group, an arrow to the next item in its group, Return and
// the space bar choose the item. What can have the focus is what the documentation names for the iPad (cells of lists and text input)
// and what an app says of its own views.
#import "UIKitCore_Private.h"
#import "../controls/Table_Private.h"
#import "../collection/UICollectionView_Private.h"
#import "../collection/Collection_Private.h"
#include "apx.h"

UIFocusSoundIdentifier const UIFocusSoundIdentifierNone = @"UIFocusSoundIdentifierNone", UIFocusSoundIdentifierDefault = @"UIFocusSoundIdentifierDefault";
NSNotificationName const UIFocusDidUpdateNotification = @"UIFocusDidUpdateNotification",
                         UIFocusMovementDidFailNotification = @"UIFocusMovementDidFailNotification";
NSString *const UIFocusUpdateContextKey = @"UIFocusUpdateContextKey", *const UIFocusUpdateAnimationCoordinatorKey = @"UIFocusUpdateAnimationCoordinatorKey";

typedef id<UIFocusEnvironment> Env;
typedef id<UIFocusItem> Item;
enum { DEEPEST = 200, MOST = 5000 };  // of what an app says about itself

static UIView *viewOf(Env e) {
  for (int i = 0; e && i < DEEPEST; i++, e = e.parentFocusEnvironment) if ([(id)e isKindOfClass:UIView.class]) return (UIView *)e;
  return nil;
}
static BOOL contains(Env outer, Env inner) {
  for (int i = 0; inner && i < DEEPEST; i++, inner = inner.parentFocusEnvironment) if (inner == outer) return YES;
  return NO;
}

// ---- What an update is ----
@interface UIFocusUpdateContext () {
 @public
  UIFocusHeading _focusHeading;
}
@property (nonatomic, weak) id<UIFocusItem> previouslyFocusedItem, nextFocusedItem;
@property (nonatomic, strong) NSIndexPath *previouslyFocusedIndexPath, *nextFocusedIndexPath;
@end
@implementation UIFocusUpdateContext
- (UIView *)previouslyFocusedView { return viewOf(self.previouslyFocusedItem); }
- (UIView *)nextFocusedView { return viewOf(self.nextFocusedItem); }
// The same update as a list tells it, with rows.
- (id)_apxFor:(UIScrollView *)list class:(Class)c {
  UIFocusUpdateContext *n = [c new];
  n.previouslyFocusedItem = self.previouslyFocusedItem, n.nextFocusedItem = self.nextFocusedItem;
  n->_focusHeading = _focusHeading;
  n.previouslyFocusedIndexPath = apx_focus_path(list, self.previouslyFocusedView, NULL);
  n.nextFocusedIndexPath = apx_focus_path(list, self.nextFocusedView, NULL);
  return n;
}
// The row or item of the list that the view is in.
static NSIndexPath *apx_focus_path(UIScrollView *list, UIView *view, UIView **cell) {
  for (UIView *v = view; v && v != list; v = v.superview) {
    NSIndexPath *p = nil;
    if ([v isKindOfClass:UITableViewCell.class] && [list isKindOfClass:UITableView.class]) p = [(UITableView *)list indexPathForCell:(UITableViewCell *)v];
    else if ([v isKindOfClass:UICollectionViewCell.class] && [list isKindOfClass:UICollectionView.class])
      p = [(UICollectionView *)list indexPathForCell:(UICollectionViewCell *)v];
    if (p) {
      if (cell) *cell = v;
      return p;
    }
  }
  return nil;
}
@end
@implementation UITableViewFocusUpdateContext
@dynamic previouslyFocusedIndexPath, nextFocusedIndexPath;
@end
@implementation UICollectionViewFocusUpdateContext
@dynamic previouslyFocusedIndexPath, nextFocusedIndexPath;
@end

@interface UIFocusAnimationCoordinator () <UIFocusAnimationContext>
@end
@implementation UIFocusAnimationCoordinator {
  NSMutableArray *_animations, *_completions;
}
- (NSTimeInterval)duration { return 0.2; }  // UNDOCUMENTED
- (void)addCoordinatedAnimations:(void (^)(void))animations completion:(void (^)(void))completion {
  if (!_animations) _animations = [NSMutableArray array], _completions = [NSMutableArray array];
  if (animations) [_animations addObject:[animations copy]];
  if (completion) [_completions addObject:[completion copy]];
}
- (void)addCoordinatedFocusingAnimations:(void (^)(id<UIFocusAnimationContext>))animations completion:(void (^)(void))completion {
  [self addCoordinatedAnimations:animations ? ^{ animations(self); } : nil completion:completion];
}
- (void)addCoordinatedUnfocusingAnimations:(void (^)(id<UIFocusAnimationContext>))animations completion:(void (^)(void))completion {
  [self addCoordinatedFocusingAnimations:animations completion:completion];
}
- (void)_apxRun {
  if (!_animations.count && !_completions.count) return;
  NSArray *all = _animations, *after = _completions;
  _animations = _completions = nil;
  [UIView animateWithDuration:self.duration animations:^{
    for (void (^does)(void) in all) does();
  } completion:^(BOOL finished) {
    for (void (^does)(void) in after) does();
  }];
}
@end

// ---- Effects ----
@implementation UIFocusEffect
+ (instancetype)effect { return [[self alloc] init]; }
- (id)copyWithZone:(NSZone *)zone { return [[self.class alloc] init]; }
@end
@implementation UIFocusHaloEffect {
  UIBezierPath *_path;
}
+ (instancetype)effectWithPath:(UIBezierPath *)path {
  UIFocusHaloEffect *e = [[self alloc] init];
  e->_path = [path copy];
  return e;
}
+ (instancetype)effectWithRect:(CGRect)rect { return [self effectWithPath:[UIBezierPath bezierPathWithRect:rect]]; }
+ (instancetype)effectWithRoundedRect:(CGRect)rect cornerRadius:(CGFloat)radius curve:(CALayerCornerCurve)curve {
  return [self effectWithPath:[UIBezierPath bezierPathWithRoundedRect:rect cornerRadius:radius]];
}
- (id)copyWithZone:(NSZone *)zone {
  UIFocusHaloEffect *e = [super copyWithZone:zone];
  e->_path = [_path copy];
  e.containerView = _containerView, e.referenceView = _referenceView, e.position = _position;
  return e;
}
// UNDOCUMENTED: a line of 3 points in the tint colour, inside of a cell, whose list would cut it off, and around all else.
- (CALayer *)_apxHaloOf:(UIView *)view {
  CAShapeLayer *l = [CAShapeLayer layer];
  BOOL cell = [view isKindOfClass:UITableViewCell.class] || [view isKindOfClass:UICollectionViewCell.class];
  CGFloat out = _position == UIFocusHaloEffectPositionInside || (_position == UIFocusHaloEffectPositionAutomatic && cell) ? -1.5 : 1.5;
  UIBezierPath *path = [_path copy];
  if (!path) path = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(view.bounds, -out, -out) cornerRadius:MAX(view.layer.cornerRadius + out, 4)];
  UIView *in = _containerView ?: view;
  if (in != view) {
    CGPoint o = [view convertPoint:CGPointZero toView:in];
    [path applyTransform:CGAffineTransformMakeTranslation(o.x, o.y)];
  }
  l.path = path.CGPath;
  l.fillColor = nil, l.strokeColor = view.tintColor.CGColor, l.lineWidth = 3;
  if (in != view && _referenceView.superview == in) [in.layer insertSublayer:l above:_referenceView.layer];
  else [in.layer addSublayer:l], l.zPosition = in == view ? 1 : 0;
  return l;
}
@end
@implementation UIFocusMovementHint
- (id)copyWithZone:(NSZone *)zone { return self; }
- (CATransform3D)perspectiveTransform { return CATransform3DIdentity; }
- (CATransform3D)interactionTransform { return CATransform3DIdentity; }
@end

@interface UIFocusGuide () <UIFocusItem>
@end
@implementation UIFocusGuide {
  NSArray<Env> *_environments;
}
- (instancetype)init {
  if ((self = [super init])) _enabled = YES;
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) _enabled = YES;
  return self;
}
- (NSArray<Env> *)preferredFocusEnvironments { return _environments ?: @[]; }
- (void)setPreferredFocusEnvironments:(NSArray<Env> *)all { _environments = [all copy]; }
- (UIView *)preferredFocusedView {
  Env first = _environments.firstObject;
  return [(id)first isKindOfClass:UIView.class] ? (UIView *)first : nil;
}
- (void)setPreferredFocusedView:(UIView *)view { _environments = view ? @[ view ] : nil; }
- (BOOL)canBecomeFocused { return _enabled && _environments.count; }
- (CGRect)frame { return self.layoutFrame; }
- (Env)parentFocusEnvironment { return self.owningView; }
- (id<UIFocusItemContainer>)focusItemContainer { return nil; }
- (void)setNeedsFocusUpdate { [self.owningView setNeedsFocusUpdate]; }
- (void)updateFocusIfNeeded { [self.owningView updateFocusIfNeeded]; }
- (BOOL)shouldUpdateFocusInContext:(UIFocusUpdateContext *)context { return YES; }
- (void)didUpdateFocusInContext:(UIFocusUpdateContext *)context withAnimationCoordinator:(UIFocusAnimationCoordinator *)coordinator {}
@end

// ---- The focus ----
@interface ApxFocusSpot : NSObject {
 @public
  Item _item;
  CGRect _at;  // in its window
  NSString *_group;
}
@end
@implementation ApxFocusSpot
@end
@interface UIFocusSystem () {
 @public
  __weak Item _item;
  __weak Env _wants;
  CALayer *_halo;
  NSMapTable<NSString *, Item> *_last;  // of a group: what had the focus, not held
  // The row or item of a list that has the focus. Its cell may go to another row when it is out of sight or the list
  // loads again: then no cell has the focus, and the row gets it back when it is there or a key moves on from it.
  __weak UIScrollView *_list;
  NSIndexPath *_path;
  BOOL _busy;
}
@end
@implementation UIFocusSystem
static UIFocusSystem *shared(void) {
  static UIFocusSystem *s;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ s = [UIFocusSystem alloc]; });
  return UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPad ? s : nil;
}
+ (UIFocusSystem *)focusSystemForEnvironment:(Env)environment { return environment ? shared() : nil; }
+ (void)registerURL:(NSURL *)url forSoundIdentifier:(UIFocusSoundIdentifier)identifier {}  // an iPad makes no sound for it
- (Item)focusedItem {
  Item i = _item;
  return i && viewOf(i).window ? i : nil;
}
// What is on top of the window: a controller that is shown over others keeps the focus to itself.
- (UIView *)_apxRoot {
  UIWindow *w = ApxMainWindow();
  UIViewController *c = w.rootViewController;
  for (int i = 0; c.presentedViewController && i < DEEPEST; i++) c = c.presentedViewController;
  return c == w.rootViewController || !c.viewIfLoaded.window ? w : c.view;
}
static NSString *groupOf(Env e) {
  for (int i = 0; e && i < DEEPEST; i++, e = e.parentFocusEnvironment) {
    NSString *own = [(id)e respondsToSelector:@selector(focusGroupIdentifier)] ? e.focusGroupIdentifier : nil;
    if (own) return own;
    // UNDOCUMENTED: each list, and each text field, is a group.
    if ([(id)e isKindOfClass:UITableView.class] || [(id)e isKindOfClass:UICollectionView.class] || [(id)e conformsToProtocol:@protocol(UITextInput)])
      return [NSString stringWithFormat:@"%p", e];
  }
  return @"";
}
static void collect(Env env, UIView *window, NSMutableArray<ApxFocusSpot *> *into, NSHashTable *seen, int depth) {
  id<UIFocusItemContainer> c = env.focusItemContainer;
  if (!c || depth > DEEPEST || into.count > MOST || [seen containsObject:env]) return;
  [seen addObject:env];
  id<UICoordinateSpace> space = c.coordinateSpace;
  CGRect all = [window convertRect:window.bounds toCoordinateSpace:space];
  for (Item i in [c focusItemsInRect:all]) {
    BOOL view = [(id)i isKindOfClass:UIView.class];
    if (view && (((UIView *)i).hidden || ((UIView *)i).alpha < 0.01 || !((UIView *)i).userInteractionEnabled)) continue;
    if (i.canBecomeFocused) {
      ApxFocusSpot *s = [ApxFocusSpot new];
      s->_item = i;
      s->_at = [window convertRect:i.frame fromCoordinateSpace:space];
      s->_group = groupOf(i);
      if (!CGRectIsEmpty(s->_at) && CGRectIntersectsRect(s->_at, window.bounds)) [into addObject:s];
    }
    collect(i, window, into, seen, depth + 1);
  }
}
// In reading order.
static NSArray<ApxFocusSpot *> *spots(Env env) {
  UIView *v = viewOf(env), *window = v.window ?: v;
  if (!window) return @[];
  NSMutableArray<ApxFocusSpot *> *all = [NSMutableArray array];
  collect(env, window, all, [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality], 0);
  BOOL rtl = window.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
  return [all sortedArrayWithOptions:NSSortStable usingComparator:^NSComparisonResult(ApxFocusSpot *a, ApxFocusSpot *b) {
    if (a->_at.origin.y != b->_at.origin.y) return a->_at.origin.y < b->_at.origin.y ? NSOrderedAscending : NSOrderedDescending;
    CGFloat x = a->_at.origin.x - b->_at.origin.x;
    return !x ? NSOrderedSame : (x < 0) != rtl ? NSOrderedAscending : NSOrderedDescending;
  }];
}
// The item that gets the focus when it is given to the environment: itself, what it prefers, or the first in it.
static Item resolved(Env env, int depth, int *left) {
  if (!env || depth > 32 || --*left < 0) return nil;
  BOOL guide = [(id)env isKindOfClass:UIFocusGuide.class];
  if (!guide && [(id)env conformsToProtocol:@protocol(UIFocusItem)] && ((Item)env).canBecomeFocused && viewOf(env).window) return (Item)env;
  for (Env e in env.preferredFocusEnvironments)
    if (e != env) {
      Item i = resolved(e, depth + 1, left);
      if (i) return i;
    }
  if (guide) return nil;
  for (ApxFocusSpot *s in spots(env))
    if (![(id)s->_item isKindOfClass:UIFocusGuide.class]) return s->_item;
  return nil;
}
static Item resolve(Env env) {
  int left = MOST;
  return resolved(env, 0, &left);
}

- (void)_apxRemember:(Item)item {
  if (!_last) _last = [NSMapTable strongToWeakObjectsMapTable];
  [_last setObject:item forKey:groupOf(item)];
  UIView *view = viewOf(item);
  for (UIView *v = view.superview; v; v = v.superview)
    if ((_path = apx_focus_path((UIScrollView *)v, view, NULL))) {
      _list = (UIScrollView *)v;
      break;
    }
}
- (void)_apxMark:(Item)item {
  [_halo removeFromSuperlayer], _halo = nil;
  UIFocusEffect *effect = [(id)item respondsToSelector:@selector(focusEffect)] ? item.focusEffect : nil;
  if ([effect isKindOfClass:UIFocusHaloEffect.class]) _halo = [(UIFocusHaloEffect *)effect _apxHaloOf:viewOf(item)];
}
// Only the item and what is around it in its cell hear that the cell comes or goes: for the list, and for the app, the
// focus is where it was.
- (void)_apxTellCell:(UIView *)cell from:(Item)from to:(Item)to {
  UIFocusUpdateContext *context = [UIFocusUpdateContext new];
  context.previouslyFocusedItem = from, context.nextFocusedItem = to;
  UIFocusAnimationCoordinator *coordinator = [UIFocusAnimationCoordinator new];
  Env e = from ?: to;
  for (int i = 0; e && i < DEEPEST; i++, e = e.parentFocusEnvironment) {
    [e didUpdateFocusInContext:context withAnimationCoordinator:coordinator];
    if (e == cell) break;
  }
  [coordinator _apxRun];
}
- (void)_apxReused:(UIView *)cell {
  for (NSString *group in _last.keyEnumerator.allObjects)
    if (contains(cell, [_last objectForKey:group])) [_last removeObjectForKey:group];
  Item had = _item;
  if (!had || !contains(cell, had)) return;
  // Rows may have come or gone above it since it got the focus. A list may lie in a row of another one: that has its own places.
  NSIndexPath *now = nil;
  if ([cell isKindOfClass:UITableViewCell.class] && ((UITableViewCell *)cell)->_table == _list) now = ((UITableViewCell *)cell)->_path;
  else if ([cell isKindOfClass:UICollectionViewCell.class] && ((UICollectionViewCell *)cell)->_collection == _list) now = ((UICollectionViewCell *)cell)->_attributes.indexPath;
  if (_path && now) _path = now;
  _item = nil;
  [_halo removeFromSuperlayer], _halo = nil;
  [self _apxTellCell:cell from:had to:nil];
  dispatch_async(dispatch_get_main_queue(), ^{ [self _apxResume:NO]; });  // the list may only have loaded again
}
// The row that had the focus has it again, with the cell that it has now. `scrolls`: also when it is out of sight.
- (void)_apxResume:(BOOL)scrolls {
  UIScrollView *list = _list;
  NSIndexPath *path = _path;
  if (_busy || self.focusedItem || !list.window || path.length != 2) return;
  BOOL table = [list isKindOfClass:UITableView.class];
  NSInteger sections = [(id)list numberOfSections];
  if (path.section < 0 || path.section >= sections) return;
  if (path.item < 0 || path.item >= (table ? [(UITableView *)list numberOfRowsInSection:path.section] : [(UICollectionView *)list numberOfItemsInSection:path.section])) return;
  UIView *cell = nil;
  for (int turn = 0; turn < 2 && !cell; turn++) {
    if (turn) {
      if (!scrolls) return;
      [list scrollRectToVisible:table ? [(UITableView *)list rectForRowAtIndexPath:path] : [(UICollectionView *)list layoutAttributesForItemAtIndexPath:path].frame animated:NO];
    }
    [list layoutIfNeeded];
    cell = table ? [(UITableView *)list cellForRowAtIndexPath:path] : [(UICollectionView *)list cellForItemAtIndexPath:path];
  }
  if (!cell.canBecomeFocused) return;
  _item = cell;
  [self _apxRemember:cell];
  [self _apxMark:cell];
  [self _apxTellCell:cell from:nil to:cell];
}
- (BOOL)_apxGo:(Item)to heading:(UIFocusHeading)heading {
  Item from = self.focusedItem;
  if (_busy) return NO;
  if (to == from) return YES;
  UIFocusUpdateContext *context = [UIFocusUpdateContext new];
  context.previouslyFocusedItem = from, context.nextFocusedItem = to;
  context->_focusHeading = heading;
  // Everything around both items is asked, each once, from the inside out.
  NSMutableOrderedSet *all = [NSMutableOrderedSet orderedSet];
  Env ends[2] = {from, to};
  for (int k = 0; k < 2; k++) {
    Env e = ends[k];
    for (int i = 0; e && i < DEEPEST; i++, e = e.parentFocusEnvironment) [all addObject:e];
  }
  _busy = YES;
  BOOL may = YES;
  for (Env e in all) if (may) may = [e shouldUpdateFocusInContext:context] && [self _apxAsk:e context:context];
  _busy = NO;
  if (!may) return NO;
  _item = to;
  _list = nil, _path = nil;
  [_halo removeFromSuperlayer], _halo = nil;
  UIView *view = viewOf(to);
  if (to) {
    [self _apxRemember:to];
    for (UIView *v = view.superview; v; v = v.superview)
      if ([v isKindOfClass:UIScrollView.class]) [(UIScrollView *)v scrollRectToVisible:[view convertRect:view.bounds toView:v] animated:NO];
    [self _apxMark:to];
  }
  UIFocusAnimationCoordinator *coordinator = [UIFocusAnimationCoordinator new];
  for (Env e in all) {
    [e didUpdateFocusInContext:context withAnimationCoordinator:coordinator];
    [self _apxTell:e context:context coordinator:coordinator];
  }
  [NSNotificationCenter.defaultCenter postNotificationName:UIFocusDidUpdateNotification object:self
                                                  userInfo:@{UIFocusUpdateContextKey : context, UIFocusUpdateAnimationCoordinatorKey : coordinator}];
  [coordinator _apxRun];
  if (_item == to && [view conformsToProtocol:@protocol(UITextInput)]) [view becomeFirstResponder];
  else if (_item == to && [from conformsToProtocol:@protocol(UITextInput)]) [(UIResponder *)from resignFirstResponder];
  return YES;
}
// The delegates of lists.
- (BOOL)_apxAsk:(Env)e context:(UIFocusUpdateContext *)context {
  if ([(id)e isKindOfClass:UITableView.class]) {
    UITableView *t = (UITableView *)e;
    if ([t.delegate respondsToSelector:@selector(tableView:shouldUpdateFocusInContext:)])
      return [t.delegate tableView:t shouldUpdateFocusInContext:[context _apxFor:t class:UITableViewFocusUpdateContext.class]];
  } else if ([(id)e isKindOfClass:UICollectionView.class]) {
    UICollectionView *c = (UICollectionView *)e;
    if ([c.delegate respondsToSelector:@selector(collectionView:shouldUpdateFocusInContext:)])
      return [c.delegate collectionView:c shouldUpdateFocusInContext:[context _apxFor:c class:UICollectionViewFocusUpdateContext.class]];
  }
  return YES;
}
- (void)_apxTell:(Env)e context:(UIFocusUpdateContext *)context coordinator:(UIFocusAnimationCoordinator *)coordinator {
  if ([(id)e isKindOfClass:UITableView.class]) {
    UITableView *t = (UITableView *)e;
    UITableViewFocusUpdateContext *own = [context _apxFor:t class:UITableViewFocusUpdateContext.class];
    if ([t.delegate respondsToSelector:@selector(tableView:didUpdateFocusInContext:withAnimationCoordinator:)])
      [t.delegate tableView:t didUpdateFocusInContext:own withAnimationCoordinator:coordinator];
    NSIndexPath *p = own.nextFocusedIndexPath;
    if (!p || [t.indexPathsForSelectedRows containsObject:p]) return;
    if ([t.delegate respondsToSelector:@selector(tableView:selectionFollowsFocusForRowAtIndexPath:)]
            ? [t.delegate tableView:t selectionFollowsFocusForRowAtIndexPath:p] : t.selectionFollowsFocus)
      [t _apxUserSelects:p];
  } else if ([(id)e isKindOfClass:UICollectionView.class]) {
    UICollectionView *c = (UICollectionView *)e;
    UICollectionViewFocusUpdateContext *own = [context _apxFor:c class:UICollectionViewFocusUpdateContext.class];
    if ([c.delegate respondsToSelector:@selector(collectionView:didUpdateFocusInContext:withAnimationCoordinator:)])
      [c.delegate collectionView:c didUpdateFocusInContext:own withAnimationCoordinator:coordinator];
    NSIndexPath *p = own.nextFocusedIndexPath;
    if (!p || [c.indexPathsForSelectedItems containsObject:p]) return;
    if ([c.delegate respondsToSelector:@selector(collectionView:selectionFollowsFocusForItemAtIndexPath:)]
            ? [c.delegate collectionView:c selectionFollowsFocusForItemAtIndexPath:p] : c.selectionFollowsFocus)
      [c _apxTapped:p];
  }
}
- (void)_apxFailed:(UIFocusHeading)heading {
  UIFocusUpdateContext *context = [UIFocusUpdateContext new];
  context.previouslyFocusedItem = self.focusedItem;
  context->_focusHeading = heading;
  [NSNotificationCenter.defaultCenter postNotificationName:UIFocusMovementDidFailNotification object:self userInfo:@{UIFocusUpdateContextKey : context}];
}

- (void)requestFocusUpdateToEnvironment:(Env)environment {
  _wants = environment;
  dispatch_async(dispatch_get_main_queue(), ^{ [self updateFocusIfNeeded]; });
}
- (void)updateFocusIfNeeded {
  Env e = _wants;
  _wants = nil;
  Item to = e ? resolve(e) : nil;
  if (to) [self _apxGo:to heading:UIFocusHeadingNone];
}
// Only what has the focus in it may ask for another place, as documented.
- (void)_apxNeedsUpdate:(Env)e {
  Item now = self.focusedItem;
  if (now && contains(e, now)) [self requestFocusUpdateToEnvironment:e];
}

// The nearest item in the direction: how far it is, and twice as much how far it is to the side.
static ApxFocusSpot *nearest(NSArray<ApxFocusSpot *> *all, Item now, CGRect from, UIFocusHeading heading, NSString *group) {
  ApxFocusSpot *best = nil;
  CGFloat least = CGFLOAT_MAX;
  BOOL across = heading & (UIFocusHeadingLeft | UIFocusHeadingRight);
  for (ApxFocusSpot *s in all) {
    BOOL guide = [(id)s->_item isKindOfClass:UIFocusGuide.class];
    if (s->_item == now || (!guide && ![s->_group isEqualToString:group])) continue;
    CGRect r = s->_at;
    CGFloat ahead = heading == UIFocusHeadingDown  ? CGRectGetMinY(r) - CGRectGetMaxY(from)
                    : heading == UIFocusHeadingUp  ? CGRectGetMinY(from) - CGRectGetMaxY(r)
                    : heading == UIFocusHeadingRight ? CGRectGetMinX(r) - CGRectGetMaxX(from) : CGRectGetMinX(from) - CGRectGetMaxX(r);
    if (ahead < -1) continue;
    CGFloat side = across ? MAX(CGRectGetMinY(r) - CGRectGetMaxY(from), CGRectGetMinY(from) - CGRectGetMaxY(r))
                          : MAX(CGRectGetMinX(r) - CGRectGetMaxX(from), CGRectGetMinX(from) - CGRectGetMaxX(r));
    CGFloat middle = across ? fabs(CGRectGetMidY(r) - CGRectGetMidY(from)) : fabs(CGRectGetMidX(r) - CGRectGetMidX(from));
    CGFloat cost = MAX(0, ahead) + 2 * MAX(0, side) + middle / 1000;
    if (cost < least) least = cost, best = s;
  }
  return best;
}
- (BOOL)_apxMove:(UIFocusHeading)heading {
  [self _apxResume:YES];
  Item now = self.focusedItem;
  UIView *root = [self _apxRoot], *view = viewOf(now);
  if (!now) {
    Item first = resolve(root);
    return first && [self _apxGo:first heading:heading];
  }
  NSString *group = groupOf(now);
  CGRect from = CGRectNull;
  for (int turn = 0; turn < 2; turn++) {
    NSArray<ApxFocusSpot *> *all = spots(root);
    for (ApxFocusSpot *s in all) if (now && s->_item == now) from = s->_at;
    if (CGRectIsNull(from)) from = [view convertRect:view.bounds toView:nil];
    ApxFocusSpot *s = nearest(all, now, from, heading, group);
    Item to = s ? resolve(s->_item) : nil;
    if (to && [self _apxGo:to heading:heading]) return YES;
    // More of a list may come when it is scrolled.
    BOOL moved = NO;
    for (UIView *v = view.superview; v && !moved && !turn; v = v.superview) {
      if (![v isKindOfClass:UIScrollView.class]) continue;
      UIScrollView *list = (UIScrollView *)v;
      UIEdgeInsets i = list.adjustedContentInset;
      CGPoint o = list.contentOffset, was = o;
      CGFloat y = heading == UIFocusHeadingDown ? 1 : heading == UIFocusHeadingUp ? -1 : 0, x = heading == UIFocusHeadingRight ? 1 : heading == UIFocusHeadingLeft ? -1 : 0;
      o.y = MAX(-i.top, MIN(o.y + y * list.bounds.size.height / 2, MAX(-i.top, list.contentSize.height + i.bottom - list.bounds.size.height)));
      o.x = MAX(-i.left, MIN(o.x + x * list.bounds.size.width / 2, MAX(-i.left, list.contentSize.width + i.right - list.bounds.size.width)));
      if (hypot(o.x - was.x, o.y - was.y) < 1) continue;
      list.contentOffset = o;
      [list layoutIfNeeded];
      moved = YES;
      if (self.focusedItem == now) from = CGRectNull;
      else now = nil, from = CGRectOffset(from, was.x - list.contentOffset.x, was.y - list.contentOffset.y);  // its cell is another row's now
    }
    if (!moved) break;
  }
  [self _apxFailed:heading];
  return YES;  // the key was the focus's, though there is nothing there
}
// To the group before or after: to what had the focus there last, else to the most important item, else to the first.
- (BOOL)_apxNextGroup:(BOOL)back {
  NSMutableOrderedSet<NSString *> *groups = [NSMutableOrderedSet orderedSet];
  NSMutableDictionary<NSString *, Item> *best = [NSMutableDictionary dictionary];
  NSMutableDictionary<NSString *, NSNumber *> *most = [NSMutableDictionary dictionary];
  for (ApxFocusSpot *s in spots([self _apxRoot])) {
    if ([(id)s->_item isKindOfClass:UIFocusGuide.class]) continue;
    NSInteger priority = [(id)s->_item respondsToSelector:@selector(focusGroupPriority)] ? s->_item.focusGroupPriority : 0;
    if ([_last objectForKey:s->_group] == s->_item) priority = MAX(priority, UIFocusGroupPriorityPreviouslyFocused);
    if ([groups containsObject:s->_group] && priority <= most[s->_group].integerValue) continue;
    [groups addObject:s->_group];
    best[s->_group] = s->_item, most[s->_group] = @(priority);
  }
  if (!groups.count) return NO;
  Item now = self.focusedItem;
  NSUInteger n = groups.count, at = now ? [groups indexOfObject:groupOf(now)] : _path && _list.window ? [groups indexOfObject:groupOf(_list)] : NSNotFound;
  at = at == NSNotFound ? (back ? n - 1 : 0) : (at + (back ? n - 1 : 1)) % n;
  return [self _apxGo:best[groups[at]] heading:back ? UIFocusHeadingPrevious : UIFocusHeadingNext];
}
- (BOOL)_apxChoose {
  [self _apxResume:NO];
  Item now = self.focusedItem;
  UIView *v = viewOf(now), *cell = nil;
  if (!v || [v conformsToProtocol:@protocol(UITextInput)]) return NO;
  for (UIView *l = v; l; l = l.superview) {
    NSIndexPath *p = apx_focus_path((UIScrollView *)l, v, &cell);
    if (!p || cell != v) continue;
    if ([l isKindOfClass:UITableView.class]) [(UITableView *)l _apxUserSelects:p];
    else [(UICollectionView *)l _apxTapped:p];
    return YES;
  }
  if ([v isKindOfClass:UIControl.class] && ((UIControl *)v).enabled) {
    [(UIControl *)v sendActionsForControlEvents:UIControlEventTouchUpInside];
    [(UIControl *)v sendActionsForControlEvents:UIControlEventPrimaryActionTriggered];
    return YES;
  }
  return NO;
}
@end
void ApxFocusReused(UIView *cell) {
  UIFocusSystem *s = shared();
  if (s && (s->_item || s->_last.count)) [s _apxReused:cell];
}
void ApxFocusShown(UIScrollView *list, NSIndexPath *path) {
  UIFocusSystem *s = shared();
  if (s && !s->_item && s->_list == list && [path isEqual:s->_path]) dispatch_async(dispatch_get_main_queue(), ^{ [s _apxResume:NO]; });
}
BOOL ApxFocusKey(UIKeyboardHIDUsage code, UIKeyModifierFlags flags, UIResponder *first) {
  UIFocusSystem *s = shared();
  if (!s || flags & ~UIKeyModifierShift) return NO;
  BOOL writes = [first conformsToProtocol:@protocol(UIKeyInput)];
  if (writes && !s.focusedItem && [first isKindOfClass:UIView.class]) s->_item = (UIView *)first, s->_list = nil, s->_path = nil;
  if (code == UIKeyboardHIDUsageKeyboardTab) return ![first isKindOfClass:UITextView.class] && [s _apxNextGroup:flags & UIKeyModifierShift];
  if (writes || flags) return NO;
  switch (code) {
    case UIKeyboardHIDUsageKeyboardUpArrow: return [s _apxMove:UIFocusHeadingUp];
    case UIKeyboardHIDUsageKeyboardDownArrow: return [s _apxMove:UIFocusHeadingDown];
    case UIKeyboardHIDUsageKeyboardLeftArrow: return [s _apxMove:UIFocusHeadingLeft];
    case UIKeyboardHIDUsageKeyboardRightArrow: return [s _apxMove:UIFocusHeadingRight];
    case UIKeyboardHIDUsageKeyboardReturnOrEnter: case UIKeyboardHIDUsageKeyboardSpacebar: return [s _apxChoose];
    default: return NO;
  }
}

// ---- Views and controllers ----
@implementation UIView (UIFocus)
static id rare(UIView *v, NSString *key) { return v->_rare[key]; }
static void setRare(UIView *v, NSString *key, id value) {
  if (!v->_rare && value) v->_rare = [NSMutableDictionary dictionary];
  v->_rare[key] = value;
}
- (BOOL)canBecomeFocused {
  if (!shared() || !self.userInteractionEnabled) return NO;
  if ([self isKindOfClass:UITextField.class]) return ((UITextField *)self).enabled;
  if ([self isKindOfClass:UITextView.class]) return ((UITextView *)self).editable;
  BOOL row = [self isKindOfClass:UITableViewCell.class];
  if (!row && ![self isKindOfClass:UICollectionViewCell.class]) return NO;
  UIView *list = self.superview;
  while (list && ![list isKindOfClass:row ? UITableView.class : UICollectionView.class]) list = list.superview;
  NSIndexPath *p = list ? apx_focus_path((UIScrollView *)list, self, NULL) : nil;
  if (!p) return NO;
  if (row) {
    UITableView *t = (UITableView *)list;
    if ([t.delegate respondsToSelector:@selector(tableView:canFocusRowAtIndexPath:)]) return [t.delegate tableView:t canFocusRowAtIndexPath:p];
    return t.allowsFocus && t.allowsSelection;
  }
  UICollectionView *c = (UICollectionView *)list;
  if ([c.delegate respondsToSelector:@selector(collectionView:canFocusItemAtIndexPath:)]) return [c.delegate collectionView:c canFocusItemAtIndexPath:p];
  return c.allowsFocus && c.allowsSelection;
}
- (BOOL)isFocused { return shared().focusedItem == self; }
- (NSString *)focusGroupIdentifier { return rare(self, @"focusGroup"); }
- (void)setFocusGroupIdentifier:(NSString *)group { setRare(self, @"focusGroup", [group copy]); }
- (UIFocusGroupPriority)focusGroupPriority { return [rare(self, @"focusPriority") integerValue]; }
- (void)setFocusGroupPriority:(UIFocusGroupPriority)priority { setRare(self, @"focusPriority", @(priority)); }
- (UIFocusEffect *)focusEffect {
  id e = rare(self, @"focusEffect");
  return e == NSNull.null ? nil : e ?: [UIFocusHaloEffect effect];
}
- (void)setFocusEffect:(UIFocusEffect *)effect { setRare(self, @"focusEffect", [effect copy] ?: NSNull.null); }
- (Env)parentFocusEnvironment { return _controller ?: (Env)_superview; }
- (id<UIFocusItemContainer>)focusItemContainer { return self; }
- (id<UICoordinateSpace>)coordinateSpace { return self; }
- (NSArray<Item> *)focusItemsInRect:(CGRect)rect {
  NSMutableArray *all = [NSMutableArray array];
  for (UIView *v in self.subviews) if (!v.clipsToBounds || CGRectIntersectsRect(v.frame, rect)) [all addObject:v];
  if (_apxLayoutState)
    for (UILayoutGuide *g in self.layoutGuides)
      if ([g isKindOfClass:UIFocusGuide.class] && CGRectIntersectsRect(g.layoutFrame, rect)) [all addObject:g];
  return all;
}
- (NSArray<Env> *)preferredFocusEnvironments {
  NSIndexPath *p = nil;
  UIView *cell = nil;
  if ([self isKindOfClass:UITableView.class]) {
    UITableView *t = (UITableView *)self;
    if ([t.delegate respondsToSelector:@selector(indexPathForPreferredFocusedViewInTableView:)]) p = [t.delegate indexPathForPreferredFocusedViewInTableView:t];
    cell = p ? [t cellForRowAtIndexPath:p] : nil;
  } else if ([self isKindOfClass:UICollectionView.class]) {
    UICollectionView *c = (UICollectionView *)self;
    if ([c.delegate respondsToSelector:@selector(indexPathForPreferredFocusedViewInCollectionView:)])
      p = [c.delegate indexPathForPreferredFocusedViewInCollectionView:c];
    cell = p ? [c cellForItemAtIndexPath:p] : nil;
  }
  return cell ? @[ cell ] : @[];
}
- (void)setNeedsFocusUpdate { [shared() _apxNeedsUpdate:self]; }
- (void)updateFocusIfNeeded { [shared() updateFocusIfNeeded]; }
- (BOOL)shouldUpdateFocusInContext:(UIFocusUpdateContext *)context { return YES; }
- (void)didUpdateFocusInContext:(UIFocusUpdateContext *)context withAnimationCoordinator:(UIFocusAnimationCoordinator *)coordinator {}
@end

@implementation UIViewController (UIFocus)
static const char GROUP, RESTORES;
- (NSString *)focusGroupIdentifier { return objc_getAssociatedObject(self, &GROUP); }
- (void)setFocusGroupIdentifier:(NSString *)group { objc_setAssociatedObject(self, &GROUP, group, OBJC_ASSOCIATION_COPY_NONATOMIC); }
- (BOOL)restoresFocusAfterTransition { return !objc_getAssociatedObject(self, &RESTORES); }
- (void)setRestoresFocusAfterTransition:(BOOL)restores {
  objc_setAssociatedObject(self, &RESTORES, restores ? nil : @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
- (Env)parentFocusEnvironment { return self.viewIfLoaded.superview ?: (Env)self.parentViewController; }
- (id<UIFocusItemContainer>)focusItemContainer { return self.viewIfLoaded; }
- (NSArray<Env> *)preferredFocusEnvironments { return self.viewIfLoaded ? @[ self.view ] : @[]; }
- (void)setNeedsFocusUpdate { [shared() _apxNeedsUpdate:self]; }
- (void)updateFocusIfNeeded { [shared() updateFocusIfNeeded]; }
- (BOOL)shouldUpdateFocusInContext:(UIFocusUpdateContext *)context { return YES; }
- (void)didUpdateFocusInContext:(UIFocusUpdateContext *)context withAnimationCoordinator:(UIFocusAnimationCoordinator *)coordinator {}
@end
@implementation UIPresentationController (UIFocus)
- (Env)parentFocusEnvironment { return self.presentingViewController; }
- (id<UIFocusItemContainer>)focusItemContainer { return self.presentedViewController.viewIfLoaded; }
- (NSArray<Env> *)preferredFocusEnvironments { return self.presentedViewController ? @[ self.presentedViewController ] : @[]; }
- (void)setNeedsFocusUpdate { [shared() _apxNeedsUpdate:self.presentedViewController]; }
- (void)updateFocusIfNeeded { [shared() updateFocusIfNeeded]; }
- (BOOL)shouldUpdateFocusInContext:(UIFocusUpdateContext *)context { return YES; }
- (void)didUpdateFocusInContext:(UIFocusUpdateContext *)context withAnimationCoordinator:(UIFocusAnimationCoordinator *)coordinator {}
@end

// ---- For the debugger's console ----
@interface ApxFocusText : NSObject <UIFocusDebuggerOutput> {
 @public
  NSString *_text;
}
@end
@implementation ApxFocusText
- (NSString *)description { return _text; }
- (NSString *)debugDescription { return _text; }
@end
@implementation UIFocusDebugger
static id said(NSString *text) {
  ApxFocusText *t = [ApxFocusText new];
  t->_text = text;
  return t;
}
+ (id)help { return said(@"status, checkFocusabilityForItem:, focusGroupsForEnvironment:, preferredFocusEnvironmentsForEnvironment:, simulateFocusUpdateRequestFromEnvironment:"); }
+ (id)status {
  UIFocusSystem *s = shared();
  return said(!s ? @"There is no focus system on an iPhone." : s.focusedItem ? [NSString stringWithFormat:@"The focus is on %@.", s.focusedItem] : @"Nothing has the focus.");
}
+ (id)checkFocusabilityForItem:(Item)item {
  UIView *v = viewOf(item);
  return said(!shared() ? @"There is no focus system on an iPhone." : !item.canBecomeFocused ? @"canBecomeFocused is NO." : !v.window ? @"It is in no window."
              : v.hidden || v.alpha < 0.01 ? @"It does not show." : @"It can have the focus.");
}
+ (id)focusGroupsForEnvironment:(Env)environment {
  NSMutableString *all = [NSMutableString string];
  for (ApxFocusSpot *s in spots(environment)) [all appendFormat:@"%@: %@\n", s->_group.length ? s->_group : @"(none)", s->_item];
  return said(all);
}
+ (id)preferredFocusEnvironmentsForEnvironment:(Env)environment { return said(environment.preferredFocusEnvironments.description); }
+ (id)simulateFocusUpdateRequestFromEnvironment:(Env)environment {
  Item to = resolve(environment);
  return said(to ? [NSString stringWithFormat:@"The focus would go to %@.", to] : @"There is nothing in it that can have the focus.");
}
@end
