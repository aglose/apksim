// The calendar view: a month of days that is turned like a page, with decorations under the days and a selection of one
// day, of several days or of a week. How large and in which colors things are is UNDOCUMENTED, and is as in the calendar
// of a date picker (MonthGrid.m).
#import "Pickers_Private.h"

static const double HEAD = 44, NAMES = 22, ROW = 44, MARK = 18, SIDE = 8;

@interface UICalendarView ()
- (void)_apxReload;           // the days are made again: another calendar, other limits
- (void)_apxShowSelection;    // the same days, with what is chosen and what can be chosen now
- (NSCalendar *)_apxCalendar;  // with the locale and time zone in effect
- (NSDate *)_apxDayOf:(NSDateComponents *)components;
@end

// ---- Selections -----------------------------------------------------------------------------------------------------
@interface UICalendarSelection ()
@property(nonatomic, weak) UICalendarView *_apxView;
- (void)_apxPrepare;  // once before the questions about each day
- (BOOL)_apxHas:(NSDate *)day;
- (BOOL)_apxAllows:(NSDate *)day;
- (void)_apxTapped:(NSDate *)day;
@end
static NSDateComponents *day_components(UICalendarView *view, NSDate *day) {
  NSCalendar *c = [view _apxCalendar];
  NSDateComponents *d = [c components:NSCalendarUnitEra | NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay
                             fromDate:day];
  d.calendar = c;
  return d;
}
@implementation UICalendarSelection
- (instancetype)_apxInit __attribute__((objc_method_family(init))) { return [super init]; }
- (void)updateSelectableDates { [self._apxView _apxShowSelection]; }
- (void)_apxPrepare {}
- (BOOL)_apxHas:(NSDate *)day { return NO; }
- (BOOL)_apxAllows:(NSDate *)day { return YES; }
- (void)_apxTapped:(NSDate *)day {}
@end

@implementation UICalendarSelectionSingleDate {
  NSDate *_chosen;
}
- (instancetype)initWithDelegate:(id<UICalendarSelectionSingleDateDelegate>)delegate {
  if ((self = [super _apxInit])) _delegate = delegate;
  return self;
}
- (void)setSelectedDate:(NSDateComponents *)date { [self setSelectedDate:date animated:NO]; }
- (void)setSelectedDate:(NSDateComponents *)date animated:(BOOL)animated {
  _selectedDate = [date copy];
  [self updateSelectableDates];
}
- (void)_apxPrepare { _chosen = _selectedDate ? [self._apxView _apxDayOf:_selectedDate] : nil; }
- (BOOL)_apxHas:(NSDate *)day { return _chosen && [day isEqualToDate:_chosen]; }
- (BOOL)_apxCanSelect:(NSDateComponents *)date {
  id<UICalendarSelectionSingleDateDelegate> d = _delegate;
  return ![d respondsToSelector:@selector(dateSelection:canSelectDate:)] || [d dateSelection:self canSelectDate:date];
}
- (BOOL)_apxAllows:(NSDate *)day { return [self _apxCanSelect:day_components(self._apxView, day)]; }
// UNDOCUMENTED: the chosen day, tapped again, is given up when the delegate allows a selection of no date.
- (void)_apxTapped:(NSDate *)day {
  NSDateComponents *date = [self _apxHas:day] ? nil : day_components(self._apxView, day);
  if (![self _apxCanSelect:date]) return;
  self.selectedDate = date;
  [_delegate dateSelection:self didSelectDate:date];
}
@end

@implementation UICalendarSelectionMultiDate {
  NSMutableArray<NSDate *> *_days;  // of _selectedDates, in its order
}
- (instancetype)initWithDelegate:(id<UICalendarSelectionMultiDateDelegate>)delegate {
  if ((self = [super _apxInit])) {
    _delegate = delegate;
    _selectedDates = @[];
  }
  return self;
}
- (void)setSelectedDates:(NSArray<NSDateComponents *> *)dates { [self setSelectedDates:dates animated:NO]; }
- (void)setSelectedDates:(NSArray<NSDateComponents *> *)dates animated:(BOOL)animated {
  _selectedDates = [[NSArray alloc] initWithArray:dates ?: @[] copyItems:YES];
  [self updateSelectableDates];
}
- (void)_apxPrepare {
  _days = [NSMutableArray array];
  for (NSDateComponents *d in _selectedDates) [_days addObject:[self._apxView _apxDayOf:d] ?: NSDate.distantPast];
}
- (BOOL)_apxHas:(NSDate *)day { return [_days containsObject:day]; }
- (BOOL)_apxCan:(SEL)which change:(NSDateComponents *)date {
  id<UICalendarSelectionMultiDateDelegate> d = _delegate;
  if (![d respondsToSelector:which]) return YES;
  return which == @selector(multiDateSelection:canSelectDate:) ? [d multiDateSelection:self canSelectDate:date]
                                                               : [d multiDateSelection:self canDeselectDate:date];
}
- (BOOL)_apxAllows:(NSDate *)day {
  return [self _apxHas:day] || [self _apxCan:@selector(multiDateSelection:canSelectDate:) change:day_components(self._apxView, day)];
}
- (void)_apxTapped:(NSDate *)day {
  NSDateComponents *date = day_components(self._apxView, day);
  NSMutableArray *dates = [_selectedDates mutableCopy];
  if ([self _apxHas:day]) {
    if (![self _apxCan:@selector(multiDateSelection:canDeselectDate:) change:date]) return;
    for (NSUInteger i = dates.count; i-- > 0;)
      if ([_days[i] isEqualToDate:day]) [dates removeObjectAtIndex:i];
    self.selectedDates = dates;
    [_delegate multiDateSelection:self didDeselectDate:date];
  } else {
    if (![self _apxCan:@selector(multiDateSelection:canSelectDate:) change:date]) return;
    [dates addObject:date];
    self.selectedDates = dates;
    [_delegate multiDateSelection:self didSelectDate:date];
  }
}
@end

@implementation UICalendarSelectionWeekOfYear
- (instancetype)initWithDelegate:(id<UICalendarSelectionWeekOfYearDelegate>)delegate {
  if ((self = [super _apxInit])) _delegate = delegate;
  return self;
}
- (void)setSelectedWeekOfYear:(NSDateComponents *)week { [self setSelectedWeekOfYear:week animated:NO]; }
- (void)setSelectedWeekOfYear:(NSDateComponents *)week animated:(BOOL)animated {
  _selectedWeekOfYear = [week copy];
  [self updateSelectableDates];
}
- (NSDateComponents *)_apxWeekOf:(NSDate *)day {
  NSCalendar *c = [self._apxView _apxCalendar];
  NSDateComponents *w = [c components:NSCalendarUnitYearForWeekOfYear | NSCalendarUnitWeekOfYear fromDate:day];
  w.calendar = c;
  return w;
}
- (BOOL)_apxHas:(NSDate *)day {
  if (!_selectedWeekOfYear) return NO;
  NSDateComponents *w = [self _apxWeekOf:day];
  return w.weekOfYear == _selectedWeekOfYear.weekOfYear && w.yearForWeekOfYear == _selectedWeekOfYear.yearForWeekOfYear;
}
- (BOOL)_apxCanSelect:(NSDateComponents *)week {
  id<UICalendarSelectionWeekOfYearDelegate> d = _delegate;
  return ![d respondsToSelector:@selector(weekOfYearSelection:canSelectWeekOfYear:)] ||
         [d weekOfYearSelection:self canSelectWeekOfYear:week];
}
- (BOOL)_apxAllows:(NSDate *)day { return [self _apxCanSelect:[self _apxWeekOf:day]]; }
- (void)_apxTapped:(NSDate *)day {
  NSDateComponents *week = [self _apxHas:day] ? nil : [self _apxWeekOf:day];
  if (![self _apxCanSelect:week]) return;
  self.selectedWeekOfYear = week;
  [_delegate weekOfYearSelection:self didSelectWeekOfYear:week];
}
@end

// ---- Decorations ----------------------------------------------------------------------------------------------------
@implementation UICalendarViewDecoration {
  UIImage *_image;
  UIColor *_color;
  UICalendarViewDecorationSize _size;
  UIView * (^_provider)(void);
}
- (instancetype)init { return [self initWithImage:nil color:nil size:UICalendarViewDecorationSizeMedium]; }
- (instancetype)initWithImage:(UIImage *)image color:(UIColor *)color size:(UICalendarViewDecorationSize)size {
  if ((self = [super init])) {
    _image = image;
    _color = color;
    _size = size;
  }
  return self;
}
- (instancetype)initWithCustomViewProvider:(UIView * (^)(void))provider {
  if ((self = [super init])) _provider = [provider copy];
  return self;
}
+ (instancetype)decorationWithColor:(UIColor *)color size:(UICalendarViewDecorationSize)size {
  return [[self alloc] initWithImage:nil color:color size:size];
}
+ (instancetype)decorationWithImage:(UIImage *)image {
  return [[self alloc] initWithImage:image color:nil size:UICalendarViewDecorationSizeMedium];
}
+ (instancetype)decorationWithImage:(UIImage *)image color:(UIColor *)color size:(UICalendarViewDecorationSize)size {
  return [[self alloc] initWithImage:image color:color size:size];
}
+ (instancetype)decorationWithCustomViewProvider:(UIView * (^)(void))provider {
  return [[self alloc] initWithCustomViewProvider:provider];
}
- (UIView *)_apxMake {
  if (_provider) {
    UIView *v = _provider();
    if (![v isKindOfClass:UIView.class]) return nil;
    CGSize fits = [v systemLayoutSizeFittingSize:UILayoutFittingCompressedSize];
    if (fits.width <= 0 || fits.height <= 0) fits = [v sizeThatFits:CGSizeZero];
    if (fits.width > 0 && fits.height > 0) v.bounds = CGRectMake(0, 0, fits.width, fits.height);
    return v;
  }
  double side = _size == UICalendarViewDecorationSizeSmall ? 6 : _size == UICalendarViewDecorationSizeLarge ? 16 : 11;
  UIView *v;
  if (_image) {
    v = [[UIImageView alloc] initWithImage:_image];
    v.contentMode = UIViewContentModeScaleAspectFit;
    v.tintColor = _color ?: UIColor.systemFillColor;
  } else {
    v = [[UIView alloc] init];
    v.backgroundColor = _color ?: UIColor.systemFillColor;
    v.layer.cornerRadius = side / 2;
  }
  v.bounds = CGRectMake(0, 0, side, side);
  return v;
}
@end

// ---- A month --------------------------------------------------------------------------------------------------------
@interface ApxCalendarDay : UIControl
@property(nonatomic, strong) NSDate *day;
@property(nonatomic, strong) UILabel *number;
@property(nonatomic, strong) UIView *place, *mark;
@end
@implementation ApxCalendarDay
- (BOOL)_apxActsOnTap { return self.userInteractionEnabled; }
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) {
    _number = [[UILabel alloc] initWithFrame:CGRectZero];
    _number.textAlignment = NSTextAlignmentCenter;
    _number.clipsToBounds = YES;
    _place = [[UIView alloc] initWithFrame:CGRectZero];
    _place.clipsToBounds = YES;
    _place.userInteractionEnabled = NO;
    [self addSubview:_number];
    [self addSubview:_place];
  }
  return self;
}
- (void)setMark:(UIView *)mark {
  [_mark removeFromSuperview];
  _mark = mark;
  if (mark) [_place addSubview:mark];
  [self setNeedsLayout];
}
- (void)layoutSubviews {
  [super layoutSubviews];
  CGSize s = self.bounds.size;
  double below = _place.hidden ? 0 : MARK, side = MAX(0, MIN(MIN(s.width, s.height - below), 44));
  _number.frame = CGRectMake((s.width - side) / 2, (s.height - below - side) / 2, side, side);
  _number.layer.cornerRadius = side / 2;
  _place.frame = CGRectMake(0, s.height - below, s.width, below);
  _mark.center = CGPointMake(s.width / 2, below / 2);
}
- (BOOL)isAccessibilityElement { return YES; }
- (UIAccessibilityTraits)accessibilityTraits {
  return (self.userInteractionEnabled ? UIAccessibilityTraitButton : 0) |
         (self.selected ? UIAccessibilityTraitSelected : 0) | (self.enabled ? 0 : UIAccessibilityTraitNotEnabled);
}
@end

@interface ApxCalendarPage : UIView
@property(nonatomic, strong) NSDate *first;  // the start of its first day
@property(nonatomic, strong) NSMutableArray<ApxCalendarDay *> *cells;
@property(nonatomic, strong) UIView *week;  // behind the chosen week
@property(nonatomic) NSUInteger columns;
@end
@implementation ApxCalendarPage
- (void)layoutSubviews {
  [super layoutSubviews];
  NSUInteger week = MAX(1, _columns);
  double column = self.bounds.size.width / week, row = self.bounds.size.height / 6;
  BOOL rtl = apx_right_to_left(self);
  NSInteger line = -1;
  for (ApxCalendarDay *cell in _cells) {
    NSUInteger at = (NSUInteger)cell.tag % week;
    cell.frame = CGRectMake((rtl ? week - 1 - at : at) * column, (NSUInteger)cell.tag / week * row, column, row);
    if (cell.selected) line = cell.tag / (NSInteger)week;
  }
  if (_week.hidden || line < 0) return;
  CGRect bar = CGRectNull;
  for (ApxCalendarDay *cell in _cells)
    if (cell.selected) bar = CGRectUnion(bar, [self convertRect:cell.number.bounds fromView:cell.number]);
  if (CGRectIsNull(bar)) return;
  _week.frame = bar;
  _week.layer.cornerRadius = bar.size.height / 2;
}
@end

@interface UICalendarView () <UIScrollViewDelegate>
@end
@implementation UICalendarView {
  NSCalendar *_effective;
  NSDateFormatter *_titles, *_names;
  NSDate *_month;  // the start of the month that shows
  UIButton *_title, *_back, *_on;
  UIView *_weekdays;
  UIScrollView *_scroll;
  NSMutableArray<ApxCalendarPage *> *_pages;  // the month and those on both sides of it, where there are any
  UIDatePicker *_wheels;
  BOOL _localeSet, _moving;
}
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) [self _apxStartCalendar];
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  if ((self = [super initWithCoder:coder])) [self _apxStartCalendar];
  return self;
}
- (void)_apxStartCalendar {
  _calendar = NSCalendar.currentCalendar;
  _locale = _calendar.locale ?: NSLocale.currentLocale;
  _fontDesign = UIFontDescriptorSystemDesignDefault;
  _availableDateRange = [[NSDateInterval alloc] initWithStartDate:NSDate.distantPast endDate:NSDate.distantFuture];
  _wantsDateDecorations = YES;
  _pages = [NSMutableArray array];
  _title = [UIButton buttonWithType:UIButtonTypeCustom];
  [_title addTarget:self action:@selector(_apxToggleWheels) forControlEvents:UIControlEventTouchUpInside];
  _title.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeading;
  _back = [self _apxArrow:ApxGlyphChevronBack label:apx_kit_string(@"Previous Month") action:@selector(_apxBack)];
  _on = [self _apxArrow:ApxGlyphChevronForward label:apx_kit_string(@"Next Month") action:@selector(_apxOn)];
  _weekdays = [[UIView alloc] initWithFrame:CGRectZero];
  _scroll = [[UIScrollView alloc] initWithFrame:CGRectZero];
  _scroll.pagingEnabled = YES;
  _scroll.showsHorizontalScrollIndicator = _scroll.showsVerticalScrollIndicator = NO;
  _scroll.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
  _scroll.scrollsToTop = NO;
  _scroll.delegate = self;
  for (UIView *v in @[ _title, _weekdays, _scroll ]) [self addSubview:v];
  _month = [self _apxMonthOf:NSDate.date];
  [self _apxReload];
}
- (UIButton *)_apxArrow:(ApxGlyph)glyph label:(NSString *)label action:(SEL)action {
  UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
  [b setImage:apx_glyph(glyph, 20) forState:UIControlStateNormal];
  b.accessibilityLabel = label;
  [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
  [self addSubview:b];
  return b;
}

// ---- The calendar
- (NSCalendar *)_apxCalendar {
  if (_effective) return _effective;
  _effective = [_calendar copy];
  _effective.locale = _locale;
  if (_timeZone) _effective.timeZone = _timeZone;
  return _effective;
}
- (NSDateFormatter *)_apxFormatter:(NSString *)template {
  NSDateFormatter *f = [[NSDateFormatter alloc] init];
  f.locale = _locale;
  f.calendar = [self _apxCalendar];
  f.timeZone = f.calendar.timeZone;
  [f setLocalizedDateFormatFromTemplate:template];
  return f;
}
- (NSDate *)_apxMonthOf:(NSDate *)date {
  NSDate *first = nil;
  return [[self _apxCalendar] rangeOfUnit:NSCalendarUnitMonth startDate:&first interval:NULL forDate:date] ? first : date;
}
- (NSDate *)_apxDayOf:(NSDateComponents *)components {
  NSDate *date = [[self _apxCalendar] dateFromComponents:components];
  return date ? [[self _apxCalendar] startOfDayForDate:date] : nil;
}
// The month so many further, or nil when no day of it is in the range.
- (NSDate *)_apxMonth:(NSInteger)months {
  NSCalendar *c = [self _apxCalendar];
  NSDate *to = [c dateByAddingUnit:NSCalendarUnitMonth value:months toDate:_month options:0];
  return to && [self _apxShows:to] ? to : nil;
}
- (BOOL)_apxShows:(NSDate *)month {
  NSDate *next = [[self _apxCalendar] dateByAddingUnit:NSCalendarUnitMonth value:1 toDate:month options:0];
  return next && [next compare:_availableDateRange.startDate] == NSOrderedDescending &&
         [month compare:_availableDateRange.endDate] != NSOrderedDescending;
}
- (NSDate *)_apxNearest:(NSDate *)month {  // within the range
  if ([self _apxShows:month]) return month;
  BOOL early = [month compare:_availableDateRange.startDate] == NSOrderedAscending;
  return [self _apxMonthOf:early ? _availableDateRange.startDate : _availableDateRange.endDate];
}
- (void)_apxCalendarChanged {
  NSDate *shown = [_month dateByAddingTimeInterval:15 * 86400];  // the month around the same time
  _effective = nil;
  _titles = _names = nil;
  _month = [self _apxNearest:[self _apxMonthOf:shown]];
  [self _apxReload];
}
- (void)setCalendar:(NSCalendar *)calendar {
  _calendar = [calendar copy] ?: NSCalendar.currentCalendar;
  if (!_localeSet && _calendar.locale.localeIdentifier.length) _locale = _calendar.locale;
  [self _apxCalendarChanged];
}
- (void)setLocale:(NSLocale *)locale {
  _localeSet = locale != nil;
  _locale = locale ?: NSLocale.currentLocale;
  [self _apxCalendarChanged];
}
- (void)setTimeZone:(NSTimeZone *)zone {
  _timeZone = zone;
  [self _apxCalendarChanged];
}
- (void)setFontDesign:(UIFontDescriptorSystemDesign)design {
  _fontDesign = [design copy] ?: UIFontDescriptorSystemDesignDefault;
  [self _apxReload];
}
- (void)setAvailableDateRange:(NSDateInterval *)range {
  _availableDateRange = [range copy];
  [self _apxGo:_month animated:NO];
  [self _apxReload];
}
- (void)setDelegate:(id<UICalendarViewDelegate>)delegate {
  _delegate = delegate;
  [self _apxReload];
}
- (void)setWantsDateDecorations:(BOOL)wants {
  if (_wantsDateDecorations == wants) return;
  _wantsDateDecorations = wants;
  [self invalidateIntrinsicContentSize];
  [self _apxReload];
}
- (void)setSelectionBehavior:(UICalendarSelection *)selection {
  if (_selectionBehavior._apxView == self) _selectionBehavior._apxView = nil;
  _selectionBehavior = selection;
  selection._apxView = self;
  [self _apxShowSelection];
}

// ---- The month that shows
- (NSDateComponents *)visibleDateComponents {
  NSCalendar *c = [self _apxCalendar];
  NSDateComponents *d = [c components:NSCalendarUnitEra | NSCalendarUnitYear | NSCalendarUnitMonth fromDate:_month];
  d.calendar = c;
  return d;
}
- (void)setVisibleDateComponents:(NSDateComponents *)components { [self setVisibleDateComponents:components animated:NO]; }
- (void)setVisibleDateComponents:(NSDateComponents *)components animated:(BOOL)animated {
  NSDate *date = [[self _apxCalendar] dateFromComponents:components];
  if (date) [self _apxGo:[self _apxMonthOf:date] animated:animated];
}
- (void)_apxGo:(NSDate *)month animated:(BOOL)animated {
  month = [self _apxNearest:month];
  [self _apxSettle];
  if ([month isEqualToDate:_month]) return;
  if (animated && self.window && !_wheels) {  // it comes in from its side, whichever month it is
    BOOL later = [month compare:_month] == NSOrderedDescending;
    ApxCalendarPage *was = [self _apxPageOf:_month], *page = [self _apxMake:month];
    [_pages removeAllObjects];
    for (UIView *v in _scroll.subviews) if (v != was) [v removeFromSuperview];
    [_pages addObject:was];
    [_pages insertObject:page atIndex:later != apx_right_to_left(self) ? 1 : 0];
    [_scroll addSubview:page];
    [self _apxPlacePages:_month];
    _moving = YES;
    [_scroll setContentOffset:page.frame.origin animated:YES];
    return;
  }
  [self _apxArrive:month];
}
- (void)_apxArrive:(NSDate *)month {
  _moving = NO;
  if ([month isEqualToDate:_month]) return [self _apxFill];
  NSDateComponents *before = self.visibleDateComponents;
  _month = month;
  [self _apxFill];
  id<UICalendarViewDelegate> d = _delegate;
  if ([d respondsToSelector:@selector(calendarView:didChangeVisibleDateComponentsFrom:)])
    [d calendarView:self didChangeVisibleDateComponentsFrom:before];
}
- (void)_apxStep:(NSInteger)months {
  [self _apxSettle];
  NSDate *to = [self _apxMonth:months];
  if (to) [self _apxGo:to animated:YES];
}
- (void)_apxBack { [self _apxStep:-1]; }
- (void)_apxOn { [self _apxStep:1]; }
- (void)_apxSettle {  // the page that the scroll view stands at, or goes to, is the month now
  if (!_moving) return;
  _moving = NO;  // before the delegate hears of it, who may turn to another month
  double w = _scroll.bounds.size.width;
  NSInteger i = w > 0 ? lround(_scroll.contentOffset.x / w) : 0;
  if (i >= 0 && i < (NSInteger)_pages.count) [self _apxArrive:_pages[(NSUInteger)i].first];
}
- (void)scrollViewWillBeginDragging:(UIScrollView *)scroll { _moving = YES; }
- (void)scrollViewDidEndDragging:(UIScrollView *)scroll willDecelerate:(BOOL)decelerate {
  if (!decelerate) [self _apxSettle];
}
- (void)scrollViewDidEndDecelerating:(UIScrollView *)scroll { [self _apxSettle]; }
- (void)scrollViewDidEndScrollingAnimation:(UIScrollView *)scroll { [self _apxSettle]; }

- (void)_apxToggleWheels {
  if (_wheels) {
    [_wheels removeFromSuperview];
    _wheels = nil;
  } else {
    [self _apxSettle];
    _wheels = [[UIDatePicker alloc] initWithFrame:CGRectZero];
    _wheels.datePickerMode = UIDatePickerModeYearAndMonth;
    _wheels.preferredDatePickerStyle = UIDatePickerStyleWheels;
    _wheels.calendar = _calendar;
    _wheels.locale = _locale;
    _wheels.timeZone = _timeZone;
    if (![_availableDateRange.startDate isEqualToDate:NSDate.distantPast])
      _wheels.minimumDate = _availableDateRange.startDate;
    if (![_availableDateRange.endDate isEqualToDate:NSDate.distantFuture])
      _wheels.maximumDate = _availableDateRange.endDate;
    _wheels.date = _month;
    [_wheels addTarget:self action:@selector(_apxTurned) forControlEvents:UIControlEventValueChanged];
    [self addSubview:_wheels];
  }
  _weekdays.hidden = _scroll.hidden = _back.hidden = _on.hidden = _wheels != nil;
  [self _apxFill];
  [self setNeedsLayout];
}
- (void)_apxTurned { [self _apxGo:[self _apxMonthOf:_wheels.date] animated:NO]; }

// ---- What is shown
- (UIFont *)_apxFont:(double)size weight:(UIFontWeight)weight {
  UIFont *f = [UIFont systemFontOfSize:size weight:weight];
  if ([_fontDesign isEqualToString:UIFontDescriptorSystemDesignDefault]) return f;
  UIFontDescriptor *d = [f.fontDescriptor fontDescriptorWithDesign:_fontDesign];
  return d ? [UIFont fontWithDescriptor:d size:size] : f;
}
- (ApxCalendarPage *)_apxPageOf:(NSDate *)month {
  for (ApxCalendarPage *p in _pages) if ([p.first isEqualToDate:month]) return p;
  return nil;
}
- (void)_apxReload {
  for (ApxCalendarPage *p in _pages) [p removeFromSuperview];
  [_pages removeAllObjects];
  _moving = NO;
  [self _apxFill];
}
- (void)_apxFill {
  NSCalendar *c = [self _apxCalendar];
  if (!_titles) _titles = [self _apxFormatter:@"yMMMM"];
  if (!_names) _names = [self _apxFormatter:@"EEEEMMMMd"];
  _title.titleLabel.font = [self _apxFont:17 weight:UIFontWeightSemibold];
  [_title setTitle:[_titles stringFromDate:_month] forState:UIControlStateNormal];
  [_title setTitleColor:_wheels ? self.tintColor : UIColor.labelColor forState:UIControlStateNormal];
  NSArray<NSString *> *names =
      c.shortStandaloneWeekdaySymbols.count ? c.shortStandaloneWeekdaySymbols : c.shortWeekdaySymbols;
  NSUInteger week = MAX(1, names.count), start = (c.firstWeekday - 1) % week;
  while (_weekdays.subviews.count < week) {
    UILabel *l = [[UILabel alloc] initWithFrame:CGRectZero];
    l.textColor = UIColor.tertiaryLabelColor;
    l.textAlignment = NSTextAlignmentCenter;
    [_weekdays addSubview:l];
  }
  for (NSUInteger i = 0; i < names.count; i++) {
    UILabel *l = _weekdays.subviews[i];
    l.font = [self _apxFont:13 weight:UIFontWeightSemibold];
    l.text = [names[(start + i) % week] uppercaseStringWithLocale:_locale];
  }
  NSDate *before = [self _apxMonth:-1], *after = [self _apxMonth:1];
  _back.enabled = before != nil;
  _on.enabled = after != nil;
  NSMutableArray *pages = [NSMutableArray array];
  for (NSDate *m in @[ before ?: NSNull.null, _month, after ?: NSNull.null ])
    if ([m isKindOfClass:NSDate.class]) [pages addObject:[self _apxPageOf:m] ?: [self _apxMake:m]];
  for (ApxCalendarPage *p in _pages) if (![pages containsObject:p]) [p removeFromSuperview];
  _pages = apx_right_to_left(self) ? [pages.reverseObjectEnumerator.allObjects mutableCopy] : pages;
  for (ApxCalendarPage *p in _pages) if (!p.superview) [_scroll addSubview:p];
  [self _apxPlacePages:_month];
  [self _apxShowSelection];
  [self setNeedsLayout];
}
- (ApxCalendarPage *)_apxMake:(NSDate *)first {
  NSCalendar *c = [self _apxCalendar];
  ApxCalendarPage *page = [[ApxCalendarPage alloc] initWithFrame:CGRectZero];
  page.cells = [NSMutableArray array];
  page.week = [[UIView alloc] initWithFrame:CGRectZero];
  page.week.hidden = YES;
  [page addSubview:page.week];
  page.first = first;
  NSUInteger week = page.columns = MAX(1, c.shortWeekdaySymbols.count), start = (c.firstWeekday - 1) % week;
  NSUInteger days = [c rangeOfUnit:NSCalendarUnitDay inUnit:NSCalendarUnitMonth forDate:first].length;
  NSUInteger blank = ((NSUInteger)[c component:NSCalendarUnitWeekday fromDate:first] - 1 + week - start) % week;
  for (NSUInteger i = 0; i < MIN(days, 64u); i++) {
    ApxCalendarDay *cell = [[ApxCalendarDay alloc] initWithFrame:CGRectZero];
    cell.day = [c startOfDayForDate:[c dateByAddingUnit:NSCalendarUnitDay value:(NSInteger)i toDate:first options:0]];
    cell.tag = (NSInteger)(i + blank);
    cell.accessibilityLabel = [_names stringFromDate:cell.day];
    cell.number.text = apx_number((NSInteger)i + 1, 1, _locale);
    cell.place.hidden = !_wantsDateDecorations;
    [cell addTarget:self action:@selector(_apxChose:) forControlEvents:UIControlEventTouchUpInside];
    [page.cells addObject:cell];
    [page addSubview:cell];
    [self _apxDecorate:cell];
  }
  [self _apxShowSelectionIn:page];
  return page;
}
- (void)_apxDecorate:(ApxCalendarDay *)cell {
  id<UICalendarViewDelegate> d = _delegate;
  UICalendarViewDecoration *mark = nil;
  if (_wantsDateDecorations && [d respondsToSelector:@selector(calendarView:decorationForDateComponents:)])
    mark = [d calendarView:self decorationForDateComponents:day_components(self, cell.day)];
  cell.mark = [mark _apxMake];
}
- (void)reloadDecorationsForDateComponents:(NSArray<NSDateComponents *> *)dates animated:(BOOL)animated {
  NSMutableSet *days = [NSMutableSet set];
  for (NSDateComponents *d in dates) {
    NSDate *day = [self _apxDayOf:d];
    if (day) [days addObject:day];
  }
  for (ApxCalendarPage *p in [_pages copy])
    for (ApxCalendarDay *cell in p.cells) {
      if (![days containsObject:cell.day]) continue;
      if (animated && self.window && [p.first isEqualToDate:_month])
        [UIView transitionWithView:cell.place duration:0.2 options:UIViewAnimationOptionTransitionCrossDissolve
                        animations:^{ [self _apxDecorate:cell]; } completion:nil];
      else
        [self _apxDecorate:cell];
    }
}
- (void)_apxShowSelection {
  for (ApxCalendarPage *p in _pages) [self _apxShowSelectionIn:p];
}
- (void)_apxShowSelectionIn:(ApxCalendarPage *)page {
  NSCalendar *c = [self _apxCalendar];
  UICalendarSelection *s = _selectionBehavior;
  BOOL weeks = [s isKindOfClass:UICalendarSelectionWeekOfYear.class], any = NO;
  UIColor *tint = self.tintColor;
  NSDate *from = [c startOfDayForDate:_availableDateRange.startDate];
  [s _apxPrepare];
  for (ApxCalendarDay *cell in page.cells) {
    BOOL today = [c isDateInToday:cell.day], chosen = [s _apxHas:cell.day];
    any |= chosen;
    cell.selected = chosen;
    cell.enabled = [cell.day compare:from] != NSOrderedAscending &&
                   [cell.day compare:_availableDateRange.endDate] != NSOrderedDescending && (!s || [s _apxAllows:cell.day]);
    cell.userInteractionEnabled = s != nil;
    UILabel *l = cell.number;
    l.font = [self _apxFont:chosen && !weeks ? 24 : 20 weight:chosen ? UIFontWeightMedium : UIFontWeightRegular];
    l.backgroundColor = !chosen || weeks ? UIColor.clearColor : today ? tint : [tint colorWithAlphaComponent:0.12];
    l.textColor = !cell.enabled ? UIColor.tertiaryLabelColor : chosen && today && !weeks ? UIColor.whiteColor
        : chosen || today ? tint : UIColor.labelColor;
  }
  page.week.hidden = !(weeks && any);
  page.week.backgroundColor = [tint colorWithAlphaComponent:0.12];
  [page setNeedsLayout];
}
- (void)tintColorDidChange {
  [super tintColorDidChange];
  [self _apxShowSelection];
}
- (void)_apxChose:(ApxCalendarDay *)cell {
  [_selectionBehavior _apxPrepare];
  [_selectionBehavior _apxTapped:cell.day];
}

// ---- Layout
- (CGSize)_apxSize { return CGSizeMake(320, HEAD + NAMES + 6 * (ROW + (_wantsDateDecorations ? MARK : 0)) + 6); }
- (CGSize)intrinsicContentSize { return [self _apxSize]; }
- (CGSize)sizeThatFits:(CGSize)size {
  CGSize own = [self _apxSize];
  return CGSizeMake(size.width > own.width && size.width < 1e6 ? size.width : own.width, own.height);
}
- (void)_apxPlacePages:(NSDate *)at {
  CGSize s = _scroll.bounds.size;
  double x = 0;
  for (NSUInteger i = 0; i < _pages.count; i++) {
    _pages[i].frame = CGRectMake(i * s.width, 0, s.width, s.height);
    if ([_pages[i].first isEqualToDate:at]) x = i * s.width;
  }
  _scroll.contentSize = CGSizeMake(_pages.count * s.width, s.height);
  _scroll.contentOffset = CGPointMake(x, 0);
}
- (void)layoutSubviews {
  [super layoutSubviews];
  CGRect b = self.bounds;
  double w = MAX(0, b.size.width - 2 * SIDE);
  BOOL rtl = apx_right_to_left(self);
  double title = MAX(0, MIN(w - 100, [_title sizeThatFits:CGSizeMake(w, HEAD)].width + 8));
  _title.frame = CGRectMake(rtl ? b.size.width - SIDE - 8 - title : SIDE + 8, 0, title, HEAD);
  CGRect far = CGRectMake(rtl ? SIDE : b.size.width - SIDE - 44, 0, 44, HEAD);
  _on.frame = far;
  _back.frame = CGRectOffset(far, rtl ? 48 : -48, 0);
  _weekdays.frame = CGRectMake(SIDE, HEAD, w, NAMES);
  _wheels.frame = CGRectMake(0, HEAD, b.size.width, 216);
  NSUInteger week = MAX(1, _weekdays.subviews.count);
  double column = w / week;
  for (NSUInteger i = 0; i < _weekdays.subviews.count; i++)
    _weekdays.subviews[i].frame = CGRectMake((rtl ? week - 1 - i : i) * column, 0, column, NAMES);
  CGRect days = CGRectMake(SIDE, HEAD + NAMES, w, MAX(0, b.size.height - HEAD - NAMES - 6));
  if (!CGRectEqualToRect(days, _scroll.frame)) {
    _scroll.frame = days;
    [self _apxPlacePages:_month];
  }
}
@end
