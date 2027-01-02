#import "Controls_Private.h"

// Lives behind the content, above its top. Pulled far enough it refreshes, and holds the content down by its height
// until endRefreshing.
static const double kHeight = 60, kPull = 110;

@interface UIScrollView (ApxRefresh)
- (void)_apxPulls:(UIRefreshControl *)control;  // tells it of every move from now on, while that is in it
@end

@implementation UIRefreshControl {
  UIActivityIndicatorView *_spinner;
  UILabel *_label;
  BOOL _fired, _holding;
  double _added;
}
@dynamic tintColor;
- (instancetype)init { return [self initWithFrame:CGRectZero]; }
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:CGRectMake(0, 0, UIScreen.mainScreen.bounds.size.width, kHeight)])) {
    _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    _spinner.hidesWhenStopped = NO;
    _spinner.hidden = NO;
    [self addSubview:_spinner];
    self.alpha = 0;
  }
  return self;
}
- (instancetype)initWithFrame:(CGRect)frame primaryAction:(UIAction *)action {
  if ((self = [self initWithFrame:frame]) && action)
    [self addAction:action forControlEvents:UIControlEventValueChanged];
  return self;
}
- (CGSize)intrinsicContentSize { return CGSizeMake(UIViewNoIntrinsicMetric, kHeight); }
- (CGSize)sizeThatFits:(CGSize)size { return CGSizeMake(size.width, kHeight); }
- (void)setAttributedTitle:(NSAttributedString *)title {
  _attributedTitle = [title copy];
  if (title && !_label) {
    _label = [[UILabel alloc] initWithFrame:CGRectZero];
    _label.textAlignment = NSTextAlignmentCenter;
    [self addSubview:_label];
  }
  _label.attributedText = title;
  [self setNeedsLayout];
}
- (void)tintColorDidChange {
  [super tintColorDidChange];
  _spinner.color = self.tintColor;
}
- (void)layoutSubviews {
  [super layoutSubviews];
  CGRect b = self.bounds;
  double up = _attributedTitle ? 10 : 0;
  _spinner.center = CGPointMake(b.size.width / 2, b.size.height / 2 - up);
  _label.frame = CGRectMake(8, b.size.height / 2 + 8, b.size.width - 16, 18);
}
- (UIScrollView *)_apxScrollView {
  return [self.superview isKindOfClass:[UIScrollView class]] ? (UIScrollView *)self.superview : nil;
}
- (void)_apxHold:(BOOL)hold {
  UIScrollView *s = [self _apxScrollView];
  if (hold == _holding || (hold && !s)) return;
  _holding = hold;
  UIEdgeInsets i = s.contentInset;
  if (hold) i.top += _added = kHeight;
  else i.top -= _added, _added = 0;
  s.contentInset = i;
}
// Gives the room above the content back. YES when the content was there and is on its way up.
- (BOOL)_apxLetGo {
  UIScrollView *s = [self _apxScrollView];
  double rest = -s.adjustedContentInset.top + (_holding ? _added : 0);
  BOOL back = s && s.contentOffset.y < rest && !s.dragging;
  if (back) [s setContentOffset:CGPointMake(s.contentOffset.x, rest) animated:s.window != nil];
  [self _apxHold:NO];  // after it: content on its way is not moved to the edge at once
  return back;
}
// Taken away or replaced while it refreshes.
- (void)willMoveToSuperview:(UIView *)view {
  [super willMoveToSuperview:view];
  if (_holding && view != self.superview) [self _apxLetGo];
}
- (void)didMoveToSuperview {
  [super didMoveToSuperview];
  [[self _apxScrollView] _apxPulls:self];
}
- (void)beginRefreshing {
  if (_refreshing) return;
  _refreshing = YES;
  self.alpha = 1;
  [_spinner startAnimating];
  // The content moves down only when the user pulled it; iOS leaves the offset alone when it is called in code.
  [self _apxHold:YES];
}
- (void)endRefreshing {
  if (!_refreshing) return;
  _refreshing = NO;
  if (![self _apxScrollView].dragging) _fired = NO;  // one pull refreshes once, however long the finger stays
  [_spinner stopAnimating];
  if (![self _apxLetGo]) self.alpha = 0;
}
// Called by the scroll view as its offset changes, and when the finger lifts.
- (void)_apxScrollViewDidScroll:(UIScrollView *)s {
  double pulled = -s.adjustedContentInset.top - s.contentOffset.y + (_holding ? _added : 0);
  CGRect f = CGRectMake(0, MIN(-kHeight, -pulled), s.bounds.size.width, kHeight);
  if (!CGRectEqualToRect(self.frame, f)) self.frame = f;
  if (_refreshing) return;
  self.alpha = MAX(0, MIN(1, (pulled - 15) / 50));
  if (pulled <= 1) _fired = NO;
  if (pulled < kPull || _fired || !s.dragging || !self.enabled) return;
  _fired = YES;
  _refreshing = YES;
  self.alpha = 1;
  [_spinner startAnimating];
  [self sendActionsForControlEvents:UIControlEventValueChanged];
}
- (void)_apxScrollViewDidEndDragging:(UIScrollView *)s {
  if (_refreshing) [self _apxHold:YES];
}
@end
