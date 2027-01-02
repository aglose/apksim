#import "ApxTextShape.h"
#include <math.h>
#include <stdlib.h>

typedef struct { CGPoint a, b; } Edge;  // a is above b, or it was turned round
typedef struct { CGFloat (*at)[2]; NSUInteger count, room; } Spans;

@interface ApxTextOutline : NSObject {
 @public
  Edge *edges;
  int8_t *turns;  // 1 for an edge that went down, -1 for one that went up
  size_t count, room;
  BOOL evenOdd, hole;
  CGSize margin;
}
@end
@implementation ApxTextOutline
- (void)dealloc { free(edges), free(turns); }
@end

static void add_edge(ApxTextOutline *o, CGPoint a, CGPoint b) {
  if (a.y == b.y) return;  // level: the edges beside it say all
  if (o->count == o->room) {
    o->room = o->room ? o->room * 2 : 32;
    o->edges = realloc(o->edges, o->room * sizeof *o->edges);
    o->turns = realloc(o->turns, o->room);
    if (!o->edges || !o->turns) abort();
  }
  o->edges[o->count] = a.y < b.y ? (Edge){a, b} : (Edge){b, a};
  o->turns[o->count++] = a.y < b.y ? 1 : -1;
}
typedef struct {
  __unsafe_unretained ApxTextOutline *outline;
  CGAffineTransform map;
  CGPoint start, at;
} Walk;
static void walk(void *info, const CGPathElement *e) {
  Walk *w = info;
  CGPoint p[3];
  int n = e->type == kCGPathElementCloseSubpath       ? 0
          : e->type == kCGPathElementAddCurveToPoint  ? 3
          : e->type == kCGPathElementAddQuadCurveToPoint ? 2 : 1;
  for (int i = 0; i < n; i++) p[i] = CGPointApplyAffineTransform(e->points[i], w->map);
  if (e->type == kCGPathElementMoveToPoint || e->type == kCGPathElementCloseSubpath) {
    add_edge(w->outline, w->at, w->start);  // text sees every part of a path as closed
    w->at = w->start = n ? p[0] : w->start;
    return;
  }
  CGPoint from = w->at;
  enum { STEPS = 16 };
  for (int i = 1; n > 1 && i < STEPS; i++) {
    CGFloat t = (CGFloat)i / STEPS, s = 1 - t;
    CGPoint q =
        n == 2 ? CGPointMake(s * s * from.x + 2 * s * t * p[0].x + t * t * p[1].x,
                             s * s * from.y + 2 * s * t * p[0].y + t * t * p[1].y)
               : CGPointMake(s * s * s * from.x + 3 * s * s * t * p[0].x + 3 * s * t * t * p[1].x + t * t * t * p[2].x,
                             s * s * s * from.y + 3 * s * s * t * p[0].y + 3 * s * t * t * p[1].y + t * t * t * p[2].y);
    add_edge(w->outline, w->at, q);
    w->at = q;
  }
  add_edge(w->outline, w->at, p[n - 1]);
  w->at = p[n - 1];
}

static void push(Spans *s, CGFloat a, CGFloat b) {
  if (s->count == s->room) {
    s->room = s->room ? s->room * 2 : 8;
    s->at = realloc(s->at, s->room * sizeof *s->at);
    if (!s->at) abort();
  }
  s->at[s->count][0] = a, s->at[s->count++][1] = b;
}
// free without (hole) or only with what the outline covers at y.
static void cut(Spans *free_, ApxTextOutline *o, CGFloat y) {
  typedef struct { CGFloat x; int turn; } Crossing;
  Crossing *all = malloc((o->count + 1) * sizeof *all);
  if (!all) abort();
  size_t n = 0;
  for (size_t i = 0; i < o->count; i++) {
    Edge e = o->edges[i];
    if (y < e.a.y || y >= e.b.y) continue;
    Crossing c = {e.a.x + (e.b.x - e.a.x) * (y - e.a.y) / (e.b.y - e.a.y), o->turns[i]};
    size_t k = n++;
    for (; k > 0 && all[k - 1].x > c.x; k--) all[k] = all[k - 1];
    all[k] = c;
  }
  Spans inside = {0}, left = {0};
  int winding = 0;
  for (size_t i = 0; i + 1 < n; i++) {
    winding += o->evenOdd ? 1 : all[i].turn;
    if (!(o->evenOdd ? winding & 1 : winding)) continue;
    CGFloat a = all[i].x, b = all[i + 1].x;
    if (inside.count && inside.at[inside.count - 1][1] >= a) inside.at[inside.count - 1][1] = b;
    else push(&inside, a, b);
  }
  for (NSUInteger k = 0; k < inside.count; k++) {
    inside.at[k][0] += o->hole ? -o->margin.width : o->margin.width;
    inside.at[k][1] += o->hole ? o->margin.width : -o->margin.width;
  }
  for (NSUInteger i = 0; i < free_->count; i++) {
    CGFloat a = free_->at[i][0], b = free_->at[i][1];
    for (NSUInteger k = 0; k < inside.count; k++) {
      CGFloat p = inside.at[k][0], q = inside.at[k][1];
      if (q <= a || p >= b) continue;
      if (!o->hole) {
        if (fmin(b, q) > fmax(a, p)) push(&left, fmax(a, p), fmin(b, q));
      } else {
        if (p > a) push(&left, a, p);
        a = fmax(a, q);
      }
    }
    if (o->hole && b > a) push(&left, a, b);
  }
  free(all), free(inside.at), free(free_->at);
  *free_ = left;
}

@implementation ApxTextShape {
  NSMutableArray<ApxTextOutline *> *_outlines;
}
- (void)addPath:(CGPathRef)path map:(CGAffineTransform)map evenOdd:(BOOL)evenOdd hole:(BOOL)hole margin:(CGSize)margin {
  ApxTextOutline *o = [[ApxTextOutline alloc] init];
  o->evenOdd = evenOdd;
  o->hole = hole;
  o->margin = margin;
  Walk w = {o, map, CGPointZero, CGPointZero};
  CGPathApply(path, &w, walk);
  add_edge(o, w.at, w.start);
  _outlines = _outlines ?: [NSMutableArray array];
  [_outlines addObject:o];
}
static int by_value(const void *a, const void *b) {
  CGFloat x = *(const CGFloat *)a, y = *(const CGFloat *)b;
  return x < y ? -1 : x > y;
}
- (ApxTextSpans)spansInWidth:(CGFloat)width {
  NSArray<ApxTextOutline *> *outlines = [_outlines copy];
  return ^NSUInteger(CGFloat top, CGFloat height, CGFloat (*out)[2], NSUInteger room) {
    Spans s = {0};
    push(&s, 0, width);
    for (ApxTextOutline *o in outlines) {
      // Between the corners of the outline its edges are straight: looking just inside of both ends of each part is
      // enough. A line may touch the outline: sums of heights are not exact.
      CGFloat y0 = top - o->margin.height + 0.01, y1 = top + height + o->margin.height - 0.01,
              *ys = malloc((2 * o->count + 2) * sizeof *ys);
      size_t n = 0;
      if (!ys) abort();
      ys[n++] = y0, ys[n++] = y1;
      for (size_t i = 0; i < o->count; i++) {
        if (o->edges[i].a.y > y0 && o->edges[i].a.y < y1) ys[n++] = o->edges[i].a.y;
        if (o->edges[i].b.y > y0 && o->edges[i].b.y < y1) ys[n++] = o->edges[i].b.y;
      }
      qsort(ys, n, sizeof *ys, by_value);
      for (size_t i = 0; i + 1 < n && s.count; i++) {
        CGFloat part = ys[i + 1] - ys[i];
        if (part < 1e-6) continue;
        cut(&s, o, ys[i] + part * 1e-3);
        if (s.count) cut(&s, o, ys[i + 1] - part * 1e-3);
      }
      free(ys);
    }
    NSUInteger n = 0;
    for (NSUInteger i = 0; i < s.count && n < room; i++) {
      if (s.at[i][1] - s.at[i][0] < 1) continue;  // no letter is that narrow
      out[n][0] = s.at[i][0], out[n++][1] = s.at[i][1];
    }
    free(s.at);
    return n;
  };
}
@end
