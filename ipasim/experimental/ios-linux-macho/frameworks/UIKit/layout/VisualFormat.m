// The visual format language of +constraintsWithVisualFormat:options:metrics:views:.
#import "Layout_Private.h"
#import "apx.h"

NSDictionary<NSString *, id> *_NSDictionaryOfVariableBindings(NSString *names, id first, ...) {
  NSMutableDictionary *d = [NSMutableDictionary dictionary];
  va_list args;
  va_start(args, first);
  id value = first;
  for (NSString *name in [names componentsSeparatedByString:@","]) {
    if (!value)
      [NSException raise:NSInvalidArgumentException format:@"NSDictionaryOfVariableBindings: '%@' is nil", name];
    d[[name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet]] = value;
    value = va_arg(args, id);
  }
  va_end(args);
  return d;
}

typedef struct {
  NSLayoutRelation relation;
  double constant;
  __unsafe_unretained id view;
  double multiplier, priority;
} Predicate;
static const Predicate kGap = {NSLayoutRelationEqual, 0, nil, 1, UILayoutPriorityRequired};

@interface ApxVisualFormat : NSObject {
 @public
  NSString *text;
  NSUInteger at;
  NSDictionary *metrics, *views;
}
@end

@implementation ApxVisualFormat
- (void)fail:(NSString *)why {
  NSString *pad = [@"" stringByPaddingToLength:at withString:@" " startingAtIndex:0];
  [NSException raise:NSInvalidArgumentException
              format:@"Unable to parse constraint format: \n%@ \n%@ \n%@^", why, text, pad];
}
- (unichar)peek { return at < text.length ? [text characterAtIndex:at] : 0; }
- (BOOL)take:(unichar)c {
  if ([self peek] != c) return NO;
  at++;
  return YES;
}
- (void)expect:(unichar)c {
  if (![self take:c]) [self fail:[NSString stringWithFormat:@"Expected a '%C' here", c]];
}
static BOOL name_char(unichar c, BOOL first) {
  return c == '_' || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c > 127 ||
         (!first && ((c >= '0' && c <= '9') || c == '.'));
}
- (NSString *)name {
  NSUInteger start = at;
  while (name_char([self peek], at == start)) at++;
  return at == start ? nil : [text substringWithRange:NSMakeRange(start, at - start)];
}
- (BOOL)number:(double *)out {
  NSUInteger start = at;
  if ([self peek] == '-' || [self peek] == '+') at++;
  NSUInteger digits = at;
  while (([self peek] >= '0' && [self peek] <= '9') || [self peek] == '.') at++;
  if (at == digits) {
    at = start;
    return NO;
  }
  *out = [text substringWithRange:NSMakeRange(start, at - start)].doubleValue;
  return YES;
}
// A number or the name of a metric; with view also the name of a view (then *view is set).
- (double)valueOrView:(__unsafe_unretained id *)view {
  double n;
  if ([self number:&n]) return n;
  NSUInteger start = at;
  NSString *name = [self name];
  if (!name) [self fail:@"Expected a number or the name of a metric or view"];
  id metric = metrics[name];
  if (metric) return [metric doubleValue];
  if (view && views[name]) {
    *view = views[name];
    return 0;
  }
  at = start;
  [self fail:[NSString stringWithFormat:@"%@ is not a key in the metrics dictionary%@. ", name,
                                        view ? @" or the views dictionary" : @""]];
  return 0;
}
- (Predicate)predicateWithViews:(BOOL)allow {
  Predicate p = kGap;
  unichar c = [self peek];
  if (c == '=' || c == '<' || c == '>') {
    at++;
    [self expect:'='];
    p.relation = c == '='   ? NSLayoutRelationEqual
                 : c == '<' ? NSLayoutRelationLessThanOrEqual
                            : NSLayoutRelationGreaterThanOrEqual;
  }
  p.constant = [self valueOrView:allow ? &p.view : NULL];
  if (p.view) {
    if ([self take:'*']) p.multiplier = [self valueOrView:NULL];
    else if ([self take:'/']) p.multiplier = 1 / [self valueOrView:NULL];
    if ([self take:'+']) p.constant = [self valueOrView:NULL];
    else if ([self take:'-']) p.constant = -[self valueOrView:NULL];
  }
  if ([self take:'@']) p.priority = [self valueOrView:NULL];
  return p;
}
// The superview "|" stands for: that of a view next to it.
- (UIView *)superviewOf:(id)view {
  UIView *up =
      [view isKindOfClass:[UILayoutGuide class]] ? [(UILayoutGuide *)view owningView] : [(UIView *)view superview];
  if (!up) [self fail:@"Unable to interpret '|' character, because the related view doesn't have a superview"];
  return up;
}
@end

@implementation NSLayoutConstraint (VisualFormat)
+ (NSArray<NSLayoutConstraint *> *)constraintsWithVisualFormat:(NSString *)format options:(NSLayoutFormatOptions)options
    metrics:(NSDictionary<NSString *, id> *)metrics views:(NSDictionary<NSString *, id> *)views {
  ApxVisualFormat *f = [[ApxVisualFormat alloc] init];
  f->text = [format stringByReplacingOccurrencesOfString:@" " withString:@""] ?: @"";
  f->metrics = metrics;
  f->views = views;
  BOOL vertical = NO;
  if ([f->text hasPrefix:@"V:"]) vertical = YES, f->at = 2;
  else if ([f->text hasPrefix:@"H:"]) f->at = 2;

  NSLayoutFormatOptions direction = options & NSLayoutFormatDirectionMask;
  BOOL natural = direction == NSLayoutFormatDirectionLeadingToTrailing;
  BOOL reversed = !vertical && direction == NSLayoutFormatDirectionRightToLeft;
  NSLayoutAttribute start = vertical  ? NSLayoutAttributeTop
                            : natural ? NSLayoutAttributeLeading
                                      : NSLayoutAttributeLeft;
  NSLayoutAttribute end = vertical  ? NSLayoutAttributeBottom
                          : natural ? NSLayoutAttributeTrailing
                                    : NSLayoutAttributeRight;
  NSLayoutAttribute start_margin = vertical ? NSLayoutAttributeTopMargin
                                   : natural ? NSLayoutAttributeLeadingMargin : NSLayoutAttributeLeftMargin;
  NSLayoutAttribute end_margin = vertical ? NSLayoutAttributeBottomMargin
                                 : natural ? NSLayoutAttributeTrailingMargin : NSLayoutAttributeRightMargin;
  if (reversed) {
    NSLayoutAttribute t = start;
    start = end, end = t;
    t = start_margin, start_margin = end_margin, end_margin = t;
  }
  NSLayoutAttribute size = vertical ? NSLayoutAttributeHeight : NSLayoutAttributeWidth;

  NSMutableArray *out = [NSMutableArray array], *chain = [NSMutableArray array];
  id previous = nil;
  BOOL from_super = [f take:'|'], to_super = NO;
  while (!to_super) {
    Predicate gaps[8];
    int count = 0;
    BOOL standard = NO, connected = [f take:'-'];
    if (connected) {
      if ([f take:'(']) {
        do {
          if (count == 8) [f fail:@"Too many predicates"];
          gaps[count++] = [f predicateWithViews:NO];
        } while ([f take:',']);
        [f expect:')'];
        [f expect:'-'];
      } else if ([f peek] == '[' || [f peek] == '|') {
        standard = YES;
        gaps[count++] = kGap;
      } else {
        Predicate p = kGap;
        p.constant = [f valueOrView:NULL];
        if ([f take:'@']) p.priority = [f valueOrView:NULL];
        gaps[count++] = p;
        [f expect:'-'];
      }
    } else {
      gaps[count++] = kGap;
    }
    id view = nil;
    if ([f take:'|']) {
      if (!previous) [f fail:@"Expected a view"];
      to_super = YES;
    } else {
      if (![f take:'[']) [f fail:@"Expected a '[' or '|'"];
      NSUInteger name_at = f->at;
      NSString *name = [f name];
      view = name ? views[name] : nil;
      if (!view) {
        f->at = name_at;
        [f fail:[NSString stringWithFormat:@"%@ is not a key in the views dictionary. ", name ?: @"''"]];
      }
      if ([f take:'(']) {
        do {
          Predicate p = [f predicateWithViews:YES];
          NSLayoutConstraint *k = [NSLayoutConstraint constraintWithItem:view
                                                               attribute:size
                                                               relatedBy:p.relation
                                                                  toItem:p.view
                                                               attribute:p.view ? size : NSLayoutAttributeNotAnAttribute
                                                              multiplier:p.multiplier
                                                                constant:p.constant];
          k.priority = p.priority;
          [out addObject:k];
        } while ([f take:',']);
        [f expect:')'];
      }
      [f expect:']'];
      [chain addObject:view];
    }
    if (!previous && !from_super) {
      if (connected) [f fail:@"Expected a view"];
    } else {
      // The later item's start edge is the earlier one's end edge plus the gap. A standard gap is the superview's
      // margin, or 8 points between siblings.
      id first = previous ?: [f superviewOf:view], second = view ?: [f superviewOf:previous];
      NSLayoutAttribute from = previous ? end : standard ? start_margin : start;
      NSLayoutAttribute to = view ? start : standard ? end_margin : end;
      if (standard && previous && view) gaps[0].constant = 8;
      if (vertical && previous && view && options & NSLayoutFormatSpacingBaselineToBaseline)
        from = NSLayoutAttributeLastBaseline, to = NSLayoutAttributeFirstBaseline;
      for (int i = 0; i < count; i++) {
        NSLayoutConstraint *k = reversed ? [NSLayoutConstraint constraintWithItem:first
                                                                        attribute:from
                                                                        relatedBy:gaps[i].relation
                                                                           toItem:second
                                                                        attribute:to
                                                                       multiplier:1
                                                                         constant:gaps[i].constant]
                                         : [NSLayoutConstraint constraintWithItem:second
                                                                        attribute:to
                                                                        relatedBy:gaps[i].relation
                                                                           toItem:first
                                                                        attribute:from
                                                                       multiplier:1
                                                                         constant:gaps[i].constant];
        k.priority = gaps[i].priority;
        [out addObject:k];
      }
    }
    previous = view;
    from_super = NO;
    if (f->at >= f->text.length) break;
  }
  if (f->at < f->text.length) [f fail:@"Unexpected characters after the end of the format"];

  for (NSLayoutAttribute a = NSLayoutAttributeLeft; a <= NSLayoutAttributeFirstBaseline; a++) {
    if (!(options & NSLayoutFormatAlignmentMask & (1UL << a)) || a == NSLayoutAttributeWidth ||
        a == NSLayoutAttributeHeight)
      continue;
    BOOL horizontal = a == NSLayoutAttributeLeft || a == NSLayoutAttributeRight || a == NSLayoutAttributeLeading ||
                      a == NSLayoutAttributeTrailing || a == NSLayoutAttributeCenterX;
    if (horizontal != vertical)
      [NSException
           raise:NSInvalidArgumentException
          format:@"Unable to parse constraint format: \nOptions mask required views to be aligned on a horizontal/"
                 @"vertical edge, which is not allowed for layout in that direction. \n%@",
                 format];
    for (NSUInteger i = 1; i < chain.count; i++)
      [out addObject:[NSLayoutConstraint constraintWithItem:chain[i - 1] attribute:a relatedBy:NSLayoutRelationEqual
                                                     toItem:chain[i] attribute:a multiplier:1 constant:0]];
  }
  return out;
}
@end
