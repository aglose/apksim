// The abstract coder: what a subclass must bring raises, the rest is made of it.
#import "Net_Private.h"

@implementation NSCoder
static void abstract(id self, SEL cmd) {
  APXRaise(NSInvalidArgumentException, @"*** -%s only defined for abstract class.  Define -[%@ %s]!", sel_getName(cmd), [self class],
           sel_getName(cmd));
}
#define ABSTRACT abstract(self, _cmd)
- (void)encodeValueOfObjCType:(const char *)type at:(const void *)p { ABSTRACT; }
- (void)encodeDataObject:(NSData *)d { ABSTRACT; }
- (NSData *)decodeDataObject { ABSTRACT; return nil; }
- (void)decodeValueOfObjCType:(const char *)type at:(void *)p size:(NSUInteger)size { ABSTRACT; }
- (NSInteger)versionForClassName:(NSString *)name { ABSTRACT; return 0; }

- (void)encodeObject:(id)o { [self encodeValueOfObjCType:"@" at:&o]; }
- (id)decodeObject {
  __unsafe_unretained id o = nil;
  [self decodeValueOfObjCType:"@" at:&o size:sizeof o];
  return o;
}
- (void)encodeRootObject:(id)o { [self encodeObject:o]; }
- (void)encodeConditionalObject:(id)o { [self encodeObject:o]; }
- (void)encodeBytes:(const void *)p length:(NSUInteger)n { [self encodeDataObject:[NSData dataWithBytes:p length:n]]; }
- (void *)decodeBytesWithReturnedLength:(NSUInteger *)n {
  NSData *d = [self decodeDataObject];
  if (n) *n = d.length;
  return d ? memcpy(APXAutoreleasedBytes(d.length), d.bytes, d.length) : NULL;
}
- (void)encodeArrayOfObjCType:(const char *)type count:(NSUInteger)count at:(const void *)p {
  NSUInteger size = APXTypeSize(type, NULL, NULL);
  for (NSUInteger i = 0; i < count; i++) [self encodeValueOfObjCType:type at:(const char *)p + i * size];
}
- (void)decodeArrayOfObjCType:(const char *)type count:(NSUInteger)count at:(void *)p {
  NSUInteger size = APXTypeSize(type, NULL, NULL);
  for (NSUInteger i = 0; i < count; i++) [self decodeValueOfObjCType:type at:(char *)p + i * size size:size];
}
- (void)decodeValueOfObjCType:(const char *)type at:(void *)p { [self decodeValueOfObjCType:type at:p size:APXTypeSize(type, NULL, NULL)]; }
- (void)encodeBycopyObject:(id)o { [self encodeObject:o]; }
- (void)encodePropertyList:(id)p { [self encodeObject:p]; }
- (id)decodePropertyList { return [self decodeObject]; }
- (unsigned)systemVersion { return 2000; }
- (BOOL)allowsKeyedCoding { return NO; }

- (void)encodeObject:(id)o forKey:(NSString *)k { ABSTRACT; }
- (void)encodeConditionalObject:(id)o forKey:(NSString *)k { ABSTRACT; }
- (void)encodeBool:(BOOL)v forKey:(NSString *)k { ABSTRACT; }
- (void)encodeInt:(int)v forKey:(NSString *)k { ABSTRACT; }
- (void)encodeInt32:(int32_t)v forKey:(NSString *)k { ABSTRACT; }
- (void)encodeInt64:(int64_t)v forKey:(NSString *)k { ABSTRACT; }
- (void)encodeFloat:(float)v forKey:(NSString *)k { ABSTRACT; }
- (void)encodeDouble:(double)v forKey:(NSString *)k { ABSTRACT; }
- (void)encodeInteger:(NSInteger)v forKey:(NSString *)k { [self encodeInt64:v forKey:k]; }
- (void)encodeBytes:(const uint8_t *)p length:(NSUInteger)n forKey:(NSString *)k { ABSTRACT; }
- (BOOL)containsValueForKey:(NSString *)k { ABSTRACT; return NO; }
- (id)decodeObjectForKey:(NSString *)k { ABSTRACT; return nil; }
- (BOOL)decodeBoolForKey:(NSString *)k { ABSTRACT; return NO; }
- (int)decodeIntForKey:(NSString *)k { ABSTRACT; return 0; }
- (int32_t)decodeInt32ForKey:(NSString *)k { ABSTRACT; return 0; }
- (int64_t)decodeInt64ForKey:(NSString *)k { ABSTRACT; return 0; }
- (float)decodeFloatForKey:(NSString *)k { ABSTRACT; return 0; }
- (double)decodeDoubleForKey:(NSString *)k { ABSTRACT; return 0; }
- (NSInteger)decodeIntegerForKey:(NSString *)k { return [self decodeInt64ForKey:k]; }
- (const uint8_t *)decodeBytesForKey:(NSString *)k returnedLength:(NSUInteger *)n { ABSTRACT; return NULL; }

- (BOOL)requiresSecureCoding { return NO; }
- (NSSet<Class> *)allowedClasses { return nil; }
- (id)decodeObjectOfClass:(Class)cls forKey:(NSString *)k { return [self decodeObjectOfClasses:cls ? [NSSet setWithObject:cls] : nil forKey:k]; }
- (id)decodeObjectOfClasses:(NSSet<Class> *)classes forKey:(NSString *)k { return [self decodeObjectForKey:k]; }
static BOOL among(id o, NSSet<Class> *classes) {
  for (Class c in classes) if ([o isKindOfClass:c]) return YES;
  return NO;
}
- (void)_apxUnexpected:(id)o forKey:(NSString *)k allowed:(NSSet *)classes {
  [self failWithError:APXCocoaError(NSCoderReadCorruptError, [NSString stringWithFormat:
      @"value for key '%@' was of unexpected class '%@'.\nAllowed classes are:\n %@", k, [o class], classes])];
}
- (NSArray *)decodeArrayOfObjectsOfClass:(Class)cls forKey:(NSString *)k { return [self decodeArrayOfObjectsOfClasses:[NSSet setWithObject:cls] forKey:k]; }
- (NSArray *)decodeArrayOfObjectsOfClasses:(NSSet<Class> *)classes forKey:(NSString *)k {
  NSArray *a = [self decodeObjectOfClasses:[classes setByAddingObject:[NSArray class]] forKey:k];
  id wrong = a && ![a isKindOfClass:[NSArray class]] ? a : nil;
  if (!wrong) for (id o in a) if (!among(o, classes)) wrong = o;
  if (!wrong) return a;
  [self _apxUnexpected:wrong forKey:k allowed:classes];
  return nil;
}
- (NSDictionary *)decodeDictionaryWithKeysOfClass:(Class)keyClass objectsOfClass:(Class)cls forKey:(NSString *)k {
  return [self decodeDictionaryWithKeysOfClasses:[NSSet setWithObject:keyClass] objectsOfClasses:[NSSet setWithObject:cls] forKey:k];
}
- (NSDictionary *)decodeDictionaryWithKeysOfClasses:(NSSet<Class> *)keys objectsOfClasses:(NSSet<Class> *)objects forKey:(NSString *)k {
  NSSet *all = [[keys setByAddingObjectsFromSet:objects] setByAddingObject:[NSDictionary class]];
  NSDictionary *d = [self decodeObjectOfClasses:all forKey:k];
  id wrong = d && ![d isKindOfClass:[NSDictionary class]] ? d : nil;
  if (!wrong) for (id key in d) if (!among(key, keys) || !among(d[key], objects)) wrong = among(key, keys) ? d[key] : key;
  if (!wrong) return d;
  [self _apxUnexpected:wrong forKey:k allowed:all];
  return nil;
}
// Whatever the policy for failures is, these give an error and raise nothing.
- (id)_apxTop:(id(NS_NOESCAPE ^)(void))decode error:(NSError **)error {
  id value = nil;
  NSError *failed;
  @try {
    value = decode();
    failed = self.error;
  } @catch (NSException *e) {
    if (![e.name isEqual:NSInvalidUnarchiveOperationException] && ![e.name isEqual:NSInvalidArchiveOperationException]) @throw;
    failed = APXCocoaError(NSCoderReadCorruptError, e.reason);
  }
  if (failed) APXSetError(error, failed);
  return failed ? nil : value;
}
- (id)decodeTopLevelObjectAndReturnError:(NSError **)e { return [self _apxTop:^{ return [self decodeObject]; } error:e]; }
- (id)decodeTopLevelObjectForKey:(NSString *)k error:(NSError **)e { return [self _apxTop:^{ return [self decodeObjectForKey:k]; } error:e]; }
- (id)decodeTopLevelObjectOfClass:(Class)c forKey:(NSString *)k error:(NSError **)e { return [self _apxTop:^{ return [self decodeObjectOfClass:c forKey:k]; } error:e]; }
- (id)decodeTopLevelObjectOfClasses:(NSSet<Class> *)c forKey:(NSString *)k error:(NSError **)e {
  return [self _apxTop:^{ return [self decodeObjectOfClasses:c forKey:k]; } error:e];
}
- (id)decodePropertyListForKey:(NSString *)k {
  return [self decodeObjectOfClasses:[NSSet setWithObjects:[NSString class], [NSNumber class], [NSData class], [NSDate class], [NSArray class],
                                                           [NSDictionary class], nil] forKey:k];
}
- (NSDecodingFailurePolicy)decodingFailurePolicy { return NSDecodingFailurePolicyRaiseException; }
- (NSError *)error { return nil; }
- (void)failWithError:(NSError *)error {
  if (self.decodingFailurePolicy == NSDecodingFailurePolicyRaiseException)
    APXRaise(NSInvalidUnarchiveOperationException, @"%@", error.userInfo[NSDebugDescriptionErrorKey] ?: error.localizedDescription);
}
@end
