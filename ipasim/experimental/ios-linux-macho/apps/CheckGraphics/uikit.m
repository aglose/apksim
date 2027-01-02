#import "check.h"
#import <ImageIO/ImageIO.h>
#import <UIKit/UIKit.h>
#import <UIKit/UIFontDescriptor.h>
#import <UIKit/UIFontMetrics.h>

static UIColor *resolved(UIColor *c, UIUserInterfaceStyle style) {
  return [c resolvedColorWithTraitCollection:[UITraitCollection traitCollectionWithUserInterfaceStyle:style]];
}
#define COLOR(c, R, G, B, A, name)                                                                    \
  do {                                                                                                \
    CGFloat r = -1, g = -1, b = -1, a = -1;                                                           \
    BOOL ok = [(c) getRed:&r green:&g blue:&b alpha:&a];                                              \
    CHECK(ok &&fabs(r * 255 - (R)) < 0.6 && fabs(g * 255 - (G)) < 0.6 && fabs(b * 255 - (B)) < 0.6 && \
              fabs(a - (A)) < 0.005,                                                                  \
          name, "got %g %g %g %g", r * 255, g * 255, b * 255, a);                                     \
  } while (0)

static void colors(void) {
  COLOR([UIColor redColor], 255, 0, 0, 1, "redColor");
  COLOR([UIColor brownColor], 153, 102, 51, 1, "brownColor");
  CGFloat w = 0, h = 0, s = 0, v = 0, a = 0;
  CHECK([[UIColor darkGrayColor] getWhite:&w alpha:&a] && fabs(w - 1.0 / 3) < 1e-3, "getWhite:", "%g", w);
  CHECK(![[UIColor redColor] getWhite:&w alpha:&a], "getWhite: of red", "YES");
  CHECK(CGColorGetNumberOfComponents([UIColor blackColor].CGColor) == 2, "gray colours have two components", "%zu",
        CGColorGetNumberOfComponents([UIColor blackColor].CGColor));
  CHECK(CGColorGetNumberOfComponents([UIColor redColor].CGColor) == 4, "RGB colours have four components", "wrong");
  [[UIColor colorWithRed:0.2 green:0.4 blue:0.6 alpha:0.5] getHue:&h saturation:&s brightness:&v alpha:&a];
  CHECK(fabs(h - 210 / 360.0) < 1e-6 && fabs(s - 2 / 3.0) < 1e-6 && fabs(v - 0.6) < 1e-6 && a == 0.5,
        "getHue:", "%g %g %g %g", h, s, v, a);
  COLOR([UIColor colorWithHue:1 / 3.0 saturation:1 brightness:1 alpha:1], 0, 255, 0, 1, "colorWithHue:");
  SAME([UIColor colorWithRed:1 green:0 blue:0 alpha:1], [UIColor redColor], "isEqual:");
  CHECK(![[UIColor colorWithWhite:0 alpha:1] isEqual:[UIColor whiteColor]], "isEqual: other colours", "equal");
  COLOR(resolved([UIColor systemBlueColor], UIUserInterfaceStyleLight), 0, 122, 255, 1, "systemBlue light");
  COLOR(resolved([UIColor systemBlueColor], UIUserInterfaceStyleDark), 10, 132, 255, 1, "systemBlue dark");
  COLOR(resolved([UIColor labelColor], UIUserInterfaceStyleDark), 255, 255, 255, 1, "label dark");
  COLOR(resolved([UIColor secondaryLabelColor], UIUserInterfaceStyleLight), 60, 60, 67, 0.6, "secondaryLabel light");
  COLOR(resolved([UIColor systemBackgroundColor], UIUserInterfaceStyleDark), 0, 0, 0, 1, "systemBackground dark");
  COLOR(resolved([UIColor separatorColor], UIUserInterfaceStyleLight), 60, 60, 67, 0.29, "separator light");
  SAME([UIColor systemRedColor], [UIColor systemRedColor], "a system colour equals itself");
  UIColor *mine = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t) {
    return t.userInterfaceStyle == UIUserInterfaceStyleDark ? [UIColor whiteColor] : [UIColor redColor];
  }];
  COLOR(resolved(mine, UIUserInterfaceStyleDark), 255, 255, 255, 1, "colorWithDynamicProvider: dark");
  COLOR(resolved([mine colorWithAlphaComponent:0.5], UIUserInterfaceStyleLight), 255, 0, 0, 0.5,
        "colorWithAlphaComponent: stays dynamic");
  __block CGFloat dark = 0;
  [[UITraitCollection traitCollectionWithUserInterfaceStyle:UIUserInterfaceStyleDark] performAsCurrentTraitCollection:^{
    CGFloat r, g, b, a;
    [mine getRed:&r green:&g blue:&b alpha:&a];
    dark = g;
  }];
  CHECK(dark == 1, "dynamic colours follow the current traits", "green %g", dark);
}

static void fonts(void) {
  UIFont *f = [UIFont systemFontOfSize:17];
  NEAR(f.lineHeight, 20.287, 0.01, "system 17 lineHeight");
  NEAR(f.ascender, 16.186, 0.01, "system 17 ascender");
  NEAR(f.descender, -4.1, 0.01, "system 17 descender");
  NEAR(f.capHeight, 11.978, 0.02, "system 17 capHeight");
  NEAR(f.leading, 0, 0.01, "system 17 leading");
  SAME(f, [UIFont systemFontOfSize:17], "fonts of the same face and size are equal");
  CHECK(![f isEqual:[UIFont boldSystemFontOfSize:17]], "bold is another font", "equal");
  SAME([UIFont systemFontOfSize:12 weight:UIFontWeightBold], [UIFont boldSystemFontOfSize:12],
       "weight bold is boldSystemFont");
  CHECK([f.fontName hasPrefix:@".SFUI"], "system font name", "%s", f.fontName.UTF8String);
  SAME([UIFont fontWithName:@"HelveticaNeue-Bold" size:10].familyName, @"Helvetica Neue", "HelveticaNeue-Bold family");
  SAME([UIFont fontWithName:@"Georgia" size:10].fontName, @"Georgia", "Georgia");
  CHECK(![UIFont fontWithName:@"NoSuchFont" size:10], "unknown font", "not nil");
  CHECK([[UIFont familyNames] containsObject:@"Courier New"], "familyNames", "no Courier New");
  CHECK([[UIFont fontNamesForFamilyName:@"Helvetica Neue"] containsObject:@"HelveticaNeue-Light"],
        "fontNamesForFamilyName:", "no light");
  UIFontDescriptor *d = f.fontDescriptor;
  CHECK(d.pointSize == 17 && !(d.symbolicTraits & UIFontDescriptorTraitBold), "fontDescriptor", "wrong");
  UIFont *bold = [UIFont fontWithDescriptor:[d fontDescriptorWithSymbolicTraits:UIFontDescriptorTraitBold] size:0];
  CHECK(bold.pointSize == 17 && (bold.fontDescriptor.symbolicTraits & UIFontDescriptorTraitBold), "bold by traits",
        "%s", bold.description.UTF8String);
  UIFontDescriptor *semi = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold].fontDescriptor;  // it keeps its weight
  for (int i = 0; i < 2; i++)
    SAME([UIFont fontWithDescriptor:[semi fontDescriptorWithSymbolicTraits:UIFontDescriptorTraitBold | (i ? UIFontDescriptorTraitItalic : 0)] size:0].fontName,
         i ? @".SFUI-SemiboldItalic" : @".SFUI-Semibold", "semibold by traits");
  UIFontDescriptor *round = [d fontDescriptorWithDesign:UIFontDescriptorSystemDesignRounded];
  CHECK(!([round fontDescriptorWithSymbolicTraits:UIFontDescriptorTraitItalic].symbolicTraits & UIFontDescriptorTraitItalic), "rounded italics", "are there");
  UIFont *mono = [UIFont monospacedSystemFontOfSize:14 weight:UIFontWeightRegular];
  NEAR([@"iiii" sizeWithAttributes:@{NSFontAttributeName : mono}].width,
       [@"WWWW" sizeWithAttributes:@{NSFontAttributeName : mono}].width, 0.01, "monospaced");
  UIFont *digits = [UIFont monospacedDigitSystemFontOfSize:14 weight:UIFontWeightRegular];
  NEAR([@"1111" sizeWithAttributes:@{NSFontAttributeName : digits}].width,
       [@"8888" sizeWithAttributes:@{NSFontAttributeName : digits}].width, 0.01, "monospaced digits");

  static const struct { NSString *__unsafe_unretained style; CGFloat size;
  } styles[] = {{@"UICTFontTextStyleBody", 17},
                {@"UICTFontTextStyleTitle0", 34},
                {@"UICTFontTextStyleTitle1", 28},
                {@"UICTFontTextStyleFootnote", 13},
                {@"UICTFontTextStyleCaption2", 11}};
  for (int i = 0; i < 5; i++)
    NEAR([UIFont preferredFontForTextStyle:styles[i].style].pointSize, styles[i].size, 0, styles[i].style.UTF8String);
  SAME(UIFontTextStyleLargeTitle, @"UICTFontTextStyleTitle0", "UIFontTextStyleLargeTitle");
  UITraitCollection *big =
      [UITraitCollection traitCollectionWithPreferredContentSizeCategory:UIContentSizeCategoryAccessibilityExtraLarge];
  NEAR([UIFont preferredFontForTextStyle:UIFontTextStyleBody compatibleWithTraitCollection:big].pointSize, 40, 0,
       "body at AX3");
  NEAR([[UIFontMetrics defaultMetrics] scaledValueForValue:100 compatibleWithTraitCollection:big], 235, 1,
       "UIFontMetrics");
}

void colors_and_fonts(void) {
  colors();
  fonts();
}

// ---- Images ----

static UIImage *quadrants(CGFloat scale) {  // 20 x 10 points: red green over blue white
  UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat preferredFormat];
  f.scale = scale;
  return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(20, 10)
                                                 format:f] imageWithActions:^(UIGraphicsImageRendererContext *c) {
    NSArray *all = @[ [UIColor redColor], [UIColor greenColor], [UIColor blueColor], [UIColor whiteColor] ];
    for (int i = 0; i < 4; i++) {
      [all[i] setFill];
      [c fillRect:CGRectMake(i % 2 * 10, i / 2 * 5, 10, 5)];
    }
  }];
}
static UIImage *drawn(CGSize size, void (^block)(void)) {
  UIGraphicsBeginImageContextWithOptions(size, NO, 1);
  block();
  UIImage *i = UIGraphicsGetImageFromCurrentImageContext();
  UIGraphicsEndImageContext();
  return i;
}
static void corners(UIImage *image, const char *name,
                    const char *want) {  // top left, top right, bottom left, bottom right
  CGImageRef cg = image.CGImage;
  int w = (int)CGImageGetWidth(cg), h = (int)CGImageGetHeight(cg);
  char got[5] = "";
  for (int i = 0; i < 4; i++) {
    Px p = pixel(cg, i % 2 ? w - w / 4 : w / 4, i / 2 ? h - h / 4 : h / 4);
    got[i] = p.a < 128 ? '.' : p.r > 128 && p.g > 128 ? 'W' : p.r > 128 ? 'R' : p.g > 128 ? 'G' : p.b > 128 ? 'B' : 'K';
  }
  CHECK(!strcmp(got, want), name, "got %s, expected %s", got, want);
}

// A symbol that is drawn again for another configuration keeps what it was given besides.
static void symbols_again(void) {
  UIColor *red = [UIColor redColor], *blue = [UIColor blueColor];
  UIImageSymbolConfiguration *big = [UIImageSymbolConfiguration configurationWithPointSize:60];
  UIImage *plain = [UIImage systemImageNamed:@"star.fill"];
  UIImage *star = [plain imageWithTintColor:red renderingMode:UIImageRenderingModeAlwaysOriginal];
  UIImage *all[] = {[star imageByApplyingSymbolConfiguration:big], [star imageWithConfiguration:big],
                    [[star imageByApplyingSymbolConfiguration:big]
                        imageByApplyingSymbolConfiguration:[UIImageSymbolConfiguration
                                                               configurationWithWeight:UIImageSymbolWeightBold]]};
  for (int i = 0; i < 3; i++) {
    CGImageRef cg = all[i].CGImage;
    CHECK(all[i].size.width > 3 * plain.size.width, "a tinted symbol gets its configuration", "%d: %g wide", i,
          all[i].size.width);
    CHECK(all[i].renderingMode == UIImageRenderingModeAlwaysOriginal, "and keeps its rendering mode", "%d: %d", i,
          (int)all[i].renderingMode);
    PIXEL(pixel(cg, (int)CGImageGetWidth(cg) / 2, (int)CGImageGetHeight(cg) / 2), 255, 0, 0, 255, 0,
          "a tinted symbol keeps its tint");
  }
  UIImageView *view = [[UIImageView alloc] initWithImage:star];
  view.preferredSymbolConfiguration = big;
  view.frame = CGRectMake(0, 0, 80, 80);
  view.contentMode = UIViewContentModeCenter;
  UIImage *shown = drawn(CGSizeMake(80, 80), ^{ [view.layer renderInContext:UIGraphicsGetCurrentContext()]; });
  PIXEL(pixel(shown.CGImage, 40, 40), 255, 0, 0, 255, 0, "a tinted symbol with a preferredSymbolConfiguration");

  // The colour of a configuration goes with it, and comes with it.
  UIImageSymbolConfiguration *blues = [UIImageSymbolConfiguration configurationWithHierarchicalColor:blue];
  UIImage *other = [star imageByApplyingSymbolConfiguration:blues];
  PIXEL(pixel(other.CGImage, (int)CGImageGetWidth(other.CGImage) / 2, (int)CGImageGetHeight(other.CGImage) / 2), 0, 0,
        255, 255, 0, "a configuration's colour in place of a tint");
  UIImage *back = [[plain imageWithConfiguration:blues] imageWithConfiguration:big];
  CHECK(back.renderingMode == UIImageRenderingModeAutomatic, "a configuration without a colour after one with it", "%d",
        (int)back.renderingMode);

  UIImage *turned = [[plain imageWithHorizontallyFlippedOrientation] imageFlippedForRightToLeftLayoutDirection];
  turned = [[turned imageWithAlignmentRectInsets:UIEdgeInsetsMake(1, 2, 3, 4)] imageByApplyingSymbolConfiguration:big];
  CHECK(turned.imageOrientation == UIImageOrientationUpMirrored && turned.flipsForRightToLeftLayoutDirection &&
            turned.alignmentRectInsets.right == 4,
        "a symbol drawn again stays turned, with its insets", "%d %d %g", (int)turned.imageOrientation,
        turned.flipsForRightToLeftLayoutDirection, turned.alignmentRectInsets.right);
}

@interface UIImage (Tinted)
- (CGImageRef)_apxCGImageWithTint:(UIColor *)tint;  // what every view that shows a template image asks for
@end
// One template image shown in several tints by several threads: each has a picture that stays while it draws it.
// Numbers from the simulator (iOS 26): renderInContext: smooths the edge of a picture twice, but once where contentsRect cuts it.
static void edges_in_context(void) {
  static const struct { const char *name; CGRect part; int left, right; } all[] = {
      {"a whole picture", {{0, 0}, {1, 1}}, 131, 131}, {"cut at both sides", {{0.25, 0}, {0.5, 1}}, 77, 77}, {"cut at the right", {{0, 0}, {0.5, 1}}, 131, 77},
      {"padded at the right", {{0, 0}, {2, 1}}, 77, 77}};
  UIImage *red = drawn(CGSizeMake(4, 4), ^{ [[UIColor redColor] setFill], UIRectFill(CGRectMake(0, 0, 4, 4)); });
  for (size_t i = 0; i < sizeof all / sizeof *all; i++) {
    CALayer *outer = [CALayer layer], *l = [CALayer layer];
    outer.frame = CGRectMake(0, 0, 8, 8);
    l.frame = CGRectMake(1.3, 1.3, 4.4, 4.4);
    l.contents = (__bridge id)red.CGImage;
    l.contentsRect = all[i].part;
    [outer addSublayer:l];
    UIImage *page = drawn(CGSizeMake(8, 8), ^{
      [[UIColor whiteColor] setFill], UIRectFill(CGRectMake(0, 0, 8, 8));
      [outer renderInContext:UIGraphicsGetCurrentContext()];
    });
    NEAR(pixel(page.CGImage, 1, 3).g, all[i].left, 3, all[i].name);
    NEAR(pixel(page.CGImage, 5, 3).g, all[i].right, 3, all[i].name);
    NEAR(pixel(page.CGImage, 3, 3).g, 0, 0, all[i].name);
  }
}

static void tints_at_once(UIImage *shape) {
  UIImage *template = [shape imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
  __block int wrong = 0;
  dispatch_apply(4, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t t) {
    UIColor *color = [UIColor colorWithRed:t & 1 green:t >> 1 blue:1 alpha:1];
    for (int i = 0; i < 300; i++) {
      @autoreleasepool {
        CGImageRef cg = [template _apxCGImageWithTint:color];
        for (volatile int wait = 0; wait < 2000; wait++) {
        }
        Px p = pixel(cg, 2, 2);
        if (p.r != 255 * (int)(t & 1) || p.g != 255 * (int)(t >> 1) || p.b != 255) __sync_fetch_and_add(&wrong, 1);
      }
    }
  });
  CHECK(!wrong, "a template image in four tints at once", "%d pictures of 1200 are wrong", wrong);
}

void images(void) {
  UIImage *q = quadrants(2);
  CHECK(q.size.width == 20 && q.size.height == 10 && q.scale == 2 && CGImageGetWidth(q.CGImage) == 40, "renderer size",
        "%g x %g @%g", q.size.width, q.size.height, q.scale);
  corners(q, "renderer picture", "RGBW");
  corners(drawn(CGSizeMake(40, 40), ^{ [q drawInRect:CGRectMake(0, 0, 40, 40)]; }), "drawInRect:", "RGBW");
  static const struct { UIImageOrientation o; const char *want;
  } turns[] = {{UIImageOrientationDown, "WBGR"},         {UIImageOrientationLeft, "GWRB"},
               {UIImageOrientationRight, "BRWG"},        {UIImageOrientationUpMirrored, "GRWB"},
               {UIImageOrientationDownMirrored, "BWRG"}, {UIImageOrientationLeftMirrored, "RBGW"},
               {UIImageOrientationRightMirrored, "WGBR"}};
  for (int i = 0; i < 7; i++) {
    UIImage *t = [UIImage imageWithCGImage:q.CGImage scale:2 orientation:turns[i].o];
    bool aside = i == 1 || i == 2 || i >= 5;
    CHECK(t.size.width == (aside ? 10 : 20), "turned size", "%d: %g", (int)turns[i].o, t.size.width);
    char name[40];
    snprintf(name, sizeof name, "orientation %d", (int)turns[i].o);
    corners(drawn(t.size, ^{ [t drawAtPoint:CGPointZero]; }), name, turns[i].want);
    UIImage *back = [UIImage imageWithData:UIImageJPEGRepresentation(t, 0.95)];
    CHECK(back.imageOrientation == turns[i].o, "JPEG keeps the orientation", "%d became %d", (int)turns[i].o,
          (int)back.imageOrientation);
    UIImage *png = [UIImage imageWithData:UIImagePNGRepresentation(t)];
    corners(png, "PNG of a turned image", turns[i].want);
  }

  // files
  UIImage *flag = [UIImage imageNamed:@"flag"];
  CGFloat scale = [UIScreen mainScreen].scale;
  CHECK(flag.size.width == 8 && flag.scale == scale, "imageNamed: @2x and @3x", "%g @%g, screen @%g", flag.size.width,
        flag.scale, scale);
  corners(flag, "imageNamed: picture", "RGBW");
  CHECK([UIImage imageNamed:@"flag.png"].scale == scale, "imageNamed: with extension", "wrong scale");
  UIImage *two = [UIImage imageNamed:@"only2x"];
  CHECK(two.size.width == 6 && two.scale == 2, "imageNamed: only @2x", "%g @%g", two.size.width, two.scale);
  CGPathRef kept[20];
  for (int i = 0; i < 20; i++) kept[i] = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(i, 0, 10, 10)].CGPath;
  for (int i = 0; i < 20; i++)
    NEAR(CGPathGetBoundingBox(kept[i]).origin.x, i, 0.01, "a CGPath outlives its bezier path");
  CHECK(![UIImage imageNamed:@"no such image"], "imageNamed: without such a file", "an image");
  CHECK(![UIColor colorNamed:@"no such colour"], "colorNamed: without such a colour", "a colour");
  CHECK(![UIImage imageNamed:@"nothing"], "imageNamed: unknown", "not nil");
  NSString *folder = [NSBundle mainBundle].resourcePath;
  UIImage *turned = [UIImage imageWithContentsOfFile:[folder stringByAppendingPathComponent:@"turned.jpg"]];
  CHECK(turned.imageOrientation == UIImageOrientationRight && turned.size.width == 16 && turned.size.height == 32,
        "EXIF orientation", "%d, %g x %g", (int)turned.imageOrientation, turned.size.width, turned.size.height);
  corners(drawn(turned.size, ^{ [turned drawAtPoint:CGPointZero]; }), "EXIF orientation drawn", "BRWG");
  UIImage *xcode = [UIImage imageNamed:@"xcode"];
  CHECK(CGImageGetWidth(xcode.CGImage) == 8, "PNG made by Xcode", "%zu wide", CGImageGetWidth(xcode.CGImage));
  PIXEL(pixel(xcode.CGImage, 1, 1), 255, 0, 0, 255, 1, "PNG made by Xcode: red");
  PIXEL(pixel(xcode.CGImage, 6, 1), 0, 255, 0, 128, 2, "PNG made by Xcode: half green");
  CHECK(![UIImage imageWithData:[@"not an image" dataUsingEncoding:NSUTF8StringEncoding]], "imageWithData: of junk",
        "not nil");

  // resizable: 9 x 9 with 3-point caps, corners red, edges green, centre blue
  UIImage *nine = drawn(CGSizeMake(9, 9), ^{
    [[UIColor redColor] setFill], UIRectFill(CGRectMake(0, 0, 9, 9));
    [[UIColor greenColor] setFill], UIRectFill(CGRectMake(3, 0, 3, 9)), UIRectFill(CGRectMake(0, 3, 9, 3));
    [[UIColor blueColor] setFill], UIRectFill(CGRectMake(3, 3, 3, 3));
  });
  for (int mode = 0; mode < 2; mode++) {
    UIImage *r = [nine resizableImageWithCapInsets:UIEdgeInsetsMake(3, 3, 3, 3) resizingMode:mode];
    UIImage *big = drawn(CGSizeMake(31, 25), ^{ [r drawInRect:CGRectMake(0, 0, 31, 25)]; });
    PIXEL(pixel(big.CGImage, 1, 1), 255, 0, 0, 255, 0, "resizable corner");
    PIXEL(pixel(big.CGImage, 2, 22), 255, 0, 0, 255, 0, "resizable bottom corner");
    PIXEL(pixel(big.CGImage, 3, 1), 0, 255, 0, 255, 0, "resizable edge");
    PIXEL(pixel(big.CGImage, 27, 24), 0, 255, 0, 255, 0, "resizable edge end");
    PIXEL(pixel(big.CGImage, 15, 12), 0, 0, 255, 255, 0, "resizable centre");
  }

  // templates and tints
  UIImage *shape = drawn(CGSizeMake(10, 10), ^{ [[UIColor redColor] setFill], UIRectFill(CGRectMake(0, 0, 5, 10)); });
  UIImage *green = [shape imageWithTintColor:[UIColor greenColor]];
  PIXEL(pixel(green.CGImage, 2, 2), 0, 255, 0, 255, 0, "imageWithTintColor:");
  PIXEL(pixel(green.CGImage, 7, 2), 0, 0, 0, 0, 0, "imageWithTintColor: outside");
  CHECK([shape imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate].renderingMode ==
            UIImageRenderingModeAlwaysTemplate,
        "renderingMode", "wrong");

  UIImage *star = [UIImage systemImageNamed:@"star.fill"];
  CHECK(star.isSymbolImage && star.size.width > 15 && star.size.width < 25, "systemImageNamed:", "%g wide",
        star.size.width);
  UIImage *large = [UIImage systemImageNamed:@"star.fill"
                           withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:60]];
  CHECK(large.size.width > 3 * star.size.width, "symbol configuration", "%g wide", large.size.width);
  int w = (int)CGImageGetWidth(large.CGImage), h = (int)CGImageGetHeight(large.CGImage);
  CHECK(pixel(large.CGImage, w / 2, h / 2).a == 255 && pixel(large.CGImage, 1, 1).a == 0, "star.fill picture", "wrong");
  symbols_again();
  tints_at_once(shape);
  edges_in_context();
  UIImage *badge = [UIImage systemImageNamed:@"folder.badge.plus" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:60]];
  w = (int)CGImageGetWidth(badge.CGImage);
  h = (int)CGImageGetHeight(badge.CGImage);  // a disc at the lower right, the plus cut out of it
  int dx = (w - h) / 2;
  CHECK(pixel(badge.CGImage, dx + h * 18 / 24, h * 18 / 24).a == 0 &&
            pixel(badge.CGImage, dx + h * 215 / 240, h * 215 / 240).a == 255,
        "folder.badge.plus picture", "wrong");
  // Measured SF Symbol dimensions, baselines, alignment insets, and enclosures (.app, .rectangle).
  UIImage *plus20 = [UIImage systemImageNamed:@"plus"
                            withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:20
                                                                                              weight:UIImageSymbolWeightMedium
                                                                                               scale:UIImageSymbolScaleMedium]];
  NEAR(plus20.size.width, 21.0, 1.0, "plus 20pt medium width");
  NEAR(plus20.size.height, 20.0, 1.0, "plus 20pt medium height");
  CHECK(badge.alignmentRectInsets.right > 5.0, "folder.badge.plus right alignment inset", "%g", badge.alignmentRectInsets.right);
  CHECK([UIImage systemImageNamed:@"plus.app"].size.width > 15, "plus.app enclosure", "no picture");
  CHECK([UIImage systemImageNamed:@"plus.rectangle.fill"].size.width > 18, "plus.rectangle.fill enclosure", "no picture");
  for (NSString *name in @[ @"bell.and.waves.left.and.right.fill", @"moon.zzz.fill", @"carrot.fill", @"note.text",
                             @"bell.badge", @"bell.badge.fill", @"folder.fill.badge.plus", @"person.crop.circle.badge.checkmark" ])
    CHECK([UIImage systemImageNamed:name].size.width > 15, name.UTF8String, "no picture");

  UIImage *moving = [UIImage animatedImageWithImages:@[ q, flag ] duration:1.5];
  CHECK(moving.images.count == 2 && moving.duration == 1.5 && moving.size.width == 20, "animated image", "wrong");
  UIImage *small = [q imageByPreparingThumbnailOfSize:CGSizeMake(10, 10)];
  CHECK(small.size.width == 10 && small.size.height == 5, "thumbnail", "%g x %g", small.size.width, small.size.height);

  NSData *gif = [NSData dataWithContentsOfFile:[folder stringByAppendingPathComponent:@"anim.gif"]];
  CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)gif, NULL);
  CHECK(CGImageSourceGetCount(source) == 3, "GIF frames", "%zu", CGImageSourceGetCount(source));
  SAME((__bridge id)CGImageSourceGetType(source), @"com.compuserve.gif", "GIF type");
  CGImageRef second = CGImageSourceCreateImageAtIndex(source, 1, NULL);
  PIXEL(pixel(second, 5, 3), 0, 255, 0, 255, 1, "GIF second frame");
  CGImageRelease(second);
  NSDictionary *info = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(source, 1, NULL));
  NEAR([info[@"{GIF}"][@"DelayTime"] doubleValue], 0.2, 1e-6, "GIF delay");
  CFRelease(source);
}
