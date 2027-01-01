// The guard that many apps have against crashes: methods of Foundation's hidden classes, found by name, are exchanged
// in +load with ones that check first.
#import "Idioms.h"

void swizzle(Class c, SEL old, SEL new) {
  Method a = class_getInstanceMethod(c, old), b = class_getInstanceMethod(c, new);
  if (!a || !b) {
    NSLog(@"guard: no %@ in %@", NSStringFromSelector(old), c);
    return;
  }
  if (class_addMethod(c, old, method_getImplementation(b), method_getTypeEncoding(b)))
    class_replaceMethod(c, new, method_getImplementation(a), method_getTypeEncoding(a));
  else method_exchangeImplementations(a, b);
}
static void guard(const char *name, SEL old, SEL new) {
  Class c = objc_getClass(name);
  if (!c) NSLog(@"guard: no class %s", name);
  swizzle(c, old, new);
}
static int guarded;
int guardsTaken(void) { return guarded; }

@implementation NSArray (Guard)
+ (void)load {
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    guard("__NSArrayI", @selector(objectAtIndex:), @selector(guardI_objectAtIndex:));
    guard("__NSArrayI", @selector(objectAtIndexedSubscript:), @selector(guardI_objectAtIndexedSubscript:));
    guard("__NSArray0", @selector(objectAtIndex:), @selector(guard0_objectAtIndex:));
    guard("__NSSingleObjectArrayI", @selector(objectAtIndex:), @selector(guard1_objectAtIndex:));
    guard("__NSPlaceholderArray", @selector(initWithObjects:count:), @selector(guard_initWithObjects:count:));
  });
}
- (id)guardI_objectAtIndex:(NSUInteger)i {
  if (i < self.count) return [self guardI_objectAtIndex:i];
  guarded++;
  return nil;
}
- (id)guardI_objectAtIndexedSubscript:(NSUInteger)i {
  if (i < self.count) return [self guardI_objectAtIndexedSubscript:i];
  guarded++;
  return nil;
}
- (id)guard0_objectAtIndex:(NSUInteger)i {
  guarded++;
  return nil;
}
- (id)guard1_objectAtIndex:(NSUInteger)i {
  if (i < self.count) return [self guard1_objectAtIndex:i];
  guarded++;
  return nil;
}
- (instancetype)guard_initWithObjects:(id const *)objects count:(NSUInteger)count {
  id kept[count + 1];
  NSUInteger n = 0;
  for (NSUInteger i = 0; i < count; i++)
    if (objects[i]) kept[n++] = objects[i];
  if (n != count) guarded++;
  return [self guard_initWithObjects:kept count:n];
}
@end

@implementation NSMutableArray (Guard)
+ (void)load {
  guard("__NSArrayM", @selector(objectAtIndex:), @selector(guardM_objectAtIndex:));
  guard("__NSArrayM", @selector(objectAtIndexedSubscript:), @selector(guardM_objectAtIndexedSubscript:));
  guard("__NSArrayM", @selector(insertObject:atIndex:), @selector(guardM_insertObject:atIndex:));
  guard("__NSArrayM", @selector(removeObjectsInRange:), @selector(guardM_removeObjectsInRange:));
  guard("__NSArrayM", @selector(replaceObjectAtIndex:withObject:), @selector(guardM_replaceObjectAtIndex:withObject:));
}
- (id)guardM_objectAtIndex:(NSUInteger)i {
  if (i < self.count) return [self guardM_objectAtIndex:i];
  guarded++;
  return nil;
}
- (id)guardM_objectAtIndexedSubscript:(NSUInteger)i {
  if (i < self.count) return [self guardM_objectAtIndexedSubscript:i];
  guarded++;
  return nil;
}
- (void)guardM_insertObject:(id)object atIndex:(NSUInteger)i {
  if (object && i <= self.count) [self guardM_insertObject:object atIndex:i];
  else guarded++;
}
- (void)guardM_removeObjectsInRange:(NSRange)range {
  if (NSMaxRange(range) <= self.count) [self guardM_removeObjectsInRange:range];
  else guarded++;
}
- (void)guardM_replaceObjectAtIndex:(NSUInteger)i withObject:(id)object {
  if (object && i < self.count) [self guardM_replaceObjectAtIndex:i withObject:object];
  else guarded++;
}
@end

@implementation NSDictionary (Guard)
+ (void)load {
  guard("__NSPlaceholderDictionary", @selector(initWithObjects:forKeys:count:),
        @selector(guard_initWithObjects:forKeys:count:));
  guard("__NSDictionaryM", @selector(setObject:forKey:), @selector(guardM_setObject:forKey:));
  guard("__NSDictionaryM", @selector(setObject:forKeyedSubscript:), @selector(guardM_setObject:forKeyedSubscript:));
  guard("__NSDictionaryM", @selector(removeObjectForKey:), @selector(guardM_removeObjectForKey:));
}
- (instancetype)guard_initWithObjects:(id const *)objects forKeys:(id<NSCopying> const *)keys count:(NSUInteger)count {
  id kept[count + 1];
  id<NSCopying> names[count + 1];
  NSUInteger n = 0;
  for (NSUInteger i = 0; i < count; i++)
    if (objects[i] && keys[i]) kept[n] = objects[i], names[n++] = keys[i];
  if (n != count) guarded++;
  return [self guard_initWithObjects:kept forKeys:names count:n];
}
- (void)guardM_setObject:(id)object forKey:(id<NSCopying>)key {
  if (object && key) [self guardM_setObject:object forKey:key];
  else guarded++;
}
- (void)guardM_setObject:(id)object forKeyedSubscript:(id<NSCopying>)key {
  if (key) [self guardM_setObject:object forKeyedSubscript:key];
  else guarded++;
}
- (void)guardM_removeObjectForKey:(id)key {
  if (key) [self guardM_removeObjectForKey:key];
  else guarded++;
}
@end

@implementation NSString (Guard)
+ (void)load {
  // Strings made at run time, literals, and the short ones that are in their own pointer.
  guard("__NSCFString", @selector(substringFromIndex:), @selector(guard_substringFromIndex:));
  guard("__NSCFString", @selector(substringWithRange:), @selector(guard_substringWithRange:));
  guard("__NSCFString", @selector(replaceCharactersInRange:withString:),
        @selector(guard_replaceCharactersInRange:withString:));
  guard("__NSCFString", @selector(insertString:atIndex:), @selector(guard_insertString:atIndex:));
  guard("__NSCFString", @selector(deleteCharactersInRange:), @selector(guard_deleteCharactersInRange:));
  guard("__NSCFString", @selector(appendString:), @selector(guard_appendString:));
  guard("__NSCFConstantString", @selector(substringToIndex:), @selector(guardC_substringToIndex:));
  guard("__NSCFConstantString", @selector(characterAtIndex:), @selector(guardC_characterAtIndex:));
  guard("NSTaggedPointerString", @selector(substringToIndex:), @selector(guardT_substringToIndex:));
  guard("NSPlaceholderString", @selector(initWithString:), @selector(guard_initWithString:));
}
- (NSString *)guard_substringFromIndex:(NSUInteger)from {
  if (from <= self.length) return [self guard_substringFromIndex:from];
  guarded++;
  return nil;
}
- (NSString *)guard_substringWithRange:(NSRange)range {
  if (NSMaxRange(range) <= self.length) return [self guard_substringWithRange:range];
  guarded++;
  return nil;
}
- (NSString *)guardC_substringToIndex:(NSUInteger)to {
  if (to <= self.length) return [self guardC_substringToIndex:to];
  guarded++;
  return nil;
}
- (unichar)guardC_characterAtIndex:(NSUInteger)i {
  if (i < self.length) return [self guardC_characterAtIndex:i];
  guarded++;
  return 0;
}
- (NSString *)guardT_substringToIndex:(NSUInteger)to {
  if (to <= self.length) return [self guardT_substringToIndex:to];
  guarded++;
  return nil;
}
- (instancetype)guard_initWithString:(NSString *)string {
  if (string) return [self guard_initWithString:string];
  guarded++;
  return nil;
}
- (void)guard_replaceCharactersInRange:(NSRange)range withString:(NSString *)string {
  if (string && NSMaxRange(range) <= self.length) [self guard_replaceCharactersInRange:range withString:string];
  else guarded++;
}
- (void)guard_insertString:(NSString *)string atIndex:(NSUInteger)i {
  if (string && i <= self.length) [self guard_insertString:string atIndex:i];
  else guarded++;
}
- (void)guard_deleteCharactersInRange:(NSRange)range {
  if (NSMaxRange(range) <= self.length) [self guard_deleteCharactersInRange:range];
  else guarded++;
}
- (void)guard_appendString:(NSString *)string {
  if (string) [self guard_appendString:string];
  else guarded++;
}
@end

@implementation NSNumber (Guard)
+ (void)load {
  guard("__NSCFNumber", @selector(isEqualToNumber:), @selector(guard_isEqualToNumber:));
  guard("__NSCFNumber", @selector(compare:), @selector(guard_compare:));
  guard("__NSCFBoolean", @selector(isEqualToNumber:), @selector(guardB_isEqualToNumber:));
}
- (BOOL)guard_isEqualToNumber:(NSNumber *)number {
  if (number) return [self guard_isEqualToNumber:number];
  guarded++;
  return NO;
}
- (NSComparisonResult)guard_compare:(NSNumber *)number {
  if (number) return [self guard_compare:number];
  guarded++;
  return NSOrderedAscending;
}
- (BOOL)guardB_isEqualToNumber:(NSNumber *)number {
  if (number) return [self guardB_isEqualToNumber:number];
  guarded++;
  return NO;
}
@end

// NSNull from a server's JSON: it answers every message with nil.
@implementation NSNull (Guard)
- (NSMethodSignature *)methodSignatureForSelector:(SEL)selector {
  NSMethodSignature *s = [super methodSignatureForSelector:selector];
  if (s) return s;
  for (Class c in @[ NSString.class, NSNumber.class, NSArray.class, NSDictionary.class ])
    if ((s = [c instanceMethodSignatureForSelector:selector])) return s;
  return nil;
}
- (void)forwardInvocation:(NSInvocation *)invocation {
  guarded++;
  [invocation invokeWithTarget:nil];
}
@end

// A message that nobody knows goes to an object that gives an answer to all: "unrecognized selector" is caught.
@interface Stub : NSObject
@end
@implementation Stub
+ (BOOL)resolveInstanceMethod:(SEL)selector {
  class_addMethod(self, selector, imp_implementationWithBlock(^id(id me) { guarded++; return nil; }), "@@:");
  return YES;
}
@end
@implementation NSObject (Guard)
+ (void)load {
  swizzle(NSObject.class, @selector(forwardingTargetForSelector:), @selector(guard_forwardingTargetForSelector:));
}
- (id)guard_forwardingTargetForSelector:(SEL)selector {
  id target = [self guard_forwardingTargetForSelector:selector];
  if (target || ![NSStringFromClass(self.class) hasPrefix:@"Idiom"]) return target;
  Method mine = class_getInstanceMethod(self.class, @selector(methodSignatureForSelector:));
  if (mine != class_getInstanceMethod(NSObject.class, @selector(methodSignatureForSelector:))) return nil;
  return [Stub new];
}
@end
