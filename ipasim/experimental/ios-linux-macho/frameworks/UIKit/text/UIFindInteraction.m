// Finding text in a view: the panel, the session that keeps what was found, and what connects both to the view. The view says itself where the text
// is and how it looks when found (UITextSearching; for UITextView in UITextView.m), or brings a session of its own.
//
// UNDOCUMENTED: how the panel looks, that a search starts at the selection and goes around at the ends, and that it does not mind capital letters.
#import "UIKit/controls/TextEditing_Private.h"
#import "Find_Private.h"

@implementation UITextSearchOptions {
 @package
  UITextSearchMatchMethod _method;
  NSStringCompareOptions _compare;
}
- (instancetype)init {
  if ((self = [super init])) _compare = NSCaseInsensitiveSearch;
  return self;
}
- (UITextSearchMatchMethod)wordMatchMethod { return _method; }
- (NSStringCompareOptions)stringCompareOptions { return _compare; }
@end

NSArray<UIKeyCommand *> *apx_find_commands(BOOL withFind) {
  UIKeyCommand *next = [UIKeyCommand keyCommandWithInput:@"g" modifierFlags:UIKeyModifierCommand action:@selector(findNext:)],
               *back = [UIKeyCommand keyCommandWithInput:@"g" modifierFlags:UIKeyModifierCommand | UIKeyModifierShift
                                                  action:@selector(findPrevious:)],
               *find = [UIKeyCommand keyCommandWithInput:@"f" modifierFlags:UIKeyModifierCommand action:@selector(find:)];
  return withFind ? @[ find, next, back ] : @[ next, back ];
}

// ---- Sessions ----

@interface UIFindInteraction ()
- (void)_apxMakeRoom;
@end
@interface UIFindSession () {
 @package
  __weak UIFindInteraction *_interaction;
}
@end
@implementation UIFindSession
- (NSInteger)resultCount { return 0; }
- (NSInteger)highlightedResultIndex { return NSNotFound; }
- (BOOL)supportsReplacement { return NO; }
- (BOOL)allowsReplacementForCurrentlyHighlightedResult { return self.supportsReplacement; }
- (void)performSearchWithQuery:(NSString *)query options:(UITextSearchOptions *)options {}
- (void)performSingleReplacementWithSearchQuery:(NSString *)query replacementString:(NSString *)text options:(UITextSearchOptions *)options {}
- (void)replaceAllInstancesOfSearchQuery:(NSString *)query withReplacementString:(NSString *)text options:(UITextSearchOptions *)options {}
- (void)highlightNextResultInDirection:(UITextStorageDirection)direction {}
- (void)invalidateFoundResults { [_interaction updateResultCount]; }
@end

@interface ApxFound : NSObject {
 @package
  UITextRange *_range;
  id _document;
}
@end
@implementation ApxFound
@end

// What one search finds. The app may search on any thread; the session gets all of it on the main one, unless another search began since.
@interface ApxFoundRanges : NSObject <UITextSearchAggregator> {
 @package
  __weak UITextSearchingFindSession *_session;
  NSMutableArray<ApxFound *> *_all;
}
@end
@interface UITextSearchingFindSession () {
 @package
  ApxFoundRanges *_ranges;
  NSArray<ApxFound *> *_found;
  NSInteger _at;
  NSString *_query, *_replacement;
  UITextSearchOptions *_options;
  ApxFound *_from;  // where the next search starts, in place of the selection
}
- (void)_apxTake:(ApxFoundRanges *)ranges;
@end
@implementation ApxFoundRanges
- (instancetype)init {
  if ((self = [super init])) _all = [NSMutableArray array];
  return self;
}
static BOOL same(id a, id b) { return a == b || [a isEqual:b]; }
- (void)_apxTell {
  if (NSThread.isMainThread) [_session _apxTake:self];
  else dispatch_async(dispatch_get_main_queue(), ^{ [self->_session _apxTake:self]; });
}
- (NSOrderedSet<UITextRange *> *)allFoundRanges {
  NSMutableOrderedSet *all = [NSMutableOrderedSet orderedSet];
  @synchronized(self) { for (ApxFound *f in _all) [all addObject:f->_range]; }
  return all;
}
- (void)foundRange:(UITextRange *)range forSearchString:(NSString *)string inDocument:(UITextSearchDocumentIdentifier)document {
  if (!range) return;
  ApxFound *f = [[ApxFound alloc] init];
  f->_range = range;
  f->_document = document;
  @synchronized(self) { [_all addObject:f]; }
}
- (void)finishedSearching { [self _apxTell]; }
- (void)invalidateFoundRange:(UITextRange *)range inDocument:(UITextSearchDocumentIdentifier)document {
  @synchronized(self) {
    [_all filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(ApxFound *f, NSDictionary *b) {
      return !same(f->_range, range) || !same(f->_document, document);
    }]];
  }
  [self _apxTell];
}
- (void)invalidate {
  @synchronized(self) { [_all removeAllObjects]; }
  [self _apxTell];
}
@end

@implementation UITextSearchingFindSession
- (instancetype)initWithSearchableObject:(id<UITextSearching>)object {
  if ((self = [super init])) {
    _searchableObject = object;
    _at = NSNotFound;
  }
  return self;
}
- (NSInteger)resultCount { return (NSInteger)_found.count; }
- (NSInteger)highlightedResultIndex { return _at; }
- (BOOL)supportsReplacement {
  id<UITextSearching> o = _searchableObject;
  return [o respondsToSelector:@selector(supportsTextReplacement)] && o.supportsTextReplacement;
}
- (BOOL)allowsReplacementForCurrentlyHighlightedResult {
  id<UITextSearching> o = _searchableObject;
  if (_at == NSNotFound || !self.supportsReplacement) return NO;
  if (![o respondsToSelector:@selector(shouldReplaceFoundTextInRange:inDocument:withText:)]) return YES;
  return [o shouldReplaceFoundTextInRange:_found[_at]->_range inDocument:_found[_at]->_document withText:_replacement ?: @""];
}
- (NSComparisonResult)_apxCompare:(ApxFound *)a to:(ApxFound *)b {
  id<UITextSearching> o = _searchableObject;
  if (a->_document && b->_document && !same(a->_document, b->_document) &&
      [o respondsToSelector:@selector(compareOrderFromDocument:toDocument:)])
    return [o compareOrderFromDocument:a->_document toDocument:b->_document];
  return [o compareFoundRange:a->_range toRange:b->_range inDocument:a->_document];
}
- (void)performSearchWithQuery:(NSString *)query options:(UITextSearchOptions *)options {
  if (!query.length) return [self invalidateFoundResults];
  _query = [query copy];
  _options = options ?: [[UITextSearchOptions alloc] init];
  _ranges = [[ApxFoundRanges alloc] init];
  _ranges->_session = self;
  [_searchableObject performTextSearchWithQueryString:_query usingOptions:_options resultAggregator:_ranges];
}
- (void)_apxAgain {
  if (!_query) return;
  if (_at != NSNotFound) _from = _found[_at];
  [self performSearchWithQuery:_query options:_options];
}
- (void)_apxTake:(ApxFoundRanges *)ranges {
  if (ranges != _ranges) return;  // an older search
  id<UITextSearching> o = _searchableObject;
  NSArray *all;
  @synchronized(ranges) { all = [ranges->_all copy]; }
  _found = [all sortedArrayWithOptions:NSSortStable usingComparator:^(ApxFound *a, ApxFound *b) { return [self _apxCompare:a to:b]; }];
  ApxFound *from = _from;
  _from = nil;
  if (!from && o.selectedTextRange) {
    from = [[ApxFound alloc] init];
    from->_range = o.selectedTextRange;
    if ([o respondsToSelector:@selector(selectedTextSearchDocument)]) from->_document = o.selectedTextSearchDocument;
  }
  NSInteger at = _found.count ? 0 : NSNotFound;
  if (from) {
    for (NSUInteger i = 0; i < _found.count; i++) {
      if ([self _apxCompare:_found[i] to:from] == NSOrderedAscending) continue;
      at = (NSInteger)i;
      break;
    }
  }
  [o clearAllDecoratedFoundText];
  _at = NSNotFound;
  for (ApxFound *f in _found) [self _apxStyle:f as:UITextSearchFoundTextStyleFound];
  [self _apxHighlight:at];
}
- (void)_apxStyle:(ApxFound *)f as:(UITextSearchFoundTextStyle)style {
  [_searchableObject decorateFoundTextRange:f->_range inDocument:f->_document usingStyle:style];
}
- (void)_apxHighlight:(NSInteger)at {
  id<UITextSearching> o = _searchableObject;
  if (_at != NSNotFound) [self _apxStyle:_found[_at] as:UITextSearchFoundTextStyleFound];
  _at = at;
  if (at != NSNotFound) {
    ApxFound *f = _found[at];
    if ([o respondsToSelector:@selector(willHighlightFoundTextRange:inDocument:)]) [o willHighlightFoundTextRange:f->_range inDocument:f->_document];
    [self _apxStyle:f as:UITextSearchFoundTextStyleHighlighted];
    [_interaction _apxMakeRoom];
    if ([o respondsToSelector:@selector(scrollRangeToVisible:inDocument:)]) [o scrollRangeToVisible:f->_range inDocument:f->_document];
  }
  [_interaction updateResultCount];
}
- (void)highlightNextResultInDirection:(UITextStorageDirection)direction {
  NSInteger n = (NSInteger)_found.count;
  if (n) [self _apxHighlight:(_at + (direction == UITextStorageDirectionForward ? 1 : n - 1)) % n];
}
- (void)performSingleReplacementWithSearchQuery:(NSString *)query replacementString:(NSString *)text options:(UITextSearchOptions *)options {
  id<UITextSearching> o = _searchableObject;
  _replacement = [text copy] ?: @"";
  if (!self.allowsReplacementForCurrentlyHighlightedResult || ![o respondsToSelector:@selector(replaceFoundTextInRange:inDocument:withText:)]) return;
  ApxFound *f = _found[_at];
  [o replaceFoundTextInRange:f->_range inDocument:f->_document withText:_replacement];
  [self performSearchWithQuery:query options:options];  // from the selection, which is behind the new text
}
- (void)replaceAllInstancesOfSearchQuery:(NSString *)query withReplacementString:(NSString *)text options:(UITextSearchOptions *)options {
  id<UITextSearching> o = _searchableObject;
  if (!query.length || !self.supportsReplacement || ![o respondsToSelector:@selector(replaceAllOccurrencesOfQueryString:usingOptions:withText:)]) return;
  [o replaceAllOccurrencesOfQueryString:query usingOptions:options ?: [[UITextSearchOptions alloc] init] withText:text ?: @""];
  [self performSearchWithQuery:query options:options];
}
- (void)invalidateFoundResults {
  _query = nil;
  _ranges = nil;
  _found = nil;
  _from = nil;
  _at = NSNotFound;
  [_searchableObject clearAllDecoratedFoundText];
  [super invalidateFoundResults];
}
@end

// ---- The panel ----

@interface ApxFindPanel : UIView <UITextFieldDelegate> {
 @package
  __weak UIFindInteraction *_owner;
  UITextField *_search, *_replace;
  UILabel *_count;
  UIButton *_options, *_back, *_next, *_done, *_one, *_all;
  UIView *_line;
  BOOL _replaces;
}
@end
@interface UIFindInteraction () {
 @package
  ApxFindPanel *_panel;
  UITextSearchOptions *_options;
  __weak UIResponder *_before;  // had the keyboard
  double _room;                 // added to the insets of the view that scrolls
}
- (void)_apxTyped;
- (void)_apxReplace:(BOOL)all;
- (UIMenu *)_apxOptionsMenu;
@end
static const double kRow = 44;
@implementation ApxFindPanel
- (UIButton *)_apxButton:(NSString *)title symbol:(NSString *)symbol action:(SEL)action {
  UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
  if (symbol) [b setImage:[UIImage systemImageNamed:symbol] forState:UIControlStateNormal];
  else [b setTitle:apx_kit_string(title) forState:UIControlStateNormal];
  b.accessibilityLabel = apx_kit_string(title);
  if (action) [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
  [self addSubview:b];
  return b;
}
- (UITextField *)_apxField:(NSString *)prompt {
  UITextField *f = [[UITextField alloc] init];
  f.placeholder = apx_kit_string(prompt);
  f.borderStyle = UITextBorderStyleRoundedRect;
  f.font = [UIFont systemFontOfSize:15];
  f.autocapitalizationType = UITextAutocapitalizationTypeNone;
  f.autocorrectionType = UITextAutocorrectionTypeNo;
  f.returnKeyType = UIReturnKeySearch;
  f.delegate = self;
  [f addTarget:self action:@selector(typed) forControlEvents:UIControlEventEditingChanged];
  [self addSubview:f];
  return f;
}
- (instancetype)initWithFrame:(CGRect)frame {
  if (!(self = [super initWithFrame:frame])) return nil;
  self.backgroundColor = UIColor.secondarySystemBackgroundColor;
  [self addSubview:_line = [[UIView alloc] init]];
  _line.backgroundColor = UIColor.separatorColor;
  _options = [self _apxButton:@"Find Options" symbol:@"magnifyingglass" action:NULL];
  _options.showsMenuAsPrimaryAction = YES;
  _search = [self _apxField:@"Find"];
  _count = [[UILabel alloc] init];
  _count.font = [UIFont systemFontOfSize:12];
  _count.textColor = UIColor.secondaryLabelColor;
  _count.textAlignment = NSTextAlignmentCenter;
  _count.adjustsFontSizeToFitWidth = YES;
  [self addSubview:_count];
  _back = [self _apxButton:@"Find Previous" symbol:@"chevron.up" action:@selector(findPrevious:)];
  _next = [self _apxButton:@"Find Next" symbol:@"chevron.down" action:@selector(findNext:)];
  _done = [self _apxButton:@"Done" symbol:nil action:@selector(done)];
  _replace = [self _apxField:@"Replace"];
  _replace.returnKeyType = UIReturnKeyDone;
  _one = [self _apxButton:@"Replace" symbol:nil action:@selector(one)];
  _all = [self _apxButton:@"Replace All" symbol:nil action:@selector(all)];
  return self;
}
- (void)layoutSubviews {
  [super layoutSubviews];
  UIEdgeInsets safe = self.window.safeAreaInsets;
  double x = safe.left + 8, end = self.bounds.size.width - safe.right - 8, y = 0;
  _line.frame = CGRectMake(0, 0, self.bounds.size.width, 0.5);
  _done.frame = CGRectMake(end - 52, y, 52, kRow);
  _next.frame = CGRectMake(end - 52 - 40, y, 40, kRow);
  _back.frame = CGRectMake(end - 52 - 80, y, 40, kRow);
  _count.frame = CGRectMake(end - 52 - 80 - 66, y, 64, kRow);
  _options.frame = CGRectMake(x, y, 36, kRow);
  _search.frame = CGRectMake(x + 38, y + 6, CGRectGetMinX(_count.frame) - x - 40, kRow - 12);
  y = kRow;
  _all.frame = CGRectMake(end - 90, y, 90, kRow);
  _one.frame = CGRectMake(end - 90 - 70, y, 70, kRow);
  _replace.frame = CGRectMake(x + 38, y + 6, CGRectGetMinX(_one.frame) - x - 44, kRow - 12);
  _replace.hidden = _one.hidden = _all.hidden = !_replaces;
}
- (void)typed { [_owner _apxTyped]; }
- (void)done { [_owner dismissFindNavigator]; }
- (void)one { [_owner _apxReplace:NO]; }
- (void)all { [_owner _apxReplace:YES]; }
- (void)findNext:(id)sender { [_owner findNext]; }
- (void)findPrevious:(id)sender { [_owner findPrevious]; }
- (BOOL)textFieldShouldReturn:(UITextField *)f {
  if (f == _search) [_owner findNext];
  else [f resignFirstResponder];
  return NO;
}
- (NSArray<UIKeyCommand *> *)keyCommands {
  UIKeyCommand *end = [UIKeyCommand keyCommandWithInput:UIKeyInputEscape modifierFlags:0 action:@selector(done)];
  return [apx_find_commands(NO) arrayByAddingObject:end];
}
@end

// ---- The interaction ----

@implementation UIFindInteraction
@synthesize view = _view;
- (instancetype)initWithSessionDelegate:(id<UIFindInteractionDelegate>)delegate {
  if ((self = [super init])) {
    _delegate = delegate;
    _options = [[UITextSearchOptions alloc] init];
    NSNotificationCenter *c = NSNotificationCenter.defaultCenter;
    for (NSNotificationName n in @[ UIKeyboardWillShowNotification, UIKeyboardWillHideNotification, UIKeyboardWillChangeFrameNotification ])
      [c addObserver:self selector:@selector(_apxPlace) name:n object:nil];
  }
  return self;
}
- (void)dealloc {
  [NSNotificationCenter.defaultCenter removeObserver:self];
  [_panel removeFromSuperview];
}
- (void)willMoveToView:(UIView *)view { [self dismissFindNavigator]; }
- (void)didMoveToView:(UIView *)view { _view = view; }
- (BOOL)isFindNavigatorVisible { return _panel != nil; }

- (void)presentFindNavigatorShowingReplace:(BOOL)replace {
  UIView *view = _view;
  if (!view.window) return;
  if (!_panel) {
    id<UIFindInteractionDelegate> d = _delegate;
    UIFindSession *s = [d findInteraction:self sessionForView:view];
    if (!s) return;
    _activeFindSession = s;
    s->_interaction = self;
    if ([d respondsToSelector:@selector(findInteraction:didBeginFindSession:)]) [d findInteraction:self didBeginFindSession:s];
    if (_activeFindSession != s) return;  // ended from there
    _before = view.isFirstResponder ? view : nil;
    _panel = [[ApxFindPanel alloc] init];
    _panel->_owner = self;
    _panel->_search.text = _searchText;
    _panel->_replace.text = _replacementText;
    _panel->_options.menu = [self _apxOptionsMenu];
    [view.window addSubview:_panel];
  }
  _panel->_replaces = replace && _activeFindSession.supportsReplacement;
  [_panel setNeedsLayout];
  [self _apxPlace];
  ApxFindPanel *panel = _panel;
  BOOL was = _panel->_search.isFirstResponder;
  [_panel->_search becomeFirstResponder];
  if (!was && _panel == panel && _panel->_search.text.length) [_panel->_search selectAll:nil];
  if (_panel == panel) [self _apxTyped];
  if ([view respondsToSelector:@selector(_apxFindShown:)]) [view _apxFindShown:YES];
}
- (void)dismissFindNavigator {
  if (!_panel) return;
  ApxFindPanel *panel = _panel;
  UIFindSession *s = _activeFindSession;
  id<UIFindInteractionDelegate> d = _delegate;
  UIView *view = _view;
  BOOL had = panel->_search.isFirstResponder || panel->_replace.isFirstResponder;
  if ([d respondsToSelector:@selector(findInteraction:didEndFindSession:)]) [d findInteraction:self didEndFindSession:s];
  _panel = nil;
  _activeFindSession = nil;
  [s invalidateFoundResults];
  s->_interaction = nil;
  [self _apxMakeRoom];
  if (had && !(_before.isFirstResponder || (view.window && [_before becomeFirstResponder]))) [panel endEditing:YES];
  [panel removeFromSuperview];
  if ([view respondsToSelector:@selector(_apxFindShown:)]) [view _apxFindShown:NO];
}
// Above the keyboard, or at the bottom of the window.
- (void)_apxPlace {
  UIWindow *w = _view.window;
  if (!_panel) return;
  if (!w) return [self dismissFindNavigator];
  double keys = apx_keyboard_overlap(w), rows = _panel->_replaces ? 2 * kRow : kRow, under = keys > 0 ? 0 : w.safeAreaInsets.bottom;
  _panel.frame = CGRectMake(0, w.bounds.size.height - keys - under - rows, w.bounds.size.width, rows + under);
  [self _apxMakeRoom];
}
// So that nothing found stays below the panel or the keyboard.
- (void)_apxMakeRoom {
  UIScrollView *view = (UIScrollView *)_view;
  if (![view isKindOfClass:[UIScrollView class]]) return;
  double covered = 0;
  if (_panel && view.window) {
    CGRect r = [view convertRect:view.bounds toView:view.window];
    covered = MAX(0, MIN(CGRectGetMaxY(r) - CGRectGetMinY(_panel.frame), r.size.height));
  }
  if (covered == _room) return;
  UIEdgeInsets i = view.contentInset;
  i.bottom += covered - _room;
  _room = covered;
  view.contentInset = i;
}
- (void)_apxTyped {
  _searchText = [_panel->_search.text copy];
  _replacementText = [_panel->_replace.text copy];
  if (_searchText.length) [_activeFindSession performSearchWithQuery:_searchText options:_options];
  else [_activeFindSession invalidateFoundResults];
}
- (void)_apxReplace:(BOOL)all {
  if (!_panel) return;
  _replacementText = [_panel->_replace.text copy];
  if (!_searchText.length) return;
  if (all) [_activeFindSession replaceAllInstancesOfSearchQuery:_searchText withReplacementString:_replacementText ?: @"" options:_options];
  else [_activeFindSession performSingleReplacementWithSearchQuery:_searchText replacementString:_replacementText ?: @"" options:_options];
}
- (void)findNext { [_activeFindSession highlightNextResultInDirection:UITextStorageDirectionForward]; }
- (void)findPrevious { [_activeFindSession highlightNextResultInDirection:UITextStorageDirectionBackward]; }
- (void)setSearchText:(NSString *)text {
  _searchText = [text copy];
  if (!_panel) return;
  _panel->_search.text = text;
  [self _apxTyped];
}
- (void)setReplacementText:(NSString *)text {
  _replacementText = [text copy];
  if (_panel) _panel->_replace.text = text;
}
- (void)updateResultCount {
  if (!_panel) return;
  UIFindSession *s = _activeFindSession;
  NSInteger n = s.resultCount, at = s.highlightedResultIndex;
  UIFindSessionSearchResultDisplayStyle style = s.searchResultDisplayStyle;
  NSString *text = @"";
  if (!_searchText.length || style == UIFindSessionSearchResultDisplayStyleNone) text = @"";
  else if (!n) text = apx_kit_string(@"Not Found");
  else if (style == UIFindSessionSearchResultDisplayStyleTotal || at < 0 || at >= n) text = @(n).stringValue;
  else text = [NSString stringWithFormat:apx_kit_string(@"%1$ld of %2$ld"), (long)at + 1, (long)n];
  _panel->_count.text = text;
  _panel->_next.enabled = _panel->_back.enabled = n > 0;
  _panel->_one.enabled = s.allowsReplacementForCurrentlyHighlightedResult;
  _panel->_all.enabled = n > 0 && s.supportsReplacement;
}

// ---- Options ----

- (void)setOptionsMenuProvider:(UIMenu * (^)(NSArray<UIMenuElement *> *))provider {
  _optionsMenuProvider = [provider copy];
  if (_panel) _panel->_options.menu = [self _apxOptionsMenu];
}
- (UIMenu *)_apxOptionsMenu {
  __weak UIFindInteraction *me = self;
  UIAction * (^toggle)(NSString *, BOOL, void (^)(UITextSearchOptions *)) = ^(NSString *title, BOOL on, void (^set)(UITextSearchOptions *)) {
    UIAction *a = [UIAction actionWithTitle:apx_kit_string(title) image:nil identifier:nil handler:^(UIAction *sender) {
      UIFindInteraction *i = me;
      if (!i) return;
      UITextSearchOptions *o = [[UITextSearchOptions alloc] init];  // another one: a session may keep those it got
      o->_method = i->_options->_method;
      o->_compare = i->_options->_compare;
      set(o);
      i->_options = o;
      if (!i->_panel) return;
      i->_panel->_options.menu = [i _apxOptionsMenu];
      [i _apxTyped];
      [i->_panel->_search becomeFirstResponder];  // the menu took the keyboard
    }];
    a.state = on ? UIMenuElementStateOn : UIMenuElementStateOff;
    return a;
  };
  NSArray *all = @[
    toggle(@"Ignore Case", (_options->_compare & NSCaseInsensitiveSearch) != 0,
           ^(UITextSearchOptions *o) { o->_compare ^= NSCaseInsensitiveSearch; }),
    toggle(@"Whole Words", _options->_method == UITextSearchMatchMethodFullWord, ^(UITextSearchOptions *o) {
      o->_method = o->_method == UITextSearchMatchMethodFullWord ? UITextSearchMatchMethodContains : UITextSearchMatchMethodFullWord;
    }),
  ];
  return _optionsMenuProvider ? _optionsMenuProvider(all) : [UIMenu menuWithTitle:@"" children:all];
}
@end
