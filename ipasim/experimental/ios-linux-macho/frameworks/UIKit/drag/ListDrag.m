// Dragging the rows of a table and the items of a collection: both sides of the list's delegates, on the interactions of
// UIDragInteraction.m. While something is dragged, the list does not make room for it.
#import <UIKit/UIKit.h>
#import "Placeholders_Private.h"
#import <objc/runtime.h>
#include "apx.h"

@implementation UITableViewDropProposal
- (instancetype)initWithDropOperation:(UIDropOperation)operation intent:(UITableViewDropIntent)intent {
  if ((self = [super initWithDropOperation:operation])) _intent = intent;
  return self;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
@end
@implementation UICollectionViewDropProposal
- (instancetype)initWithDropOperation:(UIDropOperation)operation intent:(UICollectionViewDropIntent)intent {
  if ((self = [super initWithDropOperation:operation])) _intent = intent;
  return self;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
@end

@interface ApxListDropItem : NSObject <UITableViewDropItem, UICollectionViewDropItem>
@property (nonatomic, strong) UIDragItem *dragItem;
@property (nonatomic, strong) NSIndexPath *sourceIndexPath;
@property (nonatomic) CGSize previewSize;
@end
@implementation ApxListDropItem
@end

@interface ApxListAnimator : NSObject <UIDragAnimating>
@end
@implementation ApxListAnimator
- (void)addAnimations:(void (^)(void))animations { [UIView animateWithDuration:0.25 animations:animations]; }
- (void)addCompletion:(void (^)(UIViewAnimatingPosition))completion {
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 4), dispatch_get_main_queue(), ^{ completion(UIViewAnimatingPositionEnd); });
}
@end

// Of a placeholder that stands for a dropped item.
@interface ApxHolderContext : ApxListAnimator <UITableViewDropPlaceholderContext, UICollectionViewDropPlaceholderContext> {
 @public
  ApxHolder *_holder;
  ApxHolders *_holders;
}
@property (nonatomic, strong) UIDragItem *dragItem;
@end
@implementation ApxHolderContext
- (BOOL)commitInsertionWithDataSourceUpdates:(void(NS_NOESCAPE ^)(NSIndexPath *))updates { return [_holders commit:_holder updates:updates]; }
- (BOOL)deletePlaceholder { return [_holders remove:_holder]; }
- (void)setNeedsCellUpdate { [_holders dress:_holder]; }
@end

@interface ApxListDrag : NSObject <UIDragInteractionDelegate, UIDropInteractionDelegate, UITableViewDropCoordinator, UICollectionViewDropCoordinator>
@property (nonatomic, weak) UIScrollView *list;
@property (nonatomic, weak) id drag, drop;
@property (nonatomic, strong) UIDragInteraction *dragging;
@property (nonatomic, strong) UIDropInteraction *dropping;
@property (nonatomic, strong) NSMapTable<UIDragItem *, NSIndexPath *> *sources;  // while something of this list is dragged
@property (nonatomic, strong) ApxHolders *holders;
@property (nonatomic, strong) NSMapTable<UIDragItem *, UITargetedDragPreview * (^)(void)> *landings;  // where dropped items fly to
@property (nonatomic, strong) NSArray *items;
@property (nonatomic, strong) NSIndexPath *destinationIndexPath;
@property (nonatomic, strong) id proposal;
@property (nonatomic, strong) id<UIDropSession> session;
@end

@implementation ApxListDrag
- (UITableView *)table { return [_list isKindOfClass:UITableView.class] ? (UITableView *)_list : nil; }
- (UICollectionView *)collection { return [_list isKindOfClass:UICollectionView.class] ? (UICollectionView *)_list : nil; }
// The app's own paths: they do not count the placeholders of earlier drops.
- (NSIndexPath *)at:(CGPoint)point {
  NSIndexPath *path = self.table ? [self.table indexPathForRowAtPoint:point] : [self.collection indexPathForItemAtPoint:point];
  return _holders && path ? [_holders known:path] : path;
}
- (UIView *)cell:(NSIndexPath *)path {
  if (_holders && path) path = [_holders shown:path];
  return [self shownCell:path];
}
- (UIView *)shownCell:(NSIndexPath *)path { return !path ? nil : self.table ? [self.table cellForRowAtIndexPath:path] : [self.collection cellForItemAtIndexPath:path]; }
- (BOOL)enabled { return self.table ? self.table.dragInteractionEnabled : self.collection.dragInteractionEnabled; }

// ---- The drag ----
- (NSArray<UIDragItem *> *)dragInteraction:(UIDragInteraction *)interaction itemsForBeginningSession:(id<UIDragSession>)session {
  NSIndexPath *path = [self at:[session locationInView:_list]];
  if (!path || !self.enabled) return @[];
  NSArray *items = self.table ? [_drag tableView:self.table itemsForBeginningDragSession:session atIndexPath:path]
                              : [_drag collectionView:self.collection itemsForBeginningDragSession:session atIndexPath:path];
  _sources = [NSMapTable strongToStrongObjectsMapTable];
  for (UIDragItem *item in items) [_sources setObject:path forKey:item];
  return items;
}
- (UITargetedDragPreview *)dragInteraction:(UIDragInteraction *)interaction previewForLiftingItem:(UIDragItem *)item session:(id<UIDragSession>)session {
  NSIndexPath *path = [_sources objectForKey:item];
  UIView *cell = [self cell:path];
  UIDragPreviewParameters *parameters;
  if (self.table && [_drag respondsToSelector:@selector(tableView:dragPreviewParametersForRowAtIndexPath:)])
    parameters = [_drag tableView:self.table dragPreviewParametersForRowAtIndexPath:path];
  if (self.collection && [_drag respondsToSelector:@selector(collectionView:dragPreviewParametersForItemAtIndexPath:)])
    parameters = [_drag collectionView:self.collection dragPreviewParametersForItemAtIndexPath:path];
  return cell ? [[UITargetedDragPreview alloc] initWithView:cell parameters:parameters ?: [UIDragPreviewParameters new]] : nil;
}
- (void)dragInteraction:(UIDragInteraction *)interaction sessionWillBegin:(id<UIDragSession>)session {
  if (self.table && [_drag respondsToSelector:@selector(tableView:dragSessionWillBegin:)]) [_drag tableView:self.table dragSessionWillBegin:session];
  if (self.collection && [_drag respondsToSelector:@selector(collectionView:dragSessionWillBegin:)]) [_drag collectionView:self.collection dragSessionWillBegin:session];
}
- (void)dragInteraction:(UIDragInteraction *)interaction session:(id<UIDragSession>)session didEndWithOperation:(UIDropOperation)operation {
  _sources = nil;
  if (self.table && [_drag respondsToSelector:@selector(tableView:dragSessionDidEnd:)]) [_drag tableView:self.table dragSessionDidEnd:session];
  if (self.collection && [_drag respondsToSelector:@selector(collectionView:dragSessionDidEnd:)]) [_drag collectionView:self.collection dragSessionDidEnd:session];
}
- (BOOL)dragInteraction:(UIDragInteraction *)interaction sessionAllowsMoveOperation:(id<UIDragSession>)session {
  if (self.table && [_drag respondsToSelector:@selector(tableView:dragSessionAllowsMoveOperation:)]) return [_drag tableView:self.table dragSessionAllowsMoveOperation:session];
  if (self.collection && [_drag respondsToSelector:@selector(collectionView:dragSessionAllowsMoveOperation:)])
    return [_drag collectionView:self.collection dragSessionAllowsMoveOperation:session];
  return YES;
}
- (BOOL)dragInteraction:(UIDragInteraction *)interaction sessionIsRestrictedToDraggingApplication:(id<UIDragSession>)session {
  if (self.table && [_drag respondsToSelector:@selector(tableView:dragSessionIsRestrictedToDraggingApplication:)])
    return [_drag tableView:self.table dragSessionIsRestrictedToDraggingApplication:session];
  if (self.collection && [_drag respondsToSelector:@selector(collectionView:dragSessionIsRestrictedToDraggingApplication:)])
    return [_drag collectionView:self.collection dragSessionIsRestrictedToDraggingApplication:session];
  return NO;
}

// ---- The drop ----
// A table whose delegate only drags still moves its own rows, as documented, through its data source.
- (BOOL)movesItself:(id<UIDropSession>)session {
  UITableView *table = self.table;
  return !_drop && table && _sources.count == 1 && session.items.count == 1 &&
         [table.dataSource respondsToSelector:@selector(tableView:moveRowAtIndexPath:toIndexPath:)];
}
- (BOOL)dropInteraction:(UIDropInteraction *)interaction canHandleSession:(id<UIDropSession>)session {
  if (!_drop) return [self movesItself:session];
  if (self.table) return ![_drop respondsToSelector:@selector(tableView:canHandleDropSession:)] || [_drop tableView:self.table canHandleDropSession:session];
  return ![_drop respondsToSelector:@selector(collectionView:canHandleDropSession:)] || [_drop collectionView:self.collection canHandleDropSession:session];
}
- (void)dropInteraction:(UIDropInteraction *)interaction sessionDidEnter:(id<UIDropSession>)session {
  _session = session;
  if (self.table && [_drop respondsToSelector:@selector(tableView:dropSessionDidEnter:)]) [_drop tableView:self.table dropSessionDidEnter:session];
  if (self.collection && [_drop respondsToSelector:@selector(collectionView:dropSessionDidEnter:)]) [_drop collectionView:self.collection dropSessionDidEnter:session];
}
- (UIDropProposal *)dropInteraction:(UIDropInteraction *)interaction sessionDidUpdate:(id<UIDropSession>)session {
  NSIndexPath *path = [self at:[session locationInView:_list]];
  UIDropOperation usual = _sources && session.allowsMoveOperation ? UIDropOperationMove : UIDropOperationCopy;
  if (self.table)
    _proposal = [_drop respondsToSelector:@selector(tableView:dropSessionDidUpdate:withDestinationIndexPath:)]
                    ? [_drop tableView:self.table dropSessionDidUpdate:session withDestinationIndexPath:path]
                    : [[UITableViewDropProposal alloc] initWithDropOperation:usual intent:UITableViewDropIntentInsertAtDestinationIndexPath];
  else
    _proposal = [_drop respondsToSelector:@selector(collectionView:dropSessionDidUpdate:withDestinationIndexPath:)]
                    ? [_drop collectionView:self.collection dropSessionDidUpdate:session withDestinationIndexPath:path]
                    : [[UICollectionViewDropProposal alloc] initWithDropOperation:usual intent:UICollectionViewDropIntentInsertAtDestinationIndexPath];
  _destinationIndexPath = path;
  return _proposal;
}
- (void)dropInteraction:(UIDropInteraction *)interaction sessionDidExit:(id<UIDropSession>)session {
  if (self.table && [_drop respondsToSelector:@selector(tableView:dropSessionDidExit:)]) [_drop tableView:self.table dropSessionDidExit:session];
  if (self.collection && [_drop respondsToSelector:@selector(collectionView:dropSessionDidExit:)]) [_drop collectionView:self.collection dropSessionDidExit:session];
}
- (void)dropInteraction:(UIDropInteraction *)interaction sessionDidEnd:(id<UIDropSession>)session {
  _session = nil;
  _items = nil;
  _landings = nil;
  if (self.table && [_drop respondsToSelector:@selector(tableView:dropSessionDidEnd:)]) [_drop tableView:self.table dropSessionDidEnd:session];
  if (self.collection && [_drop respondsToSelector:@selector(collectionView:dropSessionDidEnd:)]) [_drop collectionView:self.collection dropSessionDidEnd:session];
}
- (void)dropInteraction:(UIDropInteraction *)interaction performDrop:(id<UIDropSession>)session {
  NSMutableArray *items = [NSMutableArray array];
  for (UIDragItem *item in session.items) {
    ApxListDropItem *drop = [ApxListDropItem new];
    drop.dragItem = item;
    drop.sourceIndexPath = [_sources objectForKey:item];
    if (drop.sourceIndexPath) drop.previewSize = [self cell:drop.sourceIndexPath].bounds.size;
    [items addObject:drop];
  }
  _items = items;
  UITableView *table = self.table;
  if ([self movesItself:session]) {
    NSIndexPath *from = [items.firstObject sourceIndexPath], *to = _destinationIndexPath;
    if (!to || [to isEqual:from]) return;
    if ([table.dataSource respondsToSelector:@selector(tableView:canMoveRowAtIndexPath:)] && ![table.dataSource tableView:table canMoveRowAtIndexPath:from]) return;
    [table.dataSource tableView:table moveRowAtIndexPath:from toIndexPath:to];
    [table moveRowAtIndexPath:from toIndexPath:to];
  } else if (table) [_drop tableView:table performDropWithCoordinator:self];
  else [_drop collectionView:self.collection performDropWithCoordinator:self];
}
// ---- Where the dropped items go ----
- (id<UIDragAnimating>)drop:(UIDragItem *)item to:(UITargetedDragPreview * (^)(void))landing {
  if (!_landings) _landings = [NSMapTable strongToStrongObjectsMapTable];
  [_landings setObject:[landing copy] forKey:item];
  return [ApxListAnimator new];
}
- (UITargetedDragPreview *)over:(UIView *)cell parameters:(UIDragPreviewParameters *)parameters {
  return cell.window ? [[UITargetedDragPreview alloc] initWithView:cell parameters:parameters ?: [UIDragPreviewParameters new]] : nil;
}
- (id<UIDragAnimating>)drop:(UIDragItem *)item toCell:(NSIndexPath *)path {
  __weak ApxListDrag *weak = self;
  return [self drop:item to:^{ return [weak over:[weak cell:path] parameters:nil]; }];
}
- (id<UIDragAnimating>)drop:(UIDragItem *)item intoCell:(NSIndexPath *)path rect:(CGRect)rect {
  __weak ApxListDrag *weak = self;
  return [self drop:item to:^UITargetedDragPreview *{
    UIView *cell = [weak cell:path];
    if (!cell.window) return nil;
    // As small as the rectangle it goes into.
    CGFloat k = MIN(rect.size.width / MAX(1, cell.bounds.size.width), rect.size.height / MAX(1, cell.bounds.size.height));
    UIDragPreviewTarget *target = [[UIDragPreviewTarget alloc] initWithContainer:cell center:CGPointMake(CGRectGetMidX(rect), CGRectGetMidY(rect))
                                                                       transform:CGAffineTransformMakeScale(k, k)];
    return [[UITargetedDragPreview alloc] initWithView:cell parameters:[UIDragPreviewParameters new] target:target];
  }];
}
- (id<UIDragAnimating>)dropItem:(UIDragItem *)item toRowAtIndexPath:(NSIndexPath *)path { return [self drop:item toCell:path]; }
- (id<UIDragAnimating>)dropItem:(UIDragItem *)item intoRowAtIndexPath:(NSIndexPath *)path rect:(CGRect)rect { return [self drop:item intoCell:path rect:rect]; }
- (id<UIDragAnimating>)dropItem:(UIDragItem *)item toItemAtIndexPath:(NSIndexPath *)path { return [self drop:item toCell:path]; }
- (id<UIDragAnimating>)dropItem:(UIDragItem *)item intoItemAtIndexPath:(NSIndexPath *)path rect:(CGRect)rect { return [self drop:item intoCell:path rect:rect]; }
- (id<UIDragAnimating>)dropItem:(UIDragItem *)item toTarget:(UIDragPreviewTarget *)target {
  return [self drop:item to:^{ return [[UITargetedDragPreview alloc] initWithView:target.container parameters:[UIDragPreviewParameters new] target:target]; }];
}
- (id)dropItem:(UIDragItem *)item toPlaceholder:(id)placeholder {
  ApxHolder *holder = [ApxHolder new];
  UIDragPreviewParameters * (^looks)(id);
  if (self.table) {
    UITableViewDropPlaceholder *p = placeholder;
    holder->_path = p->_apxPath, holder->_reuse = p->_apxReuse, holder->_height = p->_apxHeight, holder->_update = p.cellUpdateHandler;
    looks = p.previewParametersProvider;
  } else {
    UICollectionViewDropPlaceholder *p = placeholder;
    holder->_path = p->_apxPath, holder->_reuse = p->_apxReuse, holder->_update = p.cellUpdateHandler;
    looks = p.previewParametersProvider;
  }
  if (!holder->_path || !holder->_reuse) [NSException raise:NSInvalidArgumentException format:@"a placeholder needs an index path and a reuse identifier"];
  if (!_holders) _holders = [[ApxHolders alloc] initWithList:_list];
  [_holders add:holder];
  ApxHolderContext *context = [ApxHolderContext new];
  context.dragItem = item;
  context->_holder = holder;
  context->_holders = _holders;
  __weak ApxListDrag *weak = self;
  [self drop:item to:^{
    UIView *cell = [weak shownCell:holder->_path];
    return [weak over:cell parameters:cell && looks ? looks(cell) : nil];
  }];
  return context;
}
- (UITargetedDragPreview *)dropInteraction:(UIDropInteraction *)interaction previewForDroppingItem:(UIDragItem *)item withDefault:(UITargetedDragPreview *)usual {
  UITargetedDragPreview * (^landing)(void) = [_landings objectForKey:item];
  if (!landing) return usual;
  [_list layoutIfNeeded];
  return landing() ?: usual;
}
@end

static char dragKey;
static ApxListDrag *dragOf(UIScrollView *list, BOOL make) {
  ApxListDrag *d = objc_getAssociatedObject(list, &dragKey);
  if (d || !make) return d;
  d = [ApxListDrag new];
  d.list = list;
  objc_setAssociatedObject(list, &dragKey, d, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  return d;
}
static void setDrag(UIScrollView *list, id delegate) {
  ApxListDrag *d = dragOf(list, delegate != nil);
  d.drag = delegate;
  if (delegate && !d.dragging) [list addInteraction:d.dragging = [[UIDragInteraction alloc] initWithDelegate:d]];
  if (delegate && !d.dropping) [list addInteraction:d.dropping = [[UIDropInteraction alloc] initWithDelegate:d]];
  if (!delegate && d.dragging) {
    [list removeInteraction:d.dragging];
    d.dragging = nil;
  }
}
static void setDrop(UIScrollView *list, id delegate) {
  ApxListDrag *d = dragOf(list, delegate != nil);
  d.drop = delegate;
  if (delegate && !d.dropping) [list addInteraction:d.dropping = [[UIDropInteraction alloc] initWithDelegate:d]];
}
@implementation UITableView (UIDragAndDrop)
- (id<UITableViewDragDelegate>)dragDelegate { return dragOf(self, NO).drag; }
- (void)setDragDelegate:(id<UITableViewDragDelegate>)delegate { setDrag(self, delegate); }
- (id<UITableViewDropDelegate>)dropDelegate { return dragOf(self, NO).drop; }
- (void)setDropDelegate:(id<UITableViewDropDelegate>)delegate { setDrop(self, delegate); }
- (BOOL)hasActiveDrag { return dragOf(self, NO).sources.count > 0; }
- (BOOL)hasActiveDrop { return dragOf(self, NO).session != nil; }
@end
@implementation UICollectionView (UIDragAndDrop)
- (id<UICollectionViewDragDelegate>)dragDelegate { return dragOf(self, NO).drag; }
- (void)setDragDelegate:(id<UICollectionViewDragDelegate>)delegate { setDrag(self, delegate); }
- (id<UICollectionViewDropDelegate>)dropDelegate { return dragOf(self, NO).drop; }
- (void)setDropDelegate:(id<UICollectionViewDropDelegate>)delegate { setDrop(self, delegate); }
- (BOOL)hasActiveDrag { return dragOf(self, NO).sources.count > 0; }
- (BOOL)hasActiveDrop { return dragOf(self, NO).session != nil; }
@end
