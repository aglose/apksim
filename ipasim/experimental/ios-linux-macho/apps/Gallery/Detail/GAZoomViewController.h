#import <UIKit/UIKit.h>

#import "GAPixelFilter.h"

@class GAImageLoader, GAPhoto, GAZoomViewController;

NS_ASSUME_NONNULL_BEGIN

@protocol GAZoomViewControllerDelegate <NSObject>
- (void)zoomViewControllerDidZoom:(GAZoomViewController *)controller;
@end

@interface GAZoomViewController : UIViewController
@property (nonatomic, readonly) GAPhoto *photo;
@property (nonatomic, weak, nullable) id<GAZoomViewControllerDelegate> delegate;
@property (nonatomic, assign) GAFilter filter;
@property (nonatomic, readonly, nullable) UIImage *image;   // filtered; nil while it is being made
@property (nonatomic, readonly) CGFloat relativeZoom;       // 1: the whole photo fits
- (instancetype)initWithPhoto:(GAPhoto *)photo loader:(GAImageLoader *)loader;
- (void)resetZoom;
- (CGRect)imageFrameInView:(UIView *)view;
@end

NS_ASSUME_NONNULL_END
