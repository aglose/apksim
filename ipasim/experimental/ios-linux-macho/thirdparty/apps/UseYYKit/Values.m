// YYKit without a screen: models, caches, image coders, its categories and tools, each against a value that is known.
#import <ImageIO/ImageIO.h>
#import <YYKit/YYKit.h>
#import <sqlite3.h>
#import "Screens.h"

typedef NS_ENUM(uint8_t, Mood) { MoodCalm, MoodWild };
typedef struct { int a; double b; } Pair;

@interface Author : NSObject <NSCoding, NSCopying>
@property (nonatomic, copy) NSString *name;
@property (nonatomic, assign) NSUInteger books;
@end
@implementation Author
- (void)encodeWithCoder:(NSCoder *)c { [self modelEncodeWithCoder:c]; }
- (instancetype)initWithCoder:(NSCoder *)c { return [self modelInitWithCoder:c]; }
- (id)copyWithZone:(NSZone *)zone { return [self modelCopy]; }
- (NSUInteger)hash { return [self modelHash]; }
- (BOOL)isEqual:(id)other { return [self modelIsEqual:other]; }
@end

@interface Everything : NSObject <NSCoding, YYModel>
@property (nonatomic, assign) BOOL flag;
@property (nonatomic, assign) bool plain;
@property (nonatomic, assign) int8_t i8;
@property (nonatomic, assign) uint8_t u8;
@property (nonatomic, assign) int16_t i16;
@property (nonatomic, assign) uint16_t u16;
@property (nonatomic, assign) int32_t i32;
@property (nonatomic, assign) uint32_t u32;
@property (nonatomic, assign) int64_t i64;
@property (nonatomic, assign) uint64_t u64;
@property (nonatomic, assign) float f;
@property (nonatomic, assign) double d;
@property (nonatomic, assign) long double ld;
@property (nonatomic, assign) CGFloat g;
@property (nonatomic, assign) Mood mood;
@property (nonatomic, assign) CGRect rect;
@property (nonatomic, assign) UIEdgeInsets insets;
@property (nonatomic, assign) Pair pair;
@property (nonatomic, assign) SEL selector;
@property (nonatomic, strong) Class type;
@property (nonatomic, copy) void (^block)(void);
@property (nonatomic, copy) NSString *string;
@property (nonatomic, strong) NSMutableString *mutableString;
@property (nonatomic, strong) NSNumber *number;
@property (nonatomic, strong) NSDecimalNumber *decimal;
@property (nonatomic, strong) NSData *data;
@property (nonatomic, strong) NSDate *date;
@property (nonatomic, strong) NSURL *url;
@property (nonatomic, strong) Author *author;
@property (nonatomic, copy) NSArray<Author *> *authors;
@property (nonatomic, strong) NSMutableDictionary<NSString *, Author *> *byName;
@property (nonatomic, strong) NSSet<Author *> *some;
@property (nonatomic, weak) id parent;
@property (nonatomic, getter=isRead, setter=markRead:) BOOL read;
@property (nonatomic, readonly) NSString *computed;
@end
@implementation Everything
+ (NSDictionary *)modelCustomPropertyMapper {
  return @{ @"string" : @"text", @"u8" : @"deep.down.u8", @"i16" : @[ @"nothing", @"i16" ] };
}
+ (NSDictionary *)modelContainerPropertyGenericClass {
  return @{ @"authors" : Author.class, @"byName" : @"Author", @"some" : Author.class };
}
- (NSString *)computed { return @"computed"; }
- (void)encodeWithCoder:(NSCoder *)c { [self modelEncodeWithCoder:c]; }
- (instancetype)initWithCoder:(NSCoder *)c { return [self modelInitWithCoder:c]; }
@end

static NSUInteger good, all;
static NSMutableArray<NSString *> *bad;
#define OK(what, ...) say(@what, (BOOL)(__VA_ARGS__))
static void say(NSString *what, BOOL ok) {
  all++;
  if (ok) good++;
  else [bad addObject:what];
}
static NSString *folder(NSString *name) {
  return [NSTemporaryDirectory() stringByAppendingPathComponent:name];
}

static void models(void) {
  NSString *json = @"{\"flag\":1,\"plain\":\"yes\",\"i8\":-8,\"deep\":{\"down\":{\"u8\":200}},\"i16\":-1600,\"u16\":"
                   @"60000,\"i32\":-5,"
                    "\"u32\":4000000000,\"i64\":-9007199254740993,\"u64\":18446744073709551615,\"f\":1.5,\"d\":\"2."
                    "25\",\"ld\":3.5,\"g\":4.5,"
                    "\"mood\":1,\"text\":12,\"mutableString\":\"grows\",\"number\":\"16\",\"decimal\":\"3."
                    "14159265358979\",\"data\":\"raw\","
                    "\"date\":\"2014-05-06T07:08:09+0000\",\"url\":\" https://example.com/a "
                    "\",\"author\":{\"name\":\"Ann\",\"books\":3},"
                    "\"authors\":[{\"name\":\"Bo\"},{\"name\":\"Cy\",\"books\":2}],\"byName\":{\"di\":{\"name\":\"Di\"}"
                    "},\"some\":[{\"name\":\"Ed\"}],"
                    "\"read\":true,\"type\":\"NSString\",\"selector\":\"description\",\"computed\":\"no\"}";
  Everything *m = [Everything modelWithJSON:json];
  OK("numbers of all sizes", m.flag && m.plain && m.i8 == -8 && m.u8 == 200 && m.i16 == -1600 && m.u16 == 60000 &&
                                 m.i32 == -5 && m.u32 == 4000000000 && m.i64 == -9007199254740993 &&
                                 m.u64 == UINT64_MAX && m.mood == MoodWild);
  OK("fractions", m.f == 1.5f && m.d == 2.25 && m.ld == 3.5L && m.g == 4.5);
  OK("strings", [m.string isEqual:@"12"] && [m.mutableString isEqual:@"grows"] &&
                    [m.mutableString isKindOfClass:NSMutableString.class]);
  OK("numbers as objects",
     [m.number isEqual:@16] && [m.decimal isEqual:[NSDecimalNumber decimalNumberWithString:@"3.14159265358979"]]);
  OK("data, dates, addresses", [m.data.utf8String isEqual:@"raw"] && m.date.timeIntervalSince1970 == 1399360089 &&
                               [m.url.absoluteString isEqual:@"https://example.com/a"]);
  OK("nested models", [m.author.name isEqual:@"Ann"] && m.author.books == 3 && m.authors.count == 2 &&
                          m.authors[1].books == 2 && [m.byName[@"di"].name isEqual:@"Di"] &&
                          [[m.some.anyObject name] isEqual:@"Ed"]);
  OK("classes, selectors, own setters", m.type == NSString.class && m.selector == @selector(description) && m.isRead);
  m.rect = CGRectMake(1, 2, 3, 4);
  m.insets = UIEdgeInsetsMake(4, 3, 2, 1);
  NSData *archive = [NSKeyedArchiver archivedDataWithRootObject:m];
  Everything *back = [NSKeyedUnarchiver unarchiveObjectWithData:archive];
  OK("archived and back", CGRectEqualToRect(back.rect, m.rect) &&
                              UIEdgeInsetsEqualToEdgeInsets(back.insets, m.insets) && [back.author isEqual:m.author] &&
                              back.u64 == m.u64 && [back.decimal isEqual:m.decimal]);
  NSDictionary *out = [m modelToJSONObject];
  OK("to JSON", [out[@"text"] isEqual:@"12"] && [out[@"deep"][@"down"][@"u8"] isEqual:@200] &&
                    [out[@"authors"] count] == 2 && [[m modelToJSONString] containsString:@"\"nothing\":-1600"]);
  Author *copy = [m.author copy];
  OK("copies and compares", copy != m.author && [copy isEqual:m.author] && copy.hash == m.author.hash);
  OK("describes itself", [[m.author modelDescription] containsString:@"name = \"Ann\""]);
  YYClassInfo *info = [YYClassInfo classInfoWithClass:Everything.class];
  YYEncodingType (^kind)(NSString *) = ^(NSString *n) { return info.propertyInfos[n].type; };
  OK("runtime encodings of properties",
     (kind(@"block") & YYEncodingTypeMask) == YYEncodingTypeBlock &&
         (kind(@"rect") & YYEncodingTypeMask) == YYEncodingTypeStruct &&
         (kind(@"ld") & YYEncodingTypeMask) == YYEncodingTypeLongDouble &&
         (kind(@"flag") & YYEncodingTypeMask) == YYEncodingTypeBool && kind(@"parent") & YYEncodingTypePropertyWeak &&
         kind(@"read") & YYEncodingTypePropertyCustomSetter && kind(@"computed") & YYEncodingTypePropertyReadonly &&
         info.propertyInfos[@"author"].cls == Author.class &&
         [info.propertyInfos[@"authors"].typeEncoding isEqual:@"@\"NSArray\""]);
  OK("runtime encodings of ivars", [info.ivarInfos[@"_pair"].typeEncoding isEqual:@"{?=\"a\"i\"b\"d}"] &&
     [info.ivarInfos[@"_block"].typeEncoding isEqual:@"@?"] && info.ivarInfos[@"_rect"].offset % 8 == 0);
  OK("runtime encodings of methods",
     [info.methodInfos[@"setRect:"].typeEncoding hasPrefix:@"v48@0:8{CGRect={CGPoint=dd}{CGSize=dd}}16"]);
}

static void caches(void) {
  YYMemoryCache *memory = [[YYMemoryCache alloc] init];
  for (int i = 0; i < 100; i++) [memory setObject:@(i) forKey:@(i) withCost:10];
  (void)[memory objectForKey:@0];
  [memory trimToCount:10];
  OK("memory cache drops the oldest",
     memory.totalCount == 10 && [memory objectForKey:@0] && [memory objectForKey:@99] && ![memory objectForKey:@50]);
  NSString *path = folder(@"yycache");
  [NSFileManager.defaultManager removeItemAtPath:path error:NULL];
  YYDiskCache *disk = [[YYDiskCache alloc] initWithPath:path];
  NSMutableData *large = [NSMutableData dataWithLength:100000];
  ((uint8_t *)large.mutableBytes)[99999] = 7;
  [disk setObject:@"small" forKey:@"s"];
  [YYDiskCache setExtendedData:[@"more" dataValue] toObject:large];
  [disk setObject:large forKey:@"l"];
  NSArray *files = [NSFileManager.defaultManager contentsOfDirectoryAtPath:[path stringByAppendingPathComponent:@"data"]
                                                                     error:NULL];
  OK("disk cache: small in the database, large in a file", files.count == 1 && disk.totalCount == 2);
  disk = nil;
  disk = [[YYDiskCache alloc] initWithPath:path];
  NSData *read = (NSData *)[disk objectForKey:@"l"];
  OK("disk cache read again", [(id)[disk objectForKey:@"s"] isEqual:@"small"] && [read isEqual:large] &&
                              [[YYDiskCache getExtendedDataFromObject:read].utf8String isEqual:@"more"]);
  [disk removeAllObjects];
  OK("disk cache emptied", disk.totalCount == 0 && ![disk containsObjectForKey:@"s"]);
  YYCache *both = [YYCache cacheWithPath:folder(@"both")];
  [both setObject:@{ @"a" : @1 } forKey:@"d"];
  [both.memoryCache removeAllObjects];
  OK("cache of both", [(id)[both objectForKey:@"d"] isEqual:@{
                        @"a" : @1
                      }] &&
                          [both.memoryCache containsObjectForKey:@"d"]);
}

static void bytes(void) {
  OK("digests", [@"abc".md2String isEqual:@"da853b0d3f88d99b30283a69e6ded6bb"] &&
                    [@"abc".md4String isEqual:@"a448017aaf21d8525fc10ae87aa6729d"] &&
                    [@"abc".md5String isEqual:@"900150983cd24fb0d6963f7d28e17f72"] &&
                    [@"abc".sha1String isEqual:@"a9993e364706816aba3e25717850c26c9cd0d89d"] &&
                    [@"abc".sha224String hasPrefix:@"23097d223405d8228642a477bda255b3"] &&
                    [@"abc".crc32String isEqual:@"352441c2"]);
  OK("HMAC",
     [[@"what do ya want for nothing?" hmacSHA256StringWithKey:@"Jefe"] hasPrefix:@"5bdcc146bf60754e6a042426089575c7"]);
  NSData *key = [@"0123456789abcdef0123456789abcdef" dataValue], *iv = [@"0123456789abcdef" dataValue],
         *text = [@"a secret" dataValue];
  NSData *shut = [text aes256EncryptWithKey:key iv:iv];
  OK("AES", shut.length == 16 && [[shut aes256DecryptWithkey:key iv:iv] isEqual:text]);
  NSMutableData *zeros = [NSMutableData dataWithLength:100000];
  OK("gzip and zlib", [zeros gzipDeflate].length < 1000 && [[[zeros gzipDeflate] gzipInflate] isEqual:zeros] &&
                          [[[zeros zlibDeflate] zlibInflate] isEqual:zeros]);
  OK("hexadecimal and base 64", [[[NSData dataWithHexString:@"00ff10"] hexString] isEqual:@"00FF10"] &&
                                    [@"hi there".base64EncodedString isEqual:@"aGkgdGhlcmU="]);
  OK("addresses and HTML", [@"a b&c/ü".stringByURLEncode isEqual:@"a%20b%26c/%C3%BC"] &&
                               [@"a%20b%26c%2F%C3%BC".stringByURLDecode isEqual:@"a b&c/ü"] &&
                               [@"<a>&'\"".stringByEscapingHTML isEqual:@"&lt;a&gt;&amp;&apos;&quot;"]);
  OK("strings", [@"0x1F".numberValue isEqual:@31] && [@"  x ".stringByTrim isEqual:@"x"] &&
                    [[NSString stringWithUTF32Char:0x1F600] isEqual:@"😀"] &&
                    [[@"a1b22" stringByReplacingRegex:@"\\d+" options:0 withString:@"#"] isEqual:@"a#b#"]);
  NSString *file = folder(@"hash");
  [[@"abc" dataValue] writeToFile:file atomically:YES];
  YYFileHash *hash = [YYFileHash hashForFile:file types:YYFileHashTypeMD5 | YYFileHashTypeSHA1 | YYFileHashTypeCRC32];
  OK("digest of a file", [hash.md5String isEqual:@"abc".md5String] && [hash.sha1String isEqual:@"abc".sha1String]);
  OK("plists and dates",
     [[NSDictionary dictionaryWithPlistString:[@{
                      @"k" : @[ @1 ]
                    } plistString]] isEqual:@{
       @"k" : @[ @1 ]
     }] &&
         [[NSDate dateWithTimeIntervalSince1970:0] dateByAddingMonths:1].timeIntervalSince1970 == 31 * 86400);
}

// The colour at a point of an image, as 0xRRGGBBAA.
static uint32_t at(UIImage *image, CGFloat x, CGFloat y) {
  uint8_t p[4] = {0, 0, 0, 0};
  CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
  CGContextRef c = CGBitmapContextCreate(p, 1, 1, 8, 4, rgb, kCGImageAlphaPremultipliedLast);
  CGColorSpaceRelease(rgb);
  CGFloat w = CGImageGetWidth(image.CGImage), h = CGImageGetHeight(image.CGImage);
  CGContextDrawImage(c, CGRectMake(-floor(x * image.scale), floor(y * image.scale) + 1 - h, w, h), image.CGImage);
  CGContextRelease(c);
  for (int i = 0; i < 3 && p[3]; i++) p[i] = (uint8_t)MIN(255, (p[i] * 255 + p[3] / 2) / p[3]);
  return (uint32_t)p[0] << 24 | (uint32_t)p[1] << 16 | (uint32_t)p[2] << 8 | p[3];
}

static void images(void) {
  UIImage *pair = [UIImage imageWithSize:CGSizeMake(20, 10) drawBlock:^(CGContextRef c) {
    [UIColor.redColor setFill];
    CGContextFillRect(c, CGRectMake(0, 0, 10, 10));
    [UIColor.blueColor setFill];
    CGContextFillRect(c, CGRectMake(10, 0, 10, 5));
  }];
  OK("a picture that is drawn", at(pair, 5, 5) == 0xff0000ff && at(pair, 15, 2) == 0x0000ffff && at(pair, 15, 8) == 0);
  UIImage *left = [pair imageByRotateLeft90], *right = [pair imageByRotateRight90],
          *flat = [pair imageByFlipHorizontal];
  OK("turned", CGSizeEqualToSize(left.size, CGSizeMake(10, 20)) && at(left, 5, 15) == 0xff0000ff &&
                   at(left, 2, 5) == 0x0000ffff && at(right, 5, 5) == 0xff0000ff && at(right, 8, 15) == 0x0000ffff);
  OK("mirrored", at(flat, 15, 5) == 0xff0000ff && at(flat, 5, 2) == 0x0000ffff &&
                     at([pair imageByFlipVertical], 15, 8) == 0x0000ffff);
  OK("round, cut, tinted", at([pair imageByRoundCornerRadius:4], 0, 0) == 0 &&
                               at([pair imageByCropToRect:CGRectMake(10, 0, 5, 5)], 2, 2) == 0x0000ffff &&
                               at([pair imageByTintColor:UIColor.greenColor], 5, 5) == 0x00ff00ff);
  UIImage *grey = [pair imageByGrayscale];
  OK("grey", (at(grey, 5, 5) >> 24) == (at(grey, 5, 5) >> 8 & 255) && (at(grey, 5, 5) >> 24) < 200);
  UIImage *blurred = [pair imageByBlurRadius:4 tintColor:nil tintMode:0 saturation:1 maskImage:nil];
  uint32_t mixed = at(blurred, 10 * pair.scale / blurred.scale, 2);
  OK("blurred", (mixed >> 24) > 40 && (mixed >> 24) < 215 && (mixed >> 8 & 255) > 40);
  NSData *png = [YYImageEncoder encodeImage:pair type:YYImageTypePNG quality:1];
  YYImageDecoder *decoder = [YYImageDecoder decoderWithData:png scale:pair.scale];
  OK("PNG", YYImageDetectType((__bridge CFDataRef)png) == YYImageTypePNG && decoder.frameCount == 1 &&
                decoder.width == 20 * pair.scale &&
                at([decoder frameAtIndex:0 decodeForDisplay:YES].image, 15, 2) == 0x0000ffff);
  for (NSNumber *type in @[ @(YYImageTypePNG), @(YYImageTypeGIF) ]) {
    YYImageEncoder *e = [[YYImageEncoder alloc] initWithType:type.unsignedIntegerValue];
    e.loopCount = 3;
    [e addImage:[UIImage imageWithColor:UIColor.redColor size:CGSizeMake(8, 8)] duration:0.1];
    [e addImage:[UIImage imageWithColor:UIColor.blueColor size:CGSizeMake(8, 8)] duration:0.3];
    YYImageDecoder *d = [YYImageDecoder decoderWithData:[e encode] scale:1];
    OK("two frames", d.frameCount == 2 && d.loopCount == 3 && fabs([d frameDurationAtIndex:1] - 0.3) < 0.001 &&
                     at([d frameAtIndex:1 decodeForDisplay:YES].image, 4, 4) == 0x0000ffff);
  }
  for (NSString *name in @[ @"mew_progressive.jpg", @"mew_baseline.jpg", @"mew_interlaced.png", @"mew_baseline.png" ]) {
    CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)[NSData dataNamed:name], NULL);
    NSDictionary *p = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(source, 0, NULL));
    if (source) CFRelease(source);
    BOOL passes = [p[(id)kCGImagePropertyJFIFDictionary][(id)kCGImagePropertyJFIFIsProgressive] boolValue] ||
                  [p[(id)kCGImagePropertyPNGDictionary][(id)kCGImagePropertyPNGInterlaceType] boolValue];
    OK("whether a picture comes in passes", p && passes == ![name containsString:@"baseline"]);
  }
  // Every layout of 32 bits, by hand: red 200, green 100, blue 50, half covered.
  CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
  struct { CGBitmapInfo info; uint8_t p[4];
  } layouts[] = {
      {kCGImageAlphaLast, {200, 100, 50, 128}},
      {kCGImageAlphaFirst, {128, 200, 100, 50}},
      {kCGImageAlphaPremultipliedLast, {100, 50, 25, 128}},
      {kCGImageAlphaPremultipliedFirst, {128, 100, 50, 25}},
      {kCGImageAlphaFirst | kCGBitmapByteOrder32Little, {50, 100, 200, 128}},
      {kCGImageAlphaLast | kCGBitmapByteOrder32Little, {128, 50, 100, 200}},
      {kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little, {25, 50, 100, 128}},
      {kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Little, {128, 25, 50, 100}},
      {kCGImageAlphaNoneSkipLast, {200, 100, 50, 9}},
      {kCGImageAlphaNoneSkipFirst | kCGBitmapByteOrder32Little, {50, 100, 200, 9}},
  };
  for (size_t i = 0; i < sizeof layouts / sizeof *layouts; i++) {
    CGDataProviderRef provider =
        CGDataProviderCreateWithCFData((__bridge CFDataRef)[NSData dataWithBytes:layouts[i].p length:4]);
    CGImageRef one =
        CGImageCreate(1, 1, 8, 32, 4, rgb, layouts[i].info, provider, NULL, false, kCGRenderingIntentDefault);
    CGImageRef copy = YYCGImageCreateDecodedCopy(one, NO), shown = YYCGImageCreateDecodedCopy(one, YES);
    uint32_t a = at([UIImage imageWithCGImage:copy], 0, 0), b = at([UIImage imageWithCGImage:shown], 0, 0);
    BOOL solid = i >= 8;
    BOOL (^near)(uint32_t) = ^BOOL(uint32_t c) {
      int want[4] = {200, 100, 50, solid ? 255 : 128};
      for (int k = 0; k < 4; k++) if (abs((int)(c >> (24 - 8 * k) & 255) - want[k]) > 2) return NO;
      return YES;
    };
    OK("a bitmap's layout", near(a) && near(b));
    if (!near(a) || !near(b)) NSLog(@"layout %zu: %08x %08x", i, a, b);
    CGImageRelease(one);
    CGImageRelease(copy);
    CGImageRelease(shown);
    CGDataProviderRelease(provider);
  }
  CGColorSpaceRelease(rgb);
  NSMutableData *pdf = [NSMutableData data];
  UIGraphicsBeginPDFContextToData(pdf, CGRectMake(0, 0, 40, 40), nil);
  UIGraphicsBeginPDFPage();
  [UIColor.greenColor setFill];
  UIRectFill(CGRectMake(0, 0, 40, 20));
  UIGraphicsEndPDFContext();
  OK("a PDF is written", pdf.length > 100 && !memcmp(pdf.bytes, "%PDF-", 5));
  OK("an emoji", [UIImage imageWithEmoji:@"😀" size:40].size.width > 20);
  uint32_t mix =
      [[UIColor colorWithRGB:0x804020] colorByAddColor:UIColor.whiteColor blendMode:kCGBlendModeMultiply].rgbValue;
  OK("colours", [UIColor colorWithHexString:@"#00ff88"].rgbValue == 0x00ff88 &&
                    [[UIColor colorWithRGBA:0x11223380].hexStringWithAlpha isEqual:@"11223380"] && mix == 0x804020);
}

static void tools(void) {
  YYThreadSafeArray *array = [YYThreadSafeArray arrayWithObjects:@3, @1, @2, nil];
  YYThreadSafeDictionary *dictionary = [YYThreadSafeDictionary dictionary];
  dispatch_apply(200, dispatch_get_global_queue(0, 0), ^(size_t i) {
    [array addObject:@(i)];
    dictionary[@(i)] = @(i * 2);
  });
  OK("safe containers", array.count == 203 && dictionary.count == 200 && [dictionary[@100] isEqual:@200] &&
                            [[array sortedArrayUsingSelector:@selector(compare:)][0] isEqual:@0]);
  YYDispatchQueuePool *pool = [[YYDispatchQueuePool alloc] initWithName:@"test"
                                                             queueCount:3
                                                                    qos:NSQualityOfServiceUtility];
  NSMutableSet *queues = [NSMutableSet set];
  for (int i = 0; i < 6; i++) [queues addObject:[NSValue valueWithNonretainedObject:pool.queue]];
  OK("queues of a pool", queues.count == 3);
  NSObject *target = [[NSObject alloc] init];
  YYWeakProxy *proxy = [YYWeakProxy proxyWithTarget:target];
  OK("a proxy",
     [(id)proxy isEqual:target] && [(id)proxy hash] == target.hash && [(id)proxy isKindOfClass:NSObject.class]);
  __block NSString *seen = nil;
  Author *a = [[Author alloc] init];
  [a addObserverBlockForKeyPath:@"name"
                          block:^(id obj, id old, id new) {
                            seen = [NSString stringWithFormat:@"%@>%@", old, new];
                          }];
  a.name = @"x";
  a.name = @"y";
  [a removeObserverBlocks];
  a.name = @"z";
  OK("observed with a block", [seen isEqual:@"x>y"]);
  OK("called by name",
     [[@"abc" performSelectorWithArgs:@selector(substringWithRange:), NSMakeRange(1, 2)] isEqual:@"bc"]);
  [YYKeychain deletePasswordForService:@"yy" account:@"me"];
  [YYKeychain setPassword:@"one" forService:@"yy" account:@"me"];
  [YYKeychain setPassword:@"two" forService:@"yy" account:@"me"];
  OK("the keychain", [[YYKeychain getPasswordForService:@"yy" account:@"me"] isEqual:@"two"] &&
                         [YYKeychain deletePasswordForService:@"yy" account:@"me"]);
  UIDevice *device = UIDevice.currentDevice;
  OK("the device",
     device.machineModelName.length && device.diskSpace > device.diskSpaceUsed && device.memoryTotal > 0 &&
         device.cpuCount > 0 && device.cpuUsagePerProcessor.count == device.cpuCount &&
         UIApplication.sharedApplication.memoryUsage > 0 && UIApplication.sharedApplication.cpuUsage >= 0);
  UIBezierPath *path = [UIBezierPath bezierPathWithText:@"I" font:[UIFont boldSystemFontOfSize:40]];
  OK("the outline of a letter", path.bounds.size.height > 20 && path.bounds.size.width < 20);
  UIView *view = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 30, 30)];
  view.backgroundColor = UIColor.redColor;
  OK("a view as image and PDF", at([view snapshotImage], 15, 15) == 0xff0000ff && [view snapshotPDF].length > 100);
  view.layer.transformRotation = 1;
  OK("a layer's values", fabs(view.layer.transformRotation - 1) < 1e-6);
}

static void texts(void) {
  NSMutableAttributedString *text = [[NSMutableAttributedString alloc] initWithString:@"Some text with a picture "];
  text.font = [UIFont systemFontOfSize:18];
  text.lineSpacing = 4;
  YYTextBorder *border = [YYTextBorder borderWithLineStyle:YYTextLineStyleSingle
                                                 lineWidth:1
                                               strokeColor:UIColor.redColor];
  [text setTextBorder:border range:NSMakeRange(0, 4)];
  [text
      appendAttributedString:[NSAttributedString attachmentStringWithContent:[UIImage imageWithColor:UIColor.redColor
                                                                                                size:CGSizeMake(30, 30)]
                                                                 contentMode:UIViewContentModeCenter
                                                              attachmentSize:CGSizeMake(30, 30)
                                                                 alignToFont:text.font
                                                                   alignment:YYTextVerticalAlignmentCenter]];
  NSAttributedString *back = [NSAttributedString unarchiveFromData:[text archiveToData]];
  YYTextAttachment *picture = [back attribute:YYTextAttachmentAttributeName atIndex:back.length - 1];
  CTRunDelegateRef delegate =
      (__bridge CTRunDelegateRef)[back attribute:(id)kCTRunDelegateAttributeName atIndex:back.length - 1];
  OK("attributed text archived",
     [back.string isEqual:text.string] && back.font.pointSize == 18 && back.lineSpacing == 4 &&
         ((YYTextBorder *)[back attribute:YYTextBorderAttributeName atIndex:0]).lineStyle == border.lineStyle &&
         [picture.content isKindOfClass:UIImage.class] && delegate);
  YYTextLayout *layout = [YYTextLayout layoutWithContainerSize:CGSizeMake(1000, 1000) text:back];
  YYTextLine *line = layout.lines.firstObject;
  CGRect place = [layout.attachmentRects.firstObject CGRectValue];
  OK("an attachment takes its room", layout.lines.count == 1 && layout.attachments.count == 1 &&
                                         fabs(place.size.width - 30) < 0.5 && fabs(place.size.height - 30) < 0.5 &&
                                         line.height >= 30 &&
                                         fabs(CGRectGetMaxX(line.bounds) - CGRectGetMaxX(place)) < 0.5);
  NSMutableAttributedString *words = [[NSMutableAttributedString alloc]
      initWithString:[@"" stringByPaddingToLength:600 withString:@"word " startingAtIndex:0]];
  words.font = [UIFont systemFontOfSize:12];
  YYTextContainer *container = [YYTextContainer containerWithSize:CGSizeMake(300, 1000)];
  container.exclusionPaths = @[ [UIBezierPath bezierPathWithRect:CGRectMake(100, 20, 100, 40)] ];
  layout = [YYTextLayout layoutWithContainer:container text:words];
  NSUInteger parted = 0, over = 0;
  for (YYTextLine *l in layout.lines) {
    if (CGRectGetMinX(l.bounds) >= 199) parted++;
    CGRect hole = CGRectInset(CGRectMake(100, 20, 100, 40), 1, 1);
    CGRect ink = CGRectMake(l.left, l.top, l.lineWidth - l.trailingWhitespaceWidth, l.height);
    if (CGRectIntersectsRect(hole, ink)) over++;
  }
  OK("text around a hole", parted >= 2 && over == 0 && layout.rowCount < layout.lines.count);
  container = [YYTextContainer containerWithSize:CGSizeMake(300, 1000)];
  container.maximumNumberOfRows = 2;
  container.truncationType = YYTextTruncationTypeEnd;
  layout = [YYTextLayout layoutWithContainer:container text:words];
  OK("two rows and a token", layout.rowCount == 2 && layout.truncatedLine && layout.truncatedLine.width <= 300 &&
                                 layout.visibleRange.length < words.length);
  // Without a path YYText asks for columns in a very wide box since iOS 10 and then finds none in its own.
  container = [YYTextContainer containerWithSize:CGSizeMake(300, 1000)];
  container.exclusionPaths = @[ [UIBezierPath bezierPathWithRect:CGRectMake(0, 990, 5, 5)] ];
  container.verticalForm = YES;
  layout = [YYTextLayout layoutWithContainer:container text:words];
  OK("columns from the right", layout.lines.firstObject.bounds.origin.x > 270 &&
                                   layout.lines.firstObject.height > 500 &&
                                   layout.lines[1].bounds.origin.x < layout.lines[0].bounds.origin.x);
}

NSString *Values(void) {
  good = all = 0;
  bad = [NSMutableArray array];
  models();
  caches();
  bytes();
  images();
  tools();
  texts();
  for (NSString *b in bad) NSLog(@"not right: %@", b);
  return [NSString stringWithFormat:@"%lu of %lu right%@%@", (unsigned long)good, (unsigned long)all,
                                    bad.count ? @"; not: " : @"", [bad componentsJoinedByString:@", "]];
}
