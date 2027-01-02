// Compositional layouts. A section is solved into frames in its own coordinates, group after group, and again when the
// views in it turn out to have other sizes than were estimated; sections are then put one after the other.
#import "Compositional_Private.h"
#import "UIKitCore_Private.h"
#include <math.h>

#define SLACK 0.01  // thirds of a width do not add up to it exactly

// A supplementary view at an item or a group.
@interface ApxPlacedExtra : NSObject {
 @public
  NSCollectionLayoutSupplementaryItem *_item;
  NSIndexPath *_path;
  CGRect _frame, _host;  // _host: what it is anchored to
}
@end
@implementation ApxPlacedExtra
@end

@interface ApxSolvedSection : NSObject {
 @public
  NSCollectionLayoutSection *_section;
  NSInteger _index, _count;
  ApxNode _root;
  BOOL _dirty, _estimates;
  // What views asked for, by item; kept while the section is solved again
  CGSize *_asked;
  unsigned char
      *_known;  // bit 0: _asked is set; bits 1, 2: the width, the height is an estimate; bit 3: _frames has it
  // The solution: frames from the top left corner of the groups
  CGRect *_frames;
  NSInteger *_z;  // NULL unless a custom group has some
  int _groups, _groupRoom;
  struct ApxPlacedGroup {
    double start, end;
    NSInteger first;
  } *_group;
  double _long, _wide;  // along the groups and across
  NSMutableArray<ApxPlacedExtra *> *_extras;
  // Where it is. Axes as in ApxNode
  double _at[2], _size[2];         // all of it, from the start of its headers
  double _origin[2];               // of the groups
  double _before[2], _after[2];    // the room of the boundary items on each side
  double _inset[2][2];             // the section's own and that of the reference
  double _outer[2];                // the reference alone
  double _room[2];                 // what it was solved for
  ApxScrollArea *_area;
}
@end
@implementation ApxSolvedSection
- (void)dealloc {
  apx_free_node(&_root);
  free(_asked), free(_known), free(_frames), free(_z), free(_group);
}
@end

// ---- Solving ----

typedef struct {
  __unsafe_unretained ApxSolvedSection *to;
  __unsafe_unretained UITraitCollection *traits;
  NSInteger next;  // the item whose turn it is; beyond the count when a group has more room than there are items
  int group;
  BOOL dry;
} Solver;

static BOOL known(const Solver *s) { return s->next < s->to->_count && (s->to->_known[s->next] & 1); }
static double asked(const Solver *s, int axis) {
  CGSize z = s->to->_asked[s->next];
  return axis ? z.height : z.width;
}
static BOOL guessed(ApxDim d) { return d.type >= ApxEstimated; }
static double edges(const ApxNode *n, int axis) { return n->edge[axis][0].value + n->edge[axis][1].value; }

static void place_extras(Solver *s, const ApxNode *n, CGRect r, NSIndexPath *path);
static void place(Solver *s, const ApxNode *n, const double room[2], const double at[2], const double fixed[2],
                  double out[2]);

static void place_leaf(Solver *s, const ApxNode *n, const double room[2], const double at[2], const double fixed[2],
                       double out[2]) {
  unsigned char flags = 0;
  for (int a = 0; a < 2; a++) {
    if (guessed(n->size[a])) flags |= 2 << a;
    if (fixed[a] >= 0) out[a] = fixed[a];
    else if (guessed(n->size[a])) out[a] = known(s) ? asked(s, a) : n->size[a].value;
    else out[a] = apx_length(n->size[a], room);
  }
  if (!s->dry && s->next < s->to->_count) {
    CGRect r =
        CGRectMake(at[0] + n->inset[0][0], at[1] + n->inset[1][0], MAX(0, out[0] - n->inset[0][0] - n->inset[0][1]),
                   MAX(0, out[1] - n->inset[1][0] - n->inset[1][1]));
    s->to->_frames[s->next] = r;
    int has = s->to->_known[s->next] & 1;
    s->to->_known[s->next] = has | flags | (has || !flags ? 8 : 0);
    if (n->extras) place_extras(s, n, r, [NSIndexPath indexPathForItem:s->next inSection:s->to->_index]);
  }
  s->next++;
}

typedef struct {
  const ApxNode *node;
  NSInteger first;
  double size[2];
} Child;

static void place_group(Solver *s, const ApxNode *n, const double room[2], const double at[2], const double fixed[2],
                        double out[2]) {
  int m = n->axis, c = 1 - m;
  double own[2], in[2];
  BOOL open[2];  // the group is as long as its content
  for (int a = 0; a < 2; a++) {
    open[a] = guessed(n->size[a]) && fixed[a] < 0;
    own[a] = fixed[a] >= 0 ? fixed[a] : apx_length(n->size[a], room);
    in[a] = MAX(0, own[a] - n->inset[a][0] - n->inset[a][1]);
  }
  BOOL springs = n->between.flexible, late = NO;  // late: a child depends on the length across, which is not known yet
  for (int i = 0; i < n->childCount; i++) {
    const ApxNode *k = &n->children[i];
    if (k->edge[m][0].flexible || k->edge[m][1].flexible) springs = YES;
    if (k->size[c].type == ApxUniform || (open[c] && (int)k->size[c].type == c) || k->edge[c][0].flexible ||
        k->edge[c][1].flexible)
      late = YES;
  }
  springs = springs && !open[m];

  // How many children, and how long they are.
  NSInteger start = s->next;
  BOOL dry = s->dry;
  s->dry = YES;
  double each = n->equal ? MAX(0, (in[m] - (n->repeat - 1) * n->between.value) / n->repeat) : -1;
  double used = 0, guess = 0, widest = 0, zero[2] = {0, 0};
  int count = 0, space = 0, soft = 0;
  Child few[8], *list = few;
  space = 8;
  while (n->repeat ? count < n->repeat : count < 4096) {
    if (s->next >= s->to->_count && s->next > start && !springs) break;
    const ApxNode *k = &n->children[count % n->childCount];
    if (count == space) {
      Child *more = malloc(sizeof(Child) * space * 2);
      memcpy(more, list, sizeof(Child) * space);
      if (list != few) free(list);
      list = more;
      space *= 2;
    }
    Child *child = &list[count];
    child->node = k, child->first = s->next;
    double fix[2] = {-1, -1};
    fix[m] = each;
    place(s, k, in, zero, fix, child->size);
    if (guessed(k->size[m]) && !open[m] && child->size[m] > in[m]) child->size[m] = in[m];
    double gap = count ? n->between.value : 0, length = gap + edges(k, m) + child->size[m];
    double guessedLength = gap + edges(k, m) + (guessed(k->size[m]) ? k->size[m].value : child->size[m]);
    if (!n->repeat && count && (open[m] ? guess + guessedLength : used + length) > in[m] + SLACK) {
      s->next = child->first;
      break;
    }
    used += length, guess += guessedLength;
    soft += (count && n->between.flexible) + k->edge[m][0].flexible + k->edge[m][1].flexible;
    if (child->first < s->to->_count && !((int)k->size[c].type == c && open[c]))
      widest = MAX(widest, child->size[c] + edges(k, c));
    count++;
    if (!n->repeat && length < SLACK && count >= n->childCount) break;
  }
  NSInteger after = s->next;
  s->dry = dry;
  if (open[c]) own[c] = in[c] = widest > 0 ? widest : own[c];
  if (open[m]) own[m] = in[m] = used;
  out[m] = own[m], out[c] = own[c];
  if (dry) {
    if (list != few) free(list);
    return;
  }

  double spring = soft && !open[m] && in[m] > used ? (in[m] - used) / soft : 0;
  double p[2] = {at[0] + n->inset[0][0], at[1] + n->inset[1][0]};
  s->next = start;
  for (int i = 0; i < count; i++) {
    const ApxNode *k = list[i].node;
    if (i) p[m] += n->between.value + (n->between.flexible ? spring : 0);
    p[m] += k->edge[m][0].value + (k->edge[m][0].flexible ? spring : 0);
    double fix[2] = {-1, -1}, size[2] = {list[i].size[0], list[i].size[1]};
    if (each >= 0 || guessed(k->size[m])) fix[m] = size[m];
    if (late) {
      if (k->size[c].type == ApxUniform) fix[c] = size[c] = MAX(0, in[c] - edges(k, c));
      else if (open[c] && (int)k->size[c].type == c) size[c] = apx_length(k->size[c], in);
    }
    double q[2] = {p[0], p[1]}, left = MAX(0, in[c] - size[c] - edges(k, c));
    int both = k->edge[c][0].flexible + k->edge[c][1].flexible;
    q[c] += k->edge[c][0].value + (k->edge[c][0].flexible ? left / both : 0);
    s->next = list[i].first;
    if (s->next < s->to->_count) place(s, k, in, q, fix, size);
    p[m] += list[i].size[m] + k->edge[m][1].value + (k->edge[m][1].flexible ? spring : 0);
  }
  s->next = after;
  if (list != few) free(list);
  if (n->extras)
    place_extras(s, n, CGRectMake(at[0] + n->inset[0][0], at[1] + n->inset[1][0], in[0], in[1]),
                 [NSIndexPath indexPathForItem:s->group inSection:s->to->_index]);
}

static void place_custom(Solver *s, ApxNode *n, const double room[2], const double at[2], const double fixed[2],
                         double out[2]) {
  for (int a = 0; a < 2; a++) out[a] = fixed[a] >= 0 ? fixed[a] : apx_length(n->size[a], room);
  if (!n->custom) {
    NSDirectionalEdgeInsets i = {n->inset[1][0], n->inset[0][0], n->inset[1][1], n->inset[0][1]};
    NSArray<NSCollectionLayoutGroupCustomItem *> *items =
        n->provider([[ApxEnvironment alloc] initWithSize:CGSizeMake(out[0], out[1]) insets:i traits:s->traits]);
    n->customCount = (int)items.count;
    n->custom = calloc(MAX(1, n->customCount), sizeof(CGRect));
    n->customZ = calloc(MAX(1, n->customCount), sizeof(NSInteger));
    for (int k = 0; k < n->customCount; k++) n->custom[k] = items[k].frame, n->customZ[k] = items[k].zIndex;
  }
  for (int k = 0; k < n->customCount; k++, s->next++) {
    if (s->dry || s->next >= s->to->_count) continue;
    s->to->_frames[s->next] = CGRectOffset(n->custom[k], at[0] + n->inset[0][0], at[1] + n->inset[1][0]);
    s->to->_known[s->next] = 8;
    if (!n->customZ[k]) continue;
    if (!s->to->_z) s->to->_z = calloc(s->to->_count, sizeof(NSInteger));
    s->to->_z[s->next] = n->customZ[k];
  }
}
static void place(Solver *s, const ApxNode *n, const double room[2], const double at[2], const double fixed[2],
                  double out[2]) {
  if (n->kind == ApxLeaf) place_leaf(s, n, room, at, fixed, out);
  else if (n->kind == ApxGroup) place_group(s, n, room, at, fixed, out);
  else place_custom(s, (ApxNode *)n, room, at, fixed, out);
}

// Where an anchor is in a length: 0 at its start, 1 at its end.
static double anchored(NSDirectionalRectEdge edges, BOOL down) {
  BOOL start = (edges & (down ? NSDirectionalRectEdgeTop : NSDirectionalRectEdgeLeading)) != 0;
  BOOL end = (edges & (down ? NSDirectionalRectEdgeBottom : NSDirectionalRectEdgeTrailing)) != 0;
  return start == end ? 0.5 : end ? 1 : 0;
}
static CGRect at_anchor(NSCollectionLayoutSupplementaryItem *i, CGRect r, CGSize size) {
  NSCollectionLayoutAnchor *outer = i.containerAnchor, *inner = i.itemAnchor ?: outer;
  double x = r.origin.x + anchored(outer.edges, NO) * r.size.width - anchored(inner.edges, NO) * size.width;
  double y = r.origin.y + anchored(outer.edges, YES) * r.size.height - anchored(inner.edges, YES) * size.height;
  CGPoint o = outer.offset;
  if (outer.isFractionalOffset) o = CGPointMake(o.x * size.width, o.y * size.height);
  if (i.itemAnchor) {
    CGPoint q = inner.offset;
    if (inner.isFractionalOffset) q = CGPointMake(q.x * size.width, q.y * size.height);
    o = CGPointMake(o.x + q.x, o.y + q.y);
  }
  return CGRectMake(x + o.x, y + o.y, size.width, size.height);
}
static void place_extras(Solver *s, const ApxNode *n, CGRect r, NSIndexPath *path) {
  for (NSCollectionLayoutSupplementaryItem *i in n->extras) {
    double room[2] = {r.size.width, r.size.height};
    CGSize size = {apx_length(apx_dim(i.layoutSize.widthDimension), room),
                   apx_length(apx_dim(i.layoutSize.heightDimension), room)};
    ApxPlacedExtra *e = [[ApxPlacedExtra alloc] init];
    e->_item = i, e->_path = path, e->_host = r;
    e->_frame = at_anchor(i, r, size);
    if (!s->to->_extras) s->to->_extras = [NSMutableArray array];
    [s->to->_extras addObject:e];
  }
}
static BOOL has_guesses(const ApxNode *n) {
  if (guessed(n->size[0]) || guessed(n->size[1])) return YES;
  for (int i = 0; i < n->childCount; i++)
    if (has_guesses(&n->children[i])) return YES;
  return NO;
}
static BOOL has_extras(const ApxNode *n) {
  if (n->extras || n->kind == ApxCustom) return YES;
  for (int i = 0; i < n->childCount; i++)
    if (has_extras(&n->children[i])) return YES;
  return NO;
}

// `along` is the axis on which groups follow each other.
static void solve(ApxSolvedSection *t, const double room[2], int along, UITraitCollection *traits) {
  int across = 1 - along;
  ApxNode *n = &t->_root;
  Solver s = {.to = t, .traits = traits};
  double p = 0, none[2] = {-1, -1}, gap = t->_section.interGroupSpacing;
  BOOL alike = !t->_estimates && !has_extras(n);
  t->_extras = nil;
  t->_groups = 0;
  t->_wide = 0;
  while (s.next < t->_count) {
    NSInteger first = s.next;
    if (t->_groups == t->_groupRoom) {
      t->_groupRoom = MAX(16, t->_groupRoom * 2);
      t->_group = realloc(t->_group, sizeof(*t->_group) * t->_groupRoom);
    }
    if (t->_groups) p += gap;
    struct ApxPlacedGroup *g = &t->_group[t->_groups];
    if (alike && t->_groups == 1 && t->_group[0].start == 0) {
      // Every further group is the first one again.
      NSInteger per = first;
      double step = p;
      int all = (int)((t->_count + per - 1) / per);
      if (all > t->_groupRoom) t->_group = realloc(t->_group, sizeof(*t->_group) * (t->_groupRoom = all));
      double length = t->_group[0].end;
      for (int i = 1; i < all; i++) t->_group[i] = (struct ApxPlacedGroup){i * step, i * step + length, i * per};
      for (NSInteger i = per; i < t->_count; i++) {
        CGRect r = t->_frames[i % per];
        if (along) r.origin.y += i / per * step;
        else r.origin.x += i / per * step;
        t->_frames[i] = r;
        t->_known[i] = t->_known[i % per];
      }
      t->_groups = all;
      p = (all - 1) * step + length;
      break;
    }
    double at[2] = {0, 0}, size[2];
    at[along] = p + n->edge[along][0].value;
    at[across] = n->edge[across][0].value;
    if (n->edge[across][0].flexible) {
      Solver look = s;
      look.dry = YES;
      place(&look, n, room, at, none, size);
      double left = MAX(0, room[across] - size[across] - edges(n, across));
      at[across] += left / (1 + n->edge[across][1].flexible);
    }
    s.group = t->_groups;
    place(&s, n, room, at, none, size);
    if (s.next == first)
      [NSException raise:NSInternalInconsistencyException
                  format:@"the group of section %ld has no items", (long)t->_index];
    *g = (struct ApxPlacedGroup){at[along], at[along] + size[along], first};
    p = g->end + n->edge[along][1].value;
    t->_wide = MAX(t->_wide, size[across] + edges(n, across));
    t->_groups++;
  }
  t->_long = p;
}

// ---- The layout ----

// An item for a section's handler. What it changes is what will be shown.
@interface ApxVisibleItem : NSObject <NSCollectionLayoutVisibleItem> {
 @public
  UICollectionViewLayoutAttributes *_a;
  CGPoint _shift;  // from the collection view's coordinates to those of the section's scroll view
}
@end
@implementation ApxVisibleItem
- (CGFloat)alpha { return _a.alpha; }
- (void)setAlpha:(CGFloat)v { _a.alpha = v; }
- (NSInteger)zIndex { return _a.zIndex; }
- (void)setZIndex:(NSInteger)v { _a.zIndex = v; }
- (BOOL)isHidden { return _a.hidden; }
- (void)setHidden:(BOOL)v { _a.hidden = v; }
- (CGPoint)center { return CGPointMake(_a.center.x + _shift.x, _a.center.y + _shift.y); }
- (void)setCenter:(CGPoint)c { _a.center = CGPointMake(c.x - _shift.x, c.y - _shift.y); }
- (CGAffineTransform)transform { return _a.transform; }
- (void)setTransform:(CGAffineTransform)t { _a.transform = t; }
- (CATransform3D)transform3D { return _a.transform3D; }
- (void)setTransform3D:(CATransform3D)t { _a.transform3D = t; }
- (NSString *)name { return _a.representedElementKind ?: @""; }
- (NSIndexPath *)indexPath { return _a.indexPath; }
- (CGRect)frame { return CGRectOffset(_a.frame, _shift.x, _shift.y); }
- (CGRect)bounds { return _a.bounds; }
- (UICollectionElementCategory)representedElementCategory { return _a.representedElementCategory; }
- (NSString *)representedElementKind { return _a.representedElementKind; }
@end

static CGRect rect(const double at[2], const double size[2]) { return CGRectMake(at[0], at[1], size[0], size[1]); }

@implementation UICollectionViewCompositionalLayout {
  UICollectionViewCompositionalLayoutSectionProvider _provider;
  NSCollectionLayoutSection *_only;
  NSMutableArray<ApxSolvedSection *> *_sections;
  ApxListUpdates *_changes;           // since _sections were made
  BOOL _ask, _pins, _handled;  // _ask: the sections are to be asked for again; _pins: a boundary item stays in sight
  BOOL _forget;                // what views asked for is about other data
  CGSize _container;           // what it was solved for
  double _total[2], _head[2], _tail[2];
}
- (instancetype)initWithSection:(NSCollectionLayoutSection *)section {
  return [self initWithSection:section configuration:nil];
}
- (instancetype)initWithSection:(NSCollectionLayoutSection *)section
                  configuration:(UICollectionViewCompositionalLayoutConfiguration *)configuration {
  if ((self = [super init])) {
    _only = section;
    _configuration = [configuration copy] ?: [[UICollectionViewCompositionalLayoutConfiguration alloc] init];
    _ask = YES;
  }
  return self;
}
- (instancetype)initWithSectionProvider:(UICollectionViewCompositionalLayoutSectionProvider)provider {
  return [self initWithSectionProvider:provider configuration:nil];
}
- (instancetype)initWithSectionProvider:(UICollectionViewCompositionalLayoutSectionProvider)provider
                          configuration:(UICollectionViewCompositionalLayoutConfiguration *)configuration {
  if ((self = [self initWithSection:nil configuration:configuration])) _provider = [provider copy];
  return self;
}
- (void)setConfiguration:(UICollectionViewCompositionalLayoutConfiguration *)configuration {
  _configuration = [configuration copy];
  [self invalidateLayout];
}
- (BOOL)flipsHorizontallyInOppositeLayoutDirection { return YES; }

// ---- What makes it solve again ----

- (void)invalidateLayoutWithContext:(UICollectionViewLayoutInvalidationContext *)c {
  if (c->_everything || c->_counts) _ask = YES;
  else if (!c->_light) {
    // Named elements: their sizes are asked for again.
    for (NSIndexPath *p in c->_items) {
      if (p.section >= (NSInteger)_sections.count) continue;
      ApxSolvedSection *t = _sections[p.section];
      if (p.item < t->_count) t->_known[p.item] &= ~1, t->_dirty = YES;
    }
  }
  [super invalidateLayoutWithContext:c];
}
- (BOOL)shouldInvalidateLayoutForBoundsChange:(CGRect)b {
  CGRect now = self.collectionView.bounds;
  return !CGSizeEqualToSize(now.size, b.size) || _pins || _handled;
}
- (UICollectionViewLayoutInvalidationContext *)invalidationContextForBoundsChange:(CGRect)b {
  UICollectionViewLayoutInvalidationContext *c = [super invalidationContextForBoundsChange:b];
  if (CGSizeEqualToSize(self.collectionView.bounds.size, b.size)) c->_light = YES;
  else c->_everything = YES;
  return c;
}
- (void)_apxInsetsChanged { [self invalidateLayout]; }
- (void)_apxAttached {
  _ask = YES;
  _sections = nil;
}
- (BOOL)_apxAsksViews:(UICollectionViewLayoutAttributes *)a { return a->_fitsWidth || a->_fitsHeight; }
- (BOOL)shouldInvalidateLayoutForPreferredLayoutAttributes:(UICollectionViewLayoutAttributes *)preferred
                                    withOriginalAttributes:(UICollectionViewLayoutAttributes *)original {
  return (original->_fitsWidth && fabs(preferred.size.width - original.size.width) > SLACK) ||
         (original->_fitsHeight && fabs(preferred.size.height - original.size.height) > SLACK);
}
- (UICollectionViewLayoutInvalidationContext *)
    invalidationContextForPreferredLayoutAttributes:(UICollectionViewLayoutAttributes *)preferred
                             withOriginalAttributes:(UICollectionViewLayoutAttributes *)original {
  NSIndexPath *p = original->_indexPath;
  if (original->_category == UICollectionElementCategoryCell) {
    ApxSolvedSection *t = p.section < (NSInteger)_sections.count ? _sections[p.section] : nil;
    if (t && p.item < t->_count) {
      t->_asked[p.item] = preferred.size;
      t->_known[p.item] |= 1;
      t->_dirty = YES;
    }
  } else {
    [self _apxRemember:preferred];
  }
  UICollectionViewLayoutInvalidationContext *c =
      [super invalidationContextForPreferredLayoutAttributes:preferred withOriginalAttributes:original];
  c->_light = YES;
  return c;
}
- (void)_apxDataChanged:(ApxListUpdates *)u {
  [super _apxDataChanged:u];
  _ask = YES;
  // Only one update at a time can be followed; two before a pass count as new data.
  if (!u || _changes) _forget = YES;
  _changes = u;
}

// ---- Solving ----

- (ApxEnvironment *)_apxEnvironment:(NSDirectionalEdgeInsets)insets {
  return [[ApxEnvironment alloc] initWithSize:_container insets:insets traits:self.collectionView.traitCollection];
}
// The insets across the direction of scrolling that a reference stands for.
- (NSDirectionalEdgeInsets)_apxInsetsOf:(UIContentInsetsReference)reference {
  UICollectionView *v = self.collectionView;
  if (reference == UIContentInsetsReferenceAutomatic) reference = _configuration.contentInsetsReference;
  if (reference == UIContentInsetsReferenceAutomatic) reference = UIContentInsetsReferenceSafeArea;
  UIEdgeInsets i = UIEdgeInsetsZero;
  if (reference == UIContentInsetsReferenceSafeArea) i = v.safeAreaInsets;
  else if (reference == UIContentInsetsReferenceLayoutMargins) i = v.layoutMargins;
  else if (reference == UIContentInsetsReferenceReadableContent) {
    CGRect r = v.readableContentGuide.layoutFrame, b = v.bounds;
    i = UIEdgeInsetsMake(0, r.origin.x - b.origin.x, 0, CGRectGetMaxX(b) - CGRectGetMaxX(r));
  }
  UIEdgeInsets had = v.adjustedContentInset;
  if (reference == UIContentInsetsReferenceSafeArea) {
    i.left = MAX(0, i.left - had.left), i.right = MAX(0, i.right - had.right);
    i.top = MAX(0, i.top - had.top), i.bottom = MAX(0, i.bottom - had.bottom);
  }
  BOOL rtl = apx_right_to_left(v), down = _configuration.scrollDirection == UICollectionViewScrollDirectionVertical;
  return down ? NSDirectionalEdgeInsetsMake(0, rtl ? i.right : i.left, 0, rtl ? i.left : i.right)
              : NSDirectionalEdgeInsetsMake(i.top, 0, i.bottom, 0);
}
- (void)_apxAsk {
  UICollectionView *v = self.collectionView;
  NSInteger count = v.numberOfSections;
  NSArray<ApxSolvedSection *> *old = _sections;
  ApxListUpdates *changes = _forget ? nil : _changes;
  BOOL forget = _forget;
  _changes = nil, _forget = NO;
  _sections = [NSMutableArray arrayWithCapacity:count];
  ApxEnvironment *e = [self _apxEnvironment:[self _apxInsetsOf:UIContentInsetsReferenceAutomatic]];
  for (NSInteger i = 0; i < count; i++) {
    NSCollectionLayoutSection *section = _provider ? _provider(i, e) : _only;
    if (!section)
      [NSException raise:NSInternalInconsistencyException
                  format:@"Invalid section definition. Please specify a valid section definition when content is to be "
                         @"rendered for a section. This is a client error."];
    ApxSolvedSection *t = [[ApxSolvedSection alloc] init];
    t->_section = section, t->_index = i;
    t->_count = [v numberOfItemsInSection:i];
    [section->_group _apxCompile:&t->_root];
    t->_estimates = has_guesses(&t->_root);
    t->_dirty = YES;
    t->_frames = calloc(MAX(1, t->_count), sizeof(CGRect));
    t->_asked = calloc(MAX(1, t->_count), sizeof(CGSize));
    t->_known = calloc(MAX(1, t->_count), 1);
    [_sections addObject:t];
  }
  // Sizes that views asked for, and how far sections were scrolled, go along with their items.
  for (ApxSolvedSection *o in old) {
    NSInteger s = changes ? [changes sectionAfter:o->_index] : o->_index;
    ApxSolvedSection *t = s != NSNotFound && s < count ? _sections[s] : nil;
    if (t && o->_area) {
      t->_area = [[ApxScrollArea alloc] init];
      t->_area->_offset = o->_area->_offset;
    }
    if (forget || !o->_estimates || (changes && [changes reloadsSection:o->_index])) continue;
    if (!changes) {
      NSInteger n = t ? MIN(t->_count, o->_count) : 0;
      if (!n || !t->_estimates) continue;
      memcpy(t->_asked, o->_asked, n * sizeof(CGSize));
      for (NSInteger i = 0; i < n; i++) t->_known[i] = o->_known[i] & 1;
      continue;
    }
    for (NSInteger i = 0; i < o->_count; i++) {
      if (!(o->_known[i] & 1)) continue;
      NSIndexPath *p = [NSIndexPath indexPathForItem:i inSection:o->_index];
      if ([changes reloads:p]) continue;
      p = [changes pathAfter:p];
      if (!p || p.section >= count) continue;
      ApxSolvedSection *to = _sections[p.section];
      if (p.item >= to->_count) continue;
      to->_asked[p.item] = o->_asked[i], to->_known[p.item] = 1;
    }
  }
}
// The size of a boundary item in a room, measured or as it says.
- (CGSize)_apxSizeOf:(NSCollectionLayoutBoundarySupplementaryItem *)b
                path:(NSIndexPath *)path
                room:(const double *)room {
  ApxDim w = apx_dim(b.layoutSize.widthDimension), h = apx_dim(b.layoutSize.heightDimension);
  CGSize s = CGSizeMake(apx_length(w, room), apx_length(h, room));
  if (!guessed(w) && !guessed(h)) return s;
  NSValue *was =
      _measured[[ApxElementKey kind:b.elementKind path:path category:UICollectionElementCategorySupplementaryView]];
  if (!was) return s;
  if (guessed(w)) s.width = was.CGSizeValue.width;
  if (guessed(h)) s.height = was.CGSizeValue.height;
  return s;
}
// Which side a boundary item is on: the axis and 0 before, 1 after. Corners count as above and below in a layout that
// scrolls down, and as beside in the other.
static int side(NSRectAlignment a, int scroll, int *end) {
  BOOL top = a == NSRectAlignmentTop || a == NSRectAlignmentTopLeading || a == NSRectAlignmentTopTrailing;
  BOOL bottom = a == NSRectAlignmentBottom || a == NSRectAlignmentBottomLeading || a == NSRectAlignmentBottomTrailing;
  BOOL leading = a == NSRectAlignmentLeading || a == NSRectAlignmentTopLeading || a == NSRectAlignmentBottomLeading;
  BOOL trailing = a == NSRectAlignmentTrailing || a == NSRectAlignmentTopTrailing || a == NSRectAlignmentBottomTrailing;
  int axis = (top || bottom) && (scroll || !(leading || trailing)) ? 1 : 0;
  *end = axis ? bottom : trailing;
  return axis;
}
static void extend(double before[2], double after[2], NSRectAlignment alignment, CGSize size, CGPoint offset,
                   int scroll) {
  int end, axis = side(alignment, scroll, &end);
  double length = axis ? size.height : size.width, by = axis ? offset.y : offset.x;
  double *to = end ? &after[axis] : &before[axis];
  *to = MAX(*to, MAX(0, length + (end ? by : -by)));
}
- (void)prepareLayout {
  [super prepareLayout];
  UICollectionView *v = self.collectionView;
  if (!v) return;
  CGSize inside = UIEdgeInsetsInsetRect(v.bounds, v.adjustedContentInset).size;
  inside = CGSizeMake(MAX(0, inside.width), MAX(0, inside.height));
  BOOL resized = !CGSizeEqualToSize(inside, _container), asked = _ask || resized || !_sections;
  _container = inside;
  int S = _configuration.scrollDirection == UICollectionViewScrollDirectionVertical, X = 1 - S;
  // What is at the top stays there when what is above it gets its real size.
  CGPoint anchor = v.bounds.origin;
  NSIndexPath *held = asked ? nil : [self _apxHeldAt:S ? anchor.y : anchor.x length:S ? inside.height : inside.width];
  double heldAt = held ? [self _apxStartOf:held] : 0;
  if (asked) [self _apxAsk];
  _ask = _pins = _handled = NO;

  double whole[2] = {inside.width, inside.height}, p = 0;
  _head[0] = _head[1] = _tail[0] = _tail[1] = 0;
  for (NSCollectionLayoutBoundarySupplementaryItem *b in _configuration.boundarySupplementaryItems) {
    if (b.extendsBoundary)
      extend(_head, _tail, b.alignment, [self _apxSizeOf:b path:[self _apxGlobalPath:b] room:whole], b.offset, S);
    _pins |= b.pinToVisibleBounds;
  }
  p = _head[S];
  UITraitCollection *traits = v.traitCollection;
  BOOL swipes = NO;
  for (ApxSolvedSection *t in _sections) {
    if (t->_index) p += _configuration.interSectionSpacing;
    NSCollectionLayoutSection *c = t->_section;
    if (S && c->_list) {
      p += [c->_list _apxSpaceAbove:t->_index];
      swipes |= [c->_list _apxSwipes];
      if (!t->_index) [v _apxSuggestBackground:c->_list.backgroundColor];
    }
    NSDirectionalEdgeInsets own = c.contentInsets, outer = [self _apxInsetsOf:c.contentInsetsReference];
    t->_outer[0] = outer.leading, t->_outer[1] = outer.trailing;
    if (!S) t->_outer[0] = outer.top, t->_outer[1] = outer.bottom;
    t->_inset[0][0] = own.leading + outer.leading, t->_inset[0][1] = own.trailing + outer.trailing;
    t->_inset[1][0] = own.top + outer.top, t->_inset[1][1] = own.bottom + outer.bottom;
    t->_before[0] = t->_before[1] = t->_after[0] = t->_after[1] = 0;
    double room[2] = {MAX(0, whole[0] - t->_inset[0][0] - t->_inset[0][1]),
                      MAX(0, whole[1] - t->_inset[1][0] - t->_inset[1][1])};
    double beside[2] = {room[0], room[1]};
    if (!c.supplementariesFollowContentInsets) beside[X] = MAX(0, whole[X] - t->_outer[0] - t->_outer[1]);
    NSIndexPath *zero = [NSIndexPath indexPathForItem:0 inSection:t->_index];
    for (NSCollectionLayoutBoundarySupplementaryItem *b in c.boundarySupplementaryItems) {
      if (b.extendsBoundary)
        extend(t->_before, t->_after, b.alignment, [self _apxSizeOf:b path:zero room:beside], b.offset, S);
      _pins |= b.pinToVisibleBounds;
    }
    room[X] = MAX(0, room[X] - t->_before[X] - t->_after[X]);
    BOOL sideways = c.orthogonalScrollingBehavior != UICollectionLayoutSectionOrthogonalScrollingBehaviorNone;
    if (c.visibleItemsInvalidationHandler && !sideways) _handled = YES;
    int along = sideways ? X : S;
    if (t->_dirty || room[0] != t->_room[0] || room[1] != t->_room[1]) {
      memcpy(t->_room, room, sizeof(room));
      solve(t, room, along, traits);
      t->_dirty = NO;
    }
    double deep = sideways ? t->_wide : t->_long;
    t->_at[S] = p, t->_at[X] = 0;
    t->_origin[S] = p + t->_before[S] + t->_inset[S][0];
    t->_origin[X] = t->_inset[X][0] + t->_before[X];
    t->_size[S] = t->_before[S] + t->_inset[S][0] + deep + t->_inset[S][1] + t->_after[S];
    t->_size[X] = whole[X];
    p += t->_size[S];
    if (sideways) [self _apxMakeArea:t deep:deep scroll:S];
    else t->_area = nil;
  }
  [v _apxSwipesNeeded:swipes];
  _total[S] = p + _tail[S];
  _total[X] = whole[X];
  if (held && !_ask) {
    double moved = [self _apxStartOf:held] - heldAt;
    if (fabs(moved) > SLACK) _shift = S ? CGPointMake(0, moved) : CGPointMake(moved, 0);
  }
}
- (void)_apxMakeArea:(ApxSolvedSection *)t deep:(double)deep scroll:(int)S {
  int X = 1 - S;
  NSCollectionLayoutSection *c = t->_section;
  ApxScrollArea *a = t->_area ?: [[ApxScrollArea alloc] init];
  double at[2], size[2], content[2];
  at[X] = 0, at[S] = t->_origin[S];
  size[X] = t->_size[X], size[S] = deep;
  a->_paging = (int)c.orthogonalScrollingBehavior;
  BOOL centred = a->_paging == UICollectionLayoutSectionOrthogonalScrollingBehaviorGroupPagingCentered;
  content[X] = t->_origin[X] + t->_long + t->_after[X] + t->_inset[X][1], content[S] = deep;
  if (centred && t->_groups) {  // the first and the last group as well
    struct ApxPlacedGroup g = t->_group[0], end = t->_group[t->_groups - 1];
    double more = MAX(0, (size[X] - g.start - g.end) / 2 - t->_origin[X]);
    t->_origin[X] += more;
    content[X] = MAX(content[X] + more, t->_origin[X] + (end.start + end.end + size[X]) / 2);
  }
  a->_frame = rect(at, size);
  a->_content = CGSizeMake(content[0], content[1]);
  a->_down = X == 1;
  a->_rate = c.orthogonalScrollingProperties.decelerationRate;
  int bounce = (int)c.orthogonalScrollingProperties.bounce;
  a->_bounces = bounce != UICollectionLayoutSectionOrthogonalScrollingBounceNever;
  a->_always = bounce == UICollectionLayoutSectionOrthogonalScrollingBounceAlways;
  double last = MAX(0, content[X] - size[X]);
  NSMutableArray *stops = [NSMutableArray arrayWithCapacity:t->_groups];
  for (int i = 0; i < t->_groups; i++) {
    struct ApxPlacedGroup g = t->_group[i];
    double s = centred ? t->_origin[X] + (g.start + g.end) / 2 - size[X] / 2 : g.start;
    [stops addObject:@(MIN(MAX(0, s), last))];
  }
  a->_stops = stops;
  a->_offset.x = MIN(MAX(0, a->_offset.x), S ? last : 0);
  a->_offset.y = MIN(MAX(0, a->_offset.y), S ? 0 : last);
  t->_area = a;
}
- (CGSize)collectionViewContentSize { return CGSizeMake(_total[0], _total[1]); }
- (UICollectionLayoutListConfiguration *)_apxListOf:(NSInteger)section {
  return section >= 0 && section < (NSInteger)_sections.count ? _sections[section]->_section->_list : nil;
}

// ---- Attributes ----

- (int)_apxScroll { return _configuration.scrollDirection == UICollectionViewScrollDirectionVertical; }
// Of a boundary item of the whole layout. One index alone would be right, but -section raises for such a path, and apps
// ask for it; so that is only for a kind that the first section has as well.
- (NSIndexPath *)_apxGlobalPath:(NSCollectionLayoutBoundarySupplementaryItem *)b {
  ApxSolvedSection *first = _sections.firstObject;
  if (!first) return [NSIndexPath indexPathForItem:0 inSection:0];
  for (NSCollectionLayoutBoundarySupplementaryItem *o in first->_section.boundarySupplementaryItems)
    if ([o.elementKind isEqualToString:b.elementKind]) return [NSIndexPath indexPathWithIndex:0];
  return [NSIndexPath indexPathForItem:0 inSection:0];
}
- (double)_apxStartOf:(NSIndexPath *)p {
  if (p.section >= (NSInteger)_sections.count) return 0;
  ApxSolvedSection *t = _sections[p.section];
  int S = [self _apxScroll];
  if (p.item >= t->_count) return t->_at[S];
  return t->_origin[S] + (S ? t->_frames[p.item].origin.y : t->_frames[p.item].origin.x);
}
static int group_at(ApxSolvedSection *t, double at) {  // the first that ends after `at`
  int low = 0, high = t->_groups;
  while (low < high) {
    int mid = (low + high) / 2;
    if (t->_group[mid].end <= at) low = mid + 1;
    else high = mid;
  }
  return low;
}
// What keeps its place while others get their sizes: the first in sight whose size is not a guess, or else the first.
- (NSIndexPath *)_apxHeldAt:(double)at length:(double)length {
  int S = [self _apxScroll];
  if (at <= 0) return nil;
  NSIndexPath *first = nil;
  for (ApxSolvedSection *t in _sections) {
    if (t->_at[S] + t->_size[S] <= at || !t->_count) continue;
    if (t->_at[S] >= at + length) break;
    if (t->_area) {
      if (!first && t->_origin[S] >= at) first = [NSIndexPath indexPathForItem:0 inSection:t->_index];
      continue;
    }
    for (int g = group_at(t, at - t->_origin[S]); g < t->_groups; g++) {
      double start = t->_origin[S] + t->_group[g].start;
      if (start < at - SLACK) continue;
      if (start >= at + length) break;
      NSInteger i = t->_group[g].first;
      BOOL sure = (t->_known[i] & 8) != 0;
      if (sure || !first) first = [NSIndexPath indexPathForItem:i inSection:t->_index];
      if (sure) return first;
    }
  }
  return first;
}
- (UICollectionViewLayoutAttributes *)_apxItem:(NSInteger)i of:(ApxSolvedSection *)t {
  UICollectionViewLayoutAttributes *a = [[[self class] layoutAttributesClass]
      layoutAttributesForCellWithIndexPath:[NSIndexPath indexPathForItem:i inSection:t->_index]];
  CGRect r = t->_frames[i];
  r.origin.x += t->_origin[0], r.origin.y += t->_origin[1];
  if (t->_area) {
    r.origin.x -= t->_area->_offset.x, r.origin.y -= t->_area->_offset.y;
    a->_area = t->_index;
  }
  a.frame = r;
  a->_fitsWidth = (t->_known[i] & 2) != 0, a->_fitsHeight = (t->_known[i] & 4) != 0;
  if (t->_z) a->_zIndex = t->_z[i];
  if (t->_section->_list) [t->_section->_list _apxDress:a item:i of:t->_count section:t->_index];
  return a;
}
- (UICollectionViewLayoutAttributes *)_apxExtra:(ApxPlacedExtra *)e of:(ApxSolvedSection *)t {
  UICollectionViewLayoutAttributes *a =
      [[[self class] layoutAttributesClass] layoutAttributesForSupplementaryViewOfKind:e->_item.elementKind
                                                                         withIndexPath:e->_path];
  CGRect r = e->_frame;
  a->_fitsWidth = guessed(apx_dim(e->_item.layoutSize.widthDimension));
  a->_fitsHeight = guessed(apx_dim(e->_item.layoutSize.heightDimension));
  NSValue *was = a->_fitsWidth || a->_fitsHeight ? _measured[[a _apxKey]] : nil;
  if (was) {
    CGSize z = was.CGSizeValue;
    r = at_anchor(e->_item, e->_host, CGSizeMake(a->_fitsWidth ? z.width : r.size.width,
                                                 a->_fitsHeight ? z.height : r.size.height));
  }
  r = CGRectOffset(r, t->_origin[0], t->_origin[1]);
  if (t->_area) {
    r = CGRectOffset(r, -t->_area->_offset.x, -t->_area->_offset.y);
    a->_area = t->_index;
  }
  a.frame = r;
  a->_ofItem = YES;
  a->_zIndex = e->_item.zIndex ?: 1;
  return a;
}
// A header, footer or side view. `at` and `size` are the section's or the whole content's place, `from` and `to` what
// they leave free across.
- (UICollectionViewLayoutAttributes *)_apxBoundary:(NSCollectionLayoutBoundarySupplementaryItem *)b
                                              path:(NSIndexPath *)path
                                                at:(const double *)at
                                              size:(const double *)size
                                              from:(const double *)from
                                              room:(const double *)room {
  int S = [self _apxScroll], end, axis = side(b.alignment, S, &end), other = 1 - axis;
  CGSize z = [self _apxSizeOf:b path:path room:room];
  double length[2] = {z.width, z.height}, p[2];
  p[axis] = end ? at[axis] + size[axis] - length[axis] : at[axis];
  if (axis != S) p[axis] = end ? from[axis] + room[axis] - length[axis] : from[axis];
  // Along the side: at its start, its end or in the middle.
  NSRectAlignment l = b.alignment;
  double place = 0.5;
  if (axis == 1) {
    if (l == NSRectAlignmentTopLeading || l == NSRectAlignmentBottomLeading) place = 0;
    if (l == NSRectAlignmentTopTrailing || l == NSRectAlignmentBottomTrailing) place = 1;
  } else {
    if (l == NSRectAlignmentTopLeading || l == NSRectAlignmentTopTrailing) place = 0;
    if (l == NSRectAlignmentBottomLeading || l == NSRectAlignmentBottomTrailing) place = 1;
  }
  double start = other == S ? at[other] : from[other], all = other == S ? size[other] : room[other];
  p[other] = start + (all - length[other]) * place;
  p[0] += b.offset.x, p[1] += b.offset.y;
  if (b.pinToVisibleBounds && axis == S) {
    CGRect seen = UIEdgeInsetsInsetRect(self.collectionView.bounds, self.collectionView.adjustedContentInset);
    double low = S ? CGRectGetMinY(seen) : CGRectGetMinX(seen), high = S ? CGRectGetMaxY(seen) : CGRectGetMaxX(seen);
    double first = at[S], last = at[S] + size[S] - length[S];
    if (end) p[S] = MAX(first, MIN(p[S], high - length[S]));
    else p[S] = MIN(MAX(last, first), MAX(p[S], low));
  }
  UICollectionViewLayoutAttributes *a =
      [[[self class] layoutAttributesClass] layoutAttributesForSupplementaryViewOfKind:b.elementKind
                                                                         withIndexPath:path];
  NSDirectionalEdgeInsets i = b.contentInsets;
  ApxDim w = apx_dim(b.layoutSize.widthDimension), h = apx_dim(b.layoutSize.heightDimension);
  a->_fitsWidth = guessed(w), a->_fitsHeight = guessed(h);
  if (a->_fitsWidth) i.leading = i.trailing = 0;
  if (a->_fitsHeight) i.top = i.bottom = 0;
  a.frame = CGRectMake(p[0] + i.leading, p[1] + i.top, MAX(0, length[0] - i.leading - i.trailing),
                       MAX(0, length[1] - i.top - i.bottom));
  a->_zIndex = b.zIndex ?: b.pinToVisibleBounds ? 2 : 1;
  return a;
}
- (UICollectionViewLayoutAttributes *)_apxBoundary:(NSCollectionLayoutBoundarySupplementaryItem *)b
                                                of:(ApxSolvedSection *)t {
  int S = [self _apxScroll], X = 1 - S;
  double from[2], room[2];
  for (int k = 0; k < 2; k++)
    from[k] = t->_inset[k][0], room[k] = MAX(0, _container.width - t->_inset[k][0] - t->_inset[k][1]);
  room[1] = MAX(0, _container.height - t->_inset[1][0] - t->_inset[1][1]);
  if (!t->_section.supplementariesFollowContentInsets) {
    from[X] = t->_outer[0];
    room[X] = MAX(0, (X ? _container.height : _container.width) - t->_outer[0] - t->_outer[1]);
  }
  UICollectionViewLayoutAttributes *a = [self _apxBoundary:b path:[NSIndexPath indexPathForItem:0 inSection:t->_index]
                                                        at:t->_at size:t->_size from:from room:room];
  if (t->_section->_list) [t->_section->_list _apxDress:a item:-1 of:t->_count section:t->_index];
  return a;
}
- (UICollectionViewLayoutAttributes *)_apxGlobal:(NSCollectionLayoutBoundarySupplementaryItem *)b {
  double zero[2] = {0, 0}, room[2] = {_container.width, _container.height};
  UICollectionViewLayoutAttributes *a = [self _apxBoundary:b
                                                      path:[self _apxGlobalPath:b]
                                                        at:zero
                                                      size:_total
                                                      from:zero
                                                      room:room];
  if (!b.zIndex) a->_zIndex++;
  return a;
}
- (UICollectionViewLayoutAttributes *)_apxBackground:(NSCollectionLayoutDecorationItem *)d of:(ApxSolvedSection *)t {
  UICollectionViewLayoutAttributes *a = [[[self class] layoutAttributesClass]
      layoutAttributesForDecorationViewOfKind:d.elementKind
                                withIndexPath:[NSIndexPath indexPathForItem:0 inSection:t->_index]];
  NSDirectionalEdgeInsets i = d.contentInsets;
  CGRect r = rect(t->_at, t->_size);
  a.frame = CGRectMake(r.origin.x + i.leading, r.origin.y + i.top, MAX(0, r.size.width - i.leading - i.trailing),
                       MAX(0, r.size.height - i.top - i.bottom));
  a->_zIndex = d.zIndex;
  return a;
}
- (void)_apxCollect:(ApxSolvedSection *)t in:(CGRect)r to:(NSMutableArray *)all {
  int S = [self _apxScroll], X = 1 - S;
  double low[2] = {CGRectGetMinX(r), CGRectGetMinY(r)}, high[2] = {CGRectGetMaxX(r), CGRectGetMaxY(r)};
  for (NSCollectionLayoutDecorationItem *d in t->_section.decorationItems) {
    UICollectionViewLayoutAttributes *a = [self _apxBackground:d of:t];
    if (CGRectIntersectsRect(a.frame, r)) [all addObject:a];
  }
  NSUInteger first = all.count;
  int along = t->_area ? X : S;
  double from = low[along] - t->_origin[along], to = high[along] - t->_origin[along];
  if (t->_area) {  // everything that its scroll view shows, wherever the rectangle is across
    double o = X ? t->_area->_offset.y : t->_area->_offset.x;
    from = o - t->_origin[X], to = from + t->_size[X];
  }
  double top = t->_origin[S], bottom = top + (t->_area ? t->_wide : t->_long);
  if (bottom > low[S] && top < high[S]) {
    for (int g = group_at(t, from); g < t->_groups && t->_group[g].start < to; g++) {
      NSInteger end = g + 1 < t->_groups ? t->_group[g + 1].first : t->_count;
      for (NSInteger i = t->_group[g].first; i < end; i++) {
        CGRect f = t->_frames[i];
        double a = along ? f.origin.y : f.origin.x, length = along ? f.size.height : f.size.width;
        if (a >= to || a + length <= from) continue;
        [all addObject:[self _apxItem:i of:t]];
      }
    }
  }
  for (ApxPlacedExtra *e in t->_extras) {
    double a = along ? e->_frame.origin.y : e->_frame.origin.x;
    if (a < to && a + (along ? e->_frame.size.height : e->_frame.size.width) > from)
      [all addObject:[self _apxExtra:e of:t]];
  }
  for (NSCollectionLayoutBoundarySupplementaryItem *b in t->_section.boundarySupplementaryItems) {
    UICollectionViewLayoutAttributes *a = [self _apxBoundary:b of:t];
    if (CGRectIntersectsRect(a.frame, r)) [all addObject:a];
  }
  if (!t->_section.visibleItemsInvalidationHandler || all.count == first) return;
  CGRect sight = self.collectionView.bounds;
  NSMutableArray<ApxVisibleItem *> *visible = [NSMutableArray array];
  for (NSUInteger i = first; i < all.count; i++) {
    UICollectionViewLayoutAttributes *a = all[i];
    if (!CGRectIntersectsRect(a.frame, sight)) continue;
    ApxVisibleItem *v = [[ApxVisibleItem alloc] init];
    v->_a = a;
    if (t->_area && a->_area >= 0)
      v->_shift =
          CGPointMake(t->_area->_offset.x - t->_area->_frame.origin.x, t->_area->_offset.y - t->_area->_frame.origin.y);
    [visible addObject:v];
  }
  NSDirectionalEdgeInsets none = NSDirectionalEdgeInsetsZero;
  t->_section.visibleItemsInvalidationHandler(visible, t->_area ? t->_area->_offset : sight.origin,
                                              [self _apxEnvironment:none]);
}
- (NSArray<UICollectionViewLayoutAttributes *> *)layoutAttributesForElementsInRect:(CGRect)r {
  int S = [self _apxScroll];
  double low = S ? CGRectGetMinY(r) : CGRectGetMinX(r), high = S ? CGRectGetMaxY(r) : CGRectGetMaxX(r);
  NSMutableArray *all = [NSMutableArray array];
  for (ApxSolvedSection *t in _sections) {
    if (t->_at[S] >= high) break;
    if (t->_at[S] + t->_size[S] > low) [self _apxCollect:t in:r to:all];
  }
  for (NSCollectionLayoutBoundarySupplementaryItem *b in _configuration.boundarySupplementaryItems) {
    UICollectionViewLayoutAttributes *a = [self _apxGlobal:b];
    if (CGRectIntersectsRect(a.frame, r)) [all addObject:a];
  }
  return all;
}
- (UICollectionViewLayoutAttributes *)layoutAttributesForItemAtIndexPath:(NSIndexPath *)p {
  ApxSolvedSection *t = p.section < (NSInteger)_sections.count ? _sections[p.section] : nil;
  return t && p.item < t->_count ? [self _apxItem:p.item of:t] : nil;
}
- (UICollectionViewLayoutAttributes *)layoutAttributesForSupplementaryViewOfKind:(NSString *)kind
                                                                     atIndexPath:(NSIndexPath *)p {
  if (p.length < 2 || (p.section == 0 && p.item == 0))
    for (NSCollectionLayoutBoundarySupplementaryItem *b in _configuration.boundarySupplementaryItems)
      if ([b.elementKind isEqualToString:kind] && (p.length < 2 || [self _apxGlobalPath:b].length == 2))
        return [self _apxGlobal:b];
  if (p.length < 2 || p.section >= (NSInteger)_sections.count) return nil;
  ApxSolvedSection *t = _sections[p.section];
  if (p.item == 0)
    for (NSCollectionLayoutBoundarySupplementaryItem *b in t->_section.boundarySupplementaryItems)
      if ([b.elementKind isEqualToString:kind]) return [self _apxBoundary:b of:t];
  for (ApxPlacedExtra *e in t->_extras)
    if (e->_path.item == p.item && [e->_item.elementKind isEqualToString:kind]) return [self _apxExtra:e of:t];
  return nil;
}
- (UICollectionViewLayoutAttributes *)layoutAttributesForDecorationViewOfKind:(NSString *)kind
                                                                  atIndexPath:(NSIndexPath *)p {
  if (p.section >= (NSInteger)_sections.count) return nil;
  ApxSolvedSection *t = _sections[p.section];
  for (NSCollectionLayoutDecorationItem *d in t->_section.decorationItems)
    if ([d.elementKind isEqualToString:kind]) return [self _apxBackground:d of:t];
  return nil;
}
- (ApxScrollArea *)_apxArea:(NSInteger)section {
  return section >= 0 && section < (NSInteger)_sections.count ? _sections[section]->_area : nil;
}
@end
