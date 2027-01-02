// NSUserDefaults through @dynamic properties: accessors are added when they are first called.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface DYDefaults : NSObject
@property (nonatomic) NSInteger launches;
@property (nonatomic) double zoom;
@property (nonatomic, getter=isCompact) BOOL compact;
@property (nonatomic, copy, nullable) NSString *lastDeal;
@property (nonatomic, readonly) NSUInteger resolvedCount;  // accessors added so far
+ (instancetype)shared;
- (instancetype)initWithSuite:(nullable NSString *)suite;
- (void)removeAll;
@end

NS_ASSUME_NONNULL_END
