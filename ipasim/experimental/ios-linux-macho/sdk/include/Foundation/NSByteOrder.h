#ifndef APX_NSBYTEORDER_H
#define APX_NSBYTEORDER_H
#include <CoreFoundation/CFByteOrder.h>
#include <Foundation/NSObjCRuntime.h>
enum {
  NS_UnknownByteOrder = CFByteOrderUnknown,
  NS_LittleEndian = CFByteOrderLittleEndian,
  NS_BigEndian = CFByteOrderBigEndian
};
NS_INLINE long NSHostByteOrder(void) { return NS_LittleEndian; }
#define APX_SWAP(name, type, bits) \
  NS_INLINE type NSSwap##name(type v) { return (type)__builtin_bswap##bits(v); } \
  NS_INLINE type NSSwapBig##name##ToHost(type v) { return NSSwap##name(v); } \
  NS_INLINE type NSSwapHost##name##ToBig(type v) { return NSSwap##name(v); } \
  NS_INLINE type NSSwapLittle##name##ToHost(type v) { return v; } \
  NS_INLINE type NSSwapHost##name##ToLittle(type v) { return v; }
APX_SWAP(Short, unsigned short, 16)
APX_SWAP(Int, unsigned int, 32)
APX_SWAP(Long, unsigned long, 64)
APX_SWAP(LongLong, unsigned long long, 64)
#undef APX_SWAP
#endif
