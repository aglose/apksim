// UIVideoEditorController: a frame of the movie, a slider for each end of the piece, and Save, which exports that piece.
#import <AVFoundation/AVFoundation.h>
#import "Photos_Private.h"

@interface UIVideoEditorController ()
- (void)_apxFailed:(NSError *)error;
- (void)_apxSaved:(NSString *)path;
- (void)_apxCancelled;
@end

@interface _ApxTrimmer : UIViewController
@end
@implementation _ApxTrimmer {
  AVURLAsset *_movie;
  AVAssetImageGenerator *_frames;
  AVAssetExportSession *_export;
  UIImageView *_frame;
  UISlider *_from, *_to;
  UILabel *_piece;
  double _whole, _most;
  BOOL _asking, _over, _again;
  double _shown;
}
static UIVideoEditorController *editorOf(_ApxTrimmer *t) { return (UIVideoEditorController *)t.navigationController; }
- (UISlider *)_apxSlider:(NSString *)name {
  UISlider *s = [UISlider new];
  s.accessibilityLabel = name, s.enabled = NO;
  [s addTarget:self action:@selector(_apxMoved:) forControlEvents:UIControlEventValueChanged];
  [self.view addSubview:s];
  return s;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.title = @"Trim Video";
  self.view.backgroundColor = UIColor.blackColor;
  self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Cancel" style:UIBarButtonItemStylePlain target:self action:@selector(_apxCancel)];
  self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Save" style:UIBarButtonItemStyleDone target:self action:@selector(_apxSave)];
  self.navigationItem.rightBarButtonItem.enabled = NO;
  _frame = [UIImageView new];
  _frame.contentMode = UIViewContentModeScaleAspectFit;
  [self.view addSubview:_frame];
  _from = [self _apxSlider:@"Start"], _to = [self _apxSlider:@"End"];
  _piece = [UILabel new];
  _piece.textColor = UIColor.whiteColor, _piece.textAlignment = NSTextAlignmentCenter, _piece.accessibilityIdentifier = @"piece";
  [self.view addSubview:_piece];
}
- (void)viewDidLayoutSubviews {
  [super viewDidLayoutSubviews];
  CGRect r = UIEdgeInsetsInsetRect(self.view.bounds, self.view.safeAreaInsets);
  double x = r.origin.x + 20, w = r.size.width - 40, end = CGRectGetMaxY(r) - 8;
  _to.frame = CGRectMake(x, end - 44, w, 44), _from.frame = CGRectMake(x, end - 88, w, 44), _piece.frame = CGRectMake(x, end - 116, w, 24);
  _frame.frame = CGRectMake(r.origin.x, r.origin.y, r.size.width, fmax(0, end - 124 - r.origin.y));
}
- (void)viewWillAppear:(BOOL)animated {
  [super viewWillAppear:animated];
  if (_movie) return;
  UIVideoEditorController *editor = editorOf(self);
  if (!editor.videoPath.length) return [editor _apxFailed:[NSError errorWithDomain:NSCocoaErrorDomain code:NSFileNoSuchFileError userInfo:nil]];
  _movie = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:editor.videoPath] options:nil];
  _most = editor.videoMaximumDuration;
  __weak _ApxTrimmer *weak = self;
  [_movie loadValuesAsynchronouslyForKeys:@[ @"duration", @"tracks" ] completionHandler:^{ dispatch_async(dispatch_get_main_queue(), ^{ [weak _apxLoaded]; }); }];
}
- (void)_apxLoaded {
  NSError *error = nil;
  BOOL there = [_movie statusOfValueForKey:@"tracks" error:&error] == AVKeyValueStatusLoaded;
  _whole = there ? CMTimeGetSeconds(_movie.duration) : 0;
  if (!(_whole > 0) || !isfinite(_whole) || ![UIVideoEditorController canEditVideoAtPath:_movie.URL.path])
    return [editorOf(self) _apxFailed:error ?: [NSError errorWithDomain:NSCocoaErrorDomain code:[NSFileManager.defaultManager fileExistsAtPath:_movie.URL.path] ? NSFileReadCorruptFileError : NSFileNoSuchFileError userInfo:@{NSFilePathErrorKey:_movie.URL.path}]];
  _from.maximumValue = _to.maximumValue = _whole;
  _from.value = 0, _to.value = fmin(_whole, _most);
  _from.enabled = _to.enabled = self.navigationItem.rightBarButtonItem.enabled = YES;
  _frames = [AVAssetImageGenerator assetImageGeneratorWithAsset:_movie];
  _frames.appliesPreferredTrackTransform = YES;
  [self _apxTell:0];
}
// The other end gives way, so that the piece is neither empty nor longer than allowed.
- (void)_apxMoved:(UISlider *)s {
  double least = fmin(0.1, _whole / 2);
  if (s == _from) {
    _from.value = fmin(_from.value, _whole - least);
    _to.value = fmin(fmax(_to.value, _from.value + least), _from.value + _most);
  } else {
    _to.value = fmax(_to.value, least);
    _from.value = fmax(fmin(_from.value, _to.value - least), _to.value - _most);
  }
  [self _apxTell:s.value];
}
- (void)_apxTell:(double)seconds {
  _piece.text = [NSString stringWithFormat:@"%.1f – %.1f s of %.1f", _from.value, _to.value, _whole];
  _shown = seconds;
  if (_asking) { _again = YES; return; }  // one frame at a time: the last place counts
  _asking = YES;
  __weak _ApxTrimmer *weak = self;
  [_frames generateCGImagesAsynchronouslyForTimes:@[ [NSValue valueWithCMTime:CMTimeMakeWithSeconds(seconds, 600)] ]
                                completionHandler:^(CMTime asked, CGImageRef image, CMTime actual, AVAssetImageGeneratorResult result, NSError *error) {
    UIImage *frame = image ? [UIImage imageWithCGImage:image] : nil;
    dispatch_async(dispatch_get_main_queue(), ^{ [weak _apxFrame:frame]; });
  }];
}
- (void)_apxFrame:(UIImage *)frame {
  if (frame) _frame.image = frame;
  _asking = NO;
  if (_again) _again = NO, [self _apxTell:_shown];
}
- (void)_apxCancel {
  if (_over) return;
  _over = YES;
  [_export cancelExport];
  [editorOf(self) _apxCancelled];
}
- (void)_apxSave {
  if (_export || _over) return;
  static NSString *presets[6];
  presets[UIImagePickerControllerQualityTypeHigh] = AVAssetExportPresetHighestQuality, presets[UIImagePickerControllerQualityTypeMedium] = AVAssetExportPresetMediumQuality;
  presets[UIImagePickerControllerQualityTypeLow] = AVAssetExportPresetLowQuality, presets[UIImagePickerControllerQualityType640x480] = AVAssetExportPreset640x480;
  presets[UIImagePickerControllerQualityTypeIFrame1280x720] = AVAssetExportPreset1280x720, presets[UIImagePickerControllerQualityTypeIFrame960x540] = AVAssetExportPreset960x540;
  NSUInteger quality = (NSUInteger)editorOf(self).videoQuality;
  _export = [[AVAssetExportSession alloc] initWithAsset:_movie presetName:presets[quality < 6 ? quality : UIImagePickerControllerQualityTypeLow]];
  NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"trim.%@.MOV", NSUUID.UUID.UUIDString]];
  _export.outputURL = [NSURL fileURLWithPath:path], _export.outputFileType = AVFileTypeQuickTimeMovie;
  _export.timeRange = CMTimeRangeFromTimeToTime(CMTimeMakeWithSeconds(_from.value, 600), CMTimeMakeWithSeconds(_to.value, 600));
  _from.enabled = _to.enabled = self.navigationItem.rightBarButtonItem.enabled = NO;
  _piece.text = @"Saving";
  AVAssetExportSession *export = _export;
  UIVideoEditorController *editor = editorOf(self);
  [export exportAsynchronouslyWithCompletionHandler:^{
    dispatch_async(dispatch_get_main_queue(), ^{
      if (self->_over) return;
      if (export.status == AVAssetExportSessionStatusCompleted) return self->_over = YES, [editor _apxSaved:path];
      self->_export = nil;
      self->_from.enabled = self->_to.enabled = self.navigationItem.rightBarButtonItem.enabled = YES;
      [self _apxTell:self->_from.value];
      [editor _apxFailed:export.error ?: [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteUnknownError userInfo:nil]];
    });
  }];
}
@end

@implementation UIVideoEditorController
@dynamic delegate;
+ (BOOL)canEditVideoAtPath:(NSString *)path {
  if (!path.length || ![NSFileManager.defaultManager isReadableFileAtPath:path]) return NO;
  AVURLAsset *movie = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:path] options:nil];
  return [movie tracksWithMediaType:AVMediaTypeVideo].count && [[AVAssetExportSession exportPresetsCompatibleWithAsset:movie] containsObject:AVAssetExportPresetLowQuality];
}
- (instancetype)initWithNibName:(NSString *)name bundle:(NSBundle *)bundle {
  if ((self = [super initWithNibName:nil bundle:nil])) {
    _videoPath = @"", _videoMaximumDuration = 600, _videoQuality = UIImagePickerControllerQualityTypeLow;
    self.viewControllers = @[ [_ApxTrimmer new] ];
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
  }
  return self;
}
- (instancetype)init { return [self initWithNibName:nil bundle:nil]; }
- (void)setVideoMaximumDuration:(NSTimeInterval)seconds { _videoMaximumDuration = seconds > 0 && seconds < 600 ? seconds : 600; }
- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  if (!self.delegate) [self dismissViewControllerAnimated:NO completion:nil];
}
- (void)_apxFailed:(NSError *)error {
  dispatch_async(dispatch_get_main_queue(), ^{
    id<UIVideoEditorControllerDelegate> d = self.delegate;
    if ([d respondsToSelector:@selector(videoEditorController:didFailWithError:)]) [d videoEditorController:self didFailWithError:error];
  });
}
- (void)_apxSaved:(NSString *)path {
  id<UIVideoEditorControllerDelegate> d = self.delegate;
  if ([d respondsToSelector:@selector(videoEditorController:didSaveEditedVideoToPath:)]) [d videoEditorController:self didSaveEditedVideoToPath:path];
}
- (void)_apxCancelled {
  id<UIVideoEditorControllerDelegate> d = self.delegate;
  if ([d respondsToSelector:@selector(videoEditorControllerDidCancel:)]) [d videoEditorControllerDidCancel:self];
}
@end
