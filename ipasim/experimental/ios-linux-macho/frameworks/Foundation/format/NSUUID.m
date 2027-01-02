#import "Foundation/Foundation_Private.h"

@implementation NSUUID {
  uuid_t _bytes;
}
+ (BOOL)supportsSecureCoding { return YES; }
+ (instancetype)UUID { return [[self alloc] init]; }
- (instancetype)init {
  if (!(self = [super init])) return nil;
  arc4random_buf(_bytes, sizeof _bytes);
  _bytes[6] = (_bytes[6] & 0x0f) | 0x40;
  _bytes[8] = (_bytes[8] & 0x3f) | 0x80;
  return self;
}
- (instancetype)initWithUUIDBytes:(const uuid_t)bytes {
  if ((self = [super init]) && bytes) memcpy(_bytes, bytes, sizeof _bytes);
  return self;
}
- (instancetype)initWithUUIDString:(NSString *)string {
  if (!string) APXRaise(NSInvalidArgumentException, @"*** %@: nil argument", APXMethodName(self, _cmd));
  if (!(self = [super init]) || string.length != 36) return nil;
  int digits = 0;
  for (NSUInteger i = 0; i < 36; i++) {
    unichar c = [string characterAtIndex:i];
    if (i == 8 || i == 13 || i == 18 || i == 23) {
      if (c != '-') return nil;
      continue;
    }
    int v = c >= '0' && c <= '9'   ? c - '0'
            : c >= 'a' && c <= 'f' ? c - 'a' + 10
            : c >= 'A' && c <= 'F' ? c - 'A' + 10
                                   : -1;
    if (v < 0) return nil;
    _bytes[digits / 2] = _bytes[digits / 2] << 4 | v;
    digits++;
  }
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  NSUInteger n = 0;
  const uint8_t *b = [coder decodeBytesForKey:@"NS.uuidbytes" returnedLength:&n];
  return b && n == 16 ? [self initWithUUIDBytes:b] : nil;
}
- (void)encodeWithCoder:(NSCoder *)coder { [coder encodeBytes:_bytes length:16 forKey:@"NS.uuidbytes"]; }
- (id)copyWithZone:(NSZone *)zone { return self; }
- (void)getUUIDBytes:(uuid_t)uuid { memcpy(uuid, _bytes, sizeof _bytes); }
- (NSString *)UUIDString {
  char out[36];
  int n = 0;
  for (int i = 0; i < 16; i++) {
    if (i == 4 || i == 6 || i == 8 || i == 10) out[n++] = '-';
    out[n++] = "0123456789ABCDEF"[_bytes[i] >> 4];
    out[n++] = "0123456789ABCDEF"[_bytes[i] & 15];
  }
  return APXStringASCII(out, n);
}
- (NSString *)description { return self.UUIDString; }
- (NSComparisonResult)compare:(NSUUID *)other {
  int c = memcmp(_bytes, other->_bytes, sizeof _bytes);
  return c < 0 ? NSOrderedAscending : c ? NSOrderedDescending : NSOrderedSame;
}
- (BOOL)isEqual:(id)object {
  return object == self ||
         ([object isKindOfClass:[NSUUID class]] && !memcmp(_bytes, ((NSUUID *)object)->_bytes, sizeof _bytes));
}
- (NSUInteger)hash {
  NSUInteger h[2];
  memcpy(h, _bytes, sizeof h);
  return h[0] ^ h[1];
}
@end
