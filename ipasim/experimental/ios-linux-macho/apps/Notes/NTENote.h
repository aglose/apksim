#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// One note. The first line is its title. Archived with secure coding.
@interface NTENote : NSObject <NSSecureCoding, NSCopying>

@property (nonatomic, readonly, copy) NSUUID *identifier;
@property (nonatomic, readonly, copy) NSDate *created;
@property (nonatomic, copy) NSDate *modified;
@property (nonatomic, copy) NSString *text;
@property (nonatomic, getter=isPinned) BOOL pinned;
/// Place among the pinned notes; meaningless for the others.
@property (nonatomic) NSInteger pinnedOrder;

@property (nonatomic, readonly) NSString *title;
@property (nonatomic, readonly) NSString *snippet;
@property (nonatomic, readonly, getter=isBlank) BOOL blank;

- (instancetype)initWithText:(NSString *)text date:(NSDate *)date;

@end

NS_ASSUME_NONNULL_END
