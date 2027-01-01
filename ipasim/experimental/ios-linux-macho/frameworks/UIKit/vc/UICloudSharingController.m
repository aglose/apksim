#import <UIKit/UIKit.h>
#include "apx.h"

// What an activity sheet is given in place of an invitation: no more than the title.
@interface ApxCloudItem : NSObject <UIActivityItemSource>
@property(nonatomic, copy) NSString *title;
@end
@implementation ApxCloudItem
@synthesize title = _title;
- (id)activityViewControllerPlaceholderItem:(UIViewController *)sheet { return _title; }
- (id)activityViewController:(UIViewController *)sheet itemForActivityType:(UIActivityType)type { return _title; }
@end

@implementation UICloudSharingController {
  BOOL _told;
}
@synthesize delegate = _delegate, share = _share, availablePermissions = _permissions;
// The handler is not called: it would save a share in iCloud and wait for the answer.
- (instancetype)initWithPreparationHandler:(void (^)(UICloudSharingController *, void (^)(CKShare *, CKContainer *, NSError *)))handler {
  return [super initWithNibName:nil bundle:nil];
}
- (instancetype)initWithShare:(CKShare *)share container:(CKContainer *)container {
  if ((self = [super initWithNibName:nil bundle:nil])) _share = share;
  return self;
}
- (NSString *)_apxTitle { return [_delegate itemTitleForCloudSharingController:self] ?: @""; }
- (id<UIActivityItemSource>)activityItemSource {
  ApxCloudItem *i = [ApxCloudItem new];
  i.title = [self _apxTitle];
  return i;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = UIColor.systemBackgroundColor;
  UIContentUnavailableConfiguration *c = [UIContentUnavailableConfiguration emptyConfiguration];
  c.image = [UIImage systemImageNamed:@"icloud.slash"];
  c.text = [self _apxTitle].length ? [self _apxTitle] : @"iCloud";
  c.secondaryText = @"iCloud sharing is not available on this device.";
  c.button = [UIButtonConfiguration filledButtonConfiguration];
  c.button.title = @"Done";
  __weak UICloudSharingController *weak = self;
  c.buttonProperties.primaryAction = [UIAction actionWithHandler:^(UIAction *a) { [weak dismissViewControllerAnimated:YES completion:nil]; }];
  self.contentUnavailableConfiguration = c;
}
- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  if (_told) return;
  _told = YES;
  apx_gap("UICloudSharingController: there is no iCloud");
  // UNDOCUMENTED: which error. A feature that is not there, among those of Cocoa.
  [_delegate cloudSharingController:self failedToSaveShareWithError:[NSError errorWithDomain:NSCocoaErrorDomain code:NSFeatureUnsupportedError userInfo:nil]];
}
@end
