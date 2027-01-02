#import "URLLoading_Private.h"

NSErrorDomain const NSURLErrorDomain = @"NSURLErrorDomain";
NSString *const NSURLErrorFailingURLErrorKey = @"NSErrorFailingURLKey", *const NSURLErrorFailingURLStringErrorKey = @"NSErrorFailingURLStringKey",
    *const NSURLErrorBackgroundTaskCancelledReasonKey = @"NSURLErrorBackgroundTaskCancelledReasonKey",
    *const NSURLErrorNetworkUnavailableReasonKey = @"NSURLErrorNetworkUnavailableReasonKey",
    *const NSErrorFailingURLStringKey = @"NSErrorFailingURLStringKey",
    *const NSURLErrorFailingURLPeerTrustErrorKey = @"NSURLErrorFailingURLPeerTrustErrorKey",
    *const NSURLSessionDownloadTaskResumeData = @"NSURLSessionDownloadTaskResumeData";

static NSString *text(NSInteger code, NSURL *url) {
  static const struct { int code; const char *text; } texts[] = {{-1, "unknown error"}, {-999, "cancelled"}, {-1000, "bad URL"},
      {-1001, "The request timed out."}, {-1002, "unsupported URL"}, {-1003, "A server with the specified hostname could not be found."},
      {-1004, "Could not connect to the server."}, {-1005, "The network connection was lost."}, {-1006, "DNS lookup error"},
      {-1007, "too many HTTP redirects"}, {-1008, "resource unavailable"}, {-1009, "The Internet connection appears to be offline."},
      {-1010, "redirected to nonexistent location"}, {-1011, "There was a bad response from the server."},
      {-1014, "zero byte resource"}, {-1015, "cannot decode raw data"}, {-1016, "cannot decode content data"},
      {-1017, "cannot parse response"}, {-1018, "International roaming is currently off."},
      {-1019, "A data connection cannot be established since a call is currently active."},
      {-1020, "A data connection is not currently allowed."}, {-1021, "request body stream exhausted"},
      {-1022, "The resource could not be loaded because the App Transport Security policy requires the use of a secure connection."},
      {-1100, "The requested URL was not found on this server."}, {-1101, "file is directory"},
      {-1102, "You do not have permission to access the requested resource."}, {-1103, "resource exceeds maximum size"},
      {-1200, "An SSL error has occurred and a secure connection to the server cannot be made."},
      {-1201, "The certificate for this server has expired."}, {-1202, "The certificate for this server is invalid."},
      {-1203, "The certificate for this server was signed by an unknown certifying authority."},
      {-1204, "The certificate for this server is not yet valid."}, {-2000, "can’t load from network"}, {-3000, "Cannot create file"},
      {-3001, "Cannot open file"}, {-3002, "Failure occurred while closing file"}, {-3003, "Cannot write file"},
      {-3004, "Cannot remove file"}, {-3005, "Cannot move file"}};
  for (size_t i = 0; i < sizeof texts / sizeof *texts; i++) {
    if (texts[i].code != code) continue;
    NSString *s = @(texts[i].text);
    if (code > -1201 || code < -1204) return s;
    return [NSString stringWithFormat:@"%@ You might be connecting to a server that is pretending to be “%@” which could put your "
                                      @"confidential information at risk.", s, url.host];
  }
  if (code == -1205) return [NSString stringWithFormat:@"The server “%@” did not accept the certificate.", url.host];
  if (code == -1206) return [NSString stringWithFormat:@"The server “%@” requires a client certificate.", url.host];
  return nil;
}

NSError *APXURLError(NSInteger code, NSURL *url) {
  NSMutableDictionary *info = [NSMutableDictionary dictionary];
  info[NSLocalizedDescriptionKey] = text(code, url);
  if (url) {
    info[NSURLErrorFailingURLErrorKey] = url;
    info[NSURLErrorFailingURLStringErrorKey] = url.absoluteString;
  }
  if (code <= -1001 && code != -1002 && code != -1012 && code != -1013)
    info[NSUnderlyingErrorKey] = [NSError errorWithDomain:@"kCFErrorDomainCFNetwork" code:code userInfo:nil];
  return [NSError errorWithDomain:NSURLErrorDomain code:code userInfo:info];
}
