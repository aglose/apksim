// encodeWithCoder: of views, controls and bars, with the keys that nibs have for the same: what NibViews.m and the classes' own
// initWithCoder: read. Keys that begin with "apx." are our own.
// UNDOCUMENTED, what is not in an archive: the parts that a class makes itself, targets and actions of controls and gestures, properties
// that nibs have no key for, and what is the layer's alone. A delegate is written if it is in the archive for another reason.
#import "../controls/Controls_Private.h"
#import "../core/UIKitCore_Private.h"
#import "../layout/Layout_Private.h"
#import "apx.h"
#import <objc/runtime.h>
#include <string.h>

#define OBJECT(v, key)                         \
  do {                                         \
    id o_ = (v);                               \
    if (o_) [c encodeObject:o_ forKey:key];    \
  } while (0)
#define REAL(property, key) [c encodeDouble:self.property forKey:key]
#define NUMBER(property, key) [c encodeInteger:(NSInteger)self.property forKey:key]
#define FLAG(property, key) [c encodeBool:self.property forKey:key]
#define INSETS(property, key) [c encodeUIEdgeInsets:self.property forKey:key]
#define DELEGATE [c encodeConditionalObject:self.delegate forKey:@"UIDelegate"]

// ---- Views ----
// A part that its class made, and will make again: one that a class of the kit keeps in a variable, or that is of a class of the kit's own.
static BOOL isPart(UIView *v, id part) {
  const char *kit = class_getImageName([UIView class]);
  NSString *name = NSStringFromClass([part class]);
  BOOL ours = kit && class_getImageName([part class]) == kit;
  if (ours && ([name hasPrefix:@"Apx"] || [name hasPrefix:@"_"])) return YES;
  for (Class k = [v class]; k && k != [UIView class] && k != [UIControl class]; k = class_getSuperclass(k)) {
    if (!kit || class_getImageName(k) != kit) continue;
    unsigned n = 0;
    BOOL found = NO;
    Ivar *all = class_copyIvarList(k, &n);
    for (unsigned i = 0; i < n && !found; i++) {
      const char *type = ivar_getTypeEncoding(all[i]);
      if (!type || *type != '@') continue;
      void *value = *(void **)((char *)(__bridge void *)v + ivar_getOffset(all[i]));  // only compared: it may be a weak one
      found = value == (__bridge void *)part;
      if (!found && value && strstr(type, "Array\"")) found = [(__bridge NSArray *)value indexOfObjectIdenticalTo:part] != NSNotFound;
    }
    free(all);
    if (found) return YES;
  }
  return NO;
}
@interface UIView (ApxArchiving)
- (BOOL)_apxArchivesPart:(UIView *)subview;
@end
@implementation UIView (ApxArchiving)
- (BOOL)_apxArchivesPart:(UIView *)subview { return !isPart(self, subview); }
@end
// Controls and bars whose subviews are all their own.
#define CLOSED(cls) \
  @implementation cls (ApxClosed) \
  - (BOOL)_apxArchivesPart:(UIView *)subview { return NO; } \
  @end
CLOSED(UISwitch)
CLOSED(UISlider)
CLOSED(UIStepper)
CLOSED(UIPageControl)
CLOSED(UIProgressView)
CLOSED(UIActivityIndicatorView)
CLOSED(UISegmentedControl)
CLOSED(UINavigationBar)
CLOSED(UIToolbar)
CLOSED(UITabBar)
CLOSED(UISearchBar)
CLOSED(UIPickerView)
CLOSED(UIDatePicker)

// Whether what a constraint is about will be there: the view that is archived, or something in it that is.
static BOOL reaches(UIView *top, id item) {
  UIView *v = item;
  if ([item isKindOfClass:[UILayoutGuide class]]) {
    v = ((UILayoutGuide *)item).owningView;
    if (((UILayoutGuide *)item)->_kind == ApxGuideUser && isPart(v, item)) return NO;
  }
  if (![v isKindOfClass:[UIView class]]) return NO;
  for (; v != top; v = v.superview) if (!v.superview || ![v.superview _apxArchivesPart:v]) return NO;
  return YES;
}
void apx_encode_view(UIView *self, NSCoder *c) {
  [c encodeCGRect:self.bounds forKey:@"UIBounds"];
  [c encodeCGPoint:self.center forKey:@"UICenter"];
  if (!CGAffineTransformIsIdentity(self.transform)) [c encodeCGAffineTransform:self.transform forKey:@"UITransform"];
  NUMBER(tag, @"UITag");
  NUMBER(autoresizingMask, @"UIAutoresizingMask");
  FLAG(autoresizesSubviews, @"UIAutoresizeSubviews");
  NUMBER(contentMode, @"UIContentMode");
  FLAG(opaque, @"UIOpaque");
  FLAG(clearsContextBeforeDrawing, @"UIClearsContextBeforeDrawing");
  FLAG(clipsToBounds, @"UIClipsToBounds");
  FLAG(hidden, @"UIHidden");
  REAL(alpha, @"UIAlpha");
  if (!self.userInteractionEnabled) [c encodeBool:YES forKey:@"UIUserInteractionDisabled"];
  FLAG(multipleTouchEnabled, @"UIMultipleTouchEnabled");
  FLAG(exclusiveTouch, @"UIExclusiveTouch");
  OBJECT(self->_backgroundColor, @"UIBackgroundColor");
  OBJECT(self->_tintColor, @"UITintColor");
  NUMBER(semanticContentAttribute, @"UIViewSemanticContentAttribute");
  if (self->_marginsSet) {
    [c encodeUIEdgeInsets:self->_margins forKey:@"UIViewLayoutMargins"];
    [c encodeBool:self->_marginsAreDirectional forKey:@"UIViewLayoutMarginsAreDirectional"];
  }
  FLAG(insetsLayoutMarginsFromSafeArea, @"UIViewInsetsLayoutMarginsFromSafeArea");
  FLAG(preservesSuperviewLayoutMargins, @"UIViewPreservesSuperviewMargins");
  OBJECT(self.restorationIdentifier, @"UIRestorationIdentifier");
  for (int resist = 0; resist < 2; resist++) {
    double p[2];
    for (int axis = 0; axis < 2; axis++)
      p[axis] = resist ? [self contentCompressionResistancePriorityForAxis:axis] : [self contentHuggingPriorityForAxis:axis];
    [c encodeCGSize:CGSizeMake(p[0], p[1]) forKey:resist ? @"UIViewContentCompressionResistancePriority" : @"UIViewContentHuggingPriority"];
  }
  [c encodeBool:!self.translatesAutoresizingMaskIntoConstraints forKey:@"UIViewDoesNotTranslateAutoresizingMaskIntoConstraints"];
  NSMutableArray *views = [NSMutableArray array], *guides = [NSMutableArray array], *gestures = [NSMutableArray array],
                 *constraints = [NSMutableArray array];
  for (UIView *v in self.subviews) if ([self _apxArchivesPart:v]) [views addObject:v];
  for (UILayoutGuide *g in self.layoutGuides) if (!isPart(self, g)) [guides addObject:g];
  for (UIGestureRecognizer *g in self.gestureRecognizers) if (!isPart(self, g)) [gestures addObject:g];
  for (NSLayoutConstraint *k in self.constraints)
    if (k.shouldBeArchived && reaches(self, k.firstItem) && (!k.secondItem || reaches(self, k.secondItem))) [constraints addObject:k];
  if (views.count) [c encodeObject:views forKey:@"UISubviews"];
  if (guides.count) [c encodeObject:guides forKey:@"UIViewLayoutGuides"];
  if (gestures.count) [c encodeObject:gestures forKey:@"UIGestureRecognizers"];
  if (constraints.count) [c encodeObject:constraints forKey:@"UIViewAutolayoutConstraints"];
}
@implementation UIImageView (ApxArchiving)
- (void)encodeWithCoder:(NSCoder *)c {
  [super encodeWithCoder:c];
  OBJECT(self.image, @"UIImage");
  OBJECT(self.highlightedImage, @"UIHighlightedImage");
}
@end
@implementation UIStackView (ApxArchiving)
- (BOOL)_apxArchivesPart:(UIView *)subview { return YES; }
- (void)encodeWithCoder:(NSCoder *)c {
  [super encodeWithCoder:c];
  NUMBER(axis, @"UIStackViewAxis");
  NUMBER(distribution, @"UIStackViewDistribution");
  NUMBER(alignment, @"UIStackViewAlignment");
  REAL(spacing, @"UIStackViewSpacing");
  FLAG(baselineRelativeArrangement, @"UIStackViewBaselineRelative");
  FLAG(layoutMarginsRelativeArrangement, @"UIStackViewLayoutMarginsRelative");
  OBJECT(self.arrangedSubviews, @"UIStackViewArrangedSubviews");
}
@end
@implementation UIScrollView (ApxArchiving)
- (void)encodeWithCoder:(NSCoder *)c {
  [super encodeWithCoder:c];
  FLAG(bounces, @"UIBounceEnabled");
  FLAG(alwaysBounceVertical, @"UIAlwaysBounceVertical");
  FLAG(alwaysBounceHorizontal, @"UIAlwaysBounceHorizontal");
  FLAG(bouncesZoom, @"UIBouncesZoom");
  FLAG(pagingEnabled, @"UIPagingEnabled");
  FLAG(directionalLockEnabled, @"UIDirectionalLockEnabled");
  FLAG(showsHorizontalScrollIndicator, @"UIShowsHorizontalScrollIndicator");
  FLAG(showsVerticalScrollIndicator, @"UIShowsVerticalScrollIndicator");
  FLAG(delaysContentTouches, @"UIDelaysContentTouches");
  FLAG(canCancelContentTouches, @"UICanCancelContentTouches");
  FLAG(scrollsToTop, @"UIScrollsToTop");
  [c encodeBool:!self.scrollEnabled forKey:@"UIScrollDisabled"];
  NUMBER(indicatorStyle, @"UIIndicatorStyle");
  NUMBER(keyboardDismissMode, @"UIKeyboardDismissMode");
  NUMBER(contentInsetAdjustmentBehavior, @"UIScrollViewContentInsetAdjustmentBehavior");
  REAL(minimumZoomScale, @"UIMinimumZoomScale");
  REAL(maximumZoomScale, @"UIMaximumZoomScale");
  INSETS(contentInset, @"UIContentInset");
  INSETS(scrollIndicatorInsets, @"UIScrollIndicatorInsets");
  [c encodeCGSize:self.contentSize forKey:@"UIContentSize"];
}
@end

// ---- Lists: the settings; their rows come from the data source ----
@implementation UITableView (ApxArchiving)
- (BOOL)_apxArchivesPart:(UIView *)v {
  return ![v isKindOfClass:[UITableViewCell class]] && ![v isKindOfClass:[UITableViewHeaderFooterView class]] && [super _apxArchivesPart:v];
}
- (void)encodeWithCoder:(NSCoder *)c {
  [super encodeWithCoder:c];
  NUMBER(style, @"UIStyle");
  REAL(rowHeight, @"UIRowHeight");
  REAL(sectionHeaderHeight, @"UISectionHeaderHeight");
  REAL(sectionFooterHeight, @"UISectionFooterHeight");
  REAL(estimatedRowHeight, @"UIEstimatedRowHeight");
  NUMBER(separatorStyle, @"UISeparatorStyle");
  INSETS(separatorInset, @"UISeparatorInset");
  OBJECT(self.separatorColor, @"UISeparatorColor");
  FLAG(allowsSelection, @"UIAllowsSelection");
  FLAG(allowsMultipleSelection, @"UIAllowsMultipleSelection");
  OBJECT(self.tableHeaderView, @"UITableHeaderView");
  OBJECT(self.tableFooterView, @"UITableFooterView");
}
@end
@implementation UICollectionView (ApxArchiving)
- (BOOL)_apxArchivesPart:(UIView *)v { return ![v isKindOfClass:[UICollectionReusableView class]] && [super _apxArchivesPart:v]; }
- (void)encodeWithCoder:(NSCoder *)c {
  [super encodeWithCoder:c];
  OBJECT(self.collectionViewLayout, @"UICollectionLayout");
  FLAG(allowsSelection, @"UIAllowsSelection");
  FLAG(allowsMultipleSelection, @"UIAllowsMultipleSelection");
}
@end
@implementation UICollectionViewFlowLayout (ApxArchiving)
- (void)encodeWithCoder:(NSCoder *)c {
  [super encodeWithCoder:c];
  REAL(minimumLineSpacing, @"UILineSpacing");
  REAL(minimumInteritemSpacing, @"UIInteritemSpacing");
  [c encodeCGSize:self.itemSize forKey:@"UIItemSize"];
  [c encodeCGSize:self.estimatedItemSize forKey:@"UIEstimatedItemSize"];
  [c encodeCGSize:self.headerReferenceSize forKey:@"UIHeaderReferenceSize"];
  [c encodeCGSize:self.footerReferenceSize forKey:@"UIFooterReferenceSize"];
  INSETS(sectionInset, @"UISectionInset");
  NUMBER(scrollDirection, @"UIScrollDirection");
}
@end
@implementation UITableViewHeaderFooterView (ApxArchiving)
- (void)encodeWithCoder:(NSCoder *)c {
  [super encodeWithCoder:c];
  OBJECT(self.reuseIdentifier, @"UIReuseIdentifier");
  OBJECT(self.contentView, @"UIContentView");
}
@end
@implementation UICollectionReusableView (ApxArchiving)
- (void)encodeWithCoder:(NSCoder *)c {
  [super encodeWithCoder:c];
  OBJECT(self.reuseIdentifier, @"UIReuseIdentifier");
}
@end

// ---- Controls ----
@implementation UIControl (ApxArchiving)
- (void)encodeWithCoder:(NSCoder *)c {
  [super encodeWithCoder:c];
  [c encodeBool:!self.enabled forKey:@"UIDisabled"];
  FLAG(selected, @"UISelected");
  FLAG(highlighted, @"UIHighlighted");
  NUMBER(contentHorizontalAlignment, @"UIContentHorizontalAlignment");
  NUMBER(contentVerticalAlignment, @"UIContentVerticalAlignment");
}
@end
@implementation UISwitch (ApxArchiving)
- (void)encodeWithCoder:(NSCoder *)c {
  [super encodeWithCoder:c];
  FLAG(on, @"UISwitchOn");
  OBJECT(self.onTintColor, @"UISwitchOnTintColor");
  OBJECT(self.thumbTintColor, @"UISwitchThumbTintColor");
}
@end
@implementation UISlider (ApxArchiving)
- (void)encodeWithCoder:(NSCoder *)c {
  [super encodeWithCoder:c];
  REAL(minimumValue, @"UIMinValue");
  REAL(maximumValue, @"UIMaxValue");
  REAL(value, @"UIValue");
  FLAG(continuous, @"UIContinuous");
}
@end
@implementation UIStepper (ApxArchiving)
- (void)encodeWithCoder:(NSCoder *)c {
  [super encodeWithCoder:c];
  REAL(minimumValue, @"UIStepperMinimumValue");
  REAL(maximumValue, @"UIStepperMaximumValue");
  REAL(stepValue, @"UIStepperStepValue");
  REAL(value, @"UIStepperValue");
}
@end
@implementation UIPageControl (ApxArchiving)
- (void)encodeWithCoder:(NSCoder *)c {
  [super encodeWithCoder:c];
  NUMBER(numberOfPages, @"UINumberOfPages");
  NUMBER(currentPage, @"UICurrentPage");
  FLAG(hidesForSinglePage, @"UIHidesForSinglePage");
}
@end
@implementation UIProgressView (ApxArchiving)
- (void)encodeWithCoder:(NSCoder *)c {
  [super encodeWithCoder:c];
  REAL(progress, @"UIProgress");
  NUMBER(progressViewStyle, @"UIProgressViewStyle");
  OBJECT(self.progressTintColor, @"UIProgressProgressTintColor");
  OBJECT(self.trackTintColor, @"UIProgressTrackTintColor");
}
@end
@implementation UIActivityIndicatorView (ApxArchiving)
- (void)encodeWithCoder:(NSCoder *)c {
  [super encodeWithCoder:c];
  NUMBER(activityIndicatorViewStyle, @"UIActivityIndicatorViewStyle");
  FLAG(hidesWhenStopped, @"UIHidesWhenStopped");
  OBJECT(self.color, @"UIColor");
  FLAG(animating, @"UIAnimating");
}
@end
@implementation UISegmentedControl (ApxArchiving)
- (void)encodeWithCoder:(NSCoder *)c {
  [super encodeWithCoder:c];
  NSMutableArray *all = [NSMutableArray array];
  for (NSUInteger i = 0; i < self.numberOfSegments; i++) {
    id s = [NSClassFromString(@"UISegment") new];
    [s setValue:[self titleForSegmentAtIndex:i] forKey:@"_apxNibTitle"];
    [s setValue:[self imageForSegmentAtIndex:i] forKey:@"_apxNibImage"];
    [s setValue:@(![self isEnabledForSegmentAtIndex:i]) forKey:@"_apxNibDisabled"];
    [s setValue:@([self widthForSegmentAtIndex:i]) forKey:@"_apxNibWidth"];
    [all addObject:s];
  }
  [c encodeObject:all forKey:@"UISegments"];
  NUMBER(selectedSegmentIndex, @"UISelectedSegmentIndex");
}
@end

// ---- Text ----
static void encodeTraits(NSObject<UITextInputTraits> *self, NSCoder *c) {
  NUMBER(autocapitalizationType, @"UIAutocapitalizationType");
  NUMBER(autocorrectionType, @"UIAutocorrectionType");
  NUMBER(spellCheckingType, @"UISpellCheckingType");
  NUMBER(smartQuotesType, @"UITextSmartQuotesType");
  NUMBER(smartDashesType, @"UITextSmartDashesType");
  NUMBER(smartInsertDeleteType, @"UITextSmartInsertDeleteType");
  NUMBER(keyboardType, @"UIKeyboardType");
  NUMBER(keyboardAppearance, @"UIKeyboardAppearance");
  NUMBER(returnKeyType, @"UIReturnKeyType");
  FLAG(enablesReturnKeyAutomatically, @"UIEnablesReturnKeyAutomatically");
  FLAG(secureTextEntry, @"UISecureTextEntry");
  OBJECT(self.textContentType, @"UITextContentType");
}
@implementation UITextField (ApxArchiving)
- (void)encodeWithCoder:(NSCoder *)c {
  [super encodeWithCoder:c];
  OBJECT(self.font, @"UIFont");
  OBJECT(self.textColor, @"UITextColor");
  NUMBER(textAlignment, @"UITextAlignment");
  NUMBER(borderStyle, @"UIBorderStyle");
  OBJECT(self.placeholder, @"UIPlaceholder");
  if (!self.secureTextEntry) OBJECT(self.text, @"UIText");  // UNDOCUMENTED: a password is not written
  NUMBER(clearButtonMode, @"UIClearButtonMode");
  FLAG(clearsOnBeginEditing, @"UIClearsOnBeginEditing");
  encodeTraits(self, c);
  DELEGATE;
}
@end
@implementation UITextView (ApxArchiving)
- (void)encodeWithCoder:(NSCoder *)c {
  [super encodeWithCoder:c];
  OBJECT(self.font, @"UIFont");
  OBJECT(self.textColor, @"UITextColor");
  NUMBER(textAlignment, @"UITextAlignment");
  if (self.attributedText.length) OBJECT(self.attributedText, @"UIAttributedText");
  FLAG(editable, @"UIEditable");
  FLAG(selectable, @"UISelectable");
  NUMBER(dataDetectorTypes, @"UIDataDetectorTypes");
  encodeTraits(self, c);
  DELEGATE;
}
@end
@implementation UISearchBar (ApxArchiving)
- (void)encodeWithCoder:(NSCoder *)c {
  [super encodeWithCoder:c];
  OBJECT(self.text, @"UIText");
  OBJECT(self.placeholder, @"UIPlaceholder");
  FLAG(showsCancelButton, @"UIShowsCancelButton");
  OBJECT(self.scopeButtonTitles, @"UIScopeButtonTitles");
  FLAG(showsScopeBar, @"UIShowsScopeBar");
  encodeTraits((id)self, c);
}
@end

// ---- Bars ----
@implementation UINavigationBar (ApxArchiving)
- (void)encodeWithCoder:(NSCoder *)c {
  [super encodeWithCoder:c];
  NUMBER(barStyle, @"UIBarStyle");
  FLAG(prefersLargeTitles, @"UIPrefersLargeTitles");
  OBJECT(self.items, @"UIItems");
}
@end
@implementation UIToolbar (ApxArchiving)
- (void)encodeWithCoder:(NSCoder *)c {
  [super encodeWithCoder:c];
  OBJECT(self.items, @"UIItems");
}
@end
@implementation UITabBar (ApxArchiving)
- (void)encodeWithCoder:(NSCoder *)c {
  [super encodeWithCoder:c];
  OBJECT(self.items, @"UIItems");
  OBJECT(self.selectedItem, @"UISelectedItem");
}
@end

// ---- Gestures ----
@implementation UIGestureRecognizer (ApxArchiving)
- (void)encodeWithCoder:(NSCoder *)c {
#define WRITE(kind, how, property, cls) [c encode##how:((cls *)self).property forKey:@"UI" kind "GestureRecognizer." #property]
  [c encodeBool:!self.enabled forKey:@"UIGestureRecognizer.disabled"];
  WRITE("", Bool, cancelsTouchesInView, UIGestureRecognizer);
  WRITE("", Bool, delaysTouchesBegan, UIGestureRecognizer);
  WRITE("", Bool, delaysTouchesEnded, UIGestureRecognizer);
  if ([self isKindOfClass:[UITapGestureRecognizer class]]) {
    id taps = [NSClassFromString(@"UITapRecognizer") new];
    [taps setValue:@(((UITapGestureRecognizer *)self).numberOfTapsRequired) forKey:@"_taps"];
    [taps setValue:@(((UITapGestureRecognizer *)self).numberOfTouchesRequired) forKey:@"_touches"];
    [c encodeObject:taps forKey:@"UITapGestureRecognizer._imp"];
  } else if ([self isKindOfClass:[UILongPressGestureRecognizer class]]) {
    WRITE("LongPress", Double, minimumPressDuration, UILongPressGestureRecognizer);
    WRITE("LongPress", Double, allowableMovement, UILongPressGestureRecognizer);
    WRITE("LongPress", Integer, numberOfTapsRequired, UILongPressGestureRecognizer);
    WRITE("LongPress", Integer, numberOfTouchesRequired, UILongPressGestureRecognizer);
  } else if ([self isKindOfClass:[UIScreenEdgePanGestureRecognizer class]]) {
    WRITE("ScreenEdgePan", Integer, edges, UIScreenEdgePanGestureRecognizer);
  } else if ([self isKindOfClass:[UIPanGestureRecognizer class]]) {
    WRITE("Pan", Integer, minimumNumberOfTouches, UIPanGestureRecognizer);
    WRITE("Pan", Integer, maximumNumberOfTouches, UIPanGestureRecognizer);
  } else if ([self isKindOfClass:[UISwipeGestureRecognizer class]]) {
    WRITE("Swipe", Integer, direction, UISwipeGestureRecognizer);
    WRITE("Swipe", Integer, numberOfTouchesRequired, UISwipeGestureRecognizer);
  }
}
@end

// ---- Backgrounds ----
@implementation UIBackgroundConfiguration (ApxArchiving)
- (void)encodeWithCoder:(NSCoder *)c {
#define CUSTOM(key, there, how) \
  if (there) [c encodeBool:YES forKey:@"hasCustomized-" key], [c how forKey:@key]
  CUSTOM("backgroundColor", self.backgroundColor, encodeObject:self.backgroundColor);
  CUSTOM("cornerRadius", self.cornerRadius != 0, encodeDouble:self.cornerRadius);
  CUSTOM("strokeColor", self.strokeColor, encodeObject:self.strokeColor);
  CUSTOM("strokeWidth", self.strokeWidth != 0, encodeDouble:self.strokeWidth);
  CUSTOM("strokeOutset", self.strokeOutset != 0, encodeDouble:self.strokeOutset);
  CUSTOM("image", self.image, encodeObject:self.image);
}
@end
