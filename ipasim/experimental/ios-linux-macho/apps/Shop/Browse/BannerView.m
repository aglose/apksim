#import "BannerView.h"
#import "BrowseViewController.h"
#import "ShopStore.h"

static const NSTimeInterval kInterval = 4;

@interface BannerView () <UIScrollViewDelegate>
@end

@implementation BannerView {
  UIScrollView *_scroll;
  UIPageControl *_dots;
  UIStackView *_pages;
  NSTimer *_timer;
  CGFloat _laidOutWidth;
}

- (instancetype)initWithFrame:(CGRect)frame {
  if (!(self = [super initWithFrame:frame])) return nil;
  _scroll = [UIScrollView new];
  _scroll.pagingEnabled = YES;
  _scroll.showsHorizontalScrollIndicator = NO;
  _scroll.delegate = self;
  _scroll.layer.cornerRadius = 14;
  _scroll.clipsToBounds = YES;
  _pages = [UIStackView new];
  _pages.distribution = UIStackViewDistributionFillEqually;
  _dots = [UIPageControl new];
  _dots.numberOfPages = Catalog.shared.banners.count;
  _dots.currentPageIndicatorTintColor = UIColor.labelColor;
  _dots.pageIndicatorTintColor = UIColor.tertiaryLabelColor;
  [_dots addTarget:self action:@selector(dotsChanged) forControlEvents:UIControlEventValueChanged];
  for (NSDictionary *banner in Catalog.shared.banners) [_pages addArrangedSubview:[self pageFor:banner]];

  NSDictionary *views = NSDictionaryOfVariableBindings(_scroll, _dots);
  for (UIView *view in @[ _scroll, _dots, _pages ]) view.translatesAutoresizingMaskIntoConstraints = NO;
  [self addSubview:_scroll];
  [self addSubview:_dots];
  [_scroll addSubview:_pages];
  [self addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"H:|[_scroll]|" options:0 metrics:nil views:views]];
  [self addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"V:|[_scroll(150)][_dots(26)]|" options:NSLayoutFormatAlignAllCenterX
                                                               metrics:nil
                                                                 views:views]];
  UILayoutGuide *content = _scroll.contentLayoutGuide, *frameGuide = _scroll.frameLayoutGuide;
  [NSLayoutConstraint activateConstraints:@[
    [_pages.leadingAnchor constraintEqualToAnchor:content.leadingAnchor], [_pages.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
    [_pages.topAnchor constraintEqualToAnchor:content.topAnchor], [_pages.bottomAnchor constraintEqualToAnchor:content.bottomAnchor],
    [_pages.heightAnchor constraintEqualToAnchor:frameGuide.heightAnchor],
    [_pages.widthAnchor constraintEqualToAnchor:frameGuide.widthAnchor multiplier:Catalog.shared.banners.count],
  ]];
  return self;
}

- (UIView *)pageFor:(NSDictionary *)banner {
  UIView *page = [UIView new];
  page.backgroundColor = ColorFromHex(banner[@"color"]);
  UILabel *title = [UILabel new], *subtitle = [UILabel new];
  title.text = banner[@"title"];
  title.font = [UIFont systemFontOfSize:24 weight:UIFontWeightBold];
  subtitle.text = banner[@"subtitle"];
  subtitle.font = [UIFont systemFontOfSize:15];
  title.textColor = subtitle.textColor = UIColor.whiteColor;
  UIStackView *text = [[UIStackView alloc] initWithArrangedSubviews:@[ title, subtitle ]];
  text.axis = UILayoutConstraintAxisVertical;
  text.alignment = UIStackViewAlignmentLeading;
  text.spacing = 4;
  text.translatesAutoresizingMaskIntoConstraints = NO;
  [page addSubview:text];
  [NSLayoutConstraint activateConstraints:@[
    [text.leadingAnchor constraintEqualToAnchor:page.leadingAnchor constant:20],
    [text.bottomAnchor constraintEqualToAnchor:page.bottomAnchor constant:-18],
    [text.trailingAnchor constraintLessThanOrEqualToAnchor:page.trailingAnchor constant:-20],
  ]];
  return page;
}

- (void)didMoveToWindow {
  [super didMoveToWindow];
  [self stop];
  if (self.window) [self start];
}

- (void)start {
  __weak typeof(self) weakSelf = self;
  _timer = [NSTimer scheduledTimerWithTimeInterval:kInterval repeats:YES block:^(NSTimer *timer) { [weakSelf next]; }];
  _timer.tolerance = 0.2;
}

- (void)stop {
  [_timer invalidate];
  _timer = nil;
}

- (BOOL)mirrored { return self.effectiveUserInterfaceLayoutDirection == UIUserInterfaceLayoutDirectionRightToLeft; }

- (CGPoint)offsetOfPage:(NSInteger)page {
  NSInteger column = self.mirrored ? _dots.numberOfPages - 1 - page : page;
  return CGPointMake(column * _scroll.bounds.size.width, 0);
}

- (void)next { [self show:(_dots.currentPage + 1) % _dots.numberOfPages animated:YES]; }

- (void)show:(NSInteger)page animated:(BOOL)animated {
  _dots.currentPage = page;
  [_scroll setContentOffset:[self offsetOfPage:page] animated:animated];
}

- (void)dotsChanged {
  [self stop];
  [self show:_dots.currentPage animated:YES];
}

- (NSInteger)page { return _dots.currentPage; }

- (void)layoutSubviews {
  [super layoutSubviews];
  // Rotation and the first layout keep the page, not the offset.
  if (_scroll.bounds.size.width == _laidOutWidth) return;
  _laidOutWidth = _scroll.bounds.size.width;
  [_scroll layoutIfNeeded];
  [self show:_dots.currentPage animated:NO];
}

- (void)scrollViewWillBeginDragging:(UIScrollView *)scrollView { [self stop]; }

- (void)scrollViewDidEndDecelerating:(UIScrollView *)scrollView {
  NSInteger column = lround(scrollView.contentOffset.x / MAX(scrollView.bounds.size.width, 1));
  _dots.currentPage = self.mirrored ? _dots.numberOfPages - 1 - column : column;
  if (!_timer) [self start];
}

@end
