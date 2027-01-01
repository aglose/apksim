// There is no camera to scan paper with: the class says that it is not supported, as on a device without one. An app that shows it all the
// same is told that it failed, once it is on the screen.
#import <VisionKit/VisionKit.h>
#import "Foundation/Foundation_Private.h"

@implementation VNDocumentCameraScan
- (UIImage *)imageOfPageAtIndex:(NSUInteger)index {
  [NSException raise:NSRangeException format:@"*** -[VNDocumentCameraScan imageOfPageAtIndex:]: index %lu beyond bounds", (unsigned long)index];
  return nil;
}
@end

@implementation VNDocumentCameraViewController { BOOL _told; }
+ (BOOL)isSupported { return NO; }
- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = UIColor.blackColor;
}
- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  if (_told) return;
  _told = YES;
  apx_gap("VisionKit: there is no camera for documents");
  // UNDOCUMENTED: the error.
  NSError *error = [NSError errorWithDomain:VNErrorDomain code:VNErrorDataUnavailable userInfo:@{NSLocalizedDescriptionKey : @"The document camera is not supported"}];
  dispatch_async(dispatch_get_main_queue(), ^{
    id<VNDocumentCameraViewControllerDelegate> d = self.delegate;
    if ([d respondsToSelector:@selector(documentCameraViewController:didFailWithError:)]) [d documentCameraViewController:self didFailWithError:error];
    else if ([d respondsToSelector:@selector(documentCameraViewControllerDidCancel:)]) [d documentCameraViewControllerDidCancel:self];
  });
}
@end
