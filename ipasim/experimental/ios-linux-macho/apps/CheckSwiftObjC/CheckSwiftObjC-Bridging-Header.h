#import <Foundation/Foundation.h>

@protocol OldDelegate <NSObject>
- (NSInteger)valueFor:(NSInteger)n;
@optional
- (void)didFinish:(id)sender;
@end

@interface OldAnimal : NSObject {
  int legs;  // before Swift's own fields, whose offsets move with it
}
@property(nonatomic) NSInteger age;
@property(nonatomic, weak) id<OldDelegate> delegate;
@property(nonatomic, strong) id tag;
- (instancetype)initWithLegs:(int)n;
- (int)legs;
- (int)noise;  // what subclasses change
- (int)twiceTheNoise;
- (NSInteger)ask:(NSInteger)n;
- (void)each:(void (^)(NSInteger i, id me))block;
+ (int)made;
@end

int checks_in_objc(void);  // of what Swift defines, through the header that the compiler wrote
int uses_native_object(id object);
void takes_swift_values(id string, id longString, id array, id error);
NSString *objc_string(int which);
NSArray *objc_array(void);
void expect_c(int ok, const char *what);
