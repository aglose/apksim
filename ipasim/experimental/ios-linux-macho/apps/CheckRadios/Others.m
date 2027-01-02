// What is never there on this phone, and says so.
#import <AdServices/AdServices.h>
#import <DeviceCheck/DeviceCheck.h>
#import <ExternalAccessory/ExternalAccessory.h>
#import <LocalAuthentication/LocalAuthentication.h>
#import <MessageUI/MessageUI.h>
#import <ReplayKit/ReplayKit.h>
#import <SafariServices/SafariServices.h>
#import <Security/Security.h>
#import <Social/Social.h>
#import "Radios.h"
void pads(void);
void tags(void);
void nearby(UIWindow *window);

@interface Share : SLComposeServiceViewController
@end
@implementation Share {
  SLComposeSheetConfigurationItem *_to;
}
- (BOOL)isContentValid {
  self.charactersRemaining = @(10 - (NSInteger)self.contentText.length);
  return self.contentText.length > 0;
}
- (NSArray *)configurationItems {
  _to = [SLComposeSheetConfigurationItem new];
  _to.title = @"Album";
  _to.value = @"Cats";
  __weak SLComposeSheetConfigurationItem *weak = _to;
  _to.tapHandler = ^{ weak.value = @"Dogs"; };
  return @[ _to ];
}
- (void)didSelectPost {
  say(@"post %@", self.contentText);
  [self dismissViewControllerAnimated:NO completion:nil];
}
@end

@interface Seen : NSObject <RPBroadcastActivityViewControllerDelegate>
@end
@implementation Seen
- (void)observeValueForKeyPath:(NSString *)path ofObject:(id)o change:(NSDictionary *)change context:(void *)c { say(@"right is %ld", (long)((LARight *)o).state); }
- (void)broadcastActivityViewController:(RPBroadcastActivityViewController *)vc didFinishWithBroadcastController:(RPBroadcastController *)b error:(NSError *)e {
  say(@"broadcast %@", why(e));
  [vc dismissViewControllerAnimated:NO completion:nil];
}
@end

void others(UIWindow *window) {
  static id keep;
  static Seen *seen;
  seen = [Seen new];
  UIViewController *root = window.rootViewController;
  pads();
  tags();
  nearby(window);
  on(@"record", ^(NSString *a) {
    RPScreenRecorder *r = RPScreenRecorder.sharedRecorder;
    say(@"recorder %d %d", r.available, r.recording);
    [r startRecordingWithHandler:^(NSError *e) { say(@"start %d", e.code == RPRecordingErrorFailedToStart); }];
    [r stopRecordingWithHandler:^(RPPreviewViewController *p, NSError *e) { say(@"stop %d %d", p != nil, e.code == RPRecordingErrorAttemptToStopNonRecording); }];
    [RPBroadcastActivityViewController loadBroadcastActivityViewControllerWithHandler:^(RPBroadcastActivityViewController *vc, NSError *e) {
      vc.delegate = seen;
      [root presentViewController:vc animated:NO completion:nil];
    }];
  });
  on(@"picker", ^(NSString *a) {
    RPSystemBroadcastPickerView *v = [[RPSystemBroadcastPickerView alloc] initWithFrame:CGRectMake(40, 200, 60, 60)];
    [root.view addSubview:v];
  });
  on(@"mail", ^(NSString *a) {
    __block int no = 0;
    MFMessageComposeViewController *m = [MFMessageComposeViewController new];
    [m disableUserAttachments];
    [m setUPIVerificationCodeSendCompletion:^(BOOL sent) { no += !sent; }];
    [[MFMailComposeViewController new] insertCollaborationItemProvider:[NSItemProvider new] completionHandler:^(BOOL done) { no += !done; }];
    say(@"mail %d %d", no, [m insertCollaborationItemProvider:[NSItemProvider new]]);
  });
  on(@"accessory", ^(NSString *a) {
    EAAccessoryManager *m = EAAccessoryManager.sharedAccessoryManager;
    say(@"accessories %lu", (unsigned long)m.connectedAccessories.count);
    [m showBluetoothAccessoryPickerWithNameFilter:nil completion:^(NSError *e) { say(@"accessory %@", why(e)); }];
  });
  on(@"apple", ^(NSString *a) {
    NSError *e = nil;
    say(@"token %@ %d", [AAAttribution attributionTokenWithError:&e], e.code == AAAttributionErrorCodePlatformNotSupported);
    [DCDevice.currentDevice generateTokenWithCompletionHandler:^(NSData *d, NSError *e) { say(@"device %d %@", DCDevice.currentDevice.supported, why(e)); }];
    [DCAppAttestService.sharedService generateKeyWithCompletionHandler:^(NSString *k, NSError *e) { say(@"attest %@", why(e)); }];
  });
  on(@"share", ^(NSString *a) {
    Share *s = [Share new];
    s.placeholder = @"Say something";
    [root presentViewController:s animated:NO completion:nil];
  });
  on(@"social", ^(NSString *a) {
    SLRequest *r = [SLRequest requestForServiceType:SLServiceTypeTwitter requestMethod:SLRequestMethodGET URL:[NSURL URLWithString:@"https://example.com/a"] parameters:@{@"q" : @"a b"}];
    say(@"social %d %@", [SLComposeViewController isAvailableForServiceType:SLServiceTypeFacebook], r.preparedURLRequest.URL);
    r = [SLRequest requestForServiceType:SLServiceTypeTwitter requestMethod:SLRequestMethodPOST URL:[NSURL URLWithString:@"https://example.com/"] parameters:@{@"q" : @"a+b"}];
    say(@"form %@", text(r.preparedURLRequest.HTTPBody));
    [r addMultipartData:[@"pic" dataUsingEncoding:4] withName:@"m" type:@"image/png" filename:@"p\".png"];
    say(@"parts %d", [text(r.preparedURLRequest.HTTPBody) containsString:@"name=\"m\"; filename=\"p_.png\"\r\nContent-Type: image/png\r\n\r\npic\r\n"]);
    SLComposeViewController *vc = [SLComposeViewController composeViewControllerForServiceType:SLServiceTypeTwitter];
    vc.completionHandler = ^(SLComposeViewControllerResult r) { say(@"composed %d", r == SLComposeViewControllerResultCancelled); };
    [root presentViewController:vc animated:NO completion:nil];
  });
  on(@"safari", ^(NSString *a) {
    NSError *e = nil;
    NSURL *u = [NSURL URLWithString:@"https://example.com"], *f = [NSURL URLWithString:@"ftp://example.com"];
    say(@"list %d %d %@", [SSReadingList.defaultReadingList addReadingListItemWithURL:u title:nil previewText:nil error:NULL],
        [SSReadingList.defaultReadingList addReadingListItemWithURL:f title:nil previewText:nil error:&e], e.domain);
    [[SFSafariViewController prewarmConnectionsToURLs:@[ u ]] invalidate];
    [SFContentBlockerManager getStateOfContentBlockerWithIdentifier:@"x" completionHandler:^(SFContentBlockerState *s, NSError *e) { say(@"blocker %@ %@", s, why(e)); }];
    [SFSafariViewControllerDataStore.defaultDataStore clearWebsiteDataWithCompletionHandler:^{ say(@"cleared"); }];
    keep = [[SFAuthenticationSession alloc] initWithURL:u callbackURLScheme:@"check" completionHandler:^(NSURL *to, NSError *e) { say(@"signed in %@ %@", to, why(e)); }];
    say(@"session %d", [(SFAuthenticationSession *)keep start]);
  });
  on(@"right", ^(NSString *a) {
    LARight *r = [[LARight alloc] initWithRequirement:LAAuthenticationRequirement.biometryRequirement];
    [r checkCanAuthorizeWithCompletion:^(NSError *e) { say(@"can %@", why(e)); }];
    [LARightStore.sharedStore saveRight:r identifier:@"safe" secret:[@"1234" dataUsingEncoding:4] completion:^(LAPersistedRight *p, NSError *e) {
      say(@"saved %@", why(e));
      [p.secret loadDataWithCompletion:^(NSData *d, NSError *e) { say(@"locked %@ %d", d, e != nil); }];
    }];
  });
  on(@"open", ^(NSString *a) {
    LADomainState *d = [LAContext new].domainState;
    say(@"domain %d %d", d.biometry.stateHash.length > 0, [d.stateHash isEqual:d.biometry.stateHash] && !d.companion.stateHash);
    [LARightStore.sharedStore rightForIdentifier:@"safe" completion:^(LAPersistedRight *p, NSError *e) {
      if (!p) return say(@"no right %d", e != nil);
      keep = p;
      [p addObserver:seen forKeyPath:@"state" options:0 context:NULL];
      [p authorizeWithLocalizedReason:@"Open the safe" completion:^(NSError *e) {
        say(@"authorized %@", why(e));
        [p.secret loadDataWithCompletion:^(NSData *d, NSError *e) { say(@"secret %@", text(d)); }];
        NSData *m = [@"m" dataUsingEncoding:4];
        SecKeyAlgorithm how = kSecKeyAlgorithmECDSASignatureMessageX962SHA256;
        [p.key signData:m secKeyAlgorithm:how completion:^(NSData *s, NSError *e) {
          [p.key.publicKey verifyData:m signature:s ?: m secKeyAlgorithm:how completion:^(NSError *e) {
            say(@"signature %@", why(e));
            [p removeObserver:seen forKeyPath:@"state"];
            [p deauthorizeWithCompletion:^{ say(@"closed %ld", (long)p.state); }];
          }];
        }];
      }];
    }];
  });
  on(@"forget", ^(NSString *a) {
    [LARightStore.sharedStore removeAllRightsWithCompletion:^(NSError *e) {
      [LARightStore.sharedStore rightForIdentifier:@"safe" completion:^(LAPersistedRight *p, NSError *e) {
        LARight *none = nil;
        [LARightStore.sharedStore saveRight:none identifier:@"safe" completion:^(LAPersistedRight *saved, NSError *refused) {
          [LARightStore.sharedStore removeRight:(id)none completion:^(NSError *gone) { say(@"forgotten %d", !p && e && !saved && refused && gone); }];
        }];
      }];
    }];
  });
}
