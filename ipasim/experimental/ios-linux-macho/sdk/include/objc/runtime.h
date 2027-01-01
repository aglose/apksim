#ifndef APX_OBJC_RUNTIME_H
#define APX_OBJC_RUNTIME_H
#include <objc/NSObjCRuntime.h>
#include <objc/objc-sync.h>
#include <sys/types.h>
typedef struct objc_method *Method;
typedef struct objc_ivar *Ivar;
typedef struct objc_category *Category;
typedef struct objc_property *objc_property_t;
#ifdef __OBJC__
@class Protocol;
#else
typedef struct objc_object Protocol;
#endif
#pragma clang assume_nonnull begin
struct objc_method_description {
  SEL _Nullable name;
  char *_Nullable types;
};
typedef struct {
  const char *name;
  const char *value;
} objc_property_attribute_t;
typedef enum __attribute__((enum_extensibility(open))) objc_AssociationPolicy : uintptr_t {
  OBJC_ASSOCIATION_ASSIGN = 0,
  OBJC_ASSOCIATION_RETAIN_NONATOMIC = 1,
  OBJC_ASSOCIATION_COPY_NONATOMIC = 3,
  OBJC_ASSOCIATION_RETAIN = 01401,
  OBJC_ASSOCIATION_COPY = 01403
} objc_AssociationPolicy;
__BEGIN_DECLS
// Objects
Class _Nullable object_getClass(id _Nullable obj);
Class _Nullable object_setClass(id _Nullable obj, Class cls);
BOOL object_isClass(id _Nullable obj);
const char *object_getClassName(id _Nullable obj);
id _Nullable object_getIvar(id _Nullable obj, Ivar ivar);
void object_setIvar(id _Nullable obj, Ivar ivar, id _Nullable value);
void object_setIvarWithStrongDefault(id _Nullable obj, Ivar ivar, id _Nullable value);
#if !defined(__OBJC__) || !__has_feature(objc_arc)
id _Nullable object_copy(id _Nullable obj, size_t size) OBJC_SWIFT_UNAVAILABLE("use 'copy' instead");
Ivar _Nullable object_getInstanceVariable(id _Nullable obj, const char *name, void *_Nullable *_Nullable value);
Ivar _Nullable object_setInstanceVariable(id _Nullable obj, const char *name, void *_Nullable value);
void *_Nullable object_getIndexedIvars(id _Nullable obj);
#endif

// Classes
Class _Nullable objc_getClass(const char *name);
Class _Nullable objc_lookUpClass(const char *name);
Class _Nullable objc_getMetaClass(const char *name);
Class objc_getRequiredClass(const char *name);
Class objc_getFutureClass(const char *name) OBJC_SWIFT_UNAVAILABLE("for the runtime's own use");
int objc_getClassList(Class _Nonnull *_Nullable buffer, int bufferCount);
Class _Nonnull *_Nullable objc_copyClassList(unsigned int *_Nullable outCount);
void objc_enumerateClasses(const void *_Nullable image, const char *_Nullable namePrefix, Protocol *_Nullable conformingTo,
                           Class _Nullable subclassing,
                           __attribute__((noescape)) void (^block)(Class aClass, BOOL *stop)) __attribute__((swift_private));
const char *class_getName(Class _Nullable cls);
BOOL class_isMetaClass(Class _Nullable cls);
Class _Nullable class_getSuperclass(Class _Nullable cls);
Class class_setSuperclass(Class cls, Class newSuper);
int class_getVersion(Class _Nullable cls);
void class_setVersion(Class _Nullable cls, int version);
size_t class_getInstanceSize(Class _Nullable cls);
Ivar _Nullable class_getInstanceVariable(Class _Nullable cls, const char *name);
Ivar _Nullable class_getClassVariable(Class _Nullable cls, const char *name);
Ivar _Nonnull *_Nullable class_copyIvarList(Class _Nullable cls, unsigned int *_Nullable outCount);
Method _Nullable class_getInstanceMethod(Class _Nullable cls, SEL name);
Method _Nullable class_getClassMethod(Class _Nullable cls, SEL name);
IMP _Nullable class_getMethodImplementation(Class _Nullable cls, SEL name);
BOOL class_respondsToSelector(Class _Nullable cls, SEL sel);
Method _Nonnull *_Nullable class_copyMethodList(Class _Nullable cls, unsigned int *_Nullable outCount);
BOOL class_conformsToProtocol(Class _Nullable cls, Protocol *_Nullable protocol);
Protocol *__unsafe_unretained _Nonnull *_Nullable class_copyProtocolList(Class _Nullable cls, unsigned int *_Nullable outCount);
objc_property_t _Nullable class_getProperty(Class _Nullable cls, const char *name);
objc_property_t _Nonnull *_Nullable class_copyPropertyList(Class _Nullable cls, unsigned int *_Nullable outCount);
const uint8_t *_Nullable class_getIvarLayout(Class _Nullable cls);
const uint8_t *_Nullable class_getWeakIvarLayout(Class _Nullable cls);
BOOL class_addMethod(Class _Nullable cls, SEL name, IMP imp, const char *_Nullable types);
IMP _Nullable class_replaceMethod(Class _Nullable cls, SEL name, IMP imp, const char *_Nullable types);
BOOL class_addIvar(Class _Nullable cls, const char *name, size_t size, uint8_t alignment, const char *_Nullable types);
BOOL class_addProtocol(Class _Nullable cls, Protocol *protocol);
BOOL class_addProperty(Class _Nullable cls, const char *name, const objc_property_attribute_t *_Nullable attributes,
                       unsigned int attributeCount);
void class_replaceProperty(Class _Nullable cls, const char *name, const objc_property_attribute_t *_Nullable attributes,
                           unsigned int attributeCount);
void class_setIvarLayout(Class _Nullable cls, const uint8_t *_Nullable layout);
void class_setWeakIvarLayout(Class _Nullable cls, const uint8_t *_Nullable layout);
id _Nullable class_createInstance(Class _Nullable cls, size_t extraBytes) __attribute__((ns_returns_retained));
Class _Nullable objc_allocateClassPair(Class _Nullable superclass, const char *name, size_t extraBytes);
void objc_registerClassPair(Class cls);
Class objc_duplicateClass(Class original, const char *name, size_t extraBytes) OBJC_SWIFT_UNAVAILABLE("for the runtime's own use");
void objc_disposeClassPair(Class cls);
const char *_Nullable class_getImageName(Class _Nullable cls);
const char *_Nonnull *_Nonnull objc_copyImageNames(unsigned int *_Nullable outCount);
const char *_Nonnull *_Nullable objc_copyClassNamesForImage(const char *image, unsigned int *_Nullable outCount);
typedef BOOL (*objc_hook_getClass)(const char *name, Class _Nullable *_Nonnull outClass);
void objc_setHook_getClass(objc_hook_getClass newValue, objc_hook_getClass _Nullable *_Nonnull outOldValue);

// Methods, instance variables and properties
SEL method_getName(Method m);
IMP method_getImplementation(Method m);
const char *_Nullable method_getTypeEncoding(Method m);
unsigned int method_getNumberOfArguments(Method m);
char *method_copyReturnType(Method m);
char *_Nullable method_copyArgumentType(Method m, unsigned int index);
void method_getReturnType(Method m, char *dst, size_t dst_len);
void method_getArgumentType(Method m, unsigned int index, char *_Nullable dst, size_t dst_len);
struct objc_method_description *method_getDescription(Method m);
IMP method_setImplementation(Method m, IMP imp);
void method_exchangeImplementations(Method m1, Method m2);
const char *_Nullable ivar_getName(Ivar v);
const char *_Nullable ivar_getTypeEncoding(Ivar v);
ptrdiff_t ivar_getOffset(Ivar v);
const char *property_getName(objc_property_t property);
const char *_Nullable property_getAttributes(objc_property_t property);
objc_property_attribute_t *_Nullable property_copyAttributeList(objc_property_t property, unsigned int *_Nullable outCount);
char *_Nullable property_copyAttributeValue(objc_property_t property, const char *attributeName);

// Protocols
Protocol *_Nullable objc_getProtocol(const char *name);
Protocol *__unsafe_unretained _Nonnull *_Nullable objc_copyProtocolList(unsigned int *_Nullable outCount);
BOOL protocol_conformsToProtocol(Protocol *_Nullable proto, Protocol *_Nullable other);
BOOL protocol_isEqual(Protocol *_Nullable proto, Protocol *_Nullable other);
const char *protocol_getName(Protocol *proto);
struct objc_method_description protocol_getMethodDescription(Protocol *proto, SEL aSel, BOOL isRequiredMethod,
                                                             BOOL isInstanceMethod);
struct objc_method_description *_Nullable protocol_copyMethodDescriptionList(Protocol *proto, BOOL isRequiredMethod,
                                                                             BOOL isInstanceMethod,
                                                                             unsigned int *_Nullable outCount);
objc_property_t _Nullable protocol_getProperty(Protocol *proto, const char *name, BOOL isRequiredProperty,
                                               BOOL isInstanceProperty);
objc_property_t _Nonnull *_Nullable protocol_copyPropertyList(Protocol *proto, unsigned int *_Nullable outCount);
objc_property_t _Nonnull *_Nullable protocol_copyPropertyList2(Protocol *proto, unsigned int *_Nullable outCount,
                                                               BOOL isRequiredProperty, BOOL isInstanceProperty);
Protocol *__unsafe_unretained _Nonnull *_Nullable protocol_copyProtocolList(Protocol *proto, unsigned int *_Nullable outCount);
Protocol *_Nullable objc_allocateProtocol(const char *name) __attribute__((ns_returns_retained));
void objc_registerProtocol(Protocol *proto);
void protocol_addMethodDescription(Protocol *proto, SEL name, const char *_Nullable types, BOOL isRequiredMethod,
                                   BOOL isInstanceMethod);
void protocol_addProtocol(Protocol *proto, Protocol *addition);
void protocol_addProperty(Protocol *proto, const char *name, const objc_property_attribute_t *_Nullable attributes,
                          unsigned int attributeCount, BOOL isRequiredProperty, BOOL isInstanceProperty);

// Selectors, blocks and associated objects
const char *sel_getName(SEL sel);
SEL sel_registerName(const char *str);
SEL sel_getUid(const char *str);
BOOL sel_isEqual(SEL lhs, SEL rhs);
BOOL sel_isMapped(SEL sel);
IMP imp_implementationWithBlock(id block);
id _Nullable imp_getBlock(IMP anImp);
BOOL imp_removeBlock(IMP anImp);
void objc_setAssociatedObject(id object, const void *key, id _Nullable value, objc_AssociationPolicy policy);
id _Nullable objc_getAssociatedObject(id object, const void *key);
void objc_removeAssociatedObjects(id object);

// What compiled code calls
void objc_enumerationMutation(id obj);
void objc_setEnumerationMutationHandler(void (*_Nullable handler)(id));
void *_Nonnull objc_autoreleasePoolPush(void);
void objc_autoreleasePoolPop(void *pool);
__END_DECLS
#pragma clang assume_nonnull end
#endif
