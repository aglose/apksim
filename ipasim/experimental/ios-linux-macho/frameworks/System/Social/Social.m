// The phone has no account of a social network, so nothing can be composed for one. Requests are sent without an
// account, and the base class of share extensions shows its sheet.
#import <Social/Social.h>
#import "ApxSystem_Private.h"

NSString *const SLServiceTypeFacebook = @"com.apple.social.facebook", *const SLServiceTypeTwitter = @"com.apple.social.twitter",
                *const SLServiceTypeSinaWeibo = @"com.apple.social.sinaweibo",
                *const SLServiceTypeTencentWeibo = @"com.apple.social.tencentweibo",
                *const SLServiceTypeLinkedIn = @"com.apple.social.linkedin";

@implementation SLComposeViewController {
  BOOL _shown;
}
+ (BOOL)isAvailableForServiceType:(NSString *)type { return NO; }
+ (SLComposeViewController *)composeViewControllerForServiceType:(NSString *)type {
  if (![@[ SLServiceTypeFacebook, SLServiceTypeTwitter, SLServiceTypeSinaWeibo, SLServiceTypeTencentWeibo, SLServiceTypeLinkedIn ] containsObject:type ?: @""])
    [NSException raise:NSInvalidArgumentException format:@"%@ is not a service type", type];
  SLComposeViewController *vc = [self new];
  vc->_serviceType = [type copy];
  return vc;
}
- (BOOL)setInitialText:(NSString *)text { return !_shown; }
- (BOOL)addImage:(UIImage *)image { return !_shown; }
- (BOOL)addURL:(NSURL *)url { return !_shown; }
- (BOOL)removeAllImages { return !_shown; }
- (BOOL)removeAllURLs { return !_shown; }
- (void)viewDidLoad {
  [super viewDidLoad];
  _shown = YES;
  __weak SLComposeViewController *weak = self;
  ApxPlaceholder(self, @"", @"Cancel", nil, @"There is no account for this service.", ^{
    SLComposeViewController *vc = weak;
    if (vc.completionHandler) vc.completionHandler(SLComposeViewControllerResultCancelled);
    ApxDismiss(vc);
  });
}
@end

@interface SLComposeSheetConfigurationItem () {
 @package
  void (^_changed)(void);
}
@end
@implementation SLComposeSheetConfigurationItem
- (instancetype)init { return [super init]; }
- (void)setTitle:(NSString *)title {
  _title = [title copy];
  if (_changed) _changed();
}
- (void)setValue:(NSString *)value {
  _value = [value copy];
  if (_changed) _changed();
}
- (void)setValuePending:(BOOL)pending {
  _valuePending = pending;
  if (_changed) _changed();
}
@end
@interface SLComposeServiceViewController () <UITextViewDelegate>
@end
@implementation SLComposeServiceViewController {
  UINavigationItem *_item;
  UILabel *_hint, *_count;
  UIStackView *_rows;
  NSArray<SLComposeSheetConfigurationItem *> *_items;
  UIViewController *_pushed;
}
- (void)loadView {
  UIView *root = [[UIView alloc] initWithFrame:UIScreen.mainScreen.bounds], *body = [UIView new];
  self.view = root;
  __weak SLComposeServiceViewController *weak = self;
  _item = ApxPlaceholder(self, self.title ?: ApxAppName(), @"Cancel", body, nil, ^{ [weak cancel]; });
  _item.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Post" style:UIBarButtonItemStyleDone target:self action:@selector(_apxPost)];
  _textView = [[UITextView alloc] initWithFrame:CGRectZero];
  _textView.font = [UIFont systemFontOfSize:17];
  _textView.delegate = self;
  NSExtensionItem *first = self.extensionContext.inputItems.firstObject;
  if ([first isKindOfClass:[NSExtensionItem class]]) _textView.text = first.attributedContentText.string;
  _hint = [UILabel new];
  _hint.textColor = UIColor.placeholderTextColor;
  _hint.text = _placeholder;
  _count = [UILabel new];
  _count.textColor = UIColor.secondaryLabelColor;
  _rows = [UIStackView new];
  _rows.axis = UILayoutConstraintAxisVertical;
  UIView *preview = [self loadPreviewView];
  UIStackView *line = [[UIStackView alloc] initWithArrangedSubviews:preview ? @[ _textView, preview ] : @[ _textView ]];
  UIStackView *all = [[UIStackView alloc] initWithArrangedSubviews:@[ line, _count, _rows ]];
  all.axis = UILayoutConstraintAxisVertical;
  all.translatesAutoresizingMaskIntoConstraints = _hint.translatesAutoresizingMaskIntoConstraints = NO;
  [body addSubview:all];
  [body addSubview:_hint];
  [NSLayoutConstraint activateConstraints:@[
    [all.leadingAnchor constraintEqualToAnchor:body.leadingAnchor constant:12],
    [all.trailingAnchor constraintEqualToAnchor:body.trailingAnchor constant:-12],
    [all.topAnchor constraintEqualToAnchor:body.topAnchor constant:8],
    [line.heightAnchor constraintEqualToConstant:160],
    [_hint.leadingAnchor constraintEqualToAnchor:_textView.leadingAnchor constant:5],
    [_hint.topAnchor constraintEqualToAnchor:_textView.topAnchor constant:8],
  ]];
}
- (void)viewDidLoad {
  [super viewDidLoad];
  [self setCharactersRemaining:_charactersRemaining];
  [self reloadConfigurationItems];
  [self validateContent];
}
- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  [self presentationAnimationDidFinish];
}
- (NSString *)contentText { return _textView.text ?: @""; }
- (void)setPlaceholder:(NSString *)text {
  _placeholder = [text copy];
  _hint.text = _placeholder;
}
- (void)setCharactersRemaining:(NSNumber *)count {
  _charactersRemaining = count;
  _count.text = count.stringValue;
  _count.hidden = !count;
}
- (void)textViewDidChange:(UITextView *)view { [self validateContent]; }
- (BOOL)isContentValid { return YES; }
- (void)validateContent {
  _item.rightBarButtonItem.enabled = [self isContentValid];
  _hint.hidden = self.contentText.length > 0;
}
- (UIView *)loadPreviewView { return nil; }
- (NSArray *)configurationItems { return @[]; }
- (void)reloadConfigurationItems {
  if (!self.isViewLoaded) return;
  for (UIView *v in _rows.arrangedSubviews) [v removeFromSuperview];
  for (SLComposeSheetConfigurationItem *i in _items) i->_changed = nil;
  _items = [self configurationItems];
  __weak SLComposeServiceViewController *weak = self;
  [_items enumerateObjectsUsingBlock:^(SLComposeSheetConfigurationItem *i, NSUInteger n, BOOL *stop) {
    UIButton *row = [UIButton buttonWithType:UIButtonTypeSystem];
    __weak SLComposeSheetConfigurationItem *of = i;
    __weak UIButton *to = row;
    i->_changed = ^{
      [to setTitle:of.valuePending ? [NSString stringWithFormat:@"%@: …", of.title] : of.value.length ? [NSString stringWithFormat:@"%@: %@", of.title, of.value] : of.title
          forState:UIControlStateNormal];
    };
    i->_changed();
    row.tag = n;
    [row addTarget:weak action:@selector(_apxRow:) forControlEvents:UIControlEventTouchUpInside];
    [self->_rows addArrangedSubview:row];
  }];
}
- (void)_apxRow:(UIButton *)row {
  SLComposeSheetConfigurationItem *i = row.tag < (NSInteger)_items.count ? _items[row.tag] : nil;
  if (i.tapHandler) i.tapHandler();
}
- (void)pushConfigurationViewController:(UIViewController *)vc {
  if (_pushed || !vc) return;  // one at a time
  _pushed = vc;
  [self presentViewController:vc animated:YES completion:nil];
}
- (void)popConfigurationViewController {
  [_pushed dismissViewControllerAnimated:YES completion:nil];
  _pushed = nil;
}
- (void)setAutoCompletionViewController:(UIViewController *)vc {
  if (_autoCompletionViewController == vc) return;
  [_autoCompletionViewController willMoveToParentViewController:nil];
  [_autoCompletionViewController.view removeFromSuperview];
  [_autoCompletionViewController removeFromParentViewController];
  _autoCompletionViewController = vc;
  _rows.hidden = vc != nil;  // it takes the place of the items
  if (!vc || !self.isViewLoaded) return;
  [self addChildViewController:vc];
  UIStackView *all = (UIStackView *)_rows.superview;
  [all addArrangedSubview:vc.view];
  [vc.view.heightAnchor constraintEqualToConstant:MAX(vc.preferredContentSize.height, 44)].active = YES;
  [vc didMoveToParentViewController:self];
}
- (void)presentationAnimationDidFinish {}
- (void)_apxPost { [self didSelectPost]; }
- (void)didSelectPost { [self _apxComplete]; }
- (void)didSelectCancel { [self _apxComplete]; }
- (void)cancel { [self didSelectCancel]; }
- (void)_apxComplete {
  [self.extensionContext completeRequestReturningItems:nil completionHandler:nil];
  ApxDismiss(self);
}
@end

@implementation SLRequest {
  NSMutableArray<NSArray *> *_parts;  // data, name, type, file name
}
+ (SLRequest *)requestForServiceType:(NSString *)type requestMethod:(SLRequestMethod)method URL:(NSURL *)url parameters:(NSDictionary *)parameters {
  SLRequest *r = [self new];
  r->_requestMethod = method;
  r->_URL = [url copy];
  r->_parameters = [parameters copy];
  return r;
}
- (void)addMultipartData:(NSData *)data withName:(NSString *)name type:(NSString *)type filename:(NSString *)file {
  if (!_parts) _parts = [NSMutableArray array];
  if (data) [_parts addObject:@[ data, name ?: @"", type ?: @"application/octet-stream", file ?: @"" ]];
}
// In quotation marks of a header: without what would end the text or the line.
static NSString *quoted(NSString *s) {
  return [[s componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"\"\r\n"]] componentsJoinedByString:@"_"];
}
- (NSURLRequest *)preparedURLRequest {
  NSString *const methods[] = {@"GET", @"POST", @"DELETE", @"PUT"};
  NSURLComponents *c = [NSURLComponents componentsWithURL:_URL resolvingAgainstBaseURL:YES];
  NSMutableArray *query = [NSMutableArray array];
  for (id k in [_parameters.allKeys sortedArrayUsingSelector:@selector(compare:)])
    [query addObject:[NSURLQueryItem queryItemWithName:[k description] value:[_parameters[k] description]]];
  BOOL body = _requestMethod == SLRequestMethodPOST || _requestMethod == SLRequestMethodPUT;
  if (!body && query.count) c.queryItems = [c.queryItems ?: @[] arrayByAddingObjectsFromArray:query];
  NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:c.URL ?: _URL];
  r.HTTPMethod = methods[MIN((NSUInteger)_requestMethod, 3)];
  if (!body) return r;
  if (!_parts) {
    NSURLComponents *form = [NSURLComponents new];
    form.queryItems = query;
    NSString *text = [form.percentEncodedQuery ?: @"" stringByReplacingOccurrencesOfString:@"+" withString:@"%2B"];
    r.HTTPBody = [text dataUsingEncoding:NSUTF8StringEncoding];
    [r setValue:@"application/x-www-form-urlencoded" forHTTPHeaderField:@"Content-Type"];
    return r;
  }
  NSString *edge = [NSUUID UUID].UUIDString;
  NSMutableData *d = [NSMutableData data];
  void (^add)(NSString *) = ^(NSString *s) { [d appendData:[s dataUsingEncoding:NSUTF8StringEncoding]]; };
  for (NSURLQueryItem *q in query)
    add([NSString stringWithFormat:@"--%@\r\nContent-Disposition: form-data; name=\"%@\"\r\n\r\n%@\r\n", edge, quoted(q.name), q.value]);
  for (NSArray *p in _parts) {
    add([NSString stringWithFormat:@"--%@\r\nContent-Disposition: form-data; name=\"%@\"; filename=\"%@\"\r\nContent-Type: %@\r\n\r\n", edge, quoted(p[1]),
                                   quoted(p[3]), quoted(p[2])]);
    [d appendData:p[0]];
    add(@"\r\n");
  }
  add([NSString stringWithFormat:@"--%@--\r\n", edge]);
  r.HTTPBody = d;
  [r setValue:[@"multipart/form-data; boundary=" stringByAppendingString:edge] forHTTPHeaderField:@"Content-Type"];
  return r;
}
- (void)performRequestWithHandler:(SLRequestHandler)handler {
  [[NSURLSession.sharedSession dataTaskWithRequest:[self preparedURLRequest] completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
    if (handler) handler(d, [r isKindOfClass:[NSHTTPURLResponse class]] ? (NSHTTPURLResponse *)r : nil, e);
  }] resume];
}
@end
