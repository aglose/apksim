#ifndef APX_LIBKERN_OSBYTEORDER_H
#define APX_LIBKERN_OSBYTEORDER_H
#include <stdint.h>
#define OSSwapInt16(x) __builtin_bswap16(x)
#define OSSwapInt32(x) __builtin_bswap32(x)
#define OSSwapInt64(x) __builtin_bswap64(x)
#define OSSwapHostToBigInt16(x) __builtin_bswap16(x)
#define OSSwapHostToBigInt32(x) __builtin_bswap32(x)
#define OSSwapHostToBigInt64(x) __builtin_bswap64(x)
#define OSSwapBigToHostInt16(x) __builtin_bswap16(x)
#define OSSwapBigToHostInt32(x) __builtin_bswap32(x)
#define OSSwapBigToHostInt64(x) __builtin_bswap64(x)
#define OSSwapHostToLittleInt16(x) ((uint16_t)(x))
#define OSSwapHostToLittleInt32(x) ((uint32_t)(x))
#define OSSwapHostToLittleInt64(x) ((uint64_t)(x))
#define OSSwapLittleToHostInt16(x) ((uint16_t)(x))
#define OSSwapLittleToHostInt32(x) ((uint32_t)(x))
#define OSSwapLittleToHostInt64(x) ((uint64_t)(x))
#endif
