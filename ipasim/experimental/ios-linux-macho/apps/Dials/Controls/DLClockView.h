#import <UIKit/UIKit.h>

/// An analog clock made of layers only. Runs by itself while it is in a window.
@interface DLClockView : UIView

@property (nonatomic, strong) NSTimeZone *timeZone;
/// Stands still at 10:09:30, as in a shop window.
@property (nonatomic, getter=isStopped) BOOL stopped;

@end
