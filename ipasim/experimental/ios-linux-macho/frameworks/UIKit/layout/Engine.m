// From constraints to frames: collects the constraints a host is responsible for, hands them to the solver, and sets
// the frames of the views when their superviews lay out.
#import "Layout_Private.h"
#import "solver.h"
#import "apx.h"
#include <math.h>
#include <stdlib.h>

const CGSize UILayoutFittingCompressedSize = {0, 0}, UILayoutFittingExpandedSize = {10000, 10000};

@implementation ApxLayoutState
- (void)dealloc {
  // The view is going away: what it installed is no longer active, whoever else holds on to the constraints.
  for (NSLayoutConstraint *c in constraints)
    c->_installedOn = nil, c->_rawFirst = c->_rawSecond = nil, c->_crossed = nil;
  for (UILayoutGuide *g in guides) g->_owner = nil;
  UILayoutGuide *made[] = {margins, readable, safe, content, frame, keyboard};
  for (int i = 0; i < 6; i++)
    if (made[i]) made[i]->_owner = nil;
}
@end
@implementation ApxEngine
@end

static __unsafe_unretained UIView *applying;  // its geometry is being set by the engine
static __unsafe_unretained UIView *laying_out;
static __unsafe_unretained UIView *sizing_content;  // a scroll view that is told the size the solution gives its content
static unsigned next_solution, next_build;
static IMP base_update_constraints;

static BOOL overrides_update(UIView *view) {
  if (!base_update_constraints)
    base_update_constraints = class_getMethodImplementation([UIView class], @selector(updateConstraints));
  if (class_getMethodImplementation(object_getClass(view), @selector(updateConstraints)) != base_update_constraints)
    return YES;
  UIViewController *vc = view._apxViewController;
  return vc && class_getMethodImplementation(object_getClass(vc), @selector(updateViewConstraints)) !=
                   class_getMethodImplementation([UIViewController class], @selector(updateViewConstraints));
}

ApxLayoutState *apx_state(UIView *view) {
  if (!view) return nil;
  ApxLayoutState *s = view._apxLayout;
  if (!s) {
    s = [[ApxLayoutState alloc] init];
    s->view = view;
    s->translates = YES;
    s->hug[0] = s->hug[1] = -1;  // the class's default, asked for when needed
    s->resist[0] = s->resist[1] = -1;
    s->needsUpdate = overrides_update(view);
    view._apxLayout = s;
  }
  return s;
}

static double screen_scale(void) {
  static double scale;
  if (!scale) scale = UIScreen.mainScreen.scale ?: 3;
  return scale;
}
double apx_pixel(double points) {
  double s = screen_scale();
  return floor(points * s + 0.5 - 1e-6) / s;
}

// ---- Hosts and invalidation ----

static BOOL is_host(UIView *v, ApxLayoutState *s) { return (s->translates && !s->crossed) || !v.superview; }

UIView *apx_content_host(UIView *view) {
  for (UIView *v = view;; v = v.superview)
    if (is_host(v, apx_state(v))) return v;
}

void apx_invalidate_content(UIView *view) {
  UIView *host = apx_content_host(view);
  ApxLayoutState *s = apx_state(host);
  if (!s->engine) {
    s->engine = [[ApxEngine alloc] init];
    s->engine->host = host;
  }
  s->engine->dirty = YES;
  if (host == apx_fitting_accessory) apx_accessory_stale = YES;
  if (host != laying_out) {
    [host setNeedsLayout];
    if (s->sizeTold) s->sizeTold();
  }
}

void apx_invalidate_place(UIView *view) {
  UIView *up = view.superview;
  apx_invalidate_content(up ?: view);
}

static ApxEngine *engine_placing_content(UIView *view) {
  UIView *host = apx_content_host(view);
  ApxLayoutState *s = apx_state(host);
  if (!s->engine && !s->translates && s->constraints.count) apx_invalidate_content(host);  // became a root again
  return s->engine;
}

// ---- Building ----

typedef struct {
  __unsafe_unretained id obj;
  BOOL guide;
  int v[4];     // solver variables of x, y, width, height; -1 = only the constant
  double c[4];  // value = v + c
  int parent;   // item of the superview, or of a guide's view
  double fit[2], single;  // the content's size, and its width on one line; -1 = none
  float hug[2], resist[2];
  BOOL wraps;
  double wrapped_at;
} Item;

typedef struct {
  __unsafe_unretained NSLayoutConstraint *k;
  int first, second, minus1, minus2;
  int axis;  // 0, 1, 2 = both
  int order;
} Relation;

typedef struct {
  __unsafe_unretained UIView *host;
  BOOL fitting;       // systemLayoutSizeFitting...: the host's size is what we look for
  double target[2];
  float target_priority[2];
  unsigned id;
  Item *items;
  int n, cap;
  Relation *rel;
  int nrel, relcap;
  __unsafe_unretained UIView *wished;  // as in ApxEngine
  const double *wish;
  BOOL mixed, readable, open;  // open: leave undetermined what the constraints do
  LSolver *solver[2];
} Build;

static int item_for(Build *b, id obj, BOOL guide);

static Item *item_new(Build *b, id obj, BOOL guide) {
  if (b->n == b->cap) {
    b->cap = b->cap ? b->cap * 2 : 32;
    b->items = realloc(b->items, (size_t)b->cap * sizeof(Item));
  }
  Item *it = &b->items[b->n++];
  memset(it, 0, sizeof *it);
  it->obj = obj;
  it->guide = guide;
  it->parent = -1;
  it->fit[0] = it->fit[1] = it->single = -1;
  for (int q = 0; q < 4; q++) it->v[q] = -1;
  return it;
}

static int item_for(Build *b, id obj, BOOL guide) {
  if (guide) {
    UILayoutGuide *g = obj;
    if (g->_build == b->id) return g->_item;
    int parent = item_for(b, g->_owner, NO);
    g->_build = b->id;
    g->_item = b->n;
    item_new(b, obj, YES)->parent = parent;
    return g->_item;
  }
  UIView *view = obj;
  ApxLayoutState *s = apx_state(view);
  if (s->build == b->id) return s->item;
  int parent = view == b->host ? -1 : item_for(b, view.superview, NO);
  s->build = b->id;
  s->item = b->n;
  item_new(b, obj, NO)->parent = parent;
  return s->item;
}

static int axis_of(NSLayoutAttribute a) {
  switch (a) {
    case NSLayoutAttributeTop:
    case NSLayoutAttributeBottom:
    case NSLayoutAttributeHeight:
    case NSLayoutAttributeCenterY:
    case NSLayoutAttributeLastBaseline: case NSLayoutAttributeFirstBaseline: case NSLayoutAttributeTopMargin:
    case NSLayoutAttributeBottomMargin: case NSLayoutAttributeCenterYWithinMargins:
      return 1;
    default:
      return 0;
  }
}

int apx_layout_axis(NSLayoutAttribute a) { return axis_of(a); }

static BOOL guide_of(id item) { return [item isKindOfClass:[UILayoutGuide class]]; }

static void add_relation(Build *b, NSLayoutConstraint *k) {
  if (k->_guide1 && !((UILayoutGuide *)k->_rawFirst)->_owner) return;
  if (k->_guide2 && k->_rawSecond && !((UILayoutGuide *)k->_rawSecond)->_owner) return;
  // A distance is between two anchors, and either view may be gone.
  if ((k->_minus1 && !k->_minus1->_item) || (k->_minus2 && !k->_minus2->_item)) return;
  Relation r = {.k = k, .second = -1, .minus1 = -1, .minus2 = -1};
  r.first = item_for(b, k->_rawFirst, k->_guide1);
  if (k->_rawSecond) r.second = item_for(b, k->_rawSecond, k->_guide2);
  if (k->_minus1) r.minus1 = item_for(b, k->_minus1->_item, guide_of(k->_minus1->_item));
  if (k->_minus2) r.minus2 = item_for(b, k->_minus2->_item, guide_of(k->_minus2->_item));
  int a1 = axis_of(k->_attribute1), a2 = k->_rawSecond ? axis_of(k->_attribute2) : a1;
  r.axis = a1 == a2 ? a1 : 2;
  if (r.axis == 2) b->mixed = YES;
  if (b->nrel == b->relcap) {
    b->relcap = b->relcap ? b->relcap * 2 : 64;
    b->rel = realloc(b->rel, (size_t)b->relcap * sizeof(Relation));
  }
  // Required equations first, then required inequalities, then by priority; in the order they were activated.
  r.order = k->_priority >= UILayoutPriorityRequired ? (k->_relation == NSLayoutRelationEqual ? 0 : 1)
                                                     : 2 + (int)((1000 - k->_priority) * 100);
  b->rel[b->nrel++] = r;
}

static int by_order(const void *a, const void *b) {
  const Relation *x = a, *y = b;
  if (x->order != y->order) return x->order < y->order ? -1 : 1;
  return x->k->_sequence < y->k->_sequence ? -1 : x->k->_sequence > y->k->_sequence;
}

static void collect(Build *b, UIView *v, ApxLayoutState *s) {
  BOOL root = v == b->host;
  for (NSLayoutConstraint *k in s->constraints)
    if (!root || !k->_selfOnly || b->fitting || !v.superview) add_relation(b, k);
  for (UIView *sub in v.subviews) {
    ApxLayoutState *t = apx_state(sub);
    if (t->translates && !t->crossed) {
      if (t->constraints)
        for (NSLayoutConstraint *k in t->constraints)
          if (k->_selfOnly) add_relation(b, k);
      continue;
    }
    if (!t->translates) item_for(b, sub, NO);
    collect(b, sub, t);
  }
}

// ---- One axis (or both, when a constraint ties a width to a height) ----

typedef struct { LTerm t[24]; int n; double c; } Expr;

static void part(Build *b, int item, int q, double k, Expr *e) {
  Item *it = &b->items[item];
  if (it->v[q] >= 0) e->t[e->n].var = it->v[q], e->t[e->n++].k = k;
  e->c += k * it->c[q];
}

static CGSize intrinsic_size(UIView *view, ApxLayoutState *s);
// A baseline moves with the text when the view is higher than its text needs.
static void extra_height(Build *b, int index, double k, BOOL last, Expr *e) {
  UIView *view = b->items[index].obj;
  double place = [view _apxTextPlace], need = place < 0 ? 0 : intrinsic_size(view, apx_state(view)).height;
  if (need <= 0) return;
  k *= last ? place - 1 : place;
  part(b, index, 3, k, e);
  e->c -= k * need;
}

// Adds k * (attribute of the item). content: the edges of a scroll view as its content sees them.
// rtl: the direction of the view that holds the constraint, for both of its sides.
static void attribute(Build *b, int index, NSLayoutAttribute a, double k, BOOL content, BOOL rtl, Expr *e) {
  BOOL guide = b->items[index].guide;
  UIView *view = guide ? ((UILayoutGuide *)b->items[index].obj)->_owner : b->items[index].obj;
  if (a == NSLayoutAttributeLeading || a == NSLayoutAttributeTrailing || a == NSLayoutAttributeLeadingMargin ||
      a == NSLayoutAttributeTrailingMargin) {
    switch (a) {
      case NSLayoutAttributeLeading: a = rtl ? NSLayoutAttributeRight : NSLayoutAttributeLeft; break;
      case NSLayoutAttributeTrailing: a = rtl ? NSLayoutAttributeLeft : NSLayoutAttributeRight; break;
      case NSLayoutAttributeLeadingMargin: a = rtl ? NSLayoutAttributeRightMargin : NSLayoutAttributeLeftMargin; break;
      default: a = rtl ? NSLayoutAttributeLeftMargin : NSLayoutAttributeRightMargin; break;
    }
  }
  UIEdgeInsets m = UIEdgeInsetsZero;
  switch (a) {
    case NSLayoutAttributeLeftMargin: case NSLayoutAttributeRightMargin: case NSLayoutAttributeTopMargin:
    case NSLayoutAttributeBottomMargin: case NSLayoutAttributeCenterXWithinMargins:
    case NSLayoutAttributeCenterYWithinMargins:
      m = view.layoutMargins;
      apx_state(view)->insetsUsed = YES;
    default: break;
  }
  int size = index;  // where the width and height come from
  if (content && a != NSLayoutAttributeCenterX && a != NSLayoutAttributeCenterY && a != NSLayoutAttributeWidth &&
      a != NSLayoutAttributeHeight)
    size = item_for(b, ((UIScrollView *)view).contentLayoutGuide, YES);
  switch (a) {
    case NSLayoutAttributeLeft: part(b, index, 0, k, e); break;
    case NSLayoutAttributeRight: part(b, index, 0, k, e), part(b, size, 2, k, e); break;
    case NSLayoutAttributeTop: part(b, index, 1, k, e); break;
    case NSLayoutAttributeBottom: part(b, index, 1, k, e), part(b, size, 3, k, e); break;
    case NSLayoutAttributeWidth: part(b, index, 2, k, e); break;
    case NSLayoutAttributeHeight: part(b, index, 3, k, e); break;
    case NSLayoutAttributeCenterX: part(b, index, 0, k, e), part(b, index, 2, k / 2, e); break;
    case NSLayoutAttributeCenterY: part(b, index, 1, k, e), part(b, index, 3, k / 2, e); break;
    case NSLayoutAttributeLeftMargin: part(b, index, 0, k, e), e->c += k * m.left; break;
    case NSLayoutAttributeRightMargin: part(b, index, 0, k, e), part(b, size, 2, k, e), e->c -= k * m.right; break;
    case NSLayoutAttributeTopMargin: part(b, index, 1, k, e), e->c += k * m.top; break;
    case NSLayoutAttributeBottomMargin: part(b, index, 1, k, e), part(b, size, 3, k, e), e->c -= k * m.bottom; break;
    case NSLayoutAttributeCenterXWithinMargins:
      part(b, index, 0, k, e), part(b, index, 2, k / 2, e), e->c += k * (m.left - m.right) / 2;
      break;
    case NSLayoutAttributeCenterYWithinMargins:
      part(b, index, 1, k, e), part(b, index, 3, k / 2, e), e->c += k * (m.top - m.bottom) / 2;
      break;
    case NSLayoutAttributeFirstBaseline: case NSLayoutAttributeLastBaseline: {
      BOOL last = a == NSLayoutAttributeLastBaseline;
      UIView *base = guide ? nil : (last ? view.viewForLastBaselineLayout : view.viewForFirstBaselineLayout) ?: view;
      if (base && base != view && apx_state(base)->build == b->id && [base isDescendantOfView:view]) {
        attribute(b, apx_state(base)->item, a, k, NO, rtl, e);
      } else if (last) {
        part(b, index, 1, k, e), part(b, index, 3, k, e);
        e->c -= k * [view _apxLastBaseline];
        if (!guide) extra_height(b, index, k, YES, e);
      } else {
        part(b, index, 1, k, e);
        e->c += k * [view _apxFirstBaseline];
        if (!guide) extra_height(b, index, k, NO, e);
      }
      break;
    }
    default: break;
  }
}

static BOOL is_size(NSLayoutAttribute a) { return a == NSLayoutAttributeWidth || a == NSLayoutAttributeHeight; }
// Where the visible part of a scroll view begins in its content, which is what the places in it count from.
static double seen_from(UIView *view, int axis) {
  if (![view isKindOfClass:[UIScrollView class]]) return 0;
  return axis ? view.bounds.origin.y : view.bounds.origin.x;
}
// After attribute(b, index, a, k, ...), about a place in the visible part of a scroll view: for what is in the scroll view it
// moves with the offset, for the others (`other` is the constraint's second side) it stays. A size never depends on the offset.
static void seen(Build *b, int index, NSLayoutAttribute a, double k, int other, Expr *e) {
  Item *it = &b->items[index];
  if (!it->guide || is_size(a)) return;
  UILayoutGuide *g = it->obj;
  UIView *view = g->_owner;
  if (g->_kind == ApxGuideUser || g->_kind == ApxGuideContent || ![view isKindOfClass:[UIScrollView class]]) return;
  int axis = axis_of(a);
  double by = seen_from(view, axis);
  if (other >= 0) {
    Item *o = &b->items[other];
    UIView *v = o->guide ? ((UILayoutGuide *)o->obj)->_owner : o->obj;
    if (![v isDescendantOfView:view]) {
      e->c -= k * by;
      return;
    }
  }
  if (b->fitting) return;
  ApxLayoutState *s = apx_state(view);
  s->offsetUsed |= 1 << axis;
  s->offset[axis] = by;
}
static void relation_terms(Build *b, const Relation *r, Expr *e) {
  NSLayoutConstraint *k = r->k;
  BOOL rtl = k->_installedOn.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
  NSLayoutAttribute a = k->_attribute1;
  BOOL leading = a == NSLayoutAttributeLeading || a == NSLayoutAttributeTrailing ||
                 a == NSLayoutAttributeLeadingMargin || a == NSLayoutAttributeTrailingMargin;
  // From right to left a distance after the leading edge goes to the left.
  double way = rtl && leading ? -1 : 1;
  e->n = 0;
  e->c = -k->_constant;
  attribute(b, r->first, a, way, k->_content1, rtl, e);
  seen(b, r->first, a, way, r->second, e);
  if (r->minus1 >= 0) attribute(b, r->minus1, k->_minus1->_attribute, -way, NO, rtl, e);
  if (r->second >= 0) {
    attribute(b, r->second, k->_attribute2, -k->_multiplier * way, k->_content2, rtl, e);
    seen(b, r->second, k->_attribute2, -k->_multiplier * way, r->first, e);
  }
  if (r->minus2 >= 0) attribute(b, r->minus2, k->_minus2->_attribute, k->_multiplier * way, NO, rtl, e);
  // Positions count from the edge of the view that holds the constraint, the items' from the host's: a multiplier tells them apart.
  if (k->_multiplier == 1 || r->second < 0 || r->minus1 >= 0 || r->minus2 >= 0 || is_size(k->_attribute1) || is_size(k->_attribute2)) return;
  int holder = item_for(b, k->_installedOn, NO), axis = axis_of(k->_attribute1);
  double by = (k->_multiplier - 1) * way;
  if (k->_installedOn != b->host) part(b, holder, axis, by, e);
  if (way < 0) part(b, holder, axis + 2, by, e);
}

// The variables of one item along an axis, in terms of its parent's (made before it).
static void item_variables(Build *b, int index, int axis, LSolver *s) {
  Item *it = &b->items[index];
  int pos = axis, size = axis + 2;
  it->v[pos] = it->v[size] = -1;
  it->c[pos] = it->c[size] = 0;
  if (it->parent < 0) {  // the host
    UIView *view = it->obj;
    UIEdgeInsets a = view.alignmentRectInsets;
    it->c[pos] = axis ? a.top : a.left;
    if (b->fitting || !apx_state(view)->translates) {
      it->v[size] = ls_var(s, 1);
    } else {
      CGSize z = view.bounds.size;
      it->c[size] = axis ? z.height - a.top - a.bottom : z.width - a.left - a.right;
    }
    return;
  }
  Item *p = &b->items[it->parent];
  if (!it->guide) {
    it->v[pos] = ls_var(s, 0);
    it->v[size] = ls_var(s, 1);
    return;
  }
  UILayoutGuide *g = it->obj;
  UIView *view = g->_owner;
  double before = 0, after = 0;
  switch (g->_kind) {
    case ApxGuideUser:
      it->v[pos] = ls_var(s, 0);
      it->v[size] = ls_var(s, 1);
      return;
    case ApxGuideContent:
      it->v[pos] = p->v[pos];
      it->c[pos] = p->c[pos];
      it->v[size] = ls_var(s, 1);
      return;
    case ApxGuideFrame:
      before = seen_from(view, axis);
      after = -before;
      break;
    // These are parts of what is seen of a scroll view: what is tied to them stays while the content goes by.
    case ApxGuideMargins: case ApxGuideReadable: case ApxGuideSafeArea: {
      UIEdgeInsets m = g->_kind == ApxGuideSafeArea ? view.safeAreaInsets : view.layoutMargins;
      apx_state(view)->insetsUsed = YES;
      before = axis ? m.top : m.left;
      after = axis ? m.bottom : m.right;
      if (g->_kind == ApxGuideReadable && !axis) {
        double extra = (view.bounds.size.width - before - after - 672) / 2;
        if (extra > 0) before += extra, after += extra;
        b->readable = YES;
      }
      double by = seen_from(view, axis);
      before += by, after -= by;
      break;
    }
    case ApxGuideKeyboard:
      apx_state(view)->keyboardUsed = YES;
      if (axis) {
        double h = MAX(apx_keyboard_overlap(view),
                       ((UIKeyboardLayoutGuide *)g).usesBottomSafeArea ? view.safeAreaInsets.bottom : 0);
        // top = bottom - h: position is the parent's bottom, expressed with an own variable
        it->v[pos] = ls_var(s, 0);
        it->c[size] = h;
        Expr e = {.n = 0, .c = 0};
        part(b, index, pos, 1, &e), part(b, index, size, 1, &e), part(b, it->parent, pos, -1, &e);
        part(b, it->parent, size, -1, &e);
        e.c -= seen_from(view, axis);
        ls_add(s, e.t, e.n, e.c, L_EQ, L_REQUIRED, -1);
        return;
      }
      before = seen_from(view, axis);
      after = -before;
      break;
  }
  it->v[pos] = p->v[pos];
  it->c[pos] = p->c[pos] + before;
  it->v[size] = p->v[size];
  it->c[size] = p->c[size] - before - after;
}

// A view that translates its autoresizing mask but takes part, because others are constrained to it: its frame follows
// its superview's size as the mask says.
static void autoresizing(Build *b, int index, int axis, LSolver *s) {
  Item *it = &b->items[index];
  UIView *view = it->obj;
  if (it->guide || it->parent < 0 || !apx_state(view)->translates) return;
  UIView *up = view.superview;
  UIEdgeInsets a = view.alignmentRectInsets;
  CGRect f = view.frame;
  UIViewAutoresizing mask = view.autoresizingMask;
  double origin, extent, total, base;
  BOOL before, flexible, after;
  BOOL scroll = [up isKindOfClass:[UIScrollView class]];
  if (axis) {
    origin = f.origin.y + a.top - (scroll ? 0 : up.bounds.origin.y), extent = f.size.height - a.top - a.bottom;
    total = up.bounds.size.height, base = b->items[it->parent].guide ? 0 : up.alignmentRectInsets.top;
    before = (mask & UIViewAutoresizingFlexibleTopMargin) != 0,
    after = (mask & UIViewAutoresizingFlexibleBottomMargin) != 0;
    flexible = (mask & UIViewAutoresizingFlexibleHeight) != 0;
  } else {
    origin = f.origin.x + a.left - (scroll ? 0 : up.bounds.origin.x), extent = f.size.width - a.left - a.right;
    total = up.bounds.size.width, base = up.alignmentRectInsets.left;
    before = (mask & UIViewAutoresizingFlexibleLeftMargin) != 0,
    after = (mask & UIViewAutoresizingFlexibleRightMargin) != 0;
    flexible = (mask & UIViewAutoresizingFlexibleWidth) != 0;
  }
  int parts = before + flexible + after;
  // When the superview grows by d, each flexible part takes a share of d.
  double shift = parts && before ? 1.0 / parts : 0, grow = parts && flexible ? 1.0 / parts : 0;
  Expr e = {.n = 0, .c = base - origin + shift * total};
  part(b, index, axis, 1, &e), part(b, it->parent, axis, -1, &e);
  if (shift) part(b, it->parent, axis + 2, -shift, &e);
  ls_add(s, e.t, e.n, e.c, L_EQ, L_REQUIRED, -2);
  e.n = 0, e.c = grow * total - extent;
  part(b, index, axis + 2, 1, &e);
  if (grow) part(b, it->parent, axis + 2, -grow, &e);
  ls_add(s, e.t, e.n, e.c, L_EQ, L_REQUIRED, -2);
}

static void explain(Build *b, int axes, int broken);

// Solves axis 0, 1 or both (axes 3) with the content sizes in the items.
static LSolver *solve_axes(Build *b, int axes, BOOL report) {
  LSolver *s = ls_new(!report);
  for (int axis = 0; axis < 2; axis++) {
    if (!(axes & 1 << axis)) continue;
    b->solver[axis] = s;
    for (int i = 0; i < b->n; i++) item_variables(b, i, axis, s);
    for (int i = 0; i < b->n; i++) autoresizing(b, i, axis, s);
  }
  if (b->fitting) {
    UIView *host = b->items[0].obj;
    UIEdgeInsets a = host.alignmentRectInsets;
    for (int axis = 0; axis < 2; axis++) {
      if (!(axes & 1 << axis) || b->target_priority[axis] < UILayoutPriorityRequired) continue;
      Item *it = &b->items[0];
      if (it->v[axis + 2] < 0) continue;
      LTerm t = {it->v[axis + 2], 1};
      double inset = axis ? a.top + a.bottom : a.left + a.right;
      ls_add(s, &t, 1, -MAX(0, b->target[axis] - inset) + it->c[axis + 2], L_EQ, b->target_priority[axis], -4);
    }
  }
  Expr e;
  for (int i = 0; i < b->nrel; i++) {
    Relation *r = &b->rel[i];
    if (axes != 3 && r->axis != axes - 1) continue;
    int n = b->n;
    relation_terms(b, r, &e);
    if (b->n != n) {  // the first use of a scroll view's content guide
      for (int axis = 0; axis < 2; axis++)
        for (int j = n; j < b->n; j++)
          if (axes & 1 << axis) item_variables(b, j, axis, s);
      relation_terms(b, r, &e);
    }
    if (!ls_add(s, e.t, e.n, e.c, (int)r->k->_relation, r->k->_priority, i) && report && !r->k->_reported) explain(b, axes, i);
  }
  for (int axis = 0; axis < 2; axis++) {
    if (!(axes & 1 << axis)) continue;
    for (int i = 0; i < b->n; i++) {
      Item *it = &b->items[i];
      if (it->v[axis + 2] < 0 || it->guide) continue;
      LTerm t = {it->v[axis + 2], 1};
      double fit = it->fit[axis] - it->c[axis + 2];
      if (it->fit[axis] >= 0) {
        ls_add(s, &t, 1, -fit, L_LE, it->hug[axis], -3);
        ls_add(s, &t, 1, -fit, L_GE, it->resist[axis], -3);
      }
      if (it->parent < 0) {
        UIView *view = it->obj;
        UIEdgeInsets a = view.alignmentRectInsets;
        double inset = axis ? a.top + a.bottom : a.left + a.right;
        if (b->fitting) {
          if (b->target_priority[axis] < UILayoutPriorityRequired)
            ls_add(s, &t, 1, -MAX(0, b->target[axis] - inset) + it->c[axis + 2], L_EQ, b->target_priority[axis], -4);
        } else {  // a root that is sized by its constraints alone keeps its size where they leave it open
          CGSize z = view.bounds.size;
          ls_add(s, &t, 1, -(axis ? z.height - a.top - a.bottom : z.width - a.left - a.right), L_EQ, 1, -4);
        }
      }
    }
  }
  // A view that lays out its own content says how large that is; what is tied to its edges follows.
  for (int i = 0; i < b->n; i++) {
    Item *it = &b->items[i];
    if (!it->guide || ((UILayoutGuide *)it->obj)->_kind != ApxGuideContent) continue;
    UIScrollView *view = (UIScrollView *)((UILayoutGuide *)it->obj)->_owner;
    if (![view _apxSizesOwnContent]) continue;
    CGSize z = view.contentSize;
    for (int axis = 0; axis < 2; axis++) {
      LTerm t = {it->v[axis + 2], 1};
      if (axes & 1 << axis) ls_add(s, &t, 1, -(axis ? z.height : z.width), L_EQ, 999, -4);
    }
  }
  ls_solve(s);
  if (b->open) return s;
  for (int i = 0; b->wished && i < b->n; i++) {
    if (b->items[i].obj != b->wished || b->items[i].parent < 0) continue;
    for (int q = 3; q >= 0; q--) {
      if (!(axes & 1 << (q & 1))) continue;
      e.n = 0, e.c = 0;
      part(b, i, q, 1, &e);
      if (q < 2) part(b, b->items[i].parent, q, -1, &e);
      if (e.n) ls_add(s, e.t, e.n, e.c - b->wish[q], L_EQ, q < 2 ? 0.25 : 0.5, -5);
    }
    ls_solve(s);
  }
  // An edge of the content that nothing moves away from the start is where the app set it.
  for (int axis = 0; axis < 2; axis++) {
    if (!(axes & 1 << axis)) continue;
    for (int i = 0; i < b->n; i++) {
      Item *it = &b->items[i];
      if (!it->guide || ((UILayoutGuide *)it->obj)->_kind != ApxGuideContent || ls_value(s, it->v[axis + 2]) > 1e-6) continue;
      UIScrollView *view = (UIScrollView *)((UILayoutGuide *)it->obj)->_owner;
      ApxLayoutState *state = apx_state(view);
      if (!b->fitting) state->contentOpen |= 1 << axis;
      if (state->contentOurs & 1 << axis) continue;  // of what was in it before
      LTerm t = {it->v[axis + 2], 1};
      ls_add(s, &t, 1, -(axis ? view.contentSize.height : view.contentSize.width), L_EQ, 0.001, -4);
      ls_solve(s);
    }
  }
  // Positions nothing determines: at the superview's origin.
  for (int axis = 0; axis < 2; axis++) {
    if (!(axes & 1 << axis)) continue;
    for (int i = 0; i < b->n; i++) {
      Item *it = &b->items[i];
      if (it->parent < 0 || it->v[axis] < 0 || !ls_undetermined(s, it->v[axis])) continue;
      e.n = 0, e.c = 0;
      part(b, i, axis, 1, &e), part(b, it->parent, axis, -1, &e);
      ls_add(s, e.t, e.n, e.c, L_EQ, L_REQUIRED, -1);
    }
  }
  return s;
}

static double value(Build *b, int item, int q) {
  Item *it = &b->items[item];
  return it->c[q] + (it->v[q] < 0 ? 0 : ls_value(b->solver[q & 1], it->v[q]));
}

// Margins and safe areas follow from where the views are, so before the first layout they are not what they will be.
static BOOL uses_insets(NSLayoutConstraint *k) {
  id items[] = {k->_rawFirst, k->_rawSecond, k->_minus1 ? k->_minus1->_item : nil, k->_minus2 ? k->_minus2->_item : nil};
  for (int i = 0; i < 4; i++) {
    if (!items[i] || !guide_of(items[i])) continue;
    ApxGuideKind kind = ((UILayoutGuide *)items[i])->_kind;
    if (kind == ApxGuideMargins || kind == ApxGuideReadable || kind == ApxGuideSafeArea) return YES;
  }
  NSLayoutAttribute sides[] = {k->_attribute1, k->_attribute2};
  for (int i = 0; i < 2; i++)
    if (sides[i] >= NSLayoutAttributeLeftMargin && sides[i] <= NSLayoutAttributeCenterYWithinMargins) return YES;
  return NO;
}

static void explain(Build *b, int axes, int broken) {
  Item *saved = malloc((size_t)b->n * sizeof(Item));
  memcpy(saved, b->items, (size_t)b->n * sizeof(Item));
  int n = b->n, nrel = b->nrel;
  b->nrel = broken + 1;
  LSolver *s = ls_new(1);
  for (int axis = 0; axis < 2; axis++) {
    if (!(axes & 1 << axis)) continue;
    for (int i = 0; i < b->n; i++) item_variables(b, i, axis, s);
    for (int i = 0; i < b->n; i++) autoresizing(b, i, axis, s);
  }
  NSMutableString *list = [NSMutableString string];
  BOOL insets = NO;
  for (int i = 0; i <= broken; i++) {
    Relation *r = &b->rel[i];
    if (axes != 3 && r->axis != axes - 1) continue;
    Expr e;
    relation_terms(b, r, &e);
    if (ls_add(s, e.t, e.n, e.c, (int)r->k->_relation, r->k->_priority, i) || i != broken) continue;
    const int *tags;
    int count = ls_conflict(s, &tags);
    for (int j = 0; j < count; j++)
      if (tags[j] >= 0) {
        [list appendFormat:@"%@\n    \"%@\"", list.length ? @"," : @"", b->rel[tags[j]].k];
        insets |= uses_insets(b->rel[tags[j]].k);
      }
  }
  ls_free(s);
  b->nrel = nrel;
  b->n = n;
  memcpy(b->items, saved, (size_t)n * sizeof(Item));
  free(saved);
  NSString *text = [NSString stringWithFormat:@"[LayoutConstraints] Unable to simultaneously satisfy constraints.\n"
        @"\tProbably at least one of the constraints in the following list is one you don't want. \n"
        @"\tTry this: \n"
        @"\t\t(1) look at each constraint and try to figure out which you don't expect; \n"
        @"\t\t(2) find the code that added the unwanted constraint or constraints and fix it. \n"
        @"(%@\n)\n\nWill attempt to recover by breaking constraint \n%@\n\n"
        @"Make a symbolic breakpoint at UIViewAlertForUnsatisfiableConstraints to catch this in the debugger.\n"
        @"The methods in the UIConstraintBasedLayoutDebugging category on UIView listed in <UIKitCore/UIView.h> may "
        @"also be "
        @"helpful.",
        list, b->rel[broken].k];
  NSLayoutConstraint *k = b->rel[broken].k;
  ApxEngine *engine = apx_state(b->host)->engine;
  if (!insets || !engine || b->fitting) {
    k->_reported = YES;
    NSLog(@"%@", text);
    return;
  }
  if (!engine->doubts) {
    engine->doubts = [NSMutableDictionary dictionary];
    dispatch_async(dispatch_get_main_queue(), ^{
      NSDictionary *left = engine->doubts;
      engine->doubts = nil;
      for (NSString *said in left) {
        NSLayoutConstraint *one = left[said];
        if (!one->_reported) NSLog(@"%@", said);
        one->_reported = YES;
      }
    });
  }
  engine->doubts[text] = k;
}

void ApxViewTellSize(UIView *view, void (^told)(void)) { apx_state(view)->sizeTold = [told copy]; }
BOOL ApxViewHasConstraints(UIView *view) {
  [view updateConstraintsIfNeeded];
  ApxLayoutState *s = view._apxLayout;
  if (s && s->constraints.count > 0) return YES;
  for (UIView *sub in view.subviews) {
    ApxLayoutState *t = sub._apxLayout;
    if (t && !t->translates) return YES;
  }
  return NO;
}

static CGSize intrinsic_size(UIView *view, ApxLayoutState *s) {
  if (!s->intrinsicValid) {
    s->intrinsic = view.intrinsicContentSize;
    s->intrinsicValid = YES;
  }
  return s->intrinsic;
}

// Heights of the views whose text wraps at the widths found. YES when a width should be solved again: the longest line
// of the wrapped text is shorter than the room it had.
static BOOL wrap_text(Build *b) {
  BOOL again = NO;
  for (int i = 0; i < b->n; i++) {
    Item *it = &b->items[i];
    if (!it->wraps) continue;
    double w = value(b, i, 2);
    if (w <= 0) continue;
    if (w + 0.01 >= it->single) {
      it->fit[0] = it->single;
      it->fit[1] = apx_state(it->obj)->intrinsic.height;
      it->wrapped_at = 0;
      continue;
    }
    if (fabs(it->wrapped_at - w) < 0.01) continue;
    CGSize size = [(UIView *)it->obj _apxSizeForWidth:w];
    it->wrapped_at = w;
    it->fit[1] = size.height;
    if (size.width < w - 0.01) it->fit[0] = size.width, again = YES;
    else it->fit[0] = w;
  }
  return again;
}

static void build_start(Build *b, UIView *host, BOOL fitting) {
  memset(b, 0, sizeof *b);
  b->host = host;
  b->fitting = fitting;
  b->id = ++next_build;
  item_for(b, host, NO);
  collect(b, host, apx_state(host));
  qsort(b->rel, (size_t)b->nrel, sizeof(Relation), by_order);
}

static void build_solve(Build *b) {
  // From here on application code runs (intrinsicContentSize...), which may start other builds.
  for (int i = 0; i < b->n; i++) {
    Item *it = &b->items[i];
    if (it->guide) continue;
    UIView *view = it->obj;
    ApxLayoutState *s = apx_state(view);
    if (it->parent < 0 ? !b->fitting && s->translates : s->translates) continue;
    CGSize size = intrinsic_size(view, s);
    it->fit[0] = it->single = size.width;
    it->fit[1] = size.height;
    for (int a = 0; a < 2; a++) {
      it->hug[a] = [view contentHuggingPriorityForAxis:a];
      it->resist[a] = [view contentCompressionResistancePriorityForAxis:a];
    }
    it->wraps = size.width > 0 && [view _apxSizeDependsOnWidth];
  }
  if (b->mixed) {
    LSolver *s = solve_axes(b, 3, YES);
    for (int pass = 0; pass < 2; pass++) {
      BOOL wrapped = NO;
      double before = 0, after = 0;
      for (int i = 0; i < b->n; i++) wrapped |= b->items[i].wraps, before += b->items[i].wraps ? b->items[i].fit[1] : 0;
      if (!wrapped) break;
      BOOL again = wrap_text(b);
      for (int i = 0; i < b->n; i++) after += b->items[i].wraps ? b->items[i].fit[1] : 0;
      if (!again && after == before) break;
      ls_free(s);
      s = solve_axes(b, 3, YES);
    }
    return;
  }
  LSolver *x = solve_axes(b, 1, YES);
  if (wrap_text(b)) {
    ls_free(x);
    solve_axes(b, 1, YES);
    wrap_text(b);
  }
  solve_axes(b, 2, YES);
}

static void build_end(Build *b) {
  ls_free(b->solver[0]);
  if (b->solver[1] != b->solver[0]) ls_free(b->solver[1]);
  free(b->items);
  free(b->rel);
}

// ---- From the solution to frames ----

static CGRect target_frame(UIView *view, ApxLayoutState *s, UIView *up, UIView *host) {
  double px = 0, py = 0;
  if (up != host) {
    ApxLayoutState *p = apx_state(up);
    px = p->rect[0] - p->align.left;
    py = p->rect[1] - p->align.top;
  }
  CGPoint o = [up isKindOfClass:[UIScrollView class]] ? CGPointZero : up.bounds.origin;
  double x0 = s->rect[0] - s->align.left - px + o.x, y0 = s->rect[1] - s->align.top - py + o.y;
  double x1 = x0 + s->rect[2] + s->align.left + s->align.right, y1 = y0 + s->rect[3] + s->align.top + s->align.bottom;
  x0 = apx_pixel(x0), y0 = apx_pixel(y0);
  return CGRectMake(x0, y0, apx_pixel(x1) - x0, apx_pixel(y1) - y0);
}

static BOOL placed_at(UIView *view, CGRect f, CGPoint *center) {
  CGPoint a = view.layer.anchorPoint;
  *center = CGPointMake(f.origin.x + f.size.width * a.x, f.origin.y + f.size.height * a.y);
  CGSize z = view.bounds.size;
  CGPoint c = view.center;
  return fabs(z.width - f.size.width) < 1e-4 && fabs(z.height - f.size.height) < 1e-4 && fabs(c.x - center->x) < 1e-4 &&
         fabs(c.y - center->y) < 1e-4;
}

static void solve_engine(ApxEngine *e) {
  if (e->solving) return;
  e->solving = YES;
  UIView *host = e->host;
  for (int round = 0; round < 3; round++) {
    e->dirty = NO;
    [e->doubts removeAllObjects];
    e->size = host.bounds.size;
    Build b;
    build_start(&b, host, NO);
    UIView *wished = e->wished;
    b.wished = wished, b.wish = e->wish;
    for (int i = 0; i < b.n; i++) {
      ApxLayoutState *s = b.items[i].guide ? nil : apx_state(b.items[i].obj);
      if (s && (i == 0 || !is_host(b.items[i].obj, s))) s->offsetUsed = s->contentOpen = 0;  // of those that this engine fills
    }
    build_solve(&b);
    e->solution = ++next_solution;
    ApxLayoutState *hs = apx_state(host);
    if (!hs->translates) {  // a root sized by its constraints
      UIEdgeInsets a = host.alignmentRectInsets;
      CGRect f = host.bounds;
      CGSize z =
          CGSizeMake(apx_pixel(value(&b, 0, 2) + a.left + a.right), apx_pixel(value(&b, 0, 3) + a.top + a.bottom));
      if (!CGSizeEqualToSize(z, f.size)) {
        f.size = z;
        UIView *saved = applying;
        applying = host;
        CGPoint corner = host.frame.origin;
        host.bounds = f;
        CGRect moved = host.frame;
        moved.origin = corner;
        host.frame = moved;
        applying = saved;
        e->size = z;
      }
    }
    BOOL again = NO;
    for (int i = 0; i < b.n; i++) {
      Item *it = &b.items[i];
      if (i == 0) continue;  // the host itself: its state holds its place in the engine around it, if any
      double *rect = it->guide ? ((UILayoutGuide *)it->obj)->_rect : apx_state(it->obj)->rect;
      for (int q = 0; q < 4; q++) rect[q] = value(&b, i, q);
      if (it->guide) {
        UILayoutGuide *g = it->obj;
        g->_solution = e->solution;
        if (b.readable && g->_kind == ApxGuideReadable) {
          double w = value(&b, it->parent, 2);
          if (fabs(w - g->_owner.bounds.size.width) > 0.5 && w > 672 && round == 0) again = YES;
        }
      } else {
        ApxLayoutState *s = apx_state(it->obj);
        s->solution = e->solution;
        s->align = [(UIView *)it->obj alignmentRectInsets];
      }
    }
    // Superviews of what moves lay out; that is where the frames are set.
    for (int i = 1; i < b.n; i++) {
      Item *it = &b.items[i];
      if (it->guide) {
        UILayoutGuide *g = it->obj;
        if (g->_kind == ApxGuideContent && g->_owner != laying_out) [g->_owner setNeedsLayout];
        continue;
      }
      UIView *view = it->obj, *up = view.superview;
      CGPoint center;
      if (up != laying_out && !placed_at(view, target_frame(view, apx_state(view), up, host), &center))
        [up setNeedsLayout];
    }
    build_end(&b);
    if (!again && !e->dirty) break;
  }
  e->wished = nil;
  e->solving = NO;
}

void apx_layout_subviews(UIView *view) {
  ApxLayoutState *state = view._apxLayout;
  if (!state) return;
  UIView *outer = laying_out;
  laying_out = view;
  ApxEngine *e = engine_placing_content(view);
  if (!e) {
    laying_out = outer;
    return;
  }
  UIView *host = e->host;
  // Less content may scroll the view, and that may move what is in it: once more then.
  for (int round = 0; round < 3; round++) {
    if (e->dirty || (apx_state(host)->translates && !CGSizeEqualToSize(e->size, host.bounds.size))) solve_engine(e);
    if (!state->content || state->content->_solution != e->solution) break;
    UIScrollView *scroll = (UIScrollView *)view;
    CGSize size = CGSizeMake(apx_pixel(state->content->_rect[2]), apx_pixel(state->content->_rect[3])), was = scroll.contentSize;
    if ([scroll _apxSizesOwnContent] || CGSizeEqualToSize(size, was)) break;
    if (size.width != was.width) state->contentOurs |= 1;
    if (size.height != was.height) state->contentOurs |= 2;
    UIView *before = sizing_content;
    sizing_content = scroll;
    scroll.contentSize = size;
    sizing_content = before;
    if (!e->dirty) break;
  }
  for (UIView *sub in view.subviews) {
    ApxLayoutState *s = sub._apxLayout;
    if (!s || s->solution != e->solution || e->dirty) continue;
    CGRect f = target_frame(sub, s, view, host);
    CGPoint center;
    if (placed_at(sub, f, &center)) continue;
    UIView *saved = applying;
    applying = sub;
    CGRect b = sub.bounds;
    if (!CGSizeEqualToSize(b.size, f.size)) {
      b.size = f.size;
      sub.bounds = b;
    }
    sub.center = center;
    applying = saved;
  }
  laying_out = outer;
}

// ---- Constraint updates ----

static void update_constraints(UIView *view, ApxLayoutState *s) {
  if (!s->needsUpdate && !s->subtreeNeedsUpdate) return;
  if (s->subtreeNeedsUpdate) {
    s->subtreeNeedsUpdate = NO;
    for (UIView *sub in view.subviews) update_constraints(sub, apx_state(sub));
  }
  if (!s->needsUpdate) return;
  s->needsUpdate = NO;
  void *track = apx_track_constraints_begin(view);
  @try {
    UIViewController *vc = view._apxViewController;
    if (vc) [vc updateViewConstraints];
    else [view updateConstraints];
  } @finally {
    apx_track_constraints_end(track);
  }
}

void apx_layout_prepare(UIView *root) {
  ApxLayoutState *s = root._apxLayout;
  if (!s) return;
  update_constraints(root, s);
  ApxEngine *e = engine_placing_content(root.superview ?: root);
  if (e && e->dirty) solve_engine(e);
}

static void flag_update(UIView *view) {
  for (UIView *v = view.superview; v; v = v.superview) {
    ApxLayoutState *s = apx_state(v);
    if (s->subtreeNeedsUpdate) return;
    s->subtreeNeedsUpdate = YES;
  }
}

// ---- Called by core ----

void apx_vc_scrolled(UIView *view);  // vc/UIViewController.m

void apx_layout_geometry_changed(UIView *view) {
  apx_vc_scrolled(view);
  ApxLayoutState *s = view._apxLayout;
  if (!s) return;
  if (s->engine && !s->engine->solving && !CGSizeEqualToSize(s->engine->size, view.bounds.size)) {
    s->engine->dirty = YES;
    [view setNeedsLayout];
  }
  if (s->offsetUsed) {
    CGPoint o = view.bounds.origin;
    if ((s->offsetUsed & 1 && o.x != s->offset[0]) || (s->offsetUsed & 2 && o.y != s->offset[1])) apx_invalidate_content(view);
  }
  if (applying == view || !s->translates || !s->solution) return;
  UIView *up = view.superview;
  if (!up) return;
  ApxEngine *outer = engine_placing_content(up);
  if (!outer || outer->dirty || s->solution != outer->solution) return;
  CGPoint center;
  if (!placed_at(view, target_frame(view, s, up, outer->host), &center)) apx_invalidate_content(up);
}

// The content's size was set by the app, or by the view itself.
void apx_layout_content_size_changed(UIScrollView *view) {
  ApxLayoutState *s = view._apxLayout;
  if (!s || view == sizing_content) return;
  s->contentOurs = 0;
  if (s->content && s->content->_solution && (s->contentOpen || [view _apxSizesOwnContent])) apx_invalidate_content(view);
}

void apx_layout_direction_changed(UIView *view) {
  if (view._apxLayout) apx_invalidate_content(view);
}

void apx_layout_insets_changed(UIView *view) {
  ApxLayoutState *s = view._apxLayout;
  if (s && s->insetsUsed) apx_invalidate_content(view);
}

NSArray<NSLayoutConstraint *> *apx_layout_reaching_into(UIView *view) {
  ApxLayoutState *s = view._apxLayout;
  if (!s || !(s->crossed || s->outside)) return nil;
  NSMutableArray<NSLayoutConstraint *> *all = [NSMutableArray array];
  for (UIView *up = view.superview; up; up = up.superview) {
    ApxLayoutState *u = up._apxLayout;
    if (!u || !u->constraints.count) continue;
    for (NSLayoutConstraint *k in u->constraints) {
      UIView *a = k->_guide1 ? ((UILayoutGuide *)k->_rawFirst)->_owner : k->_rawFirst;
      UIView *b = k->_guide2 ? ((UILayoutGuide *)k->_rawSecond)->_owner : k->_rawSecond;
      if ([a isDescendantOfView:view] || [b isDescendantOfView:view]) [all addObject:k];
    }
  }
  return all;
}

void apx_layout_will_remove(UIView *view) {
  ApxLayoutState *s = view._apxLayout;
  if (!s) return;
  for (NSLayoutConstraint *k in apx_layout_reaching_into(view)) k.active = NO;
  if (!s->translates) apx_invalidate_content(view.superview);
}

void apx_layout_did_add(UIView *view) {
  ApxLayoutState *s = apx_state(view);
  if (view._apxViewController) s->needsUpdate = s->needsUpdate || overrides_update(view);
  if (s->needsUpdate || s->subtreeNeedsUpdate) flag_update(view);
  if (!s->translates) {
    s->engine = nil;  // was a root of its own
    apx_invalidate_content(view.superview);
  }
}

// ---- UIView ----

@implementation UIView (UIConstraintBasedLayoutInstallingConstraints)
- (NSArray<NSLayoutConstraint *> *)constraints { return [apx_state(self)->constraints copy] ?: @[]; }
- (void)addConstraint:(NSLayoutConstraint *)constraint {
  if (!constraint) return;
  if (constraint->_installedOn == self) return;
  if (constraint->_installedOn) constraint.active = NO;
  id items[2] = {constraint->_first, constraint->_second};
  for (int i = 0; i < 2; i++) {
    UIView *v = guide_of(items[i]) ? ((UILayoutGuide *)items[i])->_owner : items[i];
    if (items[i] && ![v isDescendantOfView:self])
      [NSException
           raise:NSGenericException
          format:@"Unable to install constraint on view.  Does the constraint reference something from outside the "
                 @"subtree of the view?  That's illegal. constraint:%@ view:%@",
                 constraint, self];
  }
  [constraint _apxInstallOn:self];
}
- (void)addConstraints:(NSArray<NSLayoutConstraint *> *)constraints {
  for (NSLayoutConstraint *c in constraints) [self addConstraint:c];
}
- (void)removeConstraint:(NSLayoutConstraint *)constraint {
  if (constraint && constraint->_installedOn == self) constraint.active = NO;
}
- (void)removeConstraints:(NSArray<NSLayoutConstraint *> *)constraints {
  for (NSLayoutConstraint *c in constraints) [self removeConstraint:c];
}
@end

@implementation UIView (UIConstraintBasedLayoutCoreMethods)
- (void)updateConstraintsIfNeeded { update_constraints(self, apx_state(self)); }
- (void)updateConstraints { apx_state(self)->needsUpdate = NO; }
- (BOOL)needsUpdateConstraints { return apx_state(self)->needsUpdate; }
- (void)setNeedsUpdateConstraints {
  apx_state(self)->needsUpdate = YES;
  flag_update(self);
  [self setNeedsLayout];
}
@end

@implementation UIView (UIConstraintBasedCompatibility)
+ (BOOL)requiresConstraintBasedLayout { return NO; }
- (BOOL)translatesAutoresizingMaskIntoConstraints { return apx_state(self)->translates; }
- (void)setTranslatesAutoresizingMaskIntoConstraints:(BOOL)translates {
  ApxLayoutState *s = apx_state(self);
  if (s->translates == translates) return;
  s->translates = translates;
  if (!translates && self.superview) s->engine = nil;
  if (translates && s->constraints.count) apx_invalidate_content(self);
  apx_invalidate_place(self);
}
@end

@implementation UIView (UIConstraintBasedLayoutLayering)
- (UIEdgeInsets)alignmentRectInsets { return UIEdgeInsetsZero; }
- (CGRect)alignmentRectForFrame:(CGRect)frame { return UIEdgeInsetsInsetRect(frame, self.alignmentRectInsets); }
- (CGRect)frameForAlignmentRect:(CGRect)r {
  UIEdgeInsets i = self.alignmentRectInsets;
  return CGRectMake(r.origin.x - i.left, r.origin.y - i.top, r.size.width + i.left + i.right,
                    r.size.height + i.top + i.bottom);
}
- (UIView *)viewForFirstBaselineLayout { return self.viewForBaselineLayout; }
- (UIView *)viewForLastBaselineLayout { return self.viewForBaselineLayout; }
- (UIView *)viewForBaselineLayout { return self; }
- (CGSize)intrinsicContentSize { return CGSizeMake(UIViewNoIntrinsicMetric, UIViewNoIntrinsicMetric); }
- (void)invalidateIntrinsicContentSize {
  ApxLayoutState *s = self._apxLayout;
  if (!s) return;
  s->intrinsicValid = NO;
  if (!s->translates && self.superview) apx_invalidate_place(self);
  if (s->translates) apx_input_view_changed(self);
  if (s->sizeTold) s->sizeTold();
}
- (UILayoutPriority)contentHuggingPriorityForAxis:(UILayoutConstraintAxis)axis {
  float p = apx_state(self)->hug[axis == UILayoutConstraintAxisVertical];
  return p >= 0 ? p : [self _apxDefaultHugging:axis];
}
- (UILayoutPriority)_apxDefaultHugging:(UILayoutConstraintAxis)axis { return UILayoutPriorityDefaultLow; }
- (void)setContentHuggingPriority:(UILayoutPriority)priority forAxis:(UILayoutConstraintAxis)axis {
  apx_state(self)->hug[axis == UILayoutConstraintAxisVertical] = priority;
  if (!apx_state(self)->translates) apx_invalidate_place(self);
}
- (UILayoutPriority)contentCompressionResistancePriorityForAxis:(UILayoutConstraintAxis)axis {
  float p = apx_state(self)->resist[axis == UILayoutConstraintAxisVertical];
  return p >= 0 ? p : UILayoutPriorityDefaultHigh;
}
- (void)setContentCompressionResistancePriority:(UILayoutPriority)priority forAxis:(UILayoutConstraintAxis)axis {
  apx_state(self)->resist[axis == UILayoutConstraintAxisVertical] = priority;
  if (!apx_state(self)->translates) apx_invalidate_place(self);
}
@end

@implementation UIView (UIConstraintBasedLayoutFittingSize)
- (CGSize)systemLayoutSizeFittingSize:(CGSize)targetSize {
  return [self systemLayoutSizeFittingSize:targetSize withHorizontalFittingPriority:UILayoutPriorityFittingSizeLevel
                   verticalFittingPriority:UILayoutPriorityFittingSizeLevel];
}
- (CGSize)systemLayoutSizeFittingSize:(CGSize)target
        withHorizontalFittingPriority:(UILayoutPriority)horizontal
              verticalFittingPriority:(UILayoutPriority)vertical {
  [self updateConstraintsIfNeeded];
  Build b;
  build_start(&b, self, YES);
  b.target[0] = target.width, b.target[1] = target.height;
  b.target_priority[0] = horizontal, b.target_priority[1] = vertical;
  build_solve(&b);
  UIEdgeInsets a = self.alignmentRectInsets;
  double s = screen_scale();
  CGSize size = CGSizeMake(ceil((value(&b, 0, 2) + a.left + a.right) * s - 1e-3) / s,
                           ceil((value(&b, 0, 3) + a.top + a.bottom) * s - 1e-3) / s);
  build_end(&b);
  return size;
}
@end

@implementation UIView (UILayoutGuideSupport)
- (NSArray<UILayoutGuide *> *)layoutGuides { return [apx_state(self)->guides copy] ?: @[]; }
- (void)addLayoutGuide:(UILayoutGuide *)guide {
  if (!guide || guide->_owner == self) return;
  if (guide->_owner) [guide->_owner removeLayoutGuide:guide];
  ApxLayoutState *s = apx_state(self);
  if (!s->guides) s->guides = [NSMutableArray array];
  [s->guides addObject:guide];
  guide->_owner = self;
}
- (void)removeLayoutGuide:(UILayoutGuide *)guide {
  if (!guide || guide->_owner != self) return;
  for (UIView *v = self; v; v = v.superview)
    for (NSLayoutConstraint *k in [apx_state(v)->constraints copy])
      if (k->_rawFirst == guide || k->_rawSecond == guide) k.active = NO;
  guide->_owner = nil;
  [apx_state(self)->guides removeObjectIdenticalTo:guide];
}
#define SYSTEM_GUIDE(name, slot, kind)                                                               \
  -(UILayoutGuide *)name {                                                                           \
    ApxLayoutState *s = apx_state(self);                                                             \
    if (!s->slot) {                                                                                  \
      s->slot = [UILayoutGuide _apxGuideOfKind:kind owner:self];                                     \
      s->slot.identifier = @"UIView" #name;                                                          \
    }                                                                                                \
    return s->slot;                                                                                  \
  }
SYSTEM_GUIDE(layoutMarginsGuide, margins, ApxGuideMargins)
SYSTEM_GUIDE(readableContentGuide, readable, ApxGuideReadable)
SYSTEM_GUIDE(safeAreaLayoutGuide, safe, ApxGuideSafeArea)
- (UIKeyboardLayoutGuide *)keyboardLayoutGuide {
  ApxLayoutState *s = apx_state(self);
  if (!s->keyboard) s->keyboard = [UIKeyboardLayoutGuide _apxGuideOfKind:ApxGuideKeyboard owner:self];
  return s->keyboard;
}
@end

@implementation UIScrollView (UIConstraintBasedLayout)
SYSTEM_GUIDE(contentLayoutGuide, content, ApxGuideContent)
SYSTEM_GUIDE(frameLayoutGuide, frame, ApxGuideFrame)
@end

#define ANCHOR(name, which, type) \
  - (type *)name { return [type _apxAnchorWithItem:self attribute:which]; }
@implementation UIView (UIViewLayoutConstraintCreation)
ANCHOR(leadingAnchor, NSLayoutAttributeLeading, NSLayoutXAxisAnchor)
ANCHOR(trailingAnchor, NSLayoutAttributeTrailing, NSLayoutXAxisAnchor)
ANCHOR(leftAnchor, NSLayoutAttributeLeft, NSLayoutXAxisAnchor)
ANCHOR(rightAnchor, NSLayoutAttributeRight, NSLayoutXAxisAnchor)
ANCHOR(centerXAnchor, NSLayoutAttributeCenterX, NSLayoutXAxisAnchor)
ANCHOR(topAnchor, NSLayoutAttributeTop, NSLayoutYAxisAnchor)
ANCHOR(bottomAnchor, NSLayoutAttributeBottom, NSLayoutYAxisAnchor)
ANCHOR(centerYAnchor, NSLayoutAttributeCenterY, NSLayoutYAxisAnchor)
ANCHOR(firstBaselineAnchor, NSLayoutAttributeFirstBaseline, NSLayoutYAxisAnchor)
ANCHOR(lastBaselineAnchor, NSLayoutAttributeLastBaseline, NSLayoutYAxisAnchor)
ANCHOR(widthAnchor, NSLayoutAttributeWidth, NSLayoutDimension)
ANCHOR(heightAnchor, NSLayoutAttributeHeight, NSLayoutDimension)
@end

// ---- Questions about the solution ----

// What is asked about along an axis: an attribute of the item, or its place in its superview (q = axis) or size.
static double quantity(Build *b, int index, int q, NSLayoutAttribute a, Expr *e) {
  Item *it = &b->items[index];
  e->n = 0, e->c = 0;
  if (a != NSLayoutAttributeNotAnAttribute) {
    UIView *view = it->guide ? ((UILayoutGuide *)it->obj)->_owner : it->obj;
    BOOL rtl = view.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft;
    attribute(b, index, a, 1, NO, rtl, e);
  } else {
    part(b, index, q, 1, e);
    if (q < 2 && it->parent >= 0) part(b, it->parent, q, -1, e);
  }
  double now = e->c;
  for (int i = 0; i < e->n; i++) now += e->t[i].k * ls_value(b->solver[q & 1], e->t[i].var);
  return now;
}
// The engine that places the item, solved again for a question; NO when no constraints place it.
static BOOL ask(Build *b, id obj, BOOL guide, int *index) {
  UIView *view = guide ? ((UILayoutGuide *)obj)->_owner : obj;
  if (!view) return NO;
  UIView *host = guide || !view.superview ? apx_content_host(view) : apx_content_host(view.superview);
  if (!guide && is_host(view, apx_state(view)) && !apx_state(view)->outside) return NO;
  apx_layout_prepare(host);
  build_start(b, host, NO);
  *index = item_for(b, obj, guide);
  build_solve(b);
  return YES;
}
static LSolver *solve_open(Build *b, int axis) {
  int axes = b->mixed ? 3 : 1 << axis;
  LSolver *old = b->solver[axis];
  if (b->mixed) b->solver[1 - axis] = NULL;
  ls_free(old);
  b->open = YES;
  return solve_axes(b, axes, NO);
}
// Ambiguous: a wish weaker than any constraint, in one direction or the other, moves it.
BOOL apx_layout_ambiguous(id obj, BOOL guide, NSLayoutAttribute a) {
  Build b;
  int index;
  if (!ask(&b, obj, guide, &index)) return NO;
  BOOL found = NO;
  for (int axis = 0; axis < 2 && !found; axis++) {
    if (a != NSLayoutAttributeNotAnAttribute && axis_of(a) != axis) continue;
    LSolver *s = solve_open(&b, axis);
    for (int size = 0; size < (a == NSLayoutAttributeNotAnAttribute ? 2 : 1) && !found; size++) {
      Expr e;
      double now = quantity(&b, index, axis + 2 * size, a, &e);
      for (int way = 0; way < 2 && !found && e.n; way++) {
        ls_add(s, e.t, e.n, e.c - now + (way ? 100 : -100), L_EQ, 0.01 * (1 + way + 2 * size), -5);
        ls_solve(s);
        found = fabs(quantity(&b, index, axis + 2 * size, a, &e) - now) > 0.01;
      }
    }
  }
  build_end(&b);
  return found;
}
// Those that keep the quantity from moving: what a required equation for another value contradicts, when all the
// constraints that hold are required.
NSArray<NSLayoutConstraint *> *apx_layout_affecting(id obj, BOOL guide, NSLayoutAttribute a, int axis) {
  Build b;
  int index;
  if (!ask(&b, obj, guide, &index)) return @[];
  NSMutableOrderedSet<NSLayoutConstraint *> *found = [NSMutableOrderedSet orderedSet];
  int axes = b.mixed ? 3 : 1 << axis, quantities = a == NSLayoutAttributeNotAnAttribute ? 2 : 1;
  Expr e;
  BOOL *holds = calloc((size_t)b.nrel + 1, sizeof(BOOL)), *fits = calloc((size_t)b.n * 2, sizeof(BOOL));
  for (int i = 0; i < b.nrel; i++) {
    Relation *r = &b.rel[i];
    if (axes != 3 && r->axis != axis) continue;
    relation_terms(&b, r, &e);
    double off = e.c;
    for (int t = 0; t < e.n; t++) off += e.t[t].k * ls_value(b.solver[axis], e.t[t].var);
    int way = (int)r->k->_relation;
    holds[i] = way < 0 ? off < 1e-4 : way > 0 ? off > -1e-4 : fabs(off) < 1e-4;
  }
  int n = b.n;
  for (int i = 0; i < n; i++)
    for (int d = 0; d < 2; d++)
      fits[i * 2 + d] = axes & 1 << d && !b.items[i].guide && b.items[i].v[d + 2] >= 0 && b.items[i].fit[d] >= 0 &&
                        fabs(value(&b, i, d + 2) - b.items[i].fit[d]) < 1e-4;
  double now[2];
  for (int q = 0; q < quantities; q++) now[q] = quantity(&b, index, axis + 2 * q, a, &e);
  LSolver *other = b.mixed ? NULL : b.solver[1 - axis];
  ls_free(b.solver[axis]);
  for (int test = 0; test < quantities * 2; test++) {
    LSolver *s = ls_new(1);
    for (int d = 0; d < 2; d++) {
      if (!(axes & 1 << d)) continue;
      b.solver[d] = s;
      for (int i = 0; i < b.n; i++) item_variables(&b, i, d, s);
      for (int i = 0; i < b.n; i++) autoresizing(&b, i, d, s);
    }
    for (int i = 0; i < b.nrel; i++) {
      if (!holds[i]) continue;
      relation_terms(&b, &b.rel[i], &e);
      ls_add(s, e.t, e.n, e.c, (int)b.rel[i].k->_relation, L_REQUIRED, i);
    }
    for (int i = 0; i < n * 2; i++) {
      if (!fits[i]) continue;
      Item *it = &b.items[i / 2];
      LTerm t = {it->v[i % 2 + 2], 1};
      ls_add(s, &t, 1, it->c[i % 2 + 2] - it->fit[i % 2], L_EQ, L_REQUIRED, -3);
    }
    quantity(&b, index, axis + 2 * (test / 2), a, &e);
    if (e.n && !ls_add(s, e.t, e.n, e.c - now[test / 2] + (test % 2 ? 1 : -1), L_EQ, L_REQUIRED, -5)) {
      const int *tags;
      int count = ls_conflict(s, &tags);
      for (int i = 0; i < count; i++)
        if (tags[i] >= 0) [found addObject:b.rel[tags[i]].k];
    }
    ls_free(s);
  }
  b.solver[0] = other;
  b.solver[1] = NULL;
  free(holds);
  free(fits);
  build_end(&b);
  return found.array;
}

@implementation UIView (UIConstraintBasedLayoutDebugging)
- (NSArray<NSLayoutConstraint *> *)constraintsAffectingLayoutForAxis:(UILayoutConstraintAxis)axis {
  return apx_layout_affecting(self, NO, NSLayoutAttributeNotAnAttribute, (int)axis);
}
- (BOOL)hasAmbiguousLayout { return apx_layout_ambiguous(self, NO, NSLayoutAttributeNotAnAttribute); }
- (void)exerciseAmbiguityInLayout {
  if (!self.superview || !self.hasAmbiguousLayout) return;
  ApxEngine *e = engine_placing_content(self.superview);
  if (!e) return;
  // Somewhere in the superview: the constraints change that as far as they do not leave it open. UNDOCUMENTED: it stays until the next change
  // that has the layout solved.
  CGSize room = self.superview.bounds.size;
  double *w = e->wish;
  w[2] = arc4random_uniform((uint32_t)fmin(fmax(room.width, 1), 1e6)), w[3] = arc4random_uniform((uint32_t)fmin(fmax(room.height, 1), 1e6));
  w[0] = arc4random_uniform((uint32_t)fmin(fmax(room.width - w[2], 1), 1e6)), w[1] = arc4random_uniform((uint32_t)fmin(fmax(room.height - w[3], 1), 1e6));
  e->wished = self;
  apx_invalidate_place(self);
}
@end

@implementation UIView (ApxLayoutInternal)
- (BOOL)_apxSizeDependsOnWidth { return NO; }
- (CGSize)_apxSizeForWidth:(CGFloat)width { return self.intrinsicContentSize; }
- (CGFloat)_apxFirstBaseline {
  UIView *base = self.viewForFirstBaselineLayout;
  return base == self || !base ? 0 : [base convertPoint:CGPointMake(0, [base _apxFirstBaseline]) toView:self].y;
}
- (CGFloat)_apxLastBaseline {
  UIView *base = self.viewForLastBaselineLayout;
  if (base == self || !base) return 0;
  double y = base.bounds.size.height - [base _apxLastBaseline];
  return self.bounds.size.height - [base convertPoint:CGPointMake(0, y) toView:self].y;
}
- (CGFloat)_apxTextPlace { return -1; }
- (void)_apxInvalidatePlacement { apx_invalidate_place(self); }
@end

static void refresh_keyboard_guides(UIView *view) {
  ApxLayoutState *s = view._apxLayout;
  if (s && s->keyboardUsed) apx_invalidate_content(view);
  for (UIView *sub in view.subviews) refresh_keyboard_guides(sub);
}
void apx_keyboard_guide_changed(void) {
  for (UIWindow *w in UIApplication.sharedApplication.windows) refresh_keyboard_guides(w);
}
