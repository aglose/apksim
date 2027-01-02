#ifndef APX_MACTYPES_H
#define APX_MACTYPES_H
#include <stdbool.h>
#include <stdint.h>
#include <sys/types.h>
typedef unsigned char Boolean;
typedef uint8_t UInt8;
typedef int8_t SInt8;
typedef uint16_t UInt16;
typedef int16_t SInt16;
typedef uint32_t UInt32;
typedef int32_t SInt32;
typedef uint64_t UInt64;
typedef int64_t SInt64;
typedef float Float32;
typedef double Float64;
typedef SInt32 OSStatus;
typedef SInt16 OSErr;
typedef UInt32 FourCharCode, OSType;
typedef UInt16 UniChar;
typedef UInt8 UTF8Char;
typedef UInt16 UTF16Char;
typedef UInt32 UTF32Char;
typedef unsigned long UniCharCount;
#ifndef TRUE
#define TRUE 1
#define FALSE 0
#endif
enum { noErr = 0, kNilOptions = 0 };
#endif
