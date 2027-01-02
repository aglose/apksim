#import "UIControl+SKBlocks.h"
#import <objc/runtime.h>

@interface SKControlHandler : NSObject
@property (nonatomic, copy) void (^block)(UIControl *);
- (void)invoke:(UIControl *)sender;
@end

@implementation SKControlHandler
- (void)invoke:(UIControl *)sender {
    self.block(sender);
}
@end

@implementation UIControl (SKBlocks)

- (void)sk_on:(UIControlEvents)events do:(void (^)(__kindof UIControl *))handler {
    static char key;
    NSMutableArray *handlers = objc_getAssociatedObject(self, &key);
    if (!handlers) {
        handlers = [NSMutableArray array];
        objc_setAssociatedObject(self, &key, handlers, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    SKControlHandler *target = [[SKControlHandler alloc] init];
    target.block = handler;
    [handlers addObject:target];
    [self addTarget:target action:@selector(invoke:) forControlEvents:events];
}

@end
