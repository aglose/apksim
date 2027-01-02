// The content of a picture is edited and put back, assets have several resources, and the picker lets a square be chosen.
#import "check.h"
#import <Photos/Photos.h>

static UIImage *plain(UIColor *color, CGFloat w, CGFloat h) {
  UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat new];
  f.scale = 1, f.opaque = YES;
  return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(w, h) format:f] imageWithActions:^(UIGraphicsImageRendererContext *c) {
    [color setFill];
    [c fillRect:CGRectMake(0, 0, w, h)];
    [UIColor.blueColor setFill];
    [c fillRect:CGRectMake(0, 0, w / 4, h)];
  }];
}
static NSData *jpeg(UIColor *color, CGFloat w, CGFloat h) { return UIImageJPEGRepresentation(plain(color, w, h), 0.95); }
static PHAsset *fetched(NSString *identifier) { return [PHAsset fetchAssetsWithLocalIdentifiers:@[ identifier ] options:nil].firstObject; }
static NSError *change(void (^block)(void)) {
  NSError *error = nil;
  return [PHPhotoLibrary.sharedPhotoLibrary performChangesAndWait:block error:&error] ? nil : error ?: [NSError errorWithDomain:@"none" code:0 userInfo:nil];
}
static PHContentEditingInput *input(PHAsset *asset, BOOL knows) {
  PHContentEditingInputRequestOptions *o = [PHContentEditingInputRequestOptions new];
  o.canHandleAdjustmentData = ^BOOL(PHAdjustmentData *d) { return knows; };
  __block PHContentEditingInput *got = nil;
  __block BOOL told = NO;
  [asset requestContentEditingInputWithOptions:o completionHandler:^(PHContentEditingInput *i, NSDictionary *info) { got = i, told = YES; }];
  waited(5, ^BOOL { return told; });
  return got;
}
static NSError *edit(PHAsset *asset, PHContentEditingInput *in, NSData *picture, NSString *recipe) {
  PHContentEditingOutput *out = [[PHContentEditingOutput alloc] initWithContentEditingInput:in];
  if (recipe) out.adjustmentData = [[PHAdjustmentData alloc] initWithFormatIdentifier:@"dev.apksim.check" formatVersion:@"1" data:[recipe dataUsingEncoding:NSUTF8StringEncoding]];
  [picture writeToURL:out.renderedContentURL atomically:YES];
  return change(^{ [PHAssetChangeRequest changeRequestForAsset:asset].contentEditingOutput = out; });
}
static UIImage *image(PHAsset *a, PHImageRequestOptionsVersion version) {
  PHImageRequestOptions *o = [PHImageRequestOptions new];
  o.synchronous = YES, o.version = version;
  __block UIImage *got = nil;
  [PHImageManager.defaultManager requestImageForAsset:a targetSize:PHImageManagerMaximumSize contentMode:PHImageContentModeDefault options:o resultHandler:^(UIImage *i, NSDictionary *info) { got = i; }];
  return got;
}
static NSString *types(PHAsset *a) { return [[[PHAssetResource assetResourcesForAsset:a] valueForKey:@"type"] componentsJoinedByString:@" "]; }
static NSUInteger kept_files(void) {
  return [NSFileManager.defaultManager contentsOfDirectoryAtPath:[NSHomeDirectory() stringByAppendingPathComponent:@"Library/.apksim/photos"] error:NULL].count;
}
static NSData *contents(PHAssetResource *r) {
  NSMutableData *all = [NSMutableData data];
  __block BOOL done = NO;
  [PHAssetResourceManager.defaultManager requestDataForAssetResource:r options:nil dataReceivedHandler:^(NSData *d) { [all appendData:d]; } completionHandler:^(NSError *e) { done = !e; }];
  waited(5, ^BOOL { return done; });
  return all;
}
@interface Chosen : NSObject <UINavigationControllerDelegate, UIImagePickerControllerDelegate>
@property NSDictionary *info;
@end
@implementation Chosen
- (void)imagePickerController:(UIImagePickerController *)p didFinishPickingMediaWithInfo:(NSDictionary *)info { _info = info; }
@end
static UIView *inside(UIView *v, Class type) {
  if ([v isKindOfClass:type]) return v;
  for (UIView *s in v.subviews) { UIView *found = inside(s, type); if (found) return found; }
  return nil;
}
void photos(void) {
  __block BOOL may = NO;
  [PHPhotoLibrary requestAuthorizationForAccessLevel:PHAccessLevelReadWrite handler:^(PHAuthorizationStatus s) { may = s == PHAuthorizationStatusAuthorized; }];
  if (!waited(5, ^{ return may; })) { CHECK(NO, "photos", "no access"); return; }
  __block NSString *name = nil;
  NSError *error = change(^{
    PHAssetCreationRequest *r = [PHAssetCreationRequest creationRequestForAsset];
    PHAssetResourceCreationOptions *o = [PHAssetResourceCreationOptions new];
    o.originalFilename = @"IMG_1.JPG";
    [r addResourceWithType:PHAssetResourceTypePhoto data:jpeg(UIColor.redColor, 80, 40) options:o];
    o.originalFilename = @"IMG_1.DNG";
    [r addResourceWithType:PHAssetResourceTypeAlternatePhoto data:[@"raw" dataUsingEncoding:NSUTF8StringEncoding] options:o];
    name = r.placeholderForCreatedAsset.localIdentifier;
  });
  SAME(error, nil, "two resources");
  PHAsset *a = fetched(name);
  SAME(types(a), @"1 4", "their types");
  SAME([PHAssetResource assetResourcesForAsset:a].lastObject.originalFilename, @"IMG_1.DNG", "the name of the other");
  SAME(contents([PHAssetResource assetResourcesForAsset:a].lastObject), [@"raw" dataUsingEncoding:NSUTF8StringEncoding], "its data");
  CHECK([a canPerformEditOperation:PHAssetEditOperationContent] && !a.hasAdjustments, "not edited", "it is");

  PHContentEditingInput *in = input(a, YES);
  CHECK(in && !in.adjustmentData && in.displaySizeImage.size.width == 80 && in.fullSizeImageOrientation == 1, "input", "%s", in.description.UTF8String);
  CHECK(edit(a, in, jpeg(UIColor.greenColor, 40, 40), nil) != nil, "no adjustment data", "it was taken");
  CHECK(edit(a, in, [@"no picture" dataUsingEncoding:NSUTF8StringEncoding], @"x") != nil, "no picture", "it was taken");
  NEAR(kept_files(), 2, 0, "nothing is left of what failed");
  SAME(edit(a, in, jpeg(UIColor.greenColor, 40, 40), @"green"), nil, "edit");
  a = fetched(name);
  NEAR(a.pixelWidth, 40, 0, "width of the edited");
  SAME(a.adjustmentFormatIdentifier, @"dev.apksim.check", "whose edit");
  PIXEL(pixel(image(a, PHImageRequestOptionsVersionCurrent).CGImage, 30, 20), 0, 255, 0, 255, 6, "the edited picture");
  PIXEL(pixel(image(a, PHImageRequestOptionsVersionOriginal).CGImage, 60, 20), 255, 0, 0, 255, 6, "the first picture");
  SAME(types(a), @"1 4 5 7", "resources of an edited one");
  // The app that knows the recipe goes on from the first picture, another one from the last.
  in = input(a, YES);
  SAME([[NSString alloc] initWithData:in.adjustmentData.data encoding:NSUTF8StringEncoding], @"green", "the recipe");
  NEAR(in.displaySizeImage.size.width, 80, 0, "it begins from the first picture");
  SAME(edit(a, in, jpeg(UIColor.yellowColor, 60, 40), @"yellow"), nil, "edit again");
  NEAR(kept_files(), 3, 0, "the green one is gone");
  in = input(fetched(name), NO);
  CHECK(!in.adjustmentData && in.displaySizeImage.size.width == 60, "another app's edit", "width %g", in.displaySizeImage.size.width);
  SAME(edit(a, in, jpeg(UIColor.whiteColor, 20, 40), @"white"), nil, "edit on top");
  in = input(fetched(name), YES);
  NEAR(in.displaySizeImage.size.width, 60, 0, "what the last edit began from");
  // A copy by its resources.
  __block NSString *copy = nil;
  NSArray *all = [PHAssetResource assetResourcesForAsset:fetched(name)];
  NSArray *data = @[ contents(all[0]), contents(all[2]), contents(all[3]), contents(all[4]) ];
  SAME(change(^{
    PHAssetCreationRequest *r = [PHAssetCreationRequest creationRequestForAsset];
    int from[] = {0, 2, 3, 4};
    for (int i = 0; i < 4; i++) [r addResourceWithType:[(PHAssetResource *)all[from[i]] type] data:data[i] options:nil];
    copy = r.placeholderForCreatedAsset.localIdentifier;
  }), nil, "copy an edited asset");
  SAME(types(fetched(copy)), @"1 5 8 7", "its resources");
  SAME([[NSString alloc] initWithData:input(fetched(copy), YES).adjustmentData.data encoding:NSUTF8StringEncoding], @"white", "its recipe");
  CHECK(change(^{ [[PHAssetCreationRequest creationRequestForAsset] addResourceWithType:PHAssetResourceTypePairedVideo data:data[0] options:nil]; }) != nil, "a video without its picture", "it was taken");
  SAME(change(^{ [[PHAssetChangeRequest changeRequestForAsset:fetched(name)] revertAssetContentToOriginal]; }), nil, "revert");
  CHECK(!fetched(name).hasAdjustments && fetched(name).pixelWidth == 80 && fetched(name).adjustmentTimestamp, "reverted", "it is not");
  SAME(change(^{ [PHAssetChangeRequest deleteAssets:@[ fetched(copy) ]]; }), nil, "delete the copy");
  NEAR(kept_files(), 2, 0, "all its files are gone");

  // The picker: the left half of the picture, twice as large.
  UIImagePickerController *picker = [UIImagePickerController new];
  Chosen *chosen = [Chosen new];
  picker.delegate = chosen, picker.allowsEditing = YES;
  UIViewController *root = UIApplication.sharedApplication.delegate.window.rootViewController;
  [root presentViewController:picker animated:NO completion:nil];
  UICollectionView *__block grid = nil;
  waited(5, ^BOOL { return (grid = (id)inside(picker.view, UICollectionView.class)).visibleCells.count > 0; });
  [grid.delegate collectionView:grid didSelectItemAtIndexPath:[NSIndexPath indexPathForItem:0 inSection:0]];
  UIScrollView *__block scroll = nil;
  UIViewController *editor = picker.topViewController;
  CHECK(waited(5, ^BOOL { return editor.view.window && (scroll = (id)inside(editor.view, UIScrollView.class)).zoomScale > 1; }), "the editor", "%s", editor.description.UTF8String);
  scroll.zoomScale = scroll.minimumZoomScale * 2;
  scroll.contentOffset = CGPointMake(-scroll.contentInset.left, -scroll.contentInset.top);
  UIBarButtonItem *choose = editor.navigationItem.rightBarButtonItem;
  [UIApplication.sharedApplication sendAction:choose.action to:choose.target from:choose forEvent:nil];
  CGRect part = [chosen.info[UIImagePickerControllerCropRect] CGRectValue];
  CHECK(CGRectEqualToRect(part, CGRectMake(0, 0, 20, 20)), "the part", "%s", NSStringFromCGRect(part).UTF8String);
  UIImage *edited = chosen.info[UIImagePickerControllerEditedImage];
  NEAR([edited size].width, 20, 0, "width of the part");
  PIXEL(pixel(edited.CGImage, 5, 5), 0, 0, 255, 255, 6, "the part itself");
  [root dismissViewControllerAnimated:NO completion:nil];
}
