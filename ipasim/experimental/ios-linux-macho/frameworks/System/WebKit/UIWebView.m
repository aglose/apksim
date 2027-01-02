// UIWebView, over the WKWebView of this runner: a page's text and links, and the app's scripts (WKScripts.m).
#import "WebKit_Private.h"
#import <UIKit/UIWebView.h>

@interface UIWebView () <WKNavigationDelegate>
@end
@implementation UIWebView {
  WKWebView *_web;
  NSURLRequest *_request;
}
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) [self _apxWebStart];
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  if ((self = [super initWithCoder:coder])) [self _apxWebStart];
  return self;
}
- (void)_apxWebStart {
  _web = [[WKWebView alloc] initWithFrame:self.bounds];
  _web.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  _web.navigationDelegate = self;
  _mediaPlaybackRequiresUserAction = _mediaPlaybackAllowsAirPlay = _keyboardDisplayRequiresUserAction = YES;
  _dataDetectorTypes = UIDataDetectorTypePhoneNumber;
  [self addSubview:_web];
  [self setOpaque:self.opaque];
}
// The page is white, whatever the view's own colour is, until the view is not opaque.
- (void)setOpaque:(BOOL)opaque {
  [super setOpaque:opaque];
  _web.opaque = opaque;
  _web.backgroundColor = opaque ? UIColor.whiteColor : UIColor.clearColor;
}
- (UIScrollView *)scrollView { return _web.scrollView; }
- (NSURLRequest *)request { return _request; }
- (void)loadRequest:(NSURLRequest *)request { [_web loadRequest:request]; }
- (void)loadHTMLString:(NSString *)html baseURL:(NSURL *)base { [_web loadHTMLString:html ?: @"" baseURL:base]; }
- (void)loadData:(NSData *)data MIMEType:(NSString *)type textEncodingName:(NSString *)encoding baseURL:(NSURL *)base {
  [_web loadData:data MIMEType:type characterEncodingName:encoding baseURL:base];
}
- (void)reload { [_web reload]; }
- (void)stopLoading { [_web stopLoading]; }
- (void)goBack { [_web goBack]; }
- (void)goForward { [_web goForward]; }
- (BOOL)canGoBack { return _web.canGoBack; }
- (BOOL)canGoForward { return _web.canGoForward; }
- (BOOL)isLoading { return _web.loading; }
- (NSString *)stringByEvaluatingJavaScriptFromString:(NSString *)script {  // an empty string when the script fails
  return [_web _apxWebString:script ?: @""] ?: @"";
}

- (void)webView:(WKWebView *)web decidePolicyForNavigationAction:(WKNavigationAction *)action decisionHandler:(void (^)(WKNavigationActionPolicy))decide {
  UIWebViewNavigationType type = action.navigationType == WKNavigationTypeOther ? UIWebViewNavigationTypeOther : (UIWebViewNavigationType)action.navigationType;
  if ([_delegate respondsToSelector:@selector(webView:shouldStartLoadWithRequest:navigationType:)] &&
      ![_delegate webView:self shouldStartLoadWithRequest:action.request navigationType:type]) return decide(WKNavigationActionPolicyCancel);
  _request = action.request;
  decide(WKNavigationActionPolicyAllow);
}
- (void)webView:(WKWebView *)web didStartProvisionalNavigation:(WKNavigation *)n {
  if ([_delegate respondsToSelector:@selector(webViewDidStartLoad:)]) [_delegate webViewDidStartLoad:self];
}
- (void)webView:(WKWebView *)web didFinishNavigation:(WKNavigation *)n {
  if ([_delegate respondsToSelector:@selector(webViewDidFinishLoad:)]) [_delegate webViewDidFinishLoad:self];
}
- (void)_apxFailed:(NSError *)error {
  if ([_delegate respondsToSelector:@selector(webView:didFailLoadWithError:)]) [_delegate webView:self didFailLoadWithError:error];
}
- (void)webView:(WKWebView *)web didFailProvisionalNavigation:(WKNavigation *)n withError:(NSError *)error { [self _apxFailed:error]; }
- (void)webView:(WKWebView *)web didFailNavigation:(WKNavigation *)n withError:(NSError *)error { [self _apxFailed:error]; }
@end
