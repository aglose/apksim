// What the other parts need from the Objective-C runtime: property metadata, swizzling, block signatures.
#import <Foundation/Foundation.h>
#import <objc/runtime.h>

NS_ASSUME_NONNULL_BEGIN

@interface DYProperty : NSObject
@property (nonatomic, readonly, copy) NSString *name;
@property (nonatomic, readonly, copy) NSString *typeEncoding;       // as @encode
@property (nonatomic, readonly, nullable) Class objectClass;        // nil for scalars, id and id<Protocol>
@property (nonatomic, readonly, copy) NSArray<NSString *> *protocolNames;
@property (nonatomic, readonly, nullable, copy) NSString *ivarName;
@property (nonatomic, readonly) SEL getter;
@property (nonatomic, readonly) SEL setter;
@property (nonatomic, readonly, getter=isReadonly) BOOL readonly;
@property (nonatomic, readonly, getter=isDynamic) BOOL dynamic;
@property (nonatomic, readonly, getter=isWeak) BOOL weak;
@property (nonatomic, readonly, getter=isCopy) BOOL copying;
@property (nonatomic, readonly, getter=isObject) BOOL object;

+ (nullable instancetype)propertyNamed:(NSString *)name ofClass:(Class)cls;
// Declared by cls and its superclasses up to (not including) end; subclasses' first, in the order of declaration.
+ (NSArray<DYProperty *> *)propertiesOfClass:(Class)cls upTo:(nullable Class)end;
@end

// Exchanges two instance methods, also when `original` is inherited (the superclass then stays as it was).
void DYSwizzle(Class cls, SEL original, SEL replacement);

// The signature the compiler stored in a block (argument 0 is the block itself), or nil.
NSMethodSignature *_Nullable DYBlockSignature(id block);

// Calls a block of any signature with boxed arguments, NSNull for nil. Missing arguments are zero.
id _Nullable DYCallBlock(id block, NSArray *arguments);

NS_ASSUME_NONNULL_END
