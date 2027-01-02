// Shared by frameworks/Foundation/net only.
#ifndef APX_NET_PRIVATE_H
#define APX_NET_PRIVATE_H
#import "../Foundation_Private.h"
#include <ctype.h>
#include <stdlib.h>
#include <string.h>

// ---- Growable byte buffer ----
typedef struct { uint8_t *p; size_t n, cap; } APXBytes;
void APXBytesAdd(APXBytes *b, const void *bytes, size_t n);
void APXBytesByte(APXBytes *b, uint8_t c);
void APXBytesCStr(APXBytes *b, const char *s);
void APXBytesString(APXBytes *b, NSString *s);  // as UTF-8; a lone surrogate becomes U+FFFD
NSData *APXBytesData(APXBytes *b);              // takes the bytes over
NSString *APXBytesNSString(APXBytes *b);        // from UTF-8, frees the bytes; nil when invalid

// ---- Unicode ----
// UTF-16 to UTF-8; out holds 3 * n bytes. Lone surrogates become U+FFFD and set *lone.
size_t APXToUTF8(const unichar *s, size_t n, uint8_t *out, BOOL *lone);
// UTF-8 to UTF-16; out holds n units. -1 when the bytes are not UTF-8.
ssize_t APXFromUTF8(const uint8_t *s, size_t n, unichar *out);
unichar *APXCopyChars(NSString *s, NSUInteger *n);  // malloc'd

// ---- URLs (NSURL.m) ----
enum {
  APXURLUser = 1, APXURLPassword = 2, APXURLHost = 4, APXURLPath = 8, APXURLQuery = 16, APXURLFragment = 32,
  APXURLQueryItem = 64,   // a query item's name or value: the query's characters without & and =
  APXURLFilePath = 128,   // what a file path or an appended path component leaves alone: the path's without ;
  APXURLPathNoColon = 256,
  APXURLUnreserved = 512,
};
typedef struct {
  NSRange scheme, user, password, host, port, path, query, fragment;  // location NSNotFound: absent
  BOOL authority;
} APXURLRanges;
BOOL APXURLAllowed(unichar c, int component);
// Splits by RFC 3986 and checks each component. With `encode`, what is not allowed is percent-encoded (a host becomes
// IDNA). nil when s is no URL. The result is ASCII, and *r are its ranges.
NSString *APXURLParse(NSString *s, BOOL encode, APXURLRanges *r);
NSString *APXPercentEncode(NSString *s, int component, BOOL keepEscapes);
NSString *APXPercentDecode(NSString *s);  // nil when an escape or the UTF-8 is broken
BOOL APXURLIsValid(NSString *s, int component);

// ---- Errors ----
struct stat;
NSDate *APXCreationDate(const char *path, const struct stat *st);  // NSFileManager.m
NSError *APXFileError(NSInteger code, NSString *path, int err);
#define APXSetError(ref, value) do { if (ref) *(ref) = (value); } while (0)

// ---- Values ----
int APXFormatDouble(char out[40], double v);  // shortest text that reads back as v
double APXDoubleOf(const char *s, size_t n);  // strtod of bytes that need no NUL
// ---- Streams (NSStream.m) ----
NSData *APXReadAll(NSInputStream *stream, NSError **error);  // opens it when needed; nil on an error
// Streams over a TCP connection: to a host, or over a socket that is connected (host nil).
void APXSocketStreams(NSString *host, NSInteger port, int fd, NSInputStream **in, NSOutputStream **out);
NSInteger APXWriteAll(NSOutputStream *stream, NSData *data, NSError **error);  // 0 on an error

// The CF$UID reference of a keyed archive, in property lists.
@interface __APXArchiverUID : NSObject {
 @public
  uint32_t _value;
}
+ (instancetype)uid:(uint32_t)value;
@end
#endif
