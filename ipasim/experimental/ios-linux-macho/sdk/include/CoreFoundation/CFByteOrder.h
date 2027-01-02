#ifndef APX_CFBYTEORDER_H
#define APX_CFBYTEORDER_H
#include <CoreFoundation/CFBase.h>
// All inline, as in the iOS SDK: nothing here is a symbol of the framework. arm64 is little-endian.
#include <libkern/OSByteOrder.h>
enum __CFByteOrder { CFByteOrderUnknown, CFByteOrderLittleEndian, CFByteOrderBigEndian };
typedef CFIndex CFByteOrder;
typedef struct { uint32_t v; } CFSwappedFloat32;
typedef struct { uint64_t v; } CFSwappedFloat64;
CF_INLINE CFByteOrder CFByteOrderGetCurrent(void) { return CFByteOrderLittleEndian; }
CF_INLINE uint16_t CFSwapInt16(uint16_t v) { return __builtin_bswap16(v); }
CF_INLINE uint32_t CFSwapInt32(uint32_t v) { return __builtin_bswap32(v); }
CF_INLINE uint64_t CFSwapInt64(uint64_t v) { return __builtin_bswap64(v); }
#define APX_SWAP(bits) \
  CF_INLINE uint##bits##_t CFSwapInt##bits##BigToHost(uint##bits##_t v) { return CFSwapInt##bits(v); } \
  CF_INLINE uint##bits##_t CFSwapInt##bits##HostToBig(uint##bits##_t v) { return CFSwapInt##bits(v); } \
  CF_INLINE uint##bits##_t CFSwapInt##bits##LittleToHost(uint##bits##_t v) { return v; } \
  CF_INLINE uint##bits##_t CFSwapInt##bits##HostToLittle(uint##bits##_t v) { return v; }
APX_SWAP(16)
APX_SWAP(32)
APX_SWAP(64)
#undef APX_SWAP
#define APX_SWAP(name, type, bits) \
  CF_INLINE CFSwappedFloat##bits CFConvert##name##HostToSwapped(type v) { \
    union { type f; CFSwappedFloat##bits s; } u = {.f = v}; \
    u.s.v = CFSwapInt##bits(u.s.v); \
    return u.s; \
  } \
  CF_INLINE type CFConvert##name##SwappedToHost(CFSwappedFloat##bits v) { \
    union { type f; CFSwappedFloat##bits s; } u = {.s = v}; \
    u.s.v = CFSwapInt##bits(u.s.v); \
    return u.f; \
  }
APX_SWAP(Float32, Float32, 32)
APX_SWAP(Float, float, 32)
APX_SWAP(Float64, Float64, 64)
APX_SWAP(Double, double, 64)
#undef APX_SWAP
#endif
