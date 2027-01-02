#import <UIKit/UIKit.h>

@interface TGTileView : UIView

@property (nonatomic, readonly) NSUInteger tileID;
@property (nonatomic) NSInteger value;
@property (nonatomic) NSInteger index;   // cell on the board

- (instancetype)initWithTileID:(NSUInteger)tileID value:(NSInteger)value;

@end
