// Constants that an app names without having the thing: a missing one is no crash at the first set it is put into.
#import "Check.h"
#import <AVFoundation/AVFoundation.h>
#import <Contacts/Contacts.h>
#import <CoreTelephony/CoreTelephony.h>
#import <GameController/GameController.h>
#import <MapKit/MapKit.h>
#import <MessageUI/MessageUI.h>
#import <MobileCoreServices/MobileCoreServices.h>
#import <Photos/Photos.h>
#import <SafariServices/SafariServices.h>
#import <StoreKit/StoreKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <WebKit/WebKit.h>

// Nothing defines these (LDFLAGS lets them pass), so the loader answers for them: as for a name of a later iOS.
extern AVCaptureDeviceType const AVCaptureDeviceTypeOfTomorrow;
extern NSString *const CNLabelOfTomorrow;
extern UTType *const UTTypeOfTomorrow;
extern NSString *const CPSceneRoleOfTomorrow;  // nothing in its spelling says that it is one
extern void *CPFunctionOfTomorrow(int), *CPCallbackOfTomorrow(int);
extern CFDictionaryRef UTTypeCopyDeclaration(CFStringRef type);
@interface SceneOfTomorrowView : UIView
@property(nonatomic) BOOL allowsCameraControl;
@end
@interface SceneOfTomorrow : NSObject
@property(nonatomic, readonly) UIColor *backgroundColor;
@end
@interface OwnScene : SceneOfTomorrow
@end
@implementation OwnScene
@end
@interface TomorrowViewController : UIViewController
@end
@interface OwnTomorrowView : SceneOfTomorrowView
@property(nonatomic) int mark;
@end
@implementation OwnTomorrowView
@end

void check_constants(void) {
  NSArray *cameras = @[
    AVCaptureDeviceTypeBuiltInTripleCamera, AVCaptureDeviceTypeBuiltInDualWideCamera,
    AVCaptureDeviceTypeBuiltInLiDARDepthCamera, AVCaptureDeviceTypeExternal, AVCaptureDeviceTypeContinuityCamera
  ];
  SAME(cameras.firstObject, @"AVCaptureDeviceTypeBuiltInTripleCamera");
  INT([NSSet setWithArray:cameras].count, 5);
  NSSet *codes = [NSSet setWithObjects:AVMetadataObjectTypeITF14Code, AVMetadataObjectTypeInterleaved2of5Code,
                                       AVMetadataObjectTypeCode39Mod43Code, AVMetadataObjectTypeCodabarCode,
                                       AVMetadataObjectTypeMicroQRCode, AVMetadataObjectTypeGS1DataBarCode, nil];
  INT(codes.count, 6);
  CHECK([codes containsObject:@"org.gs1.ITF14"] && [codes containsObject:@"org.ansi.Interleaved2of5"]);
  SAME(AVCaptureSessionPreset352x288, @"AVCaptureSessionPreset352x288");
  SAME(AVCaptureSessionPresetInputPriority, @"AVCaptureSessionPresetInputPriority");
  SAME(AVAudioSessionPortCarAudio, @"CarAudio");
  SAME(AVFileTypeHEIC, @"public.heic");
  SAME((@{AVVideoCodecKey : AVVideoCodecTypeHEVC})[AVVideoCodecKey], @"hvc1");
  NEAR(AVCoreAnimationBeginTimeAtZero, 0, 1e-99);

  SAME(GCInputDirectionPad, @"Direction Pad");
  SAME(GCInputDirectionalDpad, GCInputDirectionPad);
  SAME(GCInputXboxPaddleOne, @"Paddle 1");
  CHECK(GCHapticsLocalityDefault.length && GCProductCategoryDualSense.length);

  NSDictionary *generations = @{
    CTRadioAccessTechnologyCDMAEVDORev0 : @3, CTRadioAccessTechnologyCDMAEVDORevA : @3,
    CTRadioAccessTechnologyCDMAEVDORevB : @3, CTRadioAccessTechnologyeHRPD : @3, CTRadioAccessTechnologyLTE : @4
  };
  INT(generations.count, 5);
  SAME(generations[@"CTRadioAccessTechnologyeHRPD"], @3);
  SAME(CTRadioAccessTechnologyDidChangeNotification, @"CTRadioAccessTechnologyDidChangeNotification");

  SAME(CNContactPhoneticFamilyNameKey, @"phoneticFamilyName");
  SAME([CNLabeledValue localizedStringForLabel:CNLabelContactRelationSister], @"sister");
  SAME(CNPostalAddressCityKey, @"city");
  CHECK([MKPointOfInterestCategoryCafe isEqual:@"MKPOICategoryCafe"] && MKLaunchOptionsCameraKey.length);
  CHECK(MFMessageComposeViewControllerAttachmentURL.length && PHLivePhotoInfoErrorKey.length);
  CHECK(SKStoreProductParameterCampaignToken.length && SFErrorDomain.length);
  CHECK([[WKWebsiteDataStore allWebsiteDataTypes] containsObject:WKWebsiteDataTypeIndexedDBDatabases]);

  for (UTType *type in @[
         UTTypeAliasFile, UTTypeMakefile, UTTypePerlScript, UTTypeRubyScript, UTTypePKCS12, UTTypeAppleScript, UTTypeEXE
       ])
    SAME([UTType typeWithIdentifier:type.identifier], type);
  SAME([UTType typeWithFilenameExtension:@"cpp"], UTTypeCPlusPlusSource);
  SAME([UTType typeWithFilenameExtension:@"cer"], UTTypeX509Certificate);
  CHECK([UTTypeCPlusPlusSource conformsToType:UTTypeSourceCode] && [UTTypeUSD conformsToType:UTType3DContent]);
  SAME((__bridge NSString *)kUTTypePKCS12, UTTypePKCS12.identifier);

  SAME(AVCaptureDeviceTypeOfTomorrow, @"AVCaptureDeviceTypeOfTomorrow");
  SAME(CNLabelOfTomorrow, @"CNLabelOfTomorrow");
  SAME(CPSceneRoleOfTomorrow, @"CPSceneRoleOfTomorrow");
  CHECK(CPFunctionOfTomorrow(1) == NULL);
  void *(*volatile callback)(int) = CPCallbackOfTomorrow;  // only its address is taken, as of a constant
  CHECK(callback && callback(1) == NULL);
  SAME((@[ UTTypeOfTomorrow, UTTypePNG ]).firstObject, UTTypeData);
  CHECK(UTTypeCopyDeclaration(kUTTypePNG) == NULL);  // a function stays one

  // An empty view stands in for a view, so that the rest of the screen is there.
  UIView *screen = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 100, 100)];
  SceneOfTomorrowView *scene = [SceneOfTomorrowView new];
  scene.allowsCameraControl = YES;
  scene.frame = screen.bounds;
  [screen addSubview:scene];
  OwnTomorrowView *own = [[OwnTomorrowView alloc] initWithFrame:CGRectMake(1, 2, 3, 4)];
  own.mark = 5;
  [scene addSubview:own];
  CHECK(screen.subviews.firstObject == scene && CGRectEqualToRect(own.frame, CGRectMake(1, 2, 3, 4)) && own.mark == 5);
  CHECK([TomorrowViewController new].view.subviews.count == 0);
  // A message that other classes know is no mistake of the app when it goes to the stand-in.
  CHECK(![SceneOfTomorrow new].backgroundColor && ![OwnScene new].backgroundColor);
}
