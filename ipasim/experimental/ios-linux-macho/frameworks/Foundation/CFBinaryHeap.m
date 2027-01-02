// CFBinaryHeap: the smallest value first, by the caller's comparison.
// APX_NO_ARC
#import "Foundation_Private.h"
#import <CoreFoundation/CFBinaryHeap.h>

@interface __APXBinaryHeap : NSObject {
 @package
  const void **_v;
  CFIndex _n, _cap;
  CFBinaryHeapCallBacks _cb;
  CFBinaryHeapCompareContext _context;
}
@end
static __APXBinaryHeap *H(CFBinaryHeapRef h) { return (__APXBinaryHeap *)h; }
static const void *keep(CFAllocatorRef a, const void *v) { return CFRetain(v); }
static void drop(CFAllocatorRef a, const void *v) { CFRelease(v); }
static CFComparisonResult by_text(const void *a, const void *b, void *unused) { return CFStringCompare(a, b, 0); }
const CFBinaryHeapCallBacks kCFStringBinaryHeapCallBacks = {0, keep, drop, CFCopyDescription, by_text};

@implementation __APXBinaryHeap
- (CFTypeID)_cfTypeID { return CFBinaryHeapGetTypeID(); }
- (void)dealloc {
  CFBinaryHeapRemoveAllValues((CFBinaryHeapRef)self);
  free(_v);
  if (_context.release && _context.info) _context.release(_context.info);
  [super dealloc];
}
@end
static CFComparisonResult order(__APXBinaryHeap *h, const void *a, const void *b) {
  return h->_cb.compare ? h->_cb.compare(a, b, h->_context.info) : a < b ? kCFCompareLessThan : a > b ? kCFCompareGreaterThan : kCFCompareEqualTo;
}
static void sink(__APXBinaryHeap *h, CFIndex i) {
  for (CFIndex k; (k = 2 * i + 1) < h->_n; i = k) {
    if (k + 1 < h->_n && order(h, h->_v[k + 1], h->_v[k]) < 0) k++;
    if (order(h, h->_v[i], h->_v[k]) <= 0) return;
    const void *v = h->_v[i];
    h->_v[i] = h->_v[k];
    h->_v[k] = v;
  }
}

CFTypeID CFBinaryHeapGetTypeID(void) { return (CFTypeID)[__APXBinaryHeap class]; }
CFBinaryHeapRef CFBinaryHeapCreate(CFAllocatorRef a, CFIndex capacity, const CFBinaryHeapCallBacks *callbacks, const CFBinaryHeapCompareContext *context) {
  __APXBinaryHeap *h = [[__APXBinaryHeap alloc] init];
  if (callbacks) h->_cb = *callbacks;
  if (context) h->_context = *context;
  if (h->_context.retain && h->_context.info) h->_context.info = (void *)h->_context.retain(h->_context.info);
  return (CFBinaryHeapRef)h;
}
CFBinaryHeapRef CFBinaryHeapCreateCopy(CFAllocatorRef a, CFIndex capacity, CFBinaryHeapRef from) {
  CFBinaryHeapRef h = CFBinaryHeapCreate(a, capacity, &H(from)->_cb, &H(from)->_context);
  for (CFIndex i = 0; i < H(from)->_n; i++) CFBinaryHeapAddValue(h, H(from)->_v[i]);
  return h;
}
CFIndex CFBinaryHeapGetCount(CFBinaryHeapRef h) { return H(h)->_n; }
CFIndex CFBinaryHeapGetCountOfValue(CFBinaryHeapRef h, const void *value) {
  CFIndex n = 0;
  for (CFIndex i = 0; i < H(h)->_n; i++) n += order(H(h), H(h)->_v[i], value) == kCFCompareEqualTo;
  return n;
}
Boolean CFBinaryHeapContainsValue(CFBinaryHeapRef h, const void *value) { return CFBinaryHeapGetCountOfValue(h, value) > 0; }
const void *CFBinaryHeapGetMinimum(CFBinaryHeapRef h) { return H(h)->_n ? H(h)->_v[0] : NULL; }
Boolean CFBinaryHeapGetMinimumIfPresent(CFBinaryHeapRef h, const void **value) {
  if (!H(h)->_n) return false;
  if (value) *value = H(h)->_v[0];
  return true;
}
void CFBinaryHeapGetValues(CFBinaryHeapRef ref, const void **values) {  // in order
  CFBinaryHeapRef h = CFBinaryHeapCreateCopy(NULL, 0, ref);
  for (; H(h)->_n; CFBinaryHeapRemoveMinimumValue(h)) *values++ = H(h)->_v[0];
  CFRelease(h);
}
void CFBinaryHeapApplyFunction(CFBinaryHeapRef h, CFBinaryHeapApplierFunction applier, void *context) {
  CFIndex n = H(h)->_n;
  const void **values = malloc(sizeof *values * (size_t)(n + 1));
  CFBinaryHeapGetValues(h, values);
  for (CFIndex i = 0; i < n; i++) applier(values[i], context);
  free(values);
}
void CFBinaryHeapAddValue(CFBinaryHeapRef ref, const void *value) {
  __APXBinaryHeap *h = H(ref);
  if (h->_n == h->_cap) h->_v = realloc(h->_v, (size_t)(h->_cap = MAX(h->_cap * 2, 8)) * sizeof *h->_v);
  if (h->_cb.retain) value = h->_cb.retain(NULL, value);
  CFIndex i = h->_n++;
  for (; i && order(h, value, h->_v[(i - 1) / 2]) < 0; i = (i - 1) / 2) h->_v[i] = h->_v[(i - 1) / 2];
  h->_v[i] = value;
}
void CFBinaryHeapRemoveMinimumValue(CFBinaryHeapRef ref) {
  __APXBinaryHeap *h = H(ref);
  if (!h->_n) return;
  const void *old = h->_v[0];
  h->_v[0] = h->_v[--h->_n];
  sink(h, 0);
  if (h->_cb.release) h->_cb.release(NULL, old);
}
void CFBinaryHeapRemoveAllValues(CFBinaryHeapRef ref) {
  __APXBinaryHeap *h = H(ref);
  CFIndex n = h->_n;
  h->_n = 0;
  for (CFIndex i = 0; i < n; i++)
    if (h->_cb.release) h->_cb.release(NULL, h->_v[i]);
}
