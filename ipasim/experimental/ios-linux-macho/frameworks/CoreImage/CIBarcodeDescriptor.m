#import "Barcode_Private.h"

@implementation CIBarcodeDescriptor
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)d { return [super init]; }
- (void)encodeWithCoder:(NSCoder *)e {}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (NSArray *)_apxParts { return @[]; }
- (BOOL)isEqual:(CIBarcodeDescriptor *)o { return o == self || ([o class] == [self class] && [[o _apxParts] isEqual:[self _apxParts]]); }
- (NSUInteger)hash { return [[self _apxParts].firstObject hash]; }
@end

@implementation CIQRCodeDescriptor
- (instancetype)initWithPayload:(NSData *)payload symbolVersion:(NSInteger)version maskPattern:(uint8_t)mask
           errorCorrectionLevel:(CIQRCodeErrorCorrectionLevel)level {
  if (!payload || version < 1 || version > 40 || mask > 7 || (level != 'L' && level != 'M' && level != 'Q' && level != 'H')) return nil;
  self = [super init];
  _errorCorrectedPayload = [payload copy], _symbolVersion = version, _maskPattern = mask, _errorCorrectionLevel = level;
  return self;
}
+ (instancetype)descriptorWithPayload:(NSData *)payload symbolVersion:(NSInteger)version maskPattern:(uint8_t)mask
                 errorCorrectionLevel:(CIQRCodeErrorCorrectionLevel)level {
  return [[self alloc] initWithPayload:payload symbolVersion:version maskPattern:mask errorCorrectionLevel:level];
}
- (NSArray *)_apxParts { return @[ _errorCorrectedPayload, @(_symbolVersion), @(_maskPattern), @(_errorCorrectionLevel) ]; }
- (instancetype)initWithCoder:(NSCoder *)d {
  return [self initWithPayload:[d decodeObjectOfClass:[NSData class] forKey:@"payload"] symbolVersion:[d decodeIntegerForKey:@"version"]
                   maskPattern:(uint8_t)[d decodeIntegerForKey:@"mask"] errorCorrectionLevel:[d decodeIntegerForKey:@"level"]];
}
- (void)encodeWithCoder:(NSCoder *)e {
  [e encodeObject:_errorCorrectedPayload forKey:@"payload"];
  [e encodeInteger:_symbolVersion forKey:@"version"], [e encodeInteger:_maskPattern forKey:@"mask"], [e encodeInteger:_errorCorrectionLevel forKey:@"level"];
}
@end

@implementation CIAztecCodeDescriptor
- (instancetype)initWithPayload:(NSData *)payload isCompact:(BOOL)compact layerCount:(NSInteger)layers dataCodewordCount:(NSInteger)words {
  if (!payload || layers < 1 || layers > (compact ? 4 : 32) || words < 1 || words > (compact ? 64 : 2048)) return nil;
  self = [super init];
  _errorCorrectedPayload = [payload copy], _isCompact = compact, _layerCount = layers, _dataCodewordCount = words;
  return self;
}
+ (instancetype)descriptorWithPayload:(NSData *)payload isCompact:(BOOL)compact layerCount:(NSInteger)layers dataCodewordCount:(NSInteger)words {
  return [[self alloc] initWithPayload:payload isCompact:compact layerCount:layers dataCodewordCount:words];
}
- (NSArray *)_apxParts { return @[ _errorCorrectedPayload, @(_isCompact), @(_layerCount), @(_dataCodewordCount) ]; }
- (instancetype)initWithCoder:(NSCoder *)d {
  return [self initWithPayload:[d decodeObjectOfClass:[NSData class] forKey:@"payload"] isCompact:[d decodeBoolForKey:@"compact"]
                    layerCount:[d decodeIntegerForKey:@"layers"] dataCodewordCount:[d decodeIntegerForKey:@"words"]];
}
- (void)encodeWithCoder:(NSCoder *)e {
  [e encodeObject:_errorCorrectedPayload forKey:@"payload"];
  [e encodeBool:_isCompact forKey:@"compact"], [e encodeInteger:_layerCount forKey:@"layers"], [e encodeInteger:_dataCodewordCount forKey:@"words"];
}
@end

@implementation CIPDF417CodeDescriptor
- (instancetype)initWithPayload:(NSData *)payload isCompact:(BOOL)compact rowCount:(NSInteger)rows columnCount:(NSInteger)columns {
  if (!payload || rows < 3 || rows > 90 || columns < 1 || columns > 30) return nil;
  self = [super init];
  _errorCorrectedPayload = [payload copy], _isCompact = compact, _rowCount = rows, _columnCount = columns;
  return self;
}
+ (instancetype)descriptorWithPayload:(NSData *)payload isCompact:(BOOL)compact rowCount:(NSInteger)rows columnCount:(NSInteger)columns {
  return [[self alloc] initWithPayload:payload isCompact:compact rowCount:rows columnCount:columns];
}
- (NSArray *)_apxParts { return @[ _errorCorrectedPayload, @(_isCompact), @(_rowCount), @(_columnCount) ]; }
- (instancetype)initWithCoder:(NSCoder *)d {
  return [self initWithPayload:[d decodeObjectOfClass:[NSData class] forKey:@"payload"] isCompact:[d decodeBoolForKey:@"compact"]
                      rowCount:[d decodeIntegerForKey:@"rows"] columnCount:[d decodeIntegerForKey:@"columns"]];
}
- (void)encodeWithCoder:(NSCoder *)e {
  [e encodeObject:_errorCorrectedPayload forKey:@"payload"];
  [e encodeBool:_isCompact forKey:@"compact"], [e encodeInteger:_rowCount forKey:@"rows"], [e encodeInteger:_columnCount forKey:@"columns"];
}
@end

@implementation CIDataMatrixCodeDescriptor
- (instancetype)initWithPayload:(NSData *)payload rowCount:(NSInteger)rows columnCount:(NSInteger)columns eccVersion:(CIDataMatrixCodeECCVersion)version {
  if (!payload || rows < 8 || rows > 144 || columns < 9 || columns > 144) return nil;
  self = [super init];
  _errorCorrectedPayload = [payload copy], _rowCount = rows, _columnCount = columns, _eccVersion = version;
  return self;
}
+ (instancetype)descriptorWithPayload:(NSData *)payload rowCount:(NSInteger)rows columnCount:(NSInteger)columns eccVersion:(CIDataMatrixCodeECCVersion)version {
  return [[self alloc] initWithPayload:payload rowCount:rows columnCount:columns eccVersion:version];
}
- (NSArray *)_apxParts { return @[ _errorCorrectedPayload, @(_rowCount), @(_columnCount), @(_eccVersion) ]; }
- (instancetype)initWithCoder:(NSCoder *)d {
  return [self initWithPayload:[d decodeObjectOfClass:[NSData class] forKey:@"payload"] rowCount:[d decodeIntegerForKey:@"rows"]
                   columnCount:[d decodeIntegerForKey:@"columns"] eccVersion:[d decodeIntegerForKey:@"version"]];
}
- (void)encodeWithCoder:(NSCoder *)e {
  [e encodeObject:_errorCorrectedPayload forKey:@"payload"];
  [e encodeInteger:_rowCount forKey:@"rows"], [e encodeInteger:_columnCount forKey:@"columns"], [e encodeInteger:_eccVersion forKey:@"version"];
}
@end

CIBarcodeDescriptor *apx_code_descriptor(const ApxCode *c) {
  if (!c->words) return nil;
  NSData *words = [NSData dataWithBytes:c->words length:c->word_count];
  if (c->kind == APX_CODE_QR)
    return [[CIQRCodeDescriptor alloc] initWithPayload:words symbolVersion:c->version maskPattern:(uint8_t)c->mask errorCorrectionLevel:"LMQH"[c->level & 3]];
  if (c->kind == APX_CODE_AZTEC) return [[CIAztecCodeDescriptor alloc] initWithPayload:words isCompact:c->compact layerCount:c->layers dataCodewordCount:c->data_words];
  if (c->kind == APX_CODE_MATRIX)
    return [[CIDataMatrixCodeDescriptor alloc] initWithPayload:words rowCount:c->rows columnCount:c->columns eccVersion:CIDataMatrixCodeECCVersion200];
  // UNDOCUMENTED: how a codeword, which goes up to 928, stands in the payload. Here in two bytes, the high one first, without the words of correction.
  if (c->kind == APX_CODE_PDF417) return [[CIPDF417CodeDescriptor alloc] initWithPayload:words isCompact:NO rowCount:c->rows columnCount:c->columns];
  return nil;
}

// Shift JIS has a first byte of 81 to 9F in nearly all of its text: the kana, the punctuation and most characters of Chinese origin. In
// Latin 1 these are control characters. The other bytes of Shift JIS may as well be letters with accents, so they decide nothing.
static BOOL japanese(NSData *text) {
  const uint8_t *p = text.bytes;
  BOOL some = NO;
  for (NSUInteger i = 0, n = text.length; i < n; i++) {
    if (p[i] < 0x81 || (p[i] >= 0xA0 && p[i] < 0xE0)) continue;
    if (p[i] > 0xFC || i + 1 == n || p[i + 1] < 0x40 || p[i + 1] == 0x7F || p[i + 1] > 0xFC) return NO;
    some |= p[i++] < 0xA0;
  }
  return some;
}
// The numbers are those of ECI. Where a code says nothing of its characters, they are what the bytes can be: UTF-8, which most writers
// use, Shift JIS, or Latin 1, which the standard says.
NSString *apx_code_text(const ApxCode *c) {
  NSMutableString *text = [NSMutableString string];
  for (int i = 0; i < c->count; i++) {
    NSData *bytes = [NSData dataWithBytes:c->message + c->piece[i].from length:c->piece[i].count];
    NSStringEncoding e = 0;
    switch (c->piece[i].charset) {
      case 0: break;
      case 1: case 3: e = NSISOLatin1StringEncoding; break;
      case 4: e = NSISOLatin2StringEncoding; break;
      case 20: e = NSShiftJISStringEncoding; break;
      case 21: e = NSWindowsCP1250StringEncoding; break;
      case 22: e = NSWindowsCP1251StringEncoding; break;
      case 23: e = NSWindowsCP1252StringEncoding; break;
      case 25: e = NSUTF16BigEndianStringEncoding; break;
      case 26: e = NSUTF8StringEncoding; break;
      case 27: case 170: e = NSASCIIStringEncoding; break;
      default: apx_gap([NSString stringWithFormat:@"CoreImage: the characters of ECI %d in a barcode", c->piece[i].charset].UTF8String); return nil;
    }
    NSString *s = e ? [[NSString alloc] initWithData:bytes encoding:e] : nil;
    if (!e) {
      s = [[NSString alloc] initWithData:bytes encoding:NSUTF8StringEncoding] ?: (japanese(bytes) ? [[NSString alloc] initWithData:bytes encoding:NSShiftJISStringEncoding] : nil)
          ?: [[NSString alloc] initWithData:bytes encoding:NSISOLatin1StringEncoding];
    }
    if (!s) return nil;
    [text appendString:s];
  }
  return text;
}
