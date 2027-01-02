#import "Proto.h"
#import "Check.h"

static void varint(NSMutableData *d, uint64_t v) {
  for (; v > 127; v >>= 7) [d appendBytes:&(uint8_t){(uint8_t)(v | 128)} length:1];
  [d appendBytes:&(uint8_t){(uint8_t)v} length:1];
}
static NSMutableData *key(int field, int wire) {
  NSMutableData *d = [NSMutableData data];
  varint(d, (uint64_t)field << 3 | (uint64_t)wire);
  return d;
}
NSData *B(int field, NSData *bytes) {
  NSMutableData *d = key(field, 2);
  varint(d, bytes.length);
  [d appendData:bytes];
  return d;
}
NSData *V(int field, int64_t number) {
  NSMutableData *d = key(field, 0);
  varint(d, (uint64_t)number);
  return d;
}
NSData *R(int field, double number) {
  NSMutableData *d = key(field, 1);
  [d appendBytes:&number length:8];
  return d;
}
NSData *F(int field, float number) {
  NSMutableData *d = key(field, 5);
  [d appendBytes:&number length:4];
  return d;
}
NSData *T(int field, NSString *text) { return B(field, [text dataUsingEncoding:NSUTF8StringEncoding]); }
static NSData *all(NSArray<NSData *> *message) {
  NSMutableData *d = [NSMutableData data];
  for (NSData *f in message) [d appendData:f];
  return d;
}
NSData *M(int field, NSArray<NSData *> *message) { return B(field, all(message)); }
NSData *Rs(int field, NSArray<NSNumber *> *n) {
  NSMutableData *d = [NSMutableData data];
  for (NSNumber *x in n) [d appendBytes:&(double){x.doubleValue} length:8];
  return B(field, d);
}
NSData *Fs(int field, NSArray<NSNumber *> *n) {
  NSMutableData *d = [NSMutableData data];
  for (NSNumber *x in n) [d appendBytes:&(float){x.floatValue} length:4];
  return B(field, d);
}
NSData *Is(int field, NSArray<NSNumber *> *n) {
  NSMutableData *d = [NSMutableData data];
  for (NSNumber *x in n) varint(d, x.unsignedLongLongValue);
  return B(field, d);
}

static NSData *feature(NSString *name, NSData *type) { return all(@[ T(1, name), M(3, @[ type ]) ]); }
NSData *whole(NSString *name) { return feature(name, M(1, @[])); }
NSData *number(NSString *name) { return feature(name, M(2, @[])); }
NSData *text(NSString *name) { return feature(name, M(3, @[])); }
NSData *image(NSString *name, int w, int h, int space) { return feature(name, M(4, @[ V(1, w), V(2, h), V(3, space) ])); }
NSData *array(NSString *name, NSArray<NSNumber *> *shape) { return feature(name, M(5, @[ Is(1, shape), V(2, 65600) ])); }
NSData *dictionary(NSString *name, BOOL texts) { return feature(name, M(6, @[ M(texts ? 2 : 1, @[]) ])); }
NSData *optional(NSString *name) { return all(@[ T(1, name), M(3, @[ M(2, @[]), V(1000, 1) ]) ]); }

NSData *model(int kind, NSArray<NSData *> *in, NSArray<NSData *> *out, NSString *predicted, NSString *chances, NSArray<NSData *> *message) {
  NSMutableArray *about = [NSMutableArray array];
  for (NSData *f in in) [about addObject:B(1, f)];
  for (NSData *f in out) [about addObject:B(10, f)];
  if (predicted) [about addObject:T(11, predicted)];
  if (chances) [about addObject:T(12, chances)];
  [about addObject:M(100, @[ T(1, @"What it is"), T(3, @"Whoever"), M(100, @[ T(1, @"key"), T(2, @"value") ]) ])];
  return all(@[ V(1, 4), M(2, about), M(kind, message) ]);
}
MLModel *loaded(NSData *model, NSError **error) {
  NSURL *file = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:@"Made.mlmodel"];
  [model writeToURL:file atomically:YES];
  NSURL *folder = [MLModel compileModelAtURL:file error:error];
  return folder ? [MLModel modelWithContentsOfURL:folder error:error] : nil;
}
MLMultiArray *shaped(NSArray<NSNumber *> *shape, NSArray<NSNumber *> *numbers) {
  MLMultiArray *a = [[MLMultiArray alloc] initWithShape:shape dataType:MLMultiArrayDataTypeDouble error:NULL];
  for (NSUInteger i = 0; i < numbers.count; i++) a[(NSInteger)i] = numbers[i];
  return a;
}
MLMultiArray *row(NSArray<NSNumber *> *numbers) { return shaped(@[ @(numbers.count) ], numbers); }
id<MLFeatureProvider> ask(MLModel *m, NSDictionary *in) {
  NSError *e;
  id<MLFeatureProvider> out = m ? [m predictionFromFeatures:[[MLDictionaryFeatureProvider alloc] initWithDictionary:in error:NULL] error:&e] : nil;
  if (!out) check(NO, "ask", 0, e.localizedDescription ?: @"no model");
  return out;
}
BOOL near(MLMultiArray *a, NSArray<NSNumber *> *numbers) {
  BOOL ok = a.count == (NSInteger)numbers.count;
  for (NSInteger i = 0; ok && i < a.count; i++) ok = fabs(a[i].doubleValue - numbers[(NSUInteger)i].doubleValue) < 1e-4;
  if (!ok) NSLog(@"%@ is not %@", a, [numbers componentsJoinedByString:@", "]);
  return ok;
}
