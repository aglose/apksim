#import "check.h"

#define kNone UIViewNoIntrinsicMetric

static void edges(void) {
  UIView *r = root(300, 400);
  Box *a = in(r, kNone, kNone);
  [NSLayoutConstraint activateConstraints:@[
    [a.leadingAnchor constraintEqualToAnchor:r.leadingAnchor constant:20],
    [a.topAnchor constraintEqualToAnchor:r.topAnchor constant:30],
    [a.trailingAnchor constraintEqualToAnchor:r.trailingAnchor constant:-40],
    [a.bottomAnchor constraintEqualToAnchor:r.bottomAnchor constant:-50],
  ]];
  [r layoutIfNeeded];
  FRAME(a, 20, 30, 240, 320, "pinned to four edges");
  CHECK(r.constraints.count == 4, "the common superview holds them", "%lu", (unsigned long)r.constraints.count);
  r.frame = CGRectMake(5, 5, 200, 100);
  [r layoutIfNeeded];
  FRAME(a, 20, 30, 140, 20, "follows the superview's size");

  Box *b = in(r, 60, 30);
  [b.centerXAnchor constraintEqualToAnchor:r.centerXAnchor].active = YES;
  NSLayoutConstraint *y = [b.centerYAnchor constraintEqualToAnchor:r.centerYAnchor constant:4];
  y.active = YES;
  [r layoutIfNeeded];
  FRAME(b, 70, 39, 60, 30, "centred with its own size");
  y.constant = -6;
  [r layoutIfNeeded];
  FRAME(b, 70, 29, 60, 30, "a changed constant");
  b.content = CGSizeMake(80, 10);
  [r layoutIfNeeded];
  FRAME(b, 60, 39, 80, 10, "a changed intrinsic size");
  [b removeFromSuperview];
  CHECK(r.constraints.count == 4, "constraints go with the view", "%lu", (unsigned long)r.constraints.count);
  CHECK(!y.active, "and are inactive", "still active");
}

static void relations(void) {
  UIView *r = root(320, 200);
  Box *a = in(r, 100, 20), *b = in(r, 100, 20);
  [a setContentHuggingPriority:UILayoutPriorityDefaultHigh forAxis:UILayoutConstraintAxisHorizontal];
  [NSLayoutConstraint activateConstraints:@[
    [a.leftAnchor constraintEqualToAnchor:r.leftAnchor], [a.topAnchor constraintEqualToAnchor:r.topAnchor],
    [b.leftAnchor constraintEqualToAnchor:a.rightAnchor constant:10],
    [b.topAnchor constraintEqualToAnchor:a.topAnchor], [b.rightAnchor constraintEqualToAnchor:r.rightAnchor],
  ]];
  [r layoutIfNeeded];
  FRAME(a, 0, 0, 100, 20, "the higher hugging keeps its size");
  FRAME(b, 110, 0, 210, 20, "the lower one stretches");
  a.content = b.content = CGSizeMake(200, 20);
  [b setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
  [r layoutIfNeeded];
  FRAME(b, 120, 0, 200, 20, "the higher resistance keeps its size");
  FRAME(a, 0, 0, 110, 20, "the lower one is squeezed");

  UIView *q = root(320, 200);
  Box *w = in(q, kNone, kNone);
  [w.leadingAnchor constraintEqualToAnchor:q.leadingAnchor].active = YES;
  [w.topAnchor constraintEqualToAnchor:q.topAnchor].active = YES;
  [w.widthAnchor constraintLessThanOrEqualToConstant:200].active = YES;
  NSLayoutConstraint *full = [w.widthAnchor constraintEqualToAnchor:q.widthAnchor];
  full.priority = 750;
  full.active = YES;
  [w.heightAnchor constraintEqualToAnchor:w.widthAnchor multiplier:0.5 constant:5].active = YES;
  [q layoutIfNeeded];
  FRAME(w, 0, 0, 200, 105, "at most 200, else the full width; an aspect ratio");
  q.frame = CGRectMake(0, 0, 150, 200);
  [q layoutIfNeeded];
  FRAME(w, 0, 0, 150, 80, "narrower than the limit");
  NSLayoutConstraint *less = [w.widthAnchor constraintEqualToConstant:60];
  less.priority = 749;
  less.active = YES;
  [q layoutIfNeeded];
  FRAME(w, 0, 0, 150, 80, "a lower priority loses");
  less.priority = 751;
  [q layoutIfNeeded];
  FRAME(w, 0, 0, 60, 35, "and wins when it is raised");
  less.active = NO;
  [q layoutIfNeeded];
  FRAME(w, 0, 0, 150, 80, "and is gone when inactive");

  UIView *p = root(100, 100);
  Box *n = in(p, 40, 40);
  [n.leftAnchor constraintEqualToAnchor:p.leftAnchor].active = YES;
  [n.topAnchor constraintEqualToAnchor:p.topAnchor].active = YES;
  NSLayoutConstraint *big = [n.widthAnchor constraintGreaterThanOrEqualToConstant:300];
  big.priority = 500;
  big.active = YES;
  [n.rightAnchor constraintLessThanOrEqualToAnchor:p.rightAnchor constant:-10].active = YES;
  [p layoutIfNeeded];
  FRAME(n, 0, 0, 90, 40, "a wish that cannot be met is met as far as it goes");
}

static void old_style(void) {
  UIView *r = root(200, 200);
  Box *a = in(r, 50, 50);
  NSLayoutConstraint *k = [NSLayoutConstraint constraintWithItem:a attribute:NSLayoutAttributeRight
                                                       relatedBy:NSLayoutRelationEqual toItem:r
                                                       attribute:NSLayoutAttributeRight multiplier:0.5 constant:3];
  [r addConstraint:k];
  [r addConstraint:[NSLayoutConstraint constraintWithItem:a attribute:NSLayoutAttributeBottom
                                                relatedBy:NSLayoutRelationEqual toItem:r
                                                attribute:NSLayoutAttributeCenterY multiplier:1 constant:0]];
  [r layoutIfNeeded];
  FRAME(a, 53, 50, 50, 50, "a multiplier on an edge");
  for (int rtl = 0; rtl < 2; rtl++) {  // the same in a view that is not at the origin of the window's
    UIView *outer = root(400, 400);
    Box *p = in(outer, 0, 0), *c = in(p, 50, 50);
    p.semanticContentAttribute = rtl ? UISemanticContentAttributeForceRightToLeft : UISemanticContentAttributeForceLeftToRight;
    NSArray *place = @[ [p.leftAnchor constraintEqualToAnchor:outer.leftAnchor constant:30], [p.topAnchor constraintEqualToAnchor:outer.topAnchor constant:70],
                        [p.widthAnchor constraintEqualToConstant:200], [p.heightAnchor constraintEqualToConstant:100] ];
    [NSLayoutConstraint activateConstraints:place];
    [p addConstraints:@[ [NSLayoutConstraint constraintWithItem:c attribute:NSLayoutAttributeTrailing relatedBy:NSLayoutRelationEqual toItem:p
                                                      attribute:NSLayoutAttributeTrailing multiplier:0.5 constant:3],
                         [NSLayoutConstraint constraintWithItem:c attribute:NSLayoutAttributeCenterY relatedBy:NSLayoutRelationEqual toItem:p
                                                      attribute:NSLayoutAttributeBottom multiplier:0.4 constant:0] ]];
    [outer layoutIfNeeded];
    FRAME(c, rtl ? 97 : 53, 15, 50, 50, rtl ? "a multiplier in a view further in, from the right" : "a multiplier in a view further in");
  }
  CHECK(k.active && k.firstItem == a && k.secondItem == r && k.multiplier == 0.5, "its properties", "differ");
  [r removeConstraint:k];
  CHECK(!k.active, "removed", "still active");
  UIView *other = [[UIView alloc] init];
  SAME(raised(^{ [a.widthAnchor constraintEqualToAnchor:other.widthAnchor].active = YES; }), NSGenericException,
       "no common ancestor");
  SAME(raised(^{
         (void)[NSLayoutConstraint constraintWithItem:a attribute:NSLayoutAttributeLeft
                                            relatedBy:NSLayoutRelationEqual toItem:nil
                                            attribute:NSLayoutAttributeNotAnAttribute multiplier:1 constant:0];
       }), NSInvalidArgumentException, "a place without a second item");
  SAME(raised(^{
         (void)[NSLayoutConstraint constraintWithItem:a attribute:NSLayoutAttributeWidth
                                            relatedBy:NSLayoutRelationEqual toItem:r attribute:NSLayoutAttributeLeft
                                           multiplier:1 constant:0];
       }), NSInvalidArgumentException, "a size against a place");
  Box *across = in(r, 20, 20);
  [r addConstraint:[NSLayoutConstraint constraintWithItem:across attribute:NSLayoutAttributeRight
                                                relatedBy:NSLayoutRelationEqual toItem:r
                                                attribute:NSLayoutAttributeBottom multiplier:0.5 constant:0]];
  [across.topAnchor constraintEqualToAnchor:r.topAnchor].active = YES;
  [r layoutIfNeeded];
  FRAME(across, 80, 0, 20, 20, "a place across against one down");
  NSLayoutConstraint *w = [a.widthAnchor constraintEqualToConstant:10];
  w.active = YES;
  SAME(raised(^{ w.priority = 500; }), NSInternalInconsistencyException, "required to optional while installed");
}

// Of two required constraints that cannot both hold, iOS breaks one and goes on.
static void conflict(void) {
  UIView *r = root(200, 200);
  Box *a = in(r, kNone, kNone);
  [a.leftAnchor constraintEqualToAnchor:r.leftAnchor].active = YES;
  [a.topAnchor constraintEqualToAnchor:r.topAnchor].active = YES;
  [a.heightAnchor constraintEqualToConstant:10].active = YES;
  [a.widthAnchor constraintEqualToConstant:70].active = YES;
  [a.widthAnchor constraintEqualToConstant:90].active = YES;
  [r layoutIfNeeded];
  double w = a.frame.size.width;
  CHECK(w == 70 || w == 90, "one of two widths", "%g", w);
  NEAR(a.frame.size.height, 10, 0.01, "the rest holds");
}

// With margins it is said only when it is still so a turn of the main queue later: they are often set after the first layout. check.py counts.
static void margins_conflict(void) {
  UIView *stays = root(200, 200), *passes = root(200, 200);
  for (UIView *r in @[ stays, passes ]) {
    r.insetsLayoutMarginsFromSafeArea = NO;
    r.layoutMargins = UIEdgeInsetsMake(8, 8, 8, 8);
    Box *a = in(r, 30, 30);
    [a.topAnchor constraintEqualToAnchor:r.topAnchor].active = YES;
    [a.leftAnchor constraintEqualToAnchor:r.layoutMarginsGuide.leftAnchor].active = YES;
    [a.leftAnchor constraintEqualToAnchor:r.leftAnchor constant:20].active = YES;
    [r layoutIfNeeded];
  }
  passes.layoutMargins = UIEdgeInsetsMake(20, 20, 20, 20);
  [passes layoutIfNeeded];
  NEAR(passes.subviews[0].frame.origin.x, 20, 0.01, "the margins fit now");
  printf("INFO one more conflict\n");
  fflush(stdout);
  CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.05, false);
}

static void nested(void) {
  UIView *r = root(320, 480);
  Box *card = in(r, kNone, kNone), *title = in(card, 100, 20), *text = in(card, 180, 40);
  [NSLayoutConstraint activateConstraints:@[
    [card.leadingAnchor constraintEqualToAnchor:r.leadingAnchor constant:16],
    [card.trailingAnchor constraintLessThanOrEqualToAnchor:r.trailingAnchor constant:-16],
    [card.topAnchor constraintEqualToAnchor:r.topAnchor constant:50],
    [title.topAnchor constraintEqualToAnchor:card.topAnchor constant:8],
    [title.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:12],
    [title.trailingAnchor constraintLessThanOrEqualToAnchor:card.trailingAnchor constant:-12],
    [text.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:4],
    [text.leadingAnchor constraintEqualToAnchor:title.leadingAnchor],
    [text.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-12],
    [text.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-8],
  ]];
  CGSize fit = [card systemLayoutSizeFittingSize:UILayoutFittingCompressedSize];
  NEAR(fit.width, 204, 0.01, "compressed width from the content");
  NEAR(fit.height, 80, 0.01, "compressed height from the content");
  [r layoutIfNeeded];
  FRAME(card, 16, 50, 204, 80, "a container sized by its content");
  FRAME(title, 12, 8, 100, 20, "its first child");
  FRAME(text, 12, 32, 180, 40, "its second child");
  Box *mark = in(r, 10, 10);
  [mark.leftAnchor constraintEqualToAnchor:title.rightAnchor constant:5].active = YES;
  [mark.centerYAnchor constraintEqualToAnchor:text.centerYAnchor].active = YES;
  [r layoutIfNeeded];
  FRAME(mark, 133, 97, 10, 10, "relative to views deeper down");
  CGSize cell = [card systemLayoutSizeFittingSize:CGSizeMake(300, 0)
                    withHorizontalFittingPriority:UILayoutPriorityRequired
                          verticalFittingPriority:UILayoutPriorityFittingSizeLevel];
  NEAR(cell.width, 300, 0.01, "a required width");
  NEAR(cell.height, 80, 0.01, "and the height that fits");

  // Required fitting width accounts for alignmentRectInsets and wraps labels inside.
  Box *insetCard = in(r, kNone, kNone);
  UILabel *wrap = [UILabel new];
  wrap.translatesAutoresizingMaskIntoConstraints = NO;
  wrap.numberOfLines = 0;
  wrap.text = @"A long piece of footer text that must wrap cleanly to the fitted container width rather than stretching.";
  [insetCard addSubview:wrap];
  [NSLayoutConstraint activateConstraints:@[
    [wrap.topAnchor constraintEqualToAnchor:insetCard.topAnchor],
    [wrap.bottomAnchor constraintEqualToAnchor:insetCard.bottomAnchor],
    [wrap.leadingAnchor constraintEqualToAnchor:insetCard.leadingAnchor],
    [wrap.trailingAnchor constraintEqualToAnchor:insetCard.trailingAnchor],
  ]];
  CGSize wrapped = [insetCard systemLayoutSizeFittingSize:CGSizeMake(200, 0)
                            withHorizontalFittingPriority:UILayoutPriorityRequired
                                  verticalFittingPriority:UILayoutPriorityFittingSizeLevel];
  NEAR(wrapped.width, 200, 0.01, "required width fits constrained wrapping label");
  CHECK(wrapped.height > 40, "label wraps at required width", "got %.1f", wrapped.height);
}

// A view that translates its mask among constrained ones, and the other way round.
static void masks(void) {
  UIView *r = root(200, 200);
  UIView *old = [[UIView alloc] initWithFrame:CGRectMake(10, 20, 100, 60)];
  old.autoresizingMask = UIViewAutoresizingFlexibleWidth;
  [r addSubview:old];
  Box *a = in(r, 30, 30), *inside = in(old, 20, 20);
  [a.leftAnchor constraintEqualToAnchor:old.rightAnchor constant:5].active = YES;
  [a.topAnchor constraintEqualToAnchor:old.bottomAnchor].active = YES;
  [inside.rightAnchor constraintEqualToAnchor:old.rightAnchor].active = YES;
  [inside.bottomAnchor constraintEqualToAnchor:old.bottomAnchor].active = YES;
  [r layoutIfNeeded];
  FRAME(a, 115, 80, 30, 30, "beside a view with a frame");
  FRAME(inside, 80, 40, 20, 20, "inside a view with a frame");
  old.frame = CGRectMake(0, 0, 50, 50);
  [r layoutIfNeeded];
  FRAME(a, 55, 50, 30, 30, "follows its frame");
  FRAME(inside, 30, 30, 20, 20, "and so does its content");
  r.frame = CGRectMake(0, 0, 260, 200);
  [r layoutIfNeeded];
  FRAME(old, 0, 0, 110, 50, "autoresizing goes on");
  FRAME(a, 115, 50, 30, 30, "beside the resized one");
}

static void passes(void) {
  UIView *r = root(200, 200);
  Box *a = in(r, 30, 30);
  [a.leftAnchor constraintEqualToAnchor:r.leftAnchor].active = YES;
  NSLayoutConstraint *top = [a.topAnchor constraintEqualToAnchor:r.topAnchor];
  top.active = YES;
  [r layoutIfNeeded];
  CHECK(a.updates == 1, "updateConstraints runs once", "%d", a.updates);
  int n = a.layouts;
  [r layoutIfNeeded];
  CHECK(a.layouts == n, "nothing to do, nothing laid out", "%d more", a.layouts - n);
  top.constant = 10;
  [r layoutIfNeeded];
  FRAME(a, 0, 10, 30, 30, "a changed constant moves it");
  CHECK(a.layouts == n, "without laying out what is inside", "%d more", a.layouts - n);
  [a setNeedsUpdateConstraints];
  CHECK(a.needsUpdateConstraints, "needs an update", "no");
  [r updateConstraintsIfNeeded];
  CHECK(a.updates == 2 && !a.needsUpdateConstraints, "updated", "%d", a.updates);
}

static void many(void) {  // a long chain: each view hangs on the one before
  UIView *r = root(100, 5000), *before = nil;
  for (int i = 0; i < 200; i++) {
    Box *b = in(r, kNone, 20);
    [b.leftAnchor constraintEqualToAnchor:r.leftAnchor constant:i % 7].active = YES;
    [b.rightAnchor constraintEqualToAnchor:r.rightAnchor].active = YES;
    [b.topAnchor constraintEqualToAnchor:before ? before.bottomAnchor : r.topAnchor constant:2].active = YES;
    before = b;
  }
  CFTimeInterval start = CACurrentMediaTime();
  [r layoutIfNeeded];
  printf("INFO a chain of 200 views: %.0f ms\n", (CACurrentMediaTime() - start) * 1000);
  FRAME(before, 199 % 7, 2 + 199 * 22, 100 - 199 % 7, 20, "the 200th of a chain");
}

@interface TrackTraitA : NSObject <UINSIntegerTraitDefinition>
@end
@implementation TrackTraitA
+ (NSInteger)defaultValue { return 0; }
@end
@interface TrackTraitB : NSObject <UINSIntegerTraitDefinition>
@end
@implementation TrackTraitB
+ (NSInteger)defaultValue { return 0; }
@end
@interface TrackView : UIView
@property(nonatomic) int layouts, updates;
@property(nonatomic) UIUserInterfaceSizeClass lastH;
@property(nonatomic) NSInteger lastA;
@property(nonatomic, copy) UIContentSizeCategory lastCat;
@end
@implementation TrackView
- (void)layoutSubviews {
  [super layoutSubviews];
  _layouts++;
  _lastH = self.traitCollection.horizontalSizeClass;
  _lastA = [self.traitCollection valueForNSIntegerTrait:TrackTraitA.class];
}
- (void)updateConstraints {
  _updates++;
  _lastCat = self.traitCollection.preferredContentSizeCategory;
  _lastA = [self.traitCollection valueForNSIntegerTrait:TrackTraitA.class];
  [super updateConstraints];
}
@end

static void trait_tracking(void) {
  UIView *r = root(300, 300);
  TrackView *v = [TrackView new];
  v.translatesAutoresizingMaskIntoConstraints = NO;
  [r addSubview:v];
  [NSLayoutConstraint activateConstraints:@[
    [v.leadingAnchor constraintEqualToAnchor:r.leadingAnchor],
    [v.topAnchor constraintEqualToAnchor:r.topAnchor],
    [v.widthAnchor constraintEqualToConstant:100],
    [v.heightAnchor constraintEqualToConstant:50],
  ]];
  [r layoutIfNeeded];
  int l0 = v.layouts, u0 = v.updates;
  CHECK(l0 >= 1 && u0 >= 1, "tracked view laid out and updated constraints", "%d %d", l0, u0);

  // Unread trait (userInterfaceStyle) must not invalidate layoutSubviews or updateConstraints.
  v.traitOverrides.userInterfaceStyle = UIUserInterfaceStyleDark;
  [r layoutIfNeeded];
  CHECK(v.layouts == l0 && v.updates == u0, "unread system trait does not re-run layout or constraints", "%d/%d %d/%d",
        v.layouts, l0, v.updates, u0);

  // Unread custom trait (TrackTraitB) must not invalidate either.
  [v.traitOverrides setNSIntegerValue:42 forTrait:TrackTraitB.class];
  [r layoutIfNeeded];
  CHECK(v.layouts == l0 && v.updates == u0, "unread custom trait does not re-run layout or constraints", "%d/%d %d/%d",
        v.layouts, l0, v.updates, u0);

  // Changing horizontalSizeClass (read in layoutSubviews only) invalidates layout, not constraints.
  v.traitOverrides.horizontalSizeClass = UIUserInterfaceSizeClassRegular;
  [r layoutIfNeeded];
  CHECK(v.layouts == l0 + 1 && v.updates == u0 && v.lastH == UIUserInterfaceSizeClassRegular,
        "layout-tracked trait re-runs layoutSubviews only", "%d/%d %d/%d", v.layouts, l0 + 1, v.updates, u0);

  // Changing preferredContentSizeCategory (read in updateConstraints only) invalidates constraints.
  v.traitOverrides.preferredContentSizeCategory = UIContentSizeCategoryExtraLarge;
  [r layoutIfNeeded];
  CHECK(v.updates == u0 + 1 && [v.lastCat isEqualToString:UIContentSizeCategoryExtraLarge],
        "constraint-tracked trait re-runs updateConstraints", "%d/%d", v.updates, u0 + 1);

  // Changing TrackTraitA (read in both) invalidates both.
  int l1 = v.layouts, u1 = v.updates;
  [v.traitOverrides setNSIntegerValue:7 forTrait:TrackTraitA.class];
  [r layoutIfNeeded];
  CHECK(v.layouts == l1 + 1 && v.updates == u1 + 1 && v.lastA == 7,
        "custom trait read in both re-runs both", "%d/%d %d/%d %ld", v.layouts, l1 + 1, v.updates, u1 + 1, (long)v.lastA);
}

void solver(void) {
  edges();
  relations();
  old_style();
  conflict();
  margins_conflict();
  nested();
  masks();
  passes();
  trait_tracking();
  many();
}
