#import "Check.h"
#import <IntentsUI/IntentsUI.h>
#import <QuickLook/QuickLook.h>
#import <WebKit/WebKit.h>

static UIViewController *root(void) { return UIApplication.sharedApplication.delegate.window.rootViewController; }
static id viewIn(UIView *view, BOOL (^is)(UIView *)) {
  if (is(view)) return view;
  for (UIView *v in view.subviews) {
    id found = viewIn(v, is);
    if (found) return found;
  }
  return nil;
}
static void present(UIViewController *vc) {
  __block BOOL there = NO;
  [root() presentViewController:vc animated:NO completion:^{ there = YES; }];
  waits(^{ return there; });
}
static void dismiss(void) {
  __block BOOL gone = NO;
  [root() dismissViewControllerAnimated:NO completion:^{ gone = YES; }];
  waits(^{ return gone; });
}

// ---- Voice shortcuts ----
@interface Listener : NSObject <INUIAddVoiceShortcutButtonDelegate, INUIAddVoiceShortcutViewControllerDelegate, INUIEditVoiceShortcutViewControllerDelegate>
@property INVoiceShortcut *made, *changed;
@property NSUUID *removed;
@property UIViewController *shown;
@property int cancelled;
@end
@implementation Listener
- (void)presentAddVoiceShortcutViewController:(INUIAddVoiceShortcutViewController *)vc forAddVoiceShortcutButton:(INUIAddVoiceShortcutButton *)b { vc.delegate = self, self.shown = vc; }
- (void)presentEditVoiceShortcutViewController:(INUIEditVoiceShortcutViewController *)vc forAddVoiceShortcutButton:(INUIAddVoiceShortcutButton *)b { vc.delegate = self, self.shown = vc; }
- (void)addVoiceShortcutViewController:(INUIAddVoiceShortcutViewController *)c didFinishWithVoiceShortcut:(INVoiceShortcut *)v error:(NSError *)e { self.made = v; }
- (void)addVoiceShortcutViewControllerDidCancel:(INUIAddVoiceShortcutViewController *)c { self.cancelled++; }
- (void)editVoiceShortcutViewController:(INUIEditVoiceShortcutViewController *)c didUpdateVoiceShortcut:(INVoiceShortcut *)v error:(NSError *)e { self.changed = v; }
- (void)editVoiceShortcutViewController:(INUIEditVoiceShortcutViewController *)c didDeleteVoiceShortcutWithIdentifier:(NSUUID *)i { self.removed = i; }
- (void)editVoiceShortcutViewControllerDidCancel:(INUIEditVoiceShortcutViewController *)c { self.cancelled++; }
@end
static NSArray<INVoiceShortcut *> *shortcuts(void) {
  __block NSArray *found;
  [INVoiceShortcutCenter.sharedCenter getAllVoiceShortcutsWithCompletion:^(NSArray *all, NSError *e) { found = all; }];
  waits(^{ return (BOOL)(found != nil); });
  return found;
}
void checkShortcuts(void) {
  Listener *l = [Listener new];
  NSUserActivity *activity = [[NSUserActivity alloc] initWithActivityType:@"dev.apksim.checkservices.order"];
  activity.title = @"Order Coffee";
  activity.userInfo = @{@"cups" : @2};
  activity.suggestedInvocationPhrase = @"Coffee time";
  INUIAddVoiceShortcutButton *button = [[INUIAddVoiceShortcutButton alloc] initWithStyle:INUIAddVoiceShortcutButtonStyleBlackOutline];
  button.shortcut = [[INShortcut alloc] initWithUserActivity:activity];
  button.delegate = l;
  SAME([button titleForState:UIControlStateNormal], @"Add to Siri");
  [button sendActionsForControlEvents:UIControlEventTouchUpInside];
  NEED([l.shown isKindOfClass:[INUIAddVoiceShortcutViewController class]]);
  present(l.shown);
  UITextField *field = viewIn(l.shown.view, ^BOOL(UIView *v) { return [v isKindOfClass:[UITextField class]]; });
  SAME(field.text, @"Coffee time");
  field.text = @"More coffee";
  PLEASE(@"tap-text Add to Siri");
  CHECK(waits(^{ return (BOOL)(l.made != nil); }));
  dismiss();
  NEED(shortcuts().count == 1);
  INVoiceShortcut *kept = shortcuts().firstObject;
  SAME(kept.identifier, l.made.identifier);
  SAME(kept.invocationPhrase, @"More coffee");
  SAME(kept.shortcut.userActivity.title, @"Order Coffee");
  SAME(kept.shortcut.userActivity.userInfo[@"cups"], @2);
  button.shortcut = button.shortcut;
  SAME([button titleForState:UIControlStateNormal], @"Added to Siri");
  [button sendActionsForControlEvents:UIControlEventTouchUpInside];
  NEED([l.shown isKindOfClass:[INUIEditVoiceShortcutViewController class]]);
  present(l.shown);
  field = viewIn(l.shown.view, ^BOOL(UIView *v) { return [v isKindOfClass:[UITextField class]]; });
  field.text = @"Less coffee";
  PLEASE(@"tap-text Done");
  CHECK(waits(^{ return (BOOL)(l.changed != nil); }));
  SAME(shortcuts().firstObject.invocationPhrase, @"Less coffee");
  PLEASE(@"tap-text Cancel");
  CHECK(waits(^{ return (BOOL)(l.cancelled == 1); }));
  PLEASE(@"tap-text Delete Shortcut");
  CHECK(waits(^{ return (BOOL)(l.removed != nil); }));
  SAME(l.removed, kept.identifier);
  l.changed = nil;
  PLEASE(@"tap-text Done");  // of a sheet that the app has not taken away yet
  PLEASE(@"tap-text Cancel");
  CHECK(waits(^{ return (BOOL)(l.cancelled == 2); }) && !l.changed);
  dismiss();
  CHECK(shortcuts().count == 0);
  __block NSError *error;
  [INVoiceShortcutCenter.sharedCenter getVoiceShortcutWithIdentifier:kept.identifier completion:^(INVoiceShortcut *v, NSError *e) { error = e; }];
  CHECK(waits(^{ return (BOOL)(error != nil); }));
  NSKeyedArchiver *odd = [[NSKeyedArchiver alloc] initRequiringSecureCoding:YES];
  [odd encodeObject:@{@"says" : @7, @"id" : @8, @"shortcut" : @{@"activity" : @9}} forKey:@"plist"];
  CHECK([[INVoiceShortcut alloc] initWithCoder:[[NSKeyedUnarchiver alloc] initForReadingFromData:odd.encodedData error:NULL]].invocationPhrase.length == 0);
  INParameter *p = [INParameter parameterForClass:[INSendMessageIntent class] keyPath:@"recipients"], *q = [p copy];
  CHECK([p isEqualToParameter:q]);
  [q setIndex:1 forSubKeyPath:@"recipients"];
  CHECK(![p isEqualToParameter:q] && [q indexForSubKeyPath:@"recipients"] == 1 && [p indexForSubKeyPath:@"recipients"] == NSNotFound);
}

// ---- Preview extensions, whose classes are in the app ----
@interface NoteProvider : QLPreviewProvider <QLPreviewingController>
@end
@implementation NoteProvider
- (void)providePreviewForFileRequest:(QLFilePreviewRequest *)request completionHandler:(void (^)(QLPreviewReply *, NSError *))handler {
  NSString *how = [NSString stringWithContentsOfURL:request.fileURL encoding:NSUTF8StringEncoding error:NULL];
  QLPreviewReply *reply;
  if ([how isEqual:@"draw"])
    reply = [[QLPreviewReply alloc] initWithContextSize:CGSizeMake(40, 20) isBitmap:YES drawingBlock:^BOOL(CGContextRef c, QLPreviewReply *r, NSError **e) {
      CGContextSetRGBFillColor(c, 1, 0, 0, 1);
      CGContextFillRect(c, CGRectMake(0, 0, 40, 20));
      r.title = @"Drawn";
      return YES;
    }];
  else if ([how isEqual:@"text"])
    reply = [[QLPreviewReply alloc] initWithDataOfContentType:UTTypePlainText contentSize:CGSizeMake(100, 100) dataCreationBlock:^NSData *(QLPreviewReply *r, NSError **e) {
      return [@"made of a note" dataUsingEncoding:NSUTF8StringEncoding];
    }];
  else if ([how isEqual:@"html"])
    reply = [[QLPreviewReply alloc] initWithDataOfContentType:UTTypeHTML contentSize:CGSizeMake(100, 100) dataCreationBlock:^NSData *(QLPreviewReply *r, NSError **e) {
      r.attachments = @{@"dot" : [[QLPreviewReplyAttachment alloc] initWithData:[@"GIF89a" dataUsingEncoding:NSUTF8StringEncoding] contentType:UTTypeGIF]};
      return [@"<p>Hello</p><img src='cid:dot'>" dataUsingEncoding:NSUTF8StringEncoding];
    }];
  handler(reply, reply ? nil : [NSError errorWithDomain:@"note" code:1 userInfo:nil]);
}
@end
@interface PageController : UIViewController <QLPreviewingController>
@end
@implementation PageController
- (void)preparePreviewOfFileAtURL:(NSURL *)url completionHandler:(void (^)(NSError *))handler {
  UILabel *label = [[UILabel alloc] initWithFrame:CGRectMake(20, 20, 200, 40)];
  label.text = [@"Page " stringByAppendingString:[NSString stringWithContentsOfURL:url encoding:NSUTF8StringEncoding error:NULL]];
  [self.view addSubview:label];
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_MSEC * 20), dispatch_get_main_queue(), ^{ handler(nil); });
}
@end
@interface Files : NSObject <QLPreviewControllerDataSource>
@property NSArray<NSURL *> *all;
@end
@implementation Files
- (NSInteger)numberOfPreviewItemsInPreviewController:(QLPreviewController *)c { return self.all.count; }
- (id<QLPreviewItem>)previewController:(QLPreviewController *)c previewItemAtIndex:(NSInteger)i { return self.all[i]; }
@end
static NSURL *file(NSString *name, NSString *content) {
  NSURL *url = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:name];
  [content writeToURL:url atomically:YES encoding:NSUTF8StringEncoding error:NULL];
  return url;
}
void checkPreviews(void) {
  Files *files = [Files new];
  files.all = @[ file(@"a.apxnote", @"draw"), file(@"b.apxnote", @"text"), file(@"c.apxpage", @"one"), file(@"d.apxnote", @"no"), file(@"e.apxnote", @"html") ];
  CHECK([QLPreviewController canPreviewItem:files.all[0]]);
  CHECK(![QLPreviewController canPreviewItem:file(@"f.apxother", @"")]);
  QLPreviewController *vc = [QLPreviewController new];
  vc.dataSource = files;
  present(vc);
  __block UIImageView *image;
  CHECK(waits(^{
    image = viewIn(vc.view, ^BOOL(UIView *v) { return [v isKindOfClass:[UIImageView class]] && CGSizeEqualToSize(((UIImageView *)v).image.size, CGSizeMake(40, 20)); });
    return (BOOL)(image != nil);
  }));
  vc.currentPreviewItemIndex = 1;
  CHECK(waits(^{ return (BOOL)(viewIn(vc.view, ^BOOL(UIView *v) { return [v isKindOfClass:[UITextView class]] && [((UITextView *)v).text isEqual:@"made of a note"]; }) != nil); }));
  vc.currentPreviewItemIndex = 2;
  BOOL (^page)(UIView *) = ^BOOL(UIView *v) { return [v isKindOfClass:[UILabel class]] && [((UILabel *)v).text isEqual:@"Page one"]; };
  CHECK(waits(^{ return (BOOL)(viewIn(vc.view, page) != nil); }));
  vc.currentPreviewItemIndex = 3;  // the extension fails: the text of the file itself
  CHECK(waits(^{ return (BOOL)(viewIn(vc.view, ^BOOL(UIView *v) { return [v isKindOfClass:[UITextView class]] && [((UITextView *)v).text isEqual:@"no"]; }) != nil); }));
  SAME(viewIn(vc.view, page), nil);
  vc.currentPreviewItemIndex = 4;
  CHECK(waits(^{ return (BOOL)(viewIn(vc.view, ^BOOL(UIView *v) { return [v isKindOfClass:[WKWebView class]]; }) != nil); }));
  dismiss();
}
