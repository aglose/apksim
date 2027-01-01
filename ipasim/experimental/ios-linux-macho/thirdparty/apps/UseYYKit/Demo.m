// Two classes of YYKit's demo that need what is not here: a library for BPG images, and UIWebView.
#import <WebKit/WebKit.h>
#import <YYKit/YYKit.h>
#import "YYImageExampleHelper.h"
#import "YYSimpleWebViewController.h"

@implementation YYImageExampleHelper
+ (void)addTapControlToAnimatedImageView:(YYAnimatedImageView *)view {
  view.userInteractionEnabled = YES;
  __weak YYAnimatedImageView *weak = view;
  [view addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithActionBlock:^(id sender) {
    weak.isAnimating ? [weak stopAnimating] : [weak startAnimating];
  }]];
}
+ (void)addPanControlToAnimatedImageView:(YYAnimatedImageView *)view {}
@end

@implementation YYSimpleWebViewController {
  NSURL *_url;
}
- (instancetype)initWithURL:(NSURL *)url {
  if ((self = [super init])) _url = url;
  return self;
}
- (void)loadView { self.view = [[WKWebView alloc] init]; }
- (void)viewDidLoad {
  [super viewDidLoad];
  [(WKWebView *)self.view loadRequest:[NSURLRequest requestWithURL:_url]];
}
@end
