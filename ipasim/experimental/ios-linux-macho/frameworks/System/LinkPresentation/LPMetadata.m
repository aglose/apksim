// https://developer.apple.com/documentation/linkpresentation
// What a page says about itself: its title and icon in HTML, and the Open Graph protocol's properties (https://ogp.me).
#import <ImageIO/ImageIO.h>
#import <LinkPresentation/LinkPresentation.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "LP_Private.h"
#import "apx.h"
#include <errno.h>
#include <iconv.h>

NSErrorDomain const LPErrorDomain = @"LPErrorDomain";

static NSError *failure(LPErrorCode code, NSError *under) {
  return [NSError errorWithDomain:LPErrorDomain code:code userInfo:under ? @{NSUnderlyingErrorKey : under} : nil];
}

@implementation LPLinkMetadata
+ (BOOL)supportsSecureCoding {
  return YES;
}

- (id)copyWithZone:(NSZone *)zone {
  LPLinkMetadata *copy = [LPLinkMetadata new];
  copy.URL = _URL;
  copy.originalURL = _originalURL;
  copy.title = _title;
  copy.iconProvider = _iconProvider;
  copy.imageProvider = _imageProvider;
  copy.remoteVideoURL = _remoteVideoURL;
  copy.videoProvider = _videoProvider;
  return copy;
}

// A provider is kept as its data, when that can be had without waiting for the network.
static void keep(NSCoder *coder, NSItemProvider *provider, NSString *key) {
  NSString *type = provider.registeredTypeIdentifiers.firstObject;
  if (!type) return;
  __block NSData *data;
  dispatch_semaphore_t done = dispatch_semaphore_create(0);
  [provider loadDataRepresentationForTypeIdentifier:type
                                  completionHandler:^(NSData *loaded, NSError *error) {
                                    data = loaded;
                                    dispatch_semaphore_signal(done);
                                  }];
  dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC));
  if (!data) return;
  [coder encodeObject:data forKey:key];
  [coder encodeObject:type forKey:[key stringByAppendingString:@"Type"]];
}

static NSItemProvider *kept(NSCoder *coder, NSString *key) {
  NSData *data = [coder decodeObjectOfClass:NSData.class forKey:key];
  NSString *type = [coder decodeObjectOfClass:NSString.class forKey:[key stringByAppendingString:@"Type"]];
  return data && type ? ApxLinkProvider(data, type) : nil;
}

- (void)encodeWithCoder:(NSCoder *)coder {
  [coder encodeObject:_URL forKey:@"URL"];
  [coder encodeObject:_originalURL forKey:@"originalURL"];
  [coder encodeObject:_title forKey:@"title"];
  [coder encodeObject:_remoteVideoURL forKey:@"remoteVideoURL"];
  keep(coder, _iconProvider, @"icon");
  keep(coder, _imageProvider, @"image");
}

- (instancetype)initWithCoder:(NSCoder *)coder {
  if (!(self = [super init])) return nil;
  _URL = [coder decodeObjectOfClass:NSURL.class forKey:@"URL"];
  _originalURL = [coder decodeObjectOfClass:NSURL.class forKey:@"originalURL"];
  _title = [coder decodeObjectOfClass:NSString.class forKey:@"title"];
  _remoteVideoURL = [coder decodeObjectOfClass:NSURL.class forKey:@"remoteVideoURL"];
  _iconProvider = kept(coder, @"icon");
  _imageProvider = kept(coder, @"image");
  return self;
}

- (NSString *)description {
  return [NSString stringWithFormat:@"<LPLinkMetadata: %p; title = %@; URL = %@>", self, _title, _URL];
}
@end

NSItemProvider *ApxLinkProvider(NSData *data, NSString *type) {
  NSItemProvider *provider = [NSItemProvider new];
  [provider registerDataRepresentationForTypeIdentifier:type
                                             visibility:NSItemProviderRepresentationVisibilityAll
                                            loadHandler:^NSProgress *(void (^done)(NSData *, NSError *)) {
                                              done(data, nil);
                                              return nil;
                                            }];
  return provider;
}

// ---- The page's text ----
enum { kPageMax = 2 << 20, kPictureMax = 10 << 20 };  // bytes that are read; the head of a page comes first

// All of it, with U+FFFD for what is not valid, and how many bytes were and were not (valid: those of more than one byte).
static NSString *utf8(const uint8_t *b, NSUInteger n, NSUInteger *valid, NSUInteger *bad) {
  NSMutableData *out = [NSMutableData dataWithCapacity:n];
  NSUInteger from = 0, i = 0;
  *valid = *bad = 0;
  while (i < n) {
    uint8_t c = b[i];
    NSUInteger more = c < 0x80 ? 0 : c >= 0xc2 && c < 0xe0 ? 1 : c >= 0xe0 && c < 0xf0 ? 2 : c >= 0xf0 && c < 0xf5 ? 3 : 9;
    BOOL ok = more < 9 && more < n - i;
    for (NSUInteger k = 1; ok && k <= more; k++) ok = (b[i + k] & 0xc0) == 0x80;
    if (ok && more > 1) {
      uint8_t d = b[i + 1];
      ok = !(c == 0xe0 && d < 0xa0) && !(c == 0xed && d >= 0xa0) && !(c == 0xf0 && d < 0x90) && !(c == 0xf4 && d >= 0x90);
    }
    if (ok) {
      if (more) *valid += more + 1;
      i += more + 1;
      continue;
    }
    [out appendBytes:b + from length:i - from];
    [out appendBytes:"\xef\xbf\xbd" length:3];
    from = ++i;
    ++*bad;
  }
  [out appendBytes:b + from length:n - from];
  return [[NSString alloc] initWithData:out encoding:NSUTF8StringEncoding];
}

static NSString *converted(const uint8_t *b, NSUInteger n, NSString *charset) {
  static NSCharacterSet *no;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    no = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyz0123456789-_:."].invertedSet;
  });
  if (!charset.length || [charset rangeOfCharacterFromSet:no].location != NSNotFound) return nil;
  iconv_t cd = iconv_open("UTF-16LE", charset.UTF8String);
  if (cd == (iconv_t)-1) return nil;
  NSMutableData *out = [NSMutableData data];
  char *in = (char *)b;
  size_t left = n;
  while (left) {
    char piece[4096], *to = piece;
    size_t room = sizeof piece;
    size_t r = iconv(cd, &in, &left, &to, &room);
    [out appendBytes:piece length:sizeof piece - room];
    if (r != (size_t)-1 || errno == E2BIG) continue;
    if (errno != EILSEQ) break;  // it ends within a character
    [out appendBytes:"\xfd\xff" length:2];
    in++;
    left--;
  }
  iconv_close(cd);
  return [[NSString alloc] initWithData:out encoding:NSUTF16LittleEndianStringEncoding];
}

// <meta charset="..."> and <meta http-equiv="Content-Type" content="...; charset=...">, near the start as HTML asks.
static NSString *declared(const uint8_t *b, NSUInteger n) {
  NSString *head = [[NSString alloc] initWithBytes:b length:MIN(n, 4096) encoding:NSISOLatin1StringEncoding];
  static NSRegularExpression *pattern;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    pattern = [NSRegularExpression regularExpressionWithPattern:@"<meta\\b[^>]{0,200}?\\bcharset\\s*=\\s*[\"']?\\s*([a-z0-9_:.-]+)"
                                                        options:NSRegularExpressionCaseInsensitive
                                                          error:NULL];
  });
  NSTextCheckingResult *match = [pattern firstMatchInString:head options:0 range:NSMakeRange(0, head.length)];
  NSString *name = match ? [head substringWithRange:[match rangeAtIndex:1]].lowercaseString : nil;
  return [name hasPrefix:@"utf-16"] ? @"utf-8" : name;  // it could not have been read otherwise
}

NSString *ApxLinkText(NSData *data, NSString *charset) {
  const uint8_t *b = data.bytes;
  NSUInteger n = data.length, valid, bad;
  if (n >= 3 && !memcmp(b, "\xef\xbb\xbf", 3)) return utf8(b + 3, n - 3, &valid, &bad);
  if (n >= 2 && (!memcmp(b, "\xff\xfe", 2) || !memcmp(b, "\xfe\xff", 2)))
    return [[NSString alloc] initWithBytes:b length:n & ~1ul encoding:NSUTF16StringEncoding] ?: @"";
  charset = charset.lowercaseString;
  if (!charset.length) charset = declared(b, n);
  if ([charset isEqual:@"utf-16"]) charset = @"utf-16le";
  // HTML reads these as the larger set.
  if ([@[ @"iso-8859-1", @"latin1", @"us-ascii", @"ascii" ] containsObject:charset]) charset = @"windows-1252";
  if ([@[ @"gb2312", @"gb_2312-80", @"x-gbk" ] containsObject:charset]) charset = @"gbk";
  BOOL is8 = [charset isEqual:@"utf-8"] || [charset isEqual:@"utf8"];
  if (charset.length && !is8) {
    NSString *text = converted(b, n, charset);
    if (text) return text;
    CFStringEncoding e = CFStringConvertIANACharSetNameToEncoding((__bridge CFStringRef)charset);
    if (e != kCFStringEncodingInvalidId) text = [[NSString alloc] initWithData:data encoding:CFStringConvertEncodingToNSStringEncoding(e)];
    if (text) return text;
  }
  NSString *text = utf8(b, n, &valid, &bad);
  if (is8 || valid >= bad) return text;  // a wrong byte or two in UTF-8, or the one that it was cut in
  return converted(b, n, @"windows-1252") ?: [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding];
}

// The names of HTML 4 (https://www.w3.org/TR/html401/sgml/entities.html): those of U+00A0 to U+00FF in order, and the others.
static const char kLatin[] =
    "nbsp iexcl cent pound curren yen brvbar sect uml copy ordf laquo not shy reg macr deg plusmn sup2 sup3 acute micro "
    "para middot cedil sup1 ordm raquo frac14 frac12 frac34 iquest Agrave Aacute Acirc Atilde Auml Aring AElig Ccedil "
    "Egrave Eacute Ecirc Euml Igrave Iacute Icirc Iuml ETH Ntilde Ograve Oacute Ocirc Otilde Ouml times Oslash Ugrave "
    "Uacute Ucirc Uuml Yacute THORN szlig agrave aacute acirc atilde auml aring aelig ccedil egrave eacute ecirc euml "
    "igrave iacute icirc iuml eth ntilde ograve oacute ocirc otilde ouml divide oslash ugrave uacute ucirc uuml yacute "
    "thorn yuml ";
static const char kOthers[] =
    "OElig 152 oelig 153 Scaron 160 scaron 161 Yuml 178 fnof 192 circ 2c6 tilde 2dc Alpha 391 Beta 392 Gamma 393 "
    "Delta 394 Epsilon 395 Zeta 396 Eta 397 Theta 398 Iota 399 Kappa 39a Lambda 39b Mu 39c Nu 39d Xi 39e Omicron 39f "
    "Pi 3a0 Rho 3a1 Sigma 3a3 Tau 3a4 Upsilon 3a5 Phi 3a6 Chi 3a7 Psi 3a8 Omega 3a9 alpha 3b1 beta 3b2 gamma 3b3 "
    "delta 3b4 epsilon 3b5 zeta 3b6 eta 3b7 theta 3b8 iota 3b9 kappa 3ba lambda 3bb mu 3bc nu 3bd xi 3be omicron 3bf "
    "pi 3c0 rho 3c1 sigmaf 3c2 sigma 3c3 tau 3c4 upsilon 3c5 phi 3c6 chi 3c7 psi 3c8 omega 3c9 thetasym 3d1 upsih 3d2 "
    "piv 3d6 ensp 2002 emsp 2003 thinsp 2009 zwnj 200c zwj 200d lrm 200e rlm 200f ndash 2013 mdash 2014 lsquo 2018 "
    "rsquo 2019 sbquo 201a ldquo 201c rdquo 201d bdquo 201e dagger 2020 Dagger 2021 bull 2022 hellip 2026 permil 2030 "
    "prime 2032 Prime 2033 lsaquo 2039 rsaquo 203a oline 203e frasl 2044 euro 20ac image 2111 weierp 2118 real 211c "
    "trade 2122 alefsym 2135 larr 2190 uarr 2191 rarr 2192 darr 2193 harr 2194 crarr 21b5 lArr 21d0 uArr 21d1 rArr 21d2 "
    "dArr 21d3 hArr 21d4 forall 2200 part 2202 exist 2203 empty 2205 nabla 2207 isin 2208 notin 2209 ni 220b prod 220f "
    "sum 2211 minus 2212 lowast 2217 radic 221a prop 221d infin 221e ang 2220 and 2227 or 2228 cap 2229 cup 222a "
    "int 222b there4 2234 sim 223c cong 2245 asymp 2248 ne 2260 equiv 2261 le 2264 ge 2265 sub 2282 sup 2283 nsub 2284 "
    "sube 2286 supe 2287 oplus 2295 otimes 2297 perp 22a5 sdot 22c5 lceil 2308 rceil 2309 lfloor 230a rfloor 230b "
    "lang 2329 rang 232a loz 25ca spades 2660 clubs 2663 hearts 2665 diams 2666 ";
static NSDictionary<NSString *, NSNumber *> *entities(void) {
  static NSDictionary *names;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    NSMutableDictionary *all = [NSMutableDictionary dictionaryWithDictionary:@{@"amp" : @'&', @"lt" : @'<', @"gt" : @'>', @"quot" : @'"', @"apos" : @'\''}];
    NSUInteger code = 0xa0;
    for (NSString *name in [@(kLatin) componentsSeparatedByString:@" "])
      if (name.length) all[name] = @(code++);
    NSArray<NSString *> *others = [@(kOthers) componentsSeparatedByString:@" "];
    for (NSUInteger i = 0; i + 1 < others.count; i += 2) all[others[i]] = @(strtoul(others[i + 1].UTF8String, NULL, 16));
    names = all;
  });
  return names;
}

static UTF32Char entity(NSString *name) {
  if (![name hasPrefix:@"#"]) return entities()[name].unsignedIntValue;
  const char *digits = name.UTF8String + 1;
  BOOL hex = *digits == 'x' || *digits == 'X';
  unsigned long value = strtoul(digits + hex, NULL, hex ? 16 : 10);
  if (value >= 0x80 && value < 0xa0) {  // of Windows, as HTML reads them
    uint8_t byte = (uint8_t)value;
    NSString *text = [[NSString alloc] initWithBytes:&byte length:1 encoding:NSWindowsCP1252StringEncoding];
    if (text.length) value = [text characterAtIndex:0];
  }
  return value < 0x110000 && !(value >= 0xd800 && value < 0xe000) ? (UTF32Char)value : 0;
}

static NSString *unescaped(NSString *text) {
  if (!text) return nil;
  NSArray<NSString *> *pieces = [text componentsSeparatedByString:@"&"];
  if (pieces.count > 1) {
    NSMutableString *out = [pieces[0] mutableCopy];
    for (NSString *piece in [pieces subarrayWithRange:NSMakeRange(1, pieces.count - 1)]) {
      NSUInteger end = [piece rangeOfString:@";" options:0 range:NSMakeRange(0, MIN(piece.length, 12))].location;
      UTF32Char character = end == NSNotFound ? 0 : entity([piece substringToIndex:end]);
      if (character) {
        [out appendString:[[NSString alloc] initWithBytes:&character length:4 encoding:NSUTF32LittleEndianStringEncoding]];
        [out appendString:[piece substringFromIndex:end + 1]];
      } else {
        [out appendString:@"&"];
        [out appendString:piece];
      }
    }
    text = out;
  }
  NSMutableArray *words = [NSMutableArray new];
  for (NSString *word in [text componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet])
    if (word.length) [words addObject:word];
  return words.count ? [words componentsJoinedByString:@" "] : nil;
}

// ---- Its tags ----
// One pass over the characters. What is not closed goes on to the end, as in a browser.
typedef struct {
  const unichar *c;
  NSUInteger n, at;
} Reader;
static BOOL space(unichar c) { return c == ' ' || (c >= 9 && c <= 13); }
static BOOL letter(unichar c) { return (c | 32) >= 'a' && (c | 32) <= 'z'; }
static NSString *piece(Reader *r, NSUInteger from, NSUInteger to) { return [NSString stringWithCharacters:r->c + from length:to - from]; }
static BOOL here(Reader *r, NSUInteger at, const char *lower) {
  for (; *lower; lower++, at++)
    if (at >= r->n || (letter(r->c[at]) ? r->c[at] | 32 : r->c[at]) != *lower) return NO;
  return YES;
}
// Goes on behind the next `what`. Returns where that began, or NSNotFound: then nothing is left.
static NSUInteger skip(Reader *r, const char *what) {
  for (NSUInteger i = r->at; i < r->n; i++)
    if (r->c[i] == *what && here(r, i, what)) {
      r->at = i + strlen(what);
      return i;
    }
  r->at = r->n;
  return NSNotFound;
}
// name="value", name='value' and name=value up to the end of the tag, the names in small letters. nil: it has no end.
static NSDictionary *attributes(Reader *r, BOOL wanted) {
  NSMutableDictionary *found = [NSMutableDictionary new];
  while (r->at < r->n) {
    unichar c = r->c[r->at];
    if (c == '>') return r->at++, found;
    if (space(c) || c == '/' || c == '=') {
      r->at++;
      continue;
    }
    NSUInteger from = r->at;
    while (r->at < r->n && !space(c = r->c[r->at]) && c != '/' && c != '>' && c != '=') r->at++;
    NSUInteger end = r->at;
    while (r->at < r->n && space(r->c[r->at])) r->at++;
    if (r->at >= r->n || r->c[r->at] != '=') continue;
    r->at++;
    while (r->at < r->n && space(r->c[r->at])) r->at++;
    if (r->at >= r->n) return nil;
    unichar quote = r->c[r->at];
    NSUInteger value = r->at;
    if (quote == '"' || quote == '\'') {
      value = ++r->at;
      while (r->at < r->n && r->c[r->at] != quote) r->at++;
      if (r->at >= r->n) return nil;
    } else
      while (r->at < r->n && !space(r->c[r->at]) && r->c[r->at] != '>') r->at++;
    if (wanted) {
      NSString *name = piece(r, from, end).lowercaseString;
      if (!found[name]) found[name] = piece(r, value, r->at);
    }
    if (quote == '"' || quote == '\'') r->at++;
  }
  return nil;
}

// A page has no say over the app's files, or over the schemes of other apps.
BOOL ApxLinkAllows(NSURL *url) { return url && [@[ @"http", @"https", @"data" ] containsObject:url.scheme.lowercaseString ?: @""]; }

ApxLinkPage *ApxLinkRead(NSString *html, NSURL *base) {
  ApxLinkPage *page = [ApxLinkPage new];
  NSMutableDictionary *meta = [NSMutableDictionary new];
  NSString *title, *icon;
  NSInteger iconRank = 0;
  NSMutableData *characters = [NSMutableData dataWithLength:html.length * sizeof(unichar)];
  [html getCharacters:characters.mutableBytes range:NSMakeRange(0, html.length)];
  Reader reader = {characters.bytes, html.length, 0}, *r = &reader;
  while (skip(r, "<") != NSNotFound) {
    if (here(r, r->at, "!--")) {
      r->at += 2;  // "<!-->" is a whole one
      skip(r, "-->");
      continue;
    }
    NSUInteger from = r->at;
    while (r->at < r->n && !space(r->c[r->at]) && r->c[r->at] != '/' && r->c[r->at] != '>' && r->at - from < 16) r->at++;
    if (r->at == from || !letter(r->c[from])) {
      r->at = from;
      continue;
    }
    NSString *kind = piece(r, from, r->at).lowercaseString;
    BOOL wanted = [@[ @"meta", @"link", @"base" ] containsObject:kind];
    NSDictionary *has = attributes(r, wanted);
    if (!has) break;
    // There could be tags in the text of these.
    const char *close = [kind isEqual:@"title"] ? "</title" : [kind isEqual:@"script"] ? "</script" : [kind isEqual:@"style"] ? "</style" : NULL;
    if (close) {
      NSUInteger text = r->at, end = skip(r, close);
      if (end != NSNotFound && !title && [kind isEqual:@"title"]) title = unescaped(piece(r, text, end));
      continue;
    }
    if (!wanted) continue;
    if ([kind isEqual:@"meta"]) {
      NSString *name = [has[@"property"] ?: has[@"name"] lowercaseString], *content = unescaped(has[@"content"]);
      if (name && content && !meta[name]) meta[name] = content;
    } else if ([kind isEqual:@"base"]) {
      NSURL *url = has[@"href"] ? [NSURL URLWithString:has[@"href"] relativeToURL:base] : nil;
      if (url) base = url;
    } else if (has[@"href"]) {
      // The picture for a home screen is bigger than the one for a tab.
      NSArray *rel = [[has[@"rel"] lowercaseString] componentsSeparatedByString:@" "];
      NSInteger rank = [rel containsObject:@"apple-touch-icon"] || [rel containsObject:@"apple-touch-icon-precomposed"] ? 2
                       : [rel containsObject:@"icon"]                                                                  ? 1
                                                                                                                       : 0;
      // SVG pictures are not drawn here.
      if ([has[@"type"] containsString:@"svg"] || [[has[@"href"] pathExtension] isEqual:@"svg"]) rank = 0;
      if (rank > iconRank) {
        iconRank = rank;
        icon = unescaped(has[@"href"]);
      }
    }
  }
  NSURL * (^url)(NSString *) = ^NSURL *(NSString *text) {
    NSURL *url = text ? [NSURL URLWithString:text relativeToURL:base].absoluteURL : nil;
    return ApxLinkAllows(url) ? url : nil;
  };
  page.title = meta[@"og:title"] ?: meta[@"twitter:title"] ?: title;
  page.image = url(meta[@"og:image:secure_url"] ?: meta[@"og:image:url"] ?: meta[@"og:image"] ?: meta[@"twitter:image"] ?: meta[@"twitter:image:src"]);
  page.video = url(meta[@"og:video:secure_url"] ?: meta[@"og:video:url"] ?: meta[@"og:video"]);
  page.icon = url(icon) ?: url(@"/favicon.ico");
  return page;
}

@implementation ApxLinkPage
@end

// ---- One load ----
// Decides by the response how much of it to read, and stops there.
@interface ApxLinkLoad : NSObject <NSURLSessionDataDelegate>
@property (nonatomic, copy) NSUInteger (^most)(NSURLResponse *response);  // bytes; 0: only the response is of interest
@property (nonatomic) BOOL needsAll;                                       // what is longer is of no use
@property (nonatomic, copy) void (^done)(NSData *data, NSURLResponse *response, NSError *error);
@end
@implementation ApxLinkLoad {
  NSMutableData *_data;
  NSURLResponse *_response;
  NSUInteger _limit;
}
- (void)end:(NSError *)error {
  void (^done)(NSData *, NSURLResponse *, NSError *) = _done;
  _done = nil;
  if (done) done(_data, _response, error);
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task willPerformHTTPRedirection:(NSHTTPURLResponse *)response
        newRequest:(NSURLRequest *)request completionHandler:(void (^)(NSURLRequest *))completion {
  completion(ApxLinkAllows(request.URL) ? request : nil);
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveResponse:(NSURLResponse *)response
    completionHandler:(void (^)(NSURLSessionResponseDisposition))completion {
  _response = response;
  _limit = _most(response);
  _data = [NSMutableData data];
  BOOL no = !_limit || (_needsAll && response.expectedContentLength > (long long)_limit);
  if (no) [self end:nil];
  completion(no ? NSURLSessionResponseCancel : NSURLSessionResponseAllow);
}
- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)data {
  if (!_done) return;
  NSUInteger room = _limit - _data.length;
  if (data.length <= room) return [_data appendData:data];
  if (_needsAll) _data = [NSMutableData data];
  else [_data appendData:[data subdataWithRange:NSMakeRange(0, room)]];
  // end parses the page synchronously. Stop the network worker before it can
  // download the rest while we parse. This task's delegate callbacks are serial.
  [task cancel];
  [self end:nil];
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error { [self end:error]; }
@end

// The type that the picture has, or else that the server says: that may be none, or one that nobody has heard of.
static NSItemProvider *picture(NSData *data, NSString *mime) {
  CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)data, NULL);
  NSString *type = source ? (__bridge NSString *)CGImageSourceGetType(source) : nil;
  if (source) CFRelease(source);
  if (!type && mime) {
    UTType *said = [UTType typeWithMIMEType:mime];
    if (said.declared && [said conformsToType:UTTypeImage]) type = said.identifier;
  }
  return ApxLinkProvider(data, type ?: UTTypeImage.identifier);
}
static BOOL isPage(NSString *mime) { return !mime || [mime containsString:@"html"] || [mime containsString:@"xml"]; }
static BOOL failed(NSURLResponse *response) {
  return [response isKindOfClass:NSHTTPURLResponse.class] && [(NSHTTPURLResponse *)response statusCode] >= 300;  // one that leads elsewhere was followed
}

// ---- The provider ----

@implementation LPMetadataProvider {
  NSURLSession *_session;
  NSMutableArray<ApxLinkLoad *> *_loads;  // a task does not keep its delegate
  void (^_done)(LPLinkMetadata *, NSError *);
  BOOL _used;
}

- (instancetype)init {
  if (!(self = [super init])) return nil;
  _shouldFetchSubresources = YES;
  _timeout = 30;
  return self;
}

- (void)startFetchingMetadataForURL:(NSURL *)url completionHandler:(void (^)(LPLinkMetadata *, NSError *))completion {
  [self startFetchingMetadataForRequest:[NSURLRequest requestWithURL:url] completionHandler:completion];
}

- (void)startFetchingMetadataForRequest:(NSURLRequest *)request completionHandler:(void (^)(LPLinkMetadata *, NSError *))completion {
  LPLinkMetadata *metadata = [LPLinkMetadata new];
  metadata.originalURL = metadata.URL = request.URL;
  BOOL file = request.URL.fileURL;
  @synchronized(self) {  // cancel may come at any time, and nothing can be started after it
    if (_used)
      [NSException raise:NSInternalInconsistencyException
                  format:@"Trying to start fetching on an LPMetadataProvider that has already started. LPMetadataProvider is a one-shot object."];
    _used = YES;
    _done = [completion copy];
    if (!file) {
      NSURLSessionConfiguration *configuration = NSURLSessionConfiguration.ephemeralSessionConfiguration;
      configuration.timeoutIntervalForResource = _timeout;
      _session = [NSURLSession sessionWithConfiguration:configuration];
      ApxLinkLoad *load = [ApxLinkLoad new];
      __weak ApxLinkLoad *weak = load;
      load.most = ^NSUInteger(NSURLResponse *response) {
        NSString *mime = response.MIMEType.lowercaseString;
        weak.needsAll = !isPage(mime);
        return failed(response) ? 0 : isPage(mime) ? kPageMax : [mime hasPrefix:@"image/"] ? kPictureMax : 0;
      };
      load.done = ^(NSData *data, NSURLResponse *response, NSError *error) {
        [self _apxTook:data response:response error:error into:metadata];
      };
      [self _apxLoad:request with:load];
    }
  }
  if (file) {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
      [self _apxFile:metadata];
    });
    return;
  }
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(_timeout * NSEC_PER_SEC)), dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
    [self _apxEnd:nil error:failure(LPErrorMetadataFetchTimedOut, nil)];
  });
}

// With the lock held, or after the end: then it does nothing and returns NO.
- (BOOL)_apxLoad:(NSURLRequest *)request with:(ApxLinkLoad *)load {
  @synchronized(self) {
    NSURLSessionDataTask *task = [_session dataTaskWithRequest:request];
    if (!task) return NO;
    if (!_loads) _loads = [NSMutableArray new];
    [_loads addObject:load];
    task.delegate = load;
    [task resume];
    return YES;
  }
}

- (void)cancel {
  [self _apxEnd:nil error:failure(LPErrorMetadataFetchCancelled, nil)];
}

// The first caller has the handler: an answer, the time limit or cancel.
- (void)_apxEnd:(LPLinkMetadata *)metadata error:(NSError *)error {
  void (^done)(LPLinkMetadata *, NSError *);
  NSURLSession *session;
  @synchronized(self) {
    done = _done;
    session = _session;
    _done = nil;
    _session = nil;
    _loads = nil;
  }
  [session invalidateAndCancel];
  if (done)
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
      done(metadata, error);
    });
}

- (void)_apxFile:(LPLinkMetadata *)metadata {
  NSURL *url = metadata.URL;
  if (![NSFileManager.defaultManager fileExistsAtPath:url.path]) {
    [self _apxEnd:nil error:failure(LPErrorMetadataFetchFailed, nil)];
    return;
  }
  metadata.title = url.lastPathComponent;
  UTType *type = [UTType typeWithFilenameExtension:url.pathExtension];
  if (_shouldFetchSubresources && [type conformsToType:UTTypeImage]) metadata.imageProvider = [[NSItemProvider alloc] initWithContentsOfURL:url];
  [self _apxEnd:metadata error:nil];
}

- (void)_apxTook:(NSData *)data response:(NSURLResponse *)response error:(NSError *)error into:(LPLinkMetadata *)metadata {
  if (error || failed(response)) {
    [self _apxEnd:nil error:failure(error.code == NSURLErrorTimedOut ? LPErrorMetadataFetchTimedOut : LPErrorMetadataFetchFailed, error)];
    return;
  }
  metadata.URL = response.URL ?: metadata.URL;
  NSString *mime = response.MIMEType.lowercaseString;
  if ([mime hasPrefix:@"image/"]) {
    metadata.title = metadata.URL.lastPathComponent;
    if (data.length) metadata.imageProvider = picture(data, mime);
    [self _apxEnd:metadata error:nil];
    return;
  }
  if (!isPage(mime)) {
    metadata.title = response.suggestedFilename ?: metadata.URL.lastPathComponent;
    [self _apxEnd:metadata error:nil];
    return;
  }
  ApxLinkPage *page = ApxLinkRead(ApxLinkText(data, response.textEncodingName), metadata.URL);
  metadata.title = page.title;
  metadata.remoteVideoURL = page.video;
  if (!_shouldFetchSubresources) {
    [self _apxEnd:metadata error:nil];
    return;
  }
  dispatch_group_t group = dispatch_group_create();
  [self _apxPicture:page.image group:group
               into:^(NSItemProvider *provider) {
                 metadata.imageProvider = provider;
               }];
  [self _apxPicture:page.icon group:group
               into:^(NSItemProvider *provider) {
                 metadata.iconProvider = provider;
               }];
  dispatch_group_notify(group, dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
    [self _apxEnd:metadata error:nil];
  });
}

// One that cannot be had is left out: every property is optional.
- (void)_apxPicture:(NSURL *)url group:(dispatch_group_t)group into:(void (^)(NSItemProvider *))take {
  if (!url) return;
  dispatch_group_enter(group);
  ApxLinkLoad *load = [ApxLinkLoad new];
  load.needsAll = YES;
  load.most = ^NSUInteger(NSURLResponse *response) { return failed(response) ? 0 : kPictureMax; };
  load.done = ^(NSData *data, NSURLResponse *response, NSError *error) {
    if (!error && data.length && [UIImage imageWithData:data]) take(picture(data, response.MIMEType));
    dispatch_group_leave(group);
  };
  if (![self _apxLoad:[NSURLRequest requestWithURL:url] with:load]) dispatch_group_leave(group);
}
@end
