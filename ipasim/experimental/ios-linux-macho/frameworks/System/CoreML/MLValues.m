// Arrays, sequences, feature values and the providers that hold them.
#import <CoreImage/CoreImage.h>
#import <ImageIO/ImageIO.h>
#import "ML_Private.h"

NSErrorDomain const MLModelErrorDomain = @"com.apple.CoreML";  // UNDOCUMENTED, as are the texts of the two options
MLFeatureValueImageOption const MLFeatureValueImageOptionCropRect = @"CropRect", MLFeatureValueImageOptionCropAndScale = @"CropAndScale";
NSError *ApxMLError(MLModelError code, NSString *what) { return [NSError errorWithDomain:MLModelErrorDomain code:code userInfo:@{NSLocalizedDescriptionKey : what}]; }
static id fail(NSError **error, MLModelError code, NSString *what) {
  if (error) *error = ApxMLError(code, what);
  return nil;
}

// ---- Arrays ----
int ApxMLSize(MLMultiArrayDataType type) {
  switch (type) {
    case MLMultiArrayDataTypeDouble: return 8;
    case MLMultiArrayDataTypeFloat32:
    case MLMultiArrayDataTypeInt32: return 4;
    case MLMultiArrayDataTypeFloat16: return 2;
    case MLMultiArrayDataTypeInt8: return 1;
  }
  return 0;
}
double ApxMLGet(const void *at, MLMultiArrayDataType type) {
  switch (type) {
    case MLMultiArrayDataTypeDouble: return *(const double *)at;
    case MLMultiArrayDataTypeFloat32: return *(const float *)at;
    case MLMultiArrayDataTypeInt32: return *(const int32_t *)at;
    case MLMultiArrayDataTypeFloat16: return *(const __fp16 *)at;
    case MLMultiArrayDataTypeInt8: return *(const int8_t *)at;
  }
  return 0;
}
void ApxMLPut(void *at, MLMultiArrayDataType type, double v) {
  switch (type) {
    case MLMultiArrayDataTypeDouble: *(double *)at = v; break;
    case MLMultiArrayDataTypeFloat32: *(float *)at = (float)v; break;
    case MLMultiArrayDataTypeInt32: *(int32_t *)at = v >= INT32_MAX ? INT32_MAX : v <= INT32_MIN ? INT32_MIN : v == v ? (int32_t)v : 0; break;
    case MLMultiArrayDataTypeFloat16: *(__fp16 *)at = (__fp16)v; break;
    case MLMultiArrayDataTypeInt8: *(int8_t *)at = v >= INT8_MAX ? INT8_MAX : v <= INT8_MIN ? INT8_MIN : v == v ? (int8_t)v : 0; break;
  }
}
enum { kMostRank = 32 };
@implementation MLMultiArray {
  void (^_deallocator)(void *);
  NSInteger _reach;  // elements from the first to behind the last
}
+ (BOOL)supportsSecureCoding { return YES; }
// The number of elements, or -1 for a shape that no array has or that is too large to count.
static NSInteger elements(NSArray<NSNumber *> *shape) {
  NSInteger n = 1;
  if (shape.count > kMostRank) return -1;
  for (NSNumber *d in shape) if (d.integerValue < 0 || __builtin_mul_overflow(n, d.integerValue, &n) || n > NSIntegerMax / 8) return -1;
  return n;
}
- (instancetype)initWithShape:(NSArray<NSNumber *> *)shape dataType:(MLMultiArrayDataType)type error:(NSError **)error {
  NSInteger n = elements(shape);
  int size = ApxMLSize(type);
  if (n < 0 || !size) return fail(error, MLModelErrorGeneric, [NSString stringWithFormat:@"No array has the shape %@ and the type %ld", shape, (long)type]);
  void *data = calloc((size_t)MAX(n, 1), (size_t)size);
  if (!data) return fail(error, MLModelErrorGeneric, @"There is not enough memory for the array");
  NSMutableArray *strides = [NSMutableArray array];
  NSInteger step = 1;
  for (NSNumber *d in shape.reverseObjectEnumerator) {
    [strides insertObject:@(step) atIndex:0];
    step *= MAX(d.integerValue, 1);
  }
  return [self initWithDataPointer:data shape:shape dataType:type strides:strides deallocator:^(void *p) { free(p); } error:error];
}
- (instancetype)initWithDataPointer:(void *)data shape:(NSArray<NSNumber *> *)shape dataType:(MLMultiArrayDataType)type strides:(NSArray<NSNumber *> *)strides
                        deallocator:(void (^)(void *))deallocator error:(NSError **)error {
  NSInteger n = elements(shape);
  if (n < 0 || !data || !ApxMLSize(type) || strides.count != shape.count) return fail(error, MLModelErrorGeneric, @"The shape and the strides do not go together");
  if ((self = [super init])) {
    _dataPointer = data;
    _dataType = type;
    _shape = [shape copy];
    _strides = [strides copy];
    _count = n;
    _deallocator = [deallocator copy];
    _reach = n ? 1 : 0;
    for (NSUInteger i = 0; n && i < shape.count; i++) _reach += (shape[i].integerValue - 1) * strides[i].integerValue;
  }
  return self;
}
- (instancetype)initWithPixelBuffer:(CVPixelBufferRef)buffer shape:(NSArray<NSNumber *> *)shape {  // "OneComponent16Half": its rows are the last dimension
  if (!buffer || CVPixelBufferGetPixelFormatType(buffer) != kCVPixelFormatType_OneComponent16Half || !shape.count || elements(shape) != (NSInteger)(CVPixelBufferGetWidth(buffer) * CVPixelBufferGetHeight(buffer)) ||
      shape.lastObject.unsignedLongValue != CVPixelBufferGetWidth(buffer))
    [NSException raise:NSInvalidArgumentException format:@"MLMultiArray: the buffer is not of 16-bit floats, or not of the shape %@", shape];
  CVPixelBufferRetain(buffer);
  CVPixelBufferLockBaseAddress(buffer, 0);
  NSMutableArray *strides = [NSMutableArray arrayWithObject:@1];
  NSInteger step = (NSInteger)CVPixelBufferGetBytesPerRow(buffer) / 2;
  for (NSInteger i = (NSInteger)shape.count - 2; i >= 0; i--) {
    [strides insertObject:@(step) atIndex:0];
    step *= shape[(NSUInteger)i].integerValue;
  }
  self = [self initWithDataPointer:CVPixelBufferGetBaseAddress(buffer) shape:shape dataType:MLMultiArrayDataTypeFloat16 strides:strides deallocator:^(void *p) {
    CVPixelBufferUnlockBaseAddress(buffer, 0);
    CVPixelBufferRelease(buffer);
  } error:NULL];
  _pixelBuffer = buffer;
  return self;
}
- (void)dealloc { if (_deallocator) _deallocator(_dataPointer); }
void ApxMLEach(MLMultiArray *a, void (NS_NOESCAPE ^visit)(NSInteger, void *)) {
  NSInteger rank = (NSInteger)a->_shape.count, size = ApxMLSize(a->_dataType), at[kMostRank] = {0}, dims[kMostRank], steps[kMostRank], offset = 0;
  for (NSInteger i = 0; i < rank; i++) dims[i] = a->_shape[(NSUInteger)i].integerValue, steps[i] = a->_strides[(NSUInteger)i].integerValue;
  for (NSInteger n = 0; n < a->_count; n++) {
    visit(n, (char *)a->_dataPointer + offset * size);
    for (NSInteger i = rank - 1; i >= 0; i--) {
      offset += steps[i];
      if (++at[i] < dims[i]) break;
      offset -= steps[i] * dims[i];
      at[i] = 0;
    }
  }
}
- (void *)_apxAt:(NSInteger)index {  // counted in row-major order
  if (index < 0 || index >= _count) [NSException raise:NSRangeException format:@"MLMultiArray: %ld of %ld", (long)index, (long)_count];
  NSInteger offset = 0;
  for (NSInteger i = (NSInteger)_shape.count - 1; i >= 0; i--) {
    NSInteger d = _shape[(NSUInteger)i].integerValue;
    offset += index % d * _strides[(NSUInteger)i].integerValue;
    index /= d;
  }
  return (char *)_dataPointer + offset * ApxMLSize(_dataType);
}
- (void *)_apxKey:(NSArray<NSNumber *> *)key {
  if (key.count != _shape.count) [NSException raise:NSInvalidArgumentException format:@"MLMultiArray: %lu indexes for %lu dimensions", (unsigned long)key.count, (unsigned long)_shape.count];
  NSInteger offset = 0;
  for (NSUInteger i = 0; i < key.count; i++) {
    NSInteger k = key[i].integerValue;
    if (k < 0 || k >= _shape[i].integerValue) [NSException raise:NSRangeException format:@"MLMultiArray: %@ in the shape %@", key, _shape];
    offset += k * _strides[i].integerValue;
  }
  return (char *)_dataPointer + offset * ApxMLSize(_dataType);
}
- (NSNumber *)_apxNumber:(const void *)at {
  switch (_dataType) {
    case MLMultiArrayDataTypeFloat32: return @(*(const float *)at);
    case MLMultiArrayDataTypeInt32: return @(*(const int32_t *)at);
    case MLMultiArrayDataTypeInt8: return @(*(const int8_t *)at);
    default: return @(ApxMLGet(at, _dataType));
  }
}
- (NSNumber *)objectAtIndexedSubscript:(NSInteger)i { return [self _apxNumber:[self _apxAt:i]]; }
- (NSNumber *)objectForKeyedSubscript:(NSArray<NSNumber *> *)key { return [self _apxNumber:[self _apxKey:key]]; }
- (void)setObject:(NSNumber *)v atIndexedSubscript:(NSInteger)i { ApxMLPut([self _apxAt:i], _dataType, v.doubleValue); }
- (void)setObject:(NSNumber *)v forKeyedSubscript:(NSArray<NSNumber *> *)key { ApxMLPut([self _apxKey:key], _dataType, v.doubleValue); }
- (void)getBytesWithHandler:(void (NS_NOESCAPE ^)(const void *, NSInteger))handler { handler(_dataPointer, _reach * ApxMLSize(_dataType)); }
- (void)getMutableBytesWithHandler:(void (NS_NOESCAPE ^)(void *, NSInteger, NSArray<NSNumber *> *))handler { handler(_dataPointer, _reach * ApxMLSize(_dataType), _strides); }
- (void)transferToMultiArray:(MLMultiArray *)to {
  if (![to.shape isEqual:_shape]) [NSException raise:NSInvalidArgumentException format:@"MLMultiArray: %@ does not go into %@", _shape, to.shape];
  MLMultiArrayDataType type = to.dataType;
  ApxMLEach(self, ^(NSInteger i, void *at) { ApxMLPut([to _apxAt:i], type, ApxMLGet(at, self->_dataType)); });
}
+ (instancetype)multiArrayByConcatenatingMultiArrays:(NSArray<MLMultiArray *> *)all alongAxis:(NSInteger)axis dataType:(MLMultiArrayDataType)type {
  NSMutableArray<NSNumber *> *shape = [all.firstObject.shape mutableCopy];
  if (axis < 0) axis += (NSInteger)shape.count;
  if (axis < 0 || axis >= (NSInteger)shape.count) [NSException raise:NSInvalidArgumentException format:@"MLMultiArray: there is no such axis to put arrays together"];
  NSUInteger along = (NSUInteger)axis;
  NSInteger total = 0;
  for (MLMultiArray *a in all) {
    NSMutableArray *same = [a.shape mutableCopy];
    if (same.count == shape.count) total += [same[along] integerValue], same[along] = shape[along];
    if (![same isEqual:shape]) [NSException raise:NSInvalidArgumentException format:@"MLMultiArray: %@ and %@ do not go together", a.shape, all[0].shape];
  }
  shape[along] = @(total);
  MLMultiArray *out = [[self alloc] initWithShape:shape dataType:type error:NULL];
  NSInteger inner = 1, before = 0;
  for (NSUInteger i = along + 1; i < shape.count; i++) inner *= shape[i].integerValue;
  char *to = out.dataPointer;
  int size = ApxMLSize(type);
  for (MLMultiArray *a in all) {
    NSInteger run = a.shape[along].integerValue * inner;
    ApxMLEach(a, ^(NSInteger i, void *at) { ApxMLPut(to + (i / run * total * inner + before + i % run) * size, type, ApxMLGet(at, a->_dataType)); });
    before += run;
  }
  return out;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  NSArray *shape = [c decodeObjectOfClasses:[NSSet setWithObjects:NSArray.class, NSNumber.class, nil] forKey:@"shape"];
  NSData *d = [c decodeObjectOfClass:NSData.class forKey:@"data"];
  MLMultiArrayDataType type = [c decodeIntegerForKey:@"type"];
  if (![shape isKindOfClass:NSArray.class] || !d || (NSUInteger)MAX(elements(shape), 0) * (NSUInteger)ApxMLSize(type) != d.length || !(self = [self initWithShape:shape dataType:type error:NULL])) return nil;
  memcpy(_dataPointer, d.bytes, d.length);
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c {
  int size = ApxMLSize(_dataType);
  NSMutableData *d = [NSMutableData dataWithLength:(NSUInteger)(_count * size)];
  char *to = d.mutableBytes;
  ApxMLEach(self, ^(NSInteger i, void *at) { memcpy(to + i * size, at, (size_t)size); });
  [c encodeObject:_shape forKey:@"shape"];
  [c encodeInteger:_dataType forKey:@"type"];
  [c encodeObject:d forKey:@"data"];
}
- (BOOL)isEqual:(id)o {
  MLMultiArray *a = o;
  if (a == self) return YES;
  if (![a isKindOfClass:MLMultiArray.class] || a->_dataType != _dataType || ![a->_shape isEqual:_shape]) return NO;
  __block BOOL same = YES;
  ApxMLEach(self, ^(NSInteger i, void *at) { if (same && ApxMLGet(at, self->_dataType) != ApxMLGet([a _apxAt:i], a->_dataType)) same = NO; });
  return same;
}
- (NSUInteger)hash { return _shape.hash ^ (NSUInteger)_dataType; }
- (NSString *)description {
  NSMutableArray *some = [NSMutableArray array];
  for (NSInteger i = 0; i < MIN(_count, 20); i++) [some addObject:self[i].stringValue];
  return [NSString stringWithFormat:@"%@ [%@%@]", [_shape componentsJoinedByString:@" × "], [some componentsJoinedByString:@", "], _count > 20 ? @", …" : @""];
}
@end

// What came out of an archive is an array of this class alone, or nothing.
static BOOL only(id all, Class kind) {
  if (all && ![all isKindOfClass:NSArray.class]) return NO;
  for (id one in all) if (![one isKindOfClass:kind]) return NO;
  return YES;
}
@implementation MLSequence
+ (BOOL)supportsSecureCoding { return YES; }
+ (instancetype)_apxOf:(NSArray *)strings numbers:(NSArray *)numbers type:(MLFeatureType)type {
  MLSequence *s = [self new];
  s->_stringValues = [strings copy] ?: @[];
  s->_int64Values = [numbers copy] ?: @[];
  s->_type = type;
  return s;
}
+ (instancetype)emptySequenceWithType:(MLFeatureType)type { return [self _apxOf:nil numbers:nil type:type]; }
+ (instancetype)sequenceWithStringArray:(NSArray<NSString *> *)a { return [self _apxOf:a numbers:nil type:MLFeatureTypeString]; }
+ (instancetype)sequenceWithInt64Array:(NSArray<NSNumber *> *)a { return [self _apxOf:nil numbers:a type:MLFeatureTypeInt64]; }
- (instancetype)initWithCoder:(NSCoder *)c {
  NSSet *plain = [NSSet setWithObjects:NSArray.class, NSNumber.class, NSString.class, nil];
  NSArray *strings = [c decodeObjectOfClasses:plain forKey:@"strings"], *numbers = [c decodeObjectOfClasses:plain forKey:@"numbers"];
  if (!only(strings, NSString.class) || !only(numbers, NSNumber.class)) return nil;
  return (self = [MLSequence _apxOf:strings numbers:numbers type:[c decodeIntegerForKey:@"type"]]);
}
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeObject:_stringValues forKey:@"strings"];
  [c encodeObject:_int64Values forKey:@"numbers"];
  [c encodeInteger:_type forKey:@"type"];
}
- (BOOL)isEqual:(id)o { return [o isKindOfClass:MLSequence.class] && ((MLSequence *)o)->_type == _type && [((MLSequence *)o)->_stringValues isEqual:_stringValues] && [((MLSequence *)o)->_int64Values isEqual:_int64Values]; }
- (NSUInteger)hash { return _stringValues.hash ^ _int64Values.hash; }
@end

// ---- Feature values ----
@implementation MLFeatureValue {
  id _value;  // NSNumber, NSString, MLMultiArray, NSDictionary, MLSequence, or a CVPixelBuffer
}
+ (BOOL)supportsSecureCoding { return YES; }
+ (instancetype)_apx:(id)value type:(MLFeatureType)type {
  MLFeatureValue *v = [self new];
  v->_value = value;
  v->_type = type;
  return v;
}
+ (instancetype)featureValueWithInt64:(int64_t)v { return [self _apx:@(v) type:MLFeatureTypeInt64]; }
+ (instancetype)featureValueWithDouble:(double)v { return [self _apx:@(v) type:MLFeatureTypeDouble]; }
+ (instancetype)featureValueWithString:(NSString *)v { return [self _apx:[v copy] type:MLFeatureTypeString]; }
+ (instancetype)featureValueWithMultiArray:(MLMultiArray *)v { return [self _apx:v type:MLFeatureTypeMultiArray]; }
+ (instancetype)featureValueWithPixelBuffer:(CVPixelBufferRef)v { return [self _apx:(__bridge id)v type:MLFeatureTypeImage]; }
+ (instancetype)featureValueWithSequence:(MLSequence *)v { return [self _apx:v type:MLFeatureTypeSequence]; }
+ (instancetype)undefinedFeatureValueWithType:(MLFeatureType)type { return [self _apx:nil type:type]; }
+ (instancetype)featureValueWithDictionary:(NSDictionary *)d error:(NSError **)error {
  Class kind = nil;
  for (id k in d) {
    Class c = [k isKindOfClass:NSString.class] ? NSString.class : [k isKindOfClass:NSNumber.class] ? NSNumber.class : nil;
    if (!c || (kind && kind != c) || ![d[k] isKindOfClass:NSNumber.class]) return fail(error, MLModelErrorFeatureType, @"The keys have to be all texts or all numbers, and the values numbers");
    kind = c;
  }
  return [self _apx:[d copy] type:MLFeatureTypeDictionary];
}
- (BOOL)isUndefined { return !_value; }
- (id)_apxIf:(MLFeatureType)type { return _type == type ? _value : nil; }
- (int64_t)int64Value { return [[self _apxIf:MLFeatureTypeInt64] longLongValue]; }
- (double)doubleValue { return [[self _apxIf:MLFeatureTypeDouble] doubleValue]; }
- (NSString *)stringValue { return [self _apxIf:MLFeatureTypeString] ?: @""; }
- (MLMultiArray *)multiArrayValue { return [self _apxIf:MLFeatureTypeMultiArray]; }
- (NSDictionary *)dictionaryValue { return [self _apxIf:MLFeatureTypeDictionary] ?: @{}; }
- (CVPixelBufferRef)imageBufferValue { return (__bridge CVPixelBufferRef)[self _apxIf:MLFeatureTypeImage]; }
- (MLSequence *)sequenceValue { return [self _apxIf:MLFeatureTypeSequence]; }
- (id)copyWithZone:(NSZone *)z { return self; }
- (BOOL)isEqualToFeatureValue:(MLFeatureValue *)v { return v && v->_type == _type && (v->_value == _value || [v->_value isEqual:_value]); }
- (BOOL)isEqual:(id)o { return [o isKindOfClass:MLFeatureValue.class] && [self isEqualToFeatureValue:o]; }
- (NSUInteger)hash { return [_value hash] ^ (NSUInteger)_type; }
- (NSString *)description { return [NSString stringWithFormat:@"%@", _value ?: @"undefined"]; }
- (instancetype)initWithCoder:(NSCoder *)c {
  NSSet *kinds = [NSSet setWithObjects:NSNumber.class, NSString.class, NSDictionary.class, MLMultiArray.class, MLSequence.class, nil];
  id v = [c decodeObjectOfClasses:kinds forKey:@"value"];
  MLFeatureType type = [c decodeIntegerForKey:@"type"];
  if (v && ![v isKindOfClass:type == MLFeatureTypeInt64 || type == MLFeatureTypeDouble ? NSNumber.class : type == MLFeatureTypeString ? NSString.class : type == MLFeatureTypeMultiArray ? MLMultiArray.class :
                             type == MLFeatureTypeDictionary ? NSDictionary.class : type == MLFeatureTypeSequence ? MLSequence.class : nil]) return nil;
  return (self = type == MLFeatureTypeDictionary && v ? [MLFeatureValue featureValueWithDictionary:v error:NULL] : [MLFeatureValue _apx:v type:type]);
}
- (void)encodeWithCoder:(NSCoder *)c {
  if (_type == MLFeatureTypeImage) apx_gap("CoreML: an image is not kept in an archive");
  else [c encodeObject:_value forKey:@"value"];
  [c encodeInteger:_type forKey:@"type"];
}

// ---- Values of pictures ----
+ (instancetype)featureValueWithCGImage:(CGImageRef)image orientation:(CGImagePropertyOrientation)o pixelsWide:(NSInteger)w pixelsHigh:(NSInteger)h pixelFormatType:(OSType)format options:(NSDictionary *)options
                                  error:(NSError **)error {
  BOOL half = format == kCVPixelFormatType_OneComponent16Half, grey = half || format == kCVPixelFormatType_OneComponent8;
  if (!image || w < 1 || h < 1 || w > 16384 || h > 16384 || (!grey && format != kCVPixelFormatType_32BGRA && format != kCVPixelFormatType_32ARGB))
    return fail(error, MLModelErrorFeatureType, @"No picture of this size and format can be made");
  CIImage *ci = [[CIImage imageWithCGImage:image] imageByApplyingOrientation:(int)o];
  CGRect from = ci.extent;
  if (options[MLFeatureValueImageOptionCropRect]) {  // a part of 0 to 1, from the lower left as Vision counts
    CGRect part = [options[MLFeatureValueImageOptionCropRect] CGRectValue];
    from = CGRectIntersection(from, CGRectMake(from.origin.x + part.origin.x * from.size.width, from.origin.y + part.origin.y * from.size.height, part.size.width * from.size.width, part.size.height * from.size.height));
  }
  if (CGRectIsEmpty(from)) return fail(error, MLModelErrorFeatureType, @"Nothing is left of the picture");
  CGFloat x = w / from.size.width, y = h / from.size.height;
  NSNumber *how = options[MLFeatureValueImageOptionCropAndScale];  // UNDOCUMENTED: without it the picture is stretched
  CGRect to = CGRectMake(0, 0, w, h);
  if (how && how.integerValue != 2) {  // 0: the middle, cut; 1: all of it, with borders; 2: stretched
    CGFloat s = how.integerValue == 1 ? MIN(x, y) : MAX(x, y);
    to = CGRectMake((w - from.size.width * s) / 2, (h - from.size.height * s) / 2, from.size.width * s, from.size.height * s);
  }
  CVPixelBufferRef buffer = NULL;
  CGImageRef part = [[CIContext context] createCGImage:ci fromRect:from];
  if (!part || CVPixelBufferCreate(NULL, (size_t)w, (size_t)h, format, NULL, &buffer)) {
    CGImageRelease(part);
    return fail(error, MLModelErrorFeatureType, @"The picture cannot be drawn");
  }
  CVPixelBufferLockBaseAddress(buffer, 0);
  uint8_t *base = CVPixelBufferGetBaseAddress(buffer);
  size_t bytes = CVPixelBufferGetBytesPerRow(buffer);  // for halves the numbers of 8 bits are drawn first, in the front of each row
  memset(base, 0, bytes * (size_t)h);
  CGColorSpaceRef space = grey ? CGColorSpaceCreateDeviceGray() : CGColorSpaceCreateDeviceRGB();
  CGBitmapInfo info = grey ? (CGBitmapInfo)kCGImageAlphaNone : format == kCVPixelFormatType_32BGRA ? kCGBitmapByteOrder32Little | (CGBitmapInfo)kCGImageAlphaPremultipliedFirst : (CGBitmapInfo)kCGImageAlphaPremultipliedFirst;
  CGContextRef c = CGBitmapContextCreate(base, (size_t)w, (size_t)h, 8, bytes, space, info);
  CGContextSetInterpolationQuality(c, kCGInterpolationHigh);
  CGContextDrawImage(c, to, part);
  CGContextRelease(c);
  CGColorSpaceRelease(space);
  CGImageRelease(part);
  for (NSInteger y = 0; half && y < h; y++)
    for (NSInteger x = w - 1; x >= 0; x--) ((__fp16 *)(void *)(base + (size_t)y * bytes))[x] = (__fp16)(base[(size_t)y * bytes + (size_t)x] / 255.0);  // UNDOCUMENTED: white is 1
  CVPixelBufferUnlockBaseAddress(buffer, 0);
  MLFeatureValue *v = [self featureValueWithPixelBuffer:buffer];
  CVPixelBufferRelease(buffer);
  return v;
}
+ (instancetype)featureValueWithCGImage:(CGImageRef)i pixelsWide:(NSInteger)w pixelsHigh:(NSInteger)h pixelFormatType:(OSType)f options:(NSDictionary *)o error:(NSError **)e {
  return [self featureValueWithCGImage:i orientation:kCGImagePropertyOrientationUp pixelsWide:w pixelsHigh:h pixelFormatType:f options:o error:e];
}
+ (instancetype)featureValueWithCGImage:(CGImageRef)i orientation:(CGImagePropertyOrientation)turn constraint:(MLImageConstraint *)c options:(NSDictionary *)o error:(NSError **)e {
  return [self featureValueWithCGImage:i orientation:turn pixelsWide:c.pixelsWide pixelsHigh:c.pixelsHigh pixelFormatType:c.pixelFormatType options:o error:e];
}
+ (instancetype)featureValueWithCGImage:(CGImageRef)i constraint:(MLImageConstraint *)c options:(NSDictionary *)o error:(NSError **)e {
  return [self featureValueWithCGImage:i orientation:kCGImagePropertyOrientationUp constraint:c options:o error:e];
}
+ (instancetype)_apxFile:(NSURL *)url turn:(CGImagePropertyOrientation)turn wide:(NSInteger)w high:(NSInteger)h format:(OSType)f options:(NSDictionary *)o error:(NSError **)e {
  CGImageSourceRef s = url ? CGImageSourceCreateWithURL((__bridge CFURLRef)url, NULL) : NULL;
  CGImageRef i = s ? CGImageSourceCreateImageAtIndex(s, 0, NULL) : NULL;
  if (s && !turn) turn = (CGImagePropertyOrientation)[((__bridge_transfer NSDictionary *)CGImageSourceCopyPropertiesAtIndex(s, 0, NULL))[(__bridge id)kCGImagePropertyOrientation] unsignedIntValue] ?: kCGImagePropertyOrientationUp;
  if (s) CFRelease(s);
  if (!i) return fail(e, MLModelErrorIO, [NSString stringWithFormat:@"%@ is no picture", url.lastPathComponent]);
  MLFeatureValue *v = [self featureValueWithCGImage:i orientation:turn pixelsWide:w pixelsHigh:h pixelFormatType:f options:o error:e];
  CGImageRelease(i);
  return v;
}
+ (instancetype)featureValueWithImageAtURL:(NSURL *)u pixelsWide:(NSInteger)w pixelsHigh:(NSInteger)h pixelFormatType:(OSType)f options:(NSDictionary *)o error:(NSError **)e { return [self _apxFile:u turn:0 wide:w high:h format:f options:o error:e]; }
+ (instancetype)featureValueWithImageAtURL:(NSURL *)u constraint:(MLImageConstraint *)c options:(NSDictionary *)o error:(NSError **)e { return [self _apxFile:u turn:0 wide:c.pixelsWide high:c.pixelsHigh format:c.pixelFormatType options:o error:e]; }
+ (instancetype)featureValueWithImageAtURL:(NSURL *)u orientation:(CGImagePropertyOrientation)t pixelsWide:(NSInteger)w pixelsHigh:(NSInteger)h pixelFormatType:(OSType)f options:(NSDictionary *)o error:(NSError **)e {
  return [self _apxFile:u turn:t wide:w high:h format:f options:o error:e];
}
+ (instancetype)featureValueWithImageAtURL:(NSURL *)u orientation:(CGImagePropertyOrientation)t constraint:(MLImageConstraint *)c options:(NSDictionary *)o error:(NSError **)e {
  return [self _apxFile:u turn:t wide:c.pixelsWide high:c.pixelsHigh format:c.pixelFormatType options:o error:e];
}
@end

// ---- Providers ----
MLFeatureValue *ApxMLValue(id v) {
  if ([v isKindOfClass:MLFeatureValue.class]) return v;
  if ([v isKindOfClass:NSString.class]) return [MLFeatureValue featureValueWithString:v];
  if ([v isKindOfClass:MLMultiArray.class]) return [MLFeatureValue featureValueWithMultiArray:v];
  if ([v isKindOfClass:MLSequence.class]) return [MLFeatureValue featureValueWithSequence:v];
  if ([v isKindOfClass:NSDictionary.class]) return [MLFeatureValue featureValueWithDictionary:v error:NULL];
  if ([v isKindOfClass:NSNumber.class]) return strchr("fd", *[v objCType]) ? [MLFeatureValue featureValueWithDouble:[v doubleValue]] : [MLFeatureValue featureValueWithInt64:[v longLongValue]];
  return v && CFGetTypeID((__bridge CFTypeRef)v) == CVPixelBufferGetTypeID() ? [MLFeatureValue featureValueWithPixelBuffer:(__bridge CVPixelBufferRef)v] : nil;
}
@implementation MLDictionaryFeatureProvider
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithDictionary:(NSDictionary<NSString *, id> *)d error:(NSError **)error {
  NSMutableDictionary *all = [NSMutableDictionary dictionary];
  for (NSString *k in d) {
    MLFeatureValue *v = ApxMLValue(d[k]);
    if (!v) return fail(error, MLModelErrorFeatureType, [NSString stringWithFormat:@"%@ is not of a kind that a feature has", k]);
    all[k] = v;
  }
  if ((self = [super init])) _dictionary = [all copy];
  return self;
}
- (NSSet<NSString *> *)featureNames { return [NSSet setWithArray:_dictionary.allKeys]; }
- (MLFeatureValue *)featureValueForName:(NSString *)name { return _dictionary[name]; }
- (MLFeatureValue *)objectForKeyedSubscript:(NSString *)name { return _dictionary[name]; }
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)s objects:(id __unsafe_unretained[])o count:(NSUInteger)n { return [_dictionary countByEnumeratingWithState:s objects:o count:n]; }
- (instancetype)initWithCoder:(NSCoder *)c {
  id d = [c decodeObjectOfClasses:[NSSet setWithObjects:NSDictionary.class, NSString.class, MLFeatureValue.class, nil] forKey:@"dictionary"] ?: @{};
  return [d isKindOfClass:NSDictionary.class] ? [self initWithDictionary:d error:NULL] : nil;
}
- (void)encodeWithCoder:(NSCoder *)c { [c encodeObject:_dictionary forKey:@"dictionary"]; }
- (NSString *)description { return _dictionary.description; }
@end
@implementation MLArrayBatchProvider
- (instancetype)initWithFeatureProviderArray:(NSArray<id<MLFeatureProvider>> *)a {
  if ((self = [super init])) _array = [a copy];
  return self;
}
- (instancetype)initWithDictionary:(NSDictionary<NSString *, NSArray *> *)d error:(NSError **)error {
  NSUInteger n = d.allValues.firstObject.count;
  NSMutableArray *all = [NSMutableArray array];
  for (NSString *k in d) if (d[k].count != n) return fail(error, MLModelErrorFeatureType, @"The features have different numbers of values");
  for (NSUInteger i = 0; i < n; i++) {
    NSMutableDictionary *one = [NSMutableDictionary dictionary];
    for (NSString *k in d) one[k] = d[k][i];
    MLDictionaryFeatureProvider *p = [[MLDictionaryFeatureProvider alloc] initWithDictionary:one error:error];
    if (!p) return nil;
    [all addObject:p];
  }
  return [self initWithFeatureProviderArray:all];
}
- (NSInteger)count { return (NSInteger)_array.count; }
- (id<MLFeatureProvider>)featuresAtIndex:(NSInteger)i { return _array[(NSUInteger)i]; }
@end
