#import <CoreGraphics/CoreGraphics.h>
#import "DYModel.h"

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, DealStage) { DealStageLead, DealStageProposal, DealStageNegotiation, DealStageWon, DealStageCount };
extern NSString *DealStageName(DealStage stage);

@interface Person : DYModel
@property (nonatomic, copy, nullable) NSString *name;
@property (nonatomic, copy, nullable) NSString *phone;
@end

@interface Deal : DYModel
@property (nonatomic, copy) NSString *title;
@property (nonatomic) double amount;
@property (nonatomic) double probability;  // 0...1
@property (nonatomic) DealStage stage;     // manual notifications
@property (nonatomic, getter=isHot) BOOL hot;
@property (nonatomic, strong, nullable) NSDate *closes;
@property (nonatomic, copy) NSArray<NSString *> *tags;
@property (nonatomic, strong, nullable) NSURL *website;
@property (nonatomic, strong, nullable) Person *owner;
@property (nonatomic) CGPoint pin;
@property (nonatomic, readonly) double weighted;  // amount * probability
@property (nonatomic, readonly) NSString *summary;
@end

// The board: an indexed to-many property with key-value coding's own accessors.
@interface Pipeline : NSObject
@property (nonatomic, readonly) NSArray<Deal *> *deals;
@property (nonatomic, readonly) double weightedTotal;
- (instancetype)initWithDeals:(NSArray<Deal *> *)deals;
- (NSArray<Deal *> *)dealsInStage:(DealStage)stage;
- (NSUInteger)countOfDeals;
- (Deal *)objectInDealsAtIndex:(NSUInteger)index;
- (void)insertObject:(Deal *)deal inDealsAtIndex:(NSUInteger)index;
- (void)removeObjectFromDealsAtIndex:(NSUInteger)index;
@end

NS_ASSUME_NONNULL_END
