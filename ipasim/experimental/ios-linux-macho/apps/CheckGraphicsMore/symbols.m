// Symbols whose parts have colours of their own.
#import "check.h"

static UIImage *symbol(NSString *name, UIImageSymbolConfiguration *with) {
  UIImageSymbolConfiguration *size = [UIImageSymbolConfiguration configurationWithPointSize:100];
  return [UIImage systemImageNamed:name withConfiguration:[size configurationByApplyingConfiguration:with]];
}
// The colour at a place on the grid of the drawings, 24 high, when the image is shown in a tint.
static Px spot(UIImage *image, double x, double y) {
  UIImageView *v = [[UIImageView alloc] initWithImage:image];
  v.tintColor = [UIColor colorWithRed:0 green:1 blue:1 alpha:1];
  CGContextRef c = bitmap((size_t)ceil(image.size.width), (size_t)ceil(image.size.height));
  CGContextTranslateCTM(c, 0, ceil(image.size.height));
  CGContextScaleCTM(c, 1, -1);
  [v.layer renderInContext:c];
  double k = fmin(image.size.width, image.size.height) / 24;
  double dx = (image.size.width - 24 * k) / 2;
  double dy = (image.size.height - 24 * k) / 2;
  Px p = at(c, (int)(dx + x * k), (int)(dy + y * k));
  CGContextRelease(c);
  return p;
}
void symbols(void) {
  UIColor *red = [UIColor colorWithRed:1 green:0 blue:0 alpha:1], *green = [UIColor colorWithRed:0 green:1 blue:0 alpha:1],
          *blue = [UIColor colorWithRed:0 green:0 blue:1 alpha:1];
  UIImageSymbolConfiguration *two = [UIImageSymbolConfiguration configurationWithPaletteColors:@[ red, green ]];
  UIImage *i = symbol(@"plus.circle.fill", two);
  PIXEL(spot(i, 12, 12), 255, 0, 0, 255, 1, "the sign has the palette's first colour");
  PIXEL(spot(i, 12, 4), 0, 255, 0, 255, 1, "the circle has the second");
  i = symbol(@"plus.circle.fill", [UIImageSymbolConfiguration configurationWithPaletteColors:@[ blue ]]);
  PIXEL(spot(i, 12, 4), 0, 0, 255, 255, 1, "a palette of one colour");
  CHECK(spot(i, 12, 12).a == 0, "the gap in one colour", "%d", spot(i, 12, 12).a);
  i = symbol(@"bell.slash.fill", two) ?: symbol(@"bell.slash", two);
  PIXEL(spot(i, 12, 12), 255, 0, 0, 255, 1, "a slash is in front");
  i = symbol(@"person.fill.badge.plus", [UIImageSymbolConfiguration configurationWithPaletteColors:@[ red, green, blue ]]);
  PIXEL(spot(i, 12, 7), 0, 255, 0, 255, 1, "behind a badge");
  PIXEL(spot(i, 14.2, 18), 255, 0, 0, 255, 1, "a badge");
  // A layer of its own for each arc: with the variable value half of them are faint.
  i = symbol(@"speaker.wave.2", [UIImageSymbolConfiguration configurationWithPaletteColors:@[ red, green, blue ]]);
  Px p = {0};
  int colors = 0;
  CGImageRef cg = i.CGImage;
  for (int k = 0; k < 3; k++) {
    BOOL found = NO;
    for (int x = 0; x < (int)CGImageGetWidth(cg) && !found; x++) {
      p = pixel(cg, x, (int)CGImageGetHeight(cg) / 2);
      found = p.a > 200 && (k == 0 ? p.r : k == 1 ? p.g : p.b) == 255;
    }
    colors += found;
  }
  CHECK(colors == 3, "a colour for each of three layers", "%d", colors);

  i = symbol(@"plus.circle.fill", [UIImageSymbolConfiguration configurationWithHierarchicalColor:red]);
  PIXEL(spot(i, 12, 12), 255, 0, 0, 255, 1, "hierarchical in front");
  PIXEL(spot(i, 12, 4), 255, 0, 0, 128, 2, "hierarchical behind");
  UIImageSymbolConfiguration *many = [UIImageSymbolConfiguration configurationPreferringMulticolor];
  UIImage *badge = symbol(@"person.fill.badge.minus", many);
  p = spot(badge, 14.2, 18);
  CHECK(p.r > 200 && p.g < 100 && p.a == 255, "a red minus", "%d %d %d", p.r, p.g, p.b);
  PIXEL(spot(badge, 12, 7), 0, 255, 255, 255, 1, "the rest has the tint");
  PIXEL(spot([badge imageWithTintColor:blue], 14.2, 18), 0, 0, 255, 255, 1, "a tint of one's own is for all of it");
  PIXEL(spot([badge imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate], 14.2, 18), 0, 255, 255, 255, 1, "as a template");
  UIImage *still = [badge imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
  p = spot(still, 14.2, 18);
  CHECK(p.r > 200 && p.g < 100 && p.a == 255, "a red minus without a tint", "%d %d %d", p.r, p.g, p.b);
  PIXEL(spot(still, 12, 7), 0, 0, 0, 255, 1, "the rest is black");
  UIImage *own = [[symbol(@"heart.fill", nil) imageWithTintColor:blue renderingMode:UIImageRenderingModeAlwaysOriginal]
      imageByApplyingSymbolConfiguration:[UIImageSymbolConfiguration configurationPreferringMonochrome]];
  PIXEL(spot(own, 12, 12), 0, 0, 255, 255, 1, "monochrome keeps the tint");
  PIXEL(spot(symbol(@"folder.fill", many), 12, 16), 0, 255, 255, 255, 1, "a symbol without colours of its own");
  p = spot(symbol(@"heart.fill", many), 12, 12);
  CHECK(p.r > 200 && p.g < 100, "a heart", "%d %d %d", p.r, p.g, p.b);
  UIImageSymbolConfiguration *mono = [many configurationByApplyingConfiguration:[UIImageSymbolConfiguration configurationPreferringMonochrome]];
  PIXEL(spot(symbol(@"heart.fill", mono), 12, 12), 0, 255, 255, 255, 1, "monochrome again");

  CHECK(!([two isEqual:[UIImageSymbolConfiguration configurationWithPaletteColors:@[ red, blue ]]]), "configurations differ", "equal");
  i = symbol(@"plus.circle.fill", two);
  NSData *d = [NSKeyedArchiver archivedDataWithRootObject:i requiringSecureCoding:YES error:NULL];
  UIImage *back = [NSKeyedUnarchiver unarchivedObjectOfClass:[UIImage class] fromData:d error:NULL];
  CHECK([back.symbolConfiguration isEqual:i.symbolConfiguration] && CGSizeEqualToSize(back.size, i.size), "a symbol's archive", "%g high", back.size.height);
  PIXEL(spot(back, 12, 4), 0, 255, 0, 255, 1, "a symbol's colours from an archive");
}
