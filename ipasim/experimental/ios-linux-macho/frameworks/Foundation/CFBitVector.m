// CFBitVector: numbered bits, one byte each here.
// APX_NO_ARC
#import "Foundation_Private.h"
#import <CoreFoundation/CFBitVector.h>

@interface __APXBitVector : NSObject {
 @package
  UInt8 *_bits;
  CFIndex _n;
}
@end
static __APXBitVector *V(CFBitVectorRef v) { return (__APXBitVector *)v; }
@implementation __APXBitVector
- (CFTypeID)_cfTypeID { return CFBitVectorGetTypeID(); }
- (void)dealloc { free(_bits); [super dealloc]; }
- (BOOL)isEqual:(id)o { return o == self || ([o isKindOfClass:[__APXBitVector class]] && V((CFBitVectorRef)o)->_n == _n && (!_n || !memcmp(V((CFBitVectorRef)o)->_bits, _bits, (size_t)_n))); }
- (NSUInteger)hash { return (NSUInteger)_n; }
@end
static CFIndex end(CFBitVectorRef v, CFRange r) {
  if (r.location < 0 || r.length < 0 || r.location > V(v)->_n - r.length)
    APXRaise(NSRangeException, @"CFBitVector: range {%ld, %ld} is out of bounds of %ld bits", (long)r.location, (long)r.length, (long)V(v)->_n);
  return r.location + r.length;
}
static CFRange one(CFIndex i) { return CFRangeMake(i, 1); }
static CFRange whole(CFBitVectorRef v) { return CFRangeMake(0, V(v)->_n); }

CFTypeID CFBitVectorGetTypeID(void) { return (CFTypeID)[__APXBitVector class]; }
CFMutableBitVectorRef CFBitVectorCreateMutable(CFAllocatorRef a, CFIndex capacity) { return (CFMutableBitVectorRef)[[__APXBitVector alloc] init]; }
CFBitVectorRef CFBitVectorCreate(CFAllocatorRef a, const UInt8 *bytes, CFIndex n) {
  CFMutableBitVectorRef v = CFBitVectorCreateMutable(a, 0);
  CFBitVectorSetCount(v, n);
  for (CFIndex i = 0; i < n; i++) V(v)->_bits[i] = bytes[i / 8] >> (7 - i % 8) & 1;
  return v;
}
CFMutableBitVectorRef CFBitVectorCreateMutableCopy(CFAllocatorRef a, CFIndex capacity, CFBitVectorRef from) {
  CFMutableBitVectorRef v = CFBitVectorCreateMutable(a, 0);
  CFBitVectorSetCount(v, V(from)->_n);
  if (V(from)->_n) memcpy(V(v)->_bits, V(from)->_bits, (size_t)V(from)->_n);
  return v;
}
CFBitVectorRef CFBitVectorCreateCopy(CFAllocatorRef a, CFBitVectorRef from) { return CFBitVectorCreateMutableCopy(a, 0, from); }
CFIndex CFBitVectorGetCount(CFBitVectorRef v) { return V(v)->_n; }
void CFBitVectorSetCount(CFMutableBitVectorRef ref, CFIndex n) {
  __APXBitVector *v = V(ref);
  v->_bits = realloc(v->_bits, (size_t)n + 1);
  if (n > v->_n) memset(v->_bits + v->_n, 0, (size_t)(n - v->_n));
  v->_n = n;
}
CFIndex CFBitVectorGetCountOfBit(CFBitVectorRef v, CFRange r, CFBit value) {
  CFIndex n = 0;
  for (CFIndex i = r.location, e = end(v, r); i < e; i++) n += V(v)->_bits[i] == (value != 0);
  return n;
}
CFIndex CFBitVectorGetFirstIndexOfBit(CFBitVectorRef v, CFRange r, CFBit value) {
  for (CFIndex i = r.location, e = end(v, r); i < e; i++) if (V(v)->_bits[i] == (value != 0)) return i;
  return kCFNotFound;
}
CFIndex CFBitVectorGetLastIndexOfBit(CFBitVectorRef v, CFRange r, CFBit value) {
  for (CFIndex i = end(v, r); i-- > r.location;) if (V(v)->_bits[i] == (value != 0)) return i;
  return kCFNotFound;
}
Boolean CFBitVectorContainsBit(CFBitVectorRef v, CFRange r, CFBit value) { return CFBitVectorGetFirstIndexOfBit(v, r, value) != kCFNotFound; }
CFBit CFBitVectorGetBitAtIndex(CFBitVectorRef v, CFIndex i) { end(v, one(i)); return V(v)->_bits[i]; }
void CFBitVectorGetBits(CFBitVectorRef v, CFRange r, UInt8 *bytes) {
  end(v, r);
  memset(bytes, 0, (size_t)(r.length + 7) / 8);
  for (CFIndex i = 0; i < r.length; i++) bytes[i / 8] |= V(v)->_bits[r.location + i] << (7 - i % 8);
}
void CFBitVectorFlipBits(CFMutableBitVectorRef v, CFRange r) { for (CFIndex i = r.location, e = end(v, r); i < e; i++) V(v)->_bits[i] ^= 1; }
void CFBitVectorFlipBitAtIndex(CFMutableBitVectorRef v, CFIndex i) { CFBitVectorFlipBits(v, one(i)); }
void CFBitVectorSetBits(CFMutableBitVectorRef v, CFRange r, CFBit value) { for (CFIndex i = r.location, e = end(v, r); i < e; i++) V(v)->_bits[i] = value != 0; }
void CFBitVectorSetBitAtIndex(CFMutableBitVectorRef v, CFIndex i, CFBit value) { CFBitVectorSetBits(v, one(i), value); }
void CFBitVectorSetAllBits(CFMutableBitVectorRef v, CFBit value) { CFBitVectorSetBits(v, whole(v), value); }
