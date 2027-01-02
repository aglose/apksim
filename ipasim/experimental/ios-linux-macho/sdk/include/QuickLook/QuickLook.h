#ifndef APX_QUICKLOOK_H
#define APX_QUICKLOOK_H
#import <UIKit/UIKit.h>
NS_ASSUME_NONNULL_BEGIN
@class QLPreviewController;

NS_SWIFT_UI_ACTOR
@protocol QLPreviewItem <NSObject>
@property (readonly, nullable, nonatomic) NSURL *previewItemURL;
@optional
@property (readonly, nullable, nonatomic) NSString *previewItemTitle;
@end
@interface NSURL (QLPreviewConvenienceAdditions) <QLPreviewItem>
@end

typedef NS_ENUM(NSInteger, QLPreviewItemEditingMode) {
  QLPreviewItemEditingModeDisabled, QLPreviewItemEditingModeUpdateContents, QLPreviewItemEditingModeCreateCopy
};

NS_SWIFT_UI_ACTOR
@protocol QLPreviewControllerDataSource <NSObject>
- (NSInteger)numberOfPreviewItemsInPreviewController:(QLPreviewController *)controller;
- (id<QLPreviewItem>)previewController:(QLPreviewController *)controller previewItemAtIndex:(NSInteger)index;
@end
NS_SWIFT_UI_ACTOR
@protocol QLPreviewControllerDelegate <NSObject>
@optional
- (void)previewControllerWillDismiss:(QLPreviewController *)controller;
- (void)previewControllerDidDismiss:(QLPreviewController *)controller;
- (BOOL)previewController:(QLPreviewController *)controller shouldOpenURL:(NSURL *)url forPreviewItem:(id<QLPreviewItem>)item;
- (CGRect)previewController:(QLPreviewController *)controller frameForPreviewItem:(id<QLPreviewItem>)item
               inSourceView:(UIView *_Nullable *_Nonnull)view;
- (nullable UIView *)previewController:(QLPreviewController *)controller transitionViewForPreviewItem:(id<QLPreviewItem>)item;
- (QLPreviewItemEditingMode)previewController:(QLPreviewController *)controller editingModeForPreviewItem:(id<QLPreviewItem>)previewItem;
- (void)previewController:(QLPreviewController *)controller didUpdateContentsOfPreviewItem:(id<QLPreviewItem>)previewItem;
- (void)previewController:(QLPreviewController *)controller didSaveEditedCopyOfPreviewItem:(id<QLPreviewItem>)previewItem
                    atURL:(NSURL *)modifiedContentsURL;
@end

NS_SWIFT_UI_ACTOR
@interface QLPreviewController : UIViewController
+ (BOOL)canPreviewItem:(id<QLPreviewItem>)item;
@property (nonatomic, weak, nullable) id<QLPreviewControllerDataSource> dataSource;
@property (nonatomic, weak, nullable) id<QLPreviewControllerDelegate> delegate;
@property (nonatomic) NSInteger currentPreviewItemIndex;
@property (nonatomic, readonly, nullable) id<QLPreviewItem> currentPreviewItem;
- (void)reloadData;
- (void)refreshCurrentPreviewItem;
@end
NS_ASSUME_NONNULL_END
#import <QuickLook/QLPreviewProvider.h>
#endif
