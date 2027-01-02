// Rotors of an app's own: values with their search, which nobody turns here but a test.
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

@implementation UIAccessibilityCustomRotorItemResult
- (instancetype)initWithTargetElement:(id<NSObject>)element targetRange:(UITextRange *)range {
  if ((self = [super init])) {
    _targetElement = element;
    _targetRange = range;
  }
  return self;
}
@end
@implementation UIAccessibilityCustomRotorSearchPredicate
- (instancetype)init {
  if ((self = [super init])) {
    _currentItem = [UIAccessibilityCustomRotorItemResult new];
    _searchDirection = UIAccessibilityCustomRotorDirectionNext;
  }
  return self;
}
@end
@implementation UIAccessibilityCustomRotor
- (instancetype)initWithName:(NSString *)name itemSearchBlock:(UIAccessibilityCustomRotorSearch)search {
  return [self initWithAttributedName:[[NSAttributedString alloc] initWithString:name ?: @""] itemSearchBlock:search];
}
- (instancetype)initWithAttributedName:(NSAttributedString *)name itemSearchBlock:(UIAccessibilityCustomRotorSearch)search {
  if ((self = [super init])) {
    _attributedName = [name copy];
    _itemSearchBlock = [search copy];
  }
  return self;
}
- (instancetype)initWithSystemType:(UIAccessibilityCustomSystemRotorType)type itemSearchBlock:(UIAccessibilityCustomRotorSearch)search {
  if ((self = [self initWithName:@"" itemSearchBlock:search])) _systemRotorType = type;
  return self;
}
- (NSString *)name { return _attributedName.string; }
- (void)setName:(NSString *)name { _attributedName = [[NSAttributedString alloc] initWithString:name ?: @""]; }
@end

static const char kRotors;
@implementation NSObject (UIAccessibilityCustomRotor)
- (NSArray<UIAccessibilityCustomRotor *> *)accessibilityCustomRotors { return objc_getAssociatedObject(self, &kRotors); }
- (void)setAccessibilityCustomRotors:(NSArray<UIAccessibilityCustomRotor *> *)rotors { objc_setAssociatedObject(self, &kRotors, rotors, OBJC_ASSOCIATION_COPY_NONATOMIC); }
@end
