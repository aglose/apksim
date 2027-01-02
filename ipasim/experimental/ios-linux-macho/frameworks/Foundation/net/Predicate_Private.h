#ifndef APX_PREDICATE_PRIVATE_H
#define APX_PREDICATE_PRIVATE_H
#import "Net_Private.h"

// Where a format's %@, %K, %d... come from: one of the two.
typedef struct {
  va_list *list;
  NSArray *array;
  NSUInteger next;
} APXArguments;
NSPredicate *APXParsePredicate(NSString *format, APXArguments *arguments);  // both raise on an error
NSExpression *APXParseExpression(NSString *format, APXArguments *arguments);

@interface NSPredicate ()
- (BOOL)_apxEvaluate:(id)object bindings:(NSDictionary *)bindings;
- (NSPredicate *)_apxSubstitute:(NSDictionary *)variables;
- (BOOL)_apxIsCompound;  // its format needs parentheses inside another compound
@end
@interface NSExpression ()
- (id)_apxValue:(id)object bindings:(NSDictionary *)bindings;
- (NSExpression *)_apxSubstitute:(NSDictionary *)variables;
+ (NSExpression *)_apxKeyPath:(NSString *)path of:(NSExpression *)operand;
@end
#endif
