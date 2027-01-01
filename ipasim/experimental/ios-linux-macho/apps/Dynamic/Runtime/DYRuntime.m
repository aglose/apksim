#import "DYRuntime.h"

@implementation DYProperty

- (instancetype)initWithProperty:(objc_property_t)property {
  if (!(self = [super init])) return nil;
  _name = @(property_getName(property));
  _protocolNames = @[];
  _typeEncoding = @"";
  unsigned int count = 0;
  objc_property_attribute_t *attributes = property_copyAttributeList(property, &count);
  for (unsigned int i = 0; i < count; i++) {
    NSString *value = @(attributes[i].value);
    switch (attributes[i].name[0]) {
      case 'T': [self parseType:value]; break;
      case 'V': _ivarName = value; break;
      case 'G': _getter = NSSelectorFromString(value); break;
      case 'S': _setter = NSSelectorFromString(value); break;
      case 'R': _readonly = YES; break;
      case 'D': _dynamic = YES; break;
      case 'W': _weak = YES; break;
      case 'C': _copying = YES; break;
      default: break;
    }
  }
  free(attributes);
  if (!_getter) _getter = NSSelectorFromString(_name);
  if (!_setter && !_readonly) {
    NSString *first = [[_name substringToIndex:1] uppercaseString];
    _setter = NSSelectorFromString([NSString stringWithFormat:@"set%@%@:", first, [_name substringFromIndex:1]]);
  }
  return self;
}

// @"NSString", @"<NSCopying>", @"NSArray<DYThing><DYOther>" or a scalar's code.
- (void)parseType:(NSString *)type {
  _typeEncoding = [type copy];
  _object = [type hasPrefix:@"@"];
  NSScanner *scanner = [NSScanner scannerWithString:type];
  if (![scanner scanString:@"@\"" intoString:NULL]) return;
  NSString *className = nil;
  NSCharacterSet *end = [NSCharacterSet characterSetWithCharactersInString:@"\"<"];
  if ([scanner scanUpToCharactersFromSet:end intoString:&className]) _objectClass = NSClassFromString(className);
  NSMutableArray *protocols = [NSMutableArray array];
  while ([scanner scanString:@"<" intoString:NULL]) {
    NSString *name = nil;
    if ([scanner scanUpToString:@">" intoString:&name]) [protocols addObject:name];
    [scanner scanString:@">" intoString:NULL];
  }
  _protocolNames = [protocols copy];
}

+ (instancetype)propertyNamed:(NSString *)name ofClass:(Class)cls {
  objc_property_t property = class_getProperty(cls, name.UTF8String);
  return property ? [[self alloc] initWithProperty:property] : nil;
}

+ (NSArray<DYProperty *> *)propertiesOfClass:(Class)cls upTo:(Class)end {
  NSMutableArray *result = [NSMutableArray array];
  NSMutableSet *seen = [NSMutableSet set];
  for (; cls && cls != end; cls = class_getSuperclass(cls)) {
    unsigned int count = 0;
    objc_property_t *list = class_copyPropertyList(cls, &count);
    for (unsigned int i = 0; i < count; i++) {
      DYProperty *property = [[self alloc] initWithProperty:list[i]];
      if ([seen containsObject:property.name]) continue;  // redeclared by a subclass
      [seen addObject:property.name];
      [result addObject:property];
    }
    free(list);
  }
  return result;
}

- (NSString *)debugDescription { return [NSString stringWithFormat:@"<%@ %@: %@>", self.class, self.name, self.typeEncoding]; }

@end

void DYSwizzle(Class cls, SEL original, SEL replacement) {
  Method from = class_getInstanceMethod(cls, original), to = class_getInstanceMethod(cls, replacement);
  NSCParameterAssert(from && to);
  if (class_addMethod(cls, original, method_getImplementation(to), method_getTypeEncoding(to))) {
    class_replaceMethod(cls, replacement, method_getImplementation(from), method_getTypeEncoding(from));
  } else {
    method_exchangeImplementations(from, to);
  }
}

// https://clang.llvm.org/docs/Block-ABI-Apple.html
struct DYBlockDescriptor { unsigned long reserved, size; void *rest[1]; };
struct DYBlockLayout { void *isa; int flags, reserved; void (*invoke)(void); struct DYBlockDescriptor *descriptor; };
enum { DYBlockHasCopyDispose = 1 << 25, DYBlockHasSignature = 1 << 30 };

NSMethodSignature *DYBlockSignature(id block) {
  struct DYBlockLayout *layout = (__bridge void *)block;
  if (!(layout->flags & DYBlockHasSignature)) return nil;
  const char *signature = layout->descriptor->rest[layout->flags & DYBlockHasCopyDispose ? 2 : 0];
  return [NSMethodSignature signatureWithObjCTypes:signature];
}

id DYCallBlock(id block, NSArray *arguments) {
  NSMethodSignature *signature = DYBlockSignature(block);
  if (!signature) return nil;
  NSInvocation *invocation = [NSInvocation invocationWithMethodSignature:signature];
  for (NSUInteger i = 1; i < signature.numberOfArguments && i <= arguments.count; i++) {
    __unsafe_unretained id value = arguments[i - 1];
    const char *type = [signature getArgumentTypeAtIndex:i];
    if (type[0] == '@' || type[0] == '#') {
      if (value == (id)NSNull.null) value = nil;
      [invocation setArgument:&value atIndex:i];
    } else {
      NSUInteger size = 0;
      NSGetSizeAndAlignment(type, &size, NULL);
      void *buffer = calloc(1, MAX(size, sizeof(long long)));
      switch (type[0]) {
        case 'd': *(double *)buffer = [value doubleValue]; break;
        case 'f': *(float *)buffer = [value floatValue]; break;
        case 'B': *(BOOL *)buffer = [value boolValue]; break;
        case 'i': case 'I': *(int *)buffer = [value intValue]; break;
        case 'q': case 'Q': *(long long *)buffer = [value longLongValue]; break;
        default: [value getValue:buffer]; break;  // a struct in an NSValue
      }
      [invocation setArgument:buffer atIndex:i];
      free(buffer);
    }
  }
  [invocation invokeWithTarget:block];
  const char *type = signature.methodReturnType;
  if (type[0] == 'v') return nil;
  if (type[0] == '@') {
    __unsafe_unretained id result = nil;
    [invocation getReturnValue:&result];
    return result;
  }
  void *buffer = calloc(1, MAX(signature.methodReturnLength, 1u));
  [invocation getReturnValue:buffer];
  id boxed = type[0] == 'd'   ? @(*(double *)buffer)
             : type[0] == 'B' ? @(*(BOOL *)buffer)
             : type[0] == 'q' ? @(*(long long *)buffer)
             : type[0] == 'i' ? @(*(int *)buffer)
                              : [NSValue valueWithBytes:buffer objCType:type];
  free(buffer);
  return boxed;
}
