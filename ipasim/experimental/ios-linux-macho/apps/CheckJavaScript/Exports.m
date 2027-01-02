// JSExport: which names, properties, classes and prototypes a script sees of the app's objects.
#include "Check.h"
#import <UIKit/UIKit.h>

@protocol PlainThings <NSObject>
- (int)notExported;
@end
@protocol PersonExport <JSExport, PlainThings>
@property (nonatomic, copy) NSString *name;
@property (nonatomic, readonly) NSUInteger age;
@property (nonatomic, getter=isHappy) BOOL happy;
@property (nonatomic, strong) JSValue *extra;
@property (class, nonatomic, readonly) NSString *kind;
- (NSString *)greet:(NSString *)who withWord:(NSString *)word;
- (instancetype)newSibling;
- (void)fail;
+ (instancetype)personNamed:(NSString *)name;
- (instancetype)initWithName:(NSString *)name age:(NSUInteger)age;
JSExportAs(rename, - (NSString *)renameTo:(NSString *)name keepOld:(BOOL)keep);
@optional
- (int)perhaps;
- (int)never;
@end
static int people;
@interface Person : NSObject <PersonExport>
@property (nonatomic, copy) NSString *secret;
@end
@implementation Person
@synthesize name = _name, age = _age, happy = _happy, extra = _extra;
- (instancetype)initWithName:(NSString *)name age:(NSUInteger)age { if ((self = [super init])) { _name = [name copy]; _age = age; people++; } return self; }
- (void)dealloc { people--; }
+ (NSString *)kind { return @"human"; }
- (int)notExported { return 1; }
- (NSString *)greet:(NSString *)who withWord:(NSString *)word { return [NSString stringWithFormat:@"%@ %@, says %@", word, who, _name]; }
- (instancetype)newSibling { return [[Person alloc] initWithName:[_name stringByAppendingString:@"'s sibling"] age:_age]; }
- (void)fail { JSContext.currentContext.exception = [JSValue valueWithObject:@"failed" inContext:JSContext.currentContext]; }
+ (instancetype)personNamed:(NSString *)name { return [[self alloc] initWithName:name age:1]; }
- (NSString *)renameTo:(NSString *)name keepOld:(BOOL)keep { NSString *old = _name; self.name = keep ? [old stringByAppendingString:name] : name; return old; }
- (int)perhaps { return 9; }
@end
@protocol StudentExport <JSExport>
- (NSString *)study;
@end
@interface Student : Person <StudentExport>
@end
@implementation Student
- (NSString *)study { return [self.name stringByAppendingString:@" studies"]; }
@end
@protocol TextExport <JSExport>
@property (readonly) NSUInteger size;
@end
@interface Text : NSString <TextExport>
@end
@implementation Text
- (NSUInteger)length { return 2; }
- (unichar)characterAtIndex:(NSUInteger)i { return 'x'; }
- (NSUInteger)size { return self.length; }
@end

static void names(void) {
  JSContext *c = [[JSContext alloc] init];
  Person *p = [[Person alloc] initWithName:@"Ann" age:30];
  c[@"p"] = p;
  CHECK(gives(c, @"p.name + p.age + p.happy", @"Ann30false") && gives(c, @"p.greetWithWord('Bob', 'Hello')", @"Hello Bob, says Ann"));
  CHECK(gives(c, @"p.name = 5; p.happy = 1; p.age = 99; p.name + p.age + p.happy", @"530true") && [p.name isEqual:@"5"] && p.happy);
  CHECK(gives(c, @"typeof p.notExported + typeof p.secret + typeof p.renameToKeepOld + typeof p.never + typeof p.setName", @"undefinedundefinedundefinedundefinedundefined"));
  CHECK(gives(c, @"p.rename('b', true) + ' ' + p.name + ' ' + p.perhaps()", @"5 5b 9") && gives(c, @"try { p.fail() } catch (e) { e }", @"failed"));
  CHECK(gives(c, @"p.extra = {deep: 4}; p.extra.deep", @"4") && p.extra[@"deep"].toInt32 == 4);
  p.extra = nil;
  CHECK(c[@"p"].toObject == p && [c[@"p"] toObjectOfClass:[Person class]] == p && ![c[@"p"] toObjectOfClass:[Student class]]);
  c[@"same"] = p;
  CHECK(gives(c, @"p === same && (p.mark = 1, same.mark === 1)", @"true") && gives(c, @"typeof p.newSibling().name", @"string"));
  CHECK(gives(c, @"let d = Object.getOwnPropertyDescriptor(Object.getPrototypeOf(p), 'age'); d.set === undefined && !d.enumerable && d.configurable", @"true"));
  CHECK(gives(c, @"Object.getOwnPropertyDescriptor(Object.getPrototypeOf(p), 'name').enumerable", @"true"));
  CHECK(gives(c, @"try { p.greetWithWord.call({}, 1, 2) } catch (e) { e.name }", @"TypeError"));
}
static void constructors(void) {
  JSContext *c = [[JSContext alloc] init];
  c[@"Person"] = [Person class];
  CHECK(gives(c, @"let a = new Person('Al', 4); a.name + a.age + (a instanceof Person)", @"Al4true") && gives(c, @"Person('Bo', 5).name", @"Bo"));
  CHECK(gives(c, @"Person.personNamed('Cy').name + Person.kind", @"Cyhuman") && c[@"Person"].toObject == [Person class] && [[c evaluateScript:@"a"].toObject isKindOfClass:[Person class]]);
  c[@"Student"] = [Student class];
  c[@"s"] = [[Student alloc] initWithName:@"Di" age:6];
  CHECK(gives(c, @"s.study() + ' ' + s.name + (s instanceof Student) + (s instanceof Person) + (s instanceof Object)", @"Di studies Ditruetruetrue"));
  CHECK(gives(c, @"new Student('Ed', 1).study()", @"Ed studies") && gives(c, @"Object.getPrototypeOf(Person.prototype) === Object.prototype", @"true"));
  c[@"Lock"] = [NSLock class];
  CHECK(gives(c, @"try { new Lock } catch (e) { e.name }", @"TypeError"));
  c[@"view"] = [NSObject new];
  CHECK(gives(c, @"typeof view + Object.keys(view).length", @"object0") && [c[@"view"].toObject class] == [NSObject class]);
  c[@"text"] = [[Text alloc] init];
  CHECK(gives(c, @"typeof text + text.size", @"object2"));
  // The other context of a machine has a wrapper of its own.
  JSContext *other = [[JSContext alloc] initWithVirtualMachine:c.virtualMachine];
  other[@"s"] = c[@"s"].toObject;
  other[@"theirs"] = c[@"s"];
  CHECK(gives(other, @"s.name + (s === theirs) + (theirs.name === s.name)", @"Difalsetrue") && other.virtualMachine == c.virtualMachine);
}
static void strangers(void) {
  JSContext *c = [[JSContext alloc] init];
  JSValue *theirs = [[[JSContext alloc] init] evaluateScript:@"({})"];
  BOOL raised = NO;
  @try { c[@"s"] = theirs; } @catch (NSException *e) { raised = YES; }
  CHECK(raised && gives(c, @"1 + 1", @"2"));
  dispatch_sync(dispatch_get_global_queue(0, 0), ^{ CHECK(gives(c, @"typeof s", @"undefined")); });  // nobody holds the lock
}
// A class of the system that the app teaches to export something.
@protocol LabelExport <JSExport>
@property (nonatomic, copy) NSString *text;
@property (nonatomic) CGRect frame;
@end
static void system_class(void) {
  JSContext *c = [[JSContext alloc] init];
  class_addProtocol([UILabel class], @protocol(LabelExport));
  UILabel *label = [[UILabel alloc] init];
  c[@"label"] = label;
  [c evaluateScript:@"label.text = 'from a script'; label.frame = {x: 1, y: 2, width: 30, height: 40}"];
  CHECK([label.text isEqual:@"from a script"] && CGRectEqualToRect(label.frame, CGRectMake(1, 2, 30, 40)) && gives(c, @"label.frame.width", @"30"));
}
void check_exports(void) {
  @autoreleasepool { names(); }
  @autoreleasepool { constructors(); }
  @autoreleasepool { strangers(); }
  @autoreleasepool { system_class(); }
  CHECK(!people);
}
