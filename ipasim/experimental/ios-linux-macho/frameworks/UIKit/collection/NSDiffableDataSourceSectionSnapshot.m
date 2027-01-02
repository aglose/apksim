// The items of one section as a tree.
#import "Snapshot_Private.h"

@interface ApxOutlineNode : NSObject {
 @public
  id _item;
  __unsafe_unretained ApxOutlineNode *_parent;  // the snapshot's root for items at the top
  NSMutableArray<ApxOutlineNode *> *_children;
  BOOL _expanded;
}
@end
@implementation ApxOutlineNode
@end

static void fail(NSString *format, ...) {
  va_list args;
  va_start(args, format);
  [NSException raise:NSInternalInconsistencyException format:format arguments:args];
  va_end(args);
}

@implementation NSDiffableDataSourceSectionSnapshot {
  ApxOutlineNode *_root;
  NSMutableDictionary<id, ApxOutlineNode *> *_nodes;
}
- (instancetype)init {
  if ((self = [super init])) {
    _root = [[ApxOutlineNode alloc] init];
    _root->_children = [NSMutableArray array];
    _nodes = [NSMutableDictionary dictionary];
  }
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  NSDiffableDataSourceSectionSnapshot *s = [[[self class] alloc] init];
  [s _apxAdopt:_root under:s->_root at:0];
  return s;
}
// Copies what is below `from` to the children of `parent`; returns how many there are.
- (NSUInteger)_apxAdopt:(ApxOutlineNode *)from under:(ApxOutlineNode *)parent at:(NSUInteger)index {
  for (ApxOutlineNode *n in from->_children) {
    ApxOutlineNode *c = [self _apxNew:n->_item under:parent];
    c->_expanded = n->_expanded;
    [parent->_children insertObject:c atIndex:index++];
    [self _apxAdopt:n under:c at:0];
  }
  return from->_children.count;
}
- (ApxOutlineNode *)_apxNew:(id)item under:(ApxOutlineNode *)parent {
  if (_nodes[item]) fail(@"Supplied identifiers are not unique: %@ is already in the section snapshot", item);
  ApxOutlineNode *n = [[ApxOutlineNode alloc] init];
  n->_item = item, n->_parent = parent;
  n->_children = [NSMutableArray array];
  _nodes[item] = n;
  return n;
}
- (ApxOutlineNode *)_apxNode:(id)item {
  ApxOutlineNode *n = item ? _nodes[item] : nil;
  if (!n) fail(@"Invalid parameter not satisfying: item %@ is not in the section snapshot", item);
  return n;
}
static void collect(ApxOutlineNode *n, NSMutableArray *all, BOOL visible) {
  for (ApxOutlineNode *c in n->_children) {
    [all addObject:c->_item];
    if (!visible || c->_expanded) collect(c, all, visible);
  }
}
- (NSArray *)items {
  NSMutableArray *all = [NSMutableArray arrayWithCapacity:_nodes.count];
  collect(_root, all, NO);
  return all;
}
- (NSArray *)visibleItems {
  NSMutableArray *all = [NSMutableArray array];
  collect(_root, all, YES);
  return all;
}
- (NSArray *)rootItems {
  NSMutableArray *all = [NSMutableArray array];
  for (ApxOutlineNode *n in _root->_children) [all addObject:n->_item];
  return all;
}

- (void)_apxInsert:(NSArray *)items under:(ApxOutlineNode *)parent at:(NSUInteger)index {
  for (id item in items) [parent->_children insertObject:[self _apxNew:item under:parent] atIndex:index++];
}
- (void)appendItems:(NSArray *)items { [self _apxInsert:items under:_root at:_root->_children.count]; }
- (void)appendItems:(NSArray *)items intoParentItem:(id)parent {
  ApxOutlineNode *n = parent ? [self _apxNode:parent] : _root;
  [self _apxInsert:items under:n at:n->_children.count];
}
- (void)insertItems:(NSArray *)items beforeItem:(id)item {
  ApxOutlineNode *n = [self _apxNode:item];
  [self _apxInsert:items under:n->_parent at:[n->_parent->_children indexOfObjectIdenticalTo:n]];
}
- (void)insertItems:(NSArray *)items afterItem:(id)item {
  ApxOutlineNode *n = [self _apxNode:item];
  [self _apxInsert:items under:n->_parent at:[n->_parent->_children indexOfObjectIdenticalTo:n] + 1];
}
- (void)_apxForget:(ApxOutlineNode *)n {
  for (ApxOutlineNode *c in n->_children) {
    [self _apxForget:c];
    [_nodes removeObjectForKey:c->_item];
  }
  [n->_children removeAllObjects];
}
- (void)deleteItems:(NSArray *)items {
  for (id item in items) {
    ApxOutlineNode *n = _nodes[item];
    if (!n) continue;  // it went with its parent
    [self _apxForget:n];
    [n->_parent->_children removeObjectIdenticalTo:n];
    [_nodes removeObjectForKey:item];
  }
}
- (void)deleteAllItems { [self _apxForget:_root]; }
- (void)expandItems:(NSArray *)items {
  for (id item in items) [self _apxNode:item]->_expanded = YES;
}
- (void)collapseItems:(NSArray *)items {
  for (id item in items) [self _apxNode:item]->_expanded = NO;
}
- (void)replaceChildrenOfParentItem:(id)parent withSnapshot:(NSDiffableDataSourceSectionSnapshot *)snapshot {
  ApxOutlineNode *n = [self _apxNode:parent];
  [self _apxForget:n];
  [self _apxAdopt:snapshot->_root under:n at:0];
}
- (void)insertSnapshot:(NSDiffableDataSourceSectionSnapshot *)snapshot beforeItem:(id)item {
  ApxOutlineNode *n = [self _apxNode:item];
  [self _apxAdopt:snapshot->_root under:n->_parent at:[n->_parent->_children indexOfObjectIdenticalTo:n]];
}
- (id)insertSnapshot:(NSDiffableDataSourceSectionSnapshot *)snapshot afterItem:(id)item {
  ApxOutlineNode *n = [self _apxNode:item];
  NSUInteger at = [n->_parent->_children indexOfObjectIdenticalTo:n] + 1;
  NSUInteger count = [self _apxAdopt:snapshot->_root under:n->_parent at:at];
  return count ? n->_parent->_children[at + count - 1]->_item : item;
}

- (BOOL)isExpanded:(id)item { return [self _apxNode:item]->_expanded; }
- (BOOL)isVisible:(id)item {
  for (ApxOutlineNode *n = [self _apxNode:item]->_parent; n != _root; n = n->_parent)
    if (!n->_expanded) return NO;
  return YES;
}
- (BOOL)containsItem:(id)item { return item && _nodes[item]; }
- (NSInteger)levelOfItem:(id)item {
  NSInteger level = 0;
  for (ApxOutlineNode *n = [self _apxNode:item]->_parent; n != _root; n = n->_parent) level++;
  return level;
}
- (NSInteger)indexOfItem:(id)item {
  return [self containsItem:item] ? (NSInteger)[self.items indexOfObject:item] : NSNotFound;
}
- (id)parentOfChildItem:(id)item {
  ApxOutlineNode *n = [self _apxNode:item];
  return n->_parent == _root ? nil : n->_parent->_item;
}
- (NSDiffableDataSourceSectionSnapshot *)snapshotOfParentItem:(id)item {
  return [self snapshotOfParentItem:item includingParentItem:NO];
}
- (NSDiffableDataSourceSectionSnapshot *)snapshotOfParentItem:(id)item includingParentItem:(BOOL)including {
  ApxOutlineNode *n = [self _apxNode:item];
  NSDiffableDataSourceSectionSnapshot *s = [[NSDiffableDataSourceSectionSnapshot alloc] init];
  ApxOutlineNode *to = s->_root;
  if (including) {
    to = [s _apxNew:item under:s->_root];
    to->_expanded = n->_expanded;
    [s->_root->_children addObject:to];
  }
  [s _apxAdopt:n under:to at:0];
  return s;
}
static BOOL alike(ApxOutlineNode *a, ApxOutlineNode *b) {
  if (a->_children.count != b->_children.count) return NO;
  for (NSUInteger i = 0; i < a->_children.count; i++) {
    ApxOutlineNode *x = a->_children[i], *y = b->_children[i];
    if (x->_expanded != y->_expanded || ![x->_item isEqual:y->_item] || !alike(x, y)) return NO;
  }
  return YES;
}
- (BOOL)isEqual:(id)o {
  return [o isKindOfClass:[NSDiffableDataSourceSectionSnapshot class]] &&
         alike(_root, ((NSDiffableDataSourceSectionSnapshot *)o)->_root);
}
- (NSUInteger)hash { return _nodes.count; }
- (BOOL)_apxHasChildren:(id)item { return item && _nodes[item] && _nodes[item]->_children.count; }
- (NSString *)visualDescription {
  NSMutableString *s = [NSMutableString string];
  for (id item in self.items) {
    ApxOutlineNode *n = _nodes[item];
    for (NSInteger k = [self levelOfItem:item]; k > 0; k--) [s appendString:@"  "];
    [s appendFormat:@"%@ %@\n", n->_children.count ? n->_expanded ? @"-" : @"+" : @"*", item];
  }
  return s;
}
@end
