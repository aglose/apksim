// A page with the fonts there are, to choose one. UNDOCUMENTED: how it looks, that it closes itself once a font is chosen, and that with
// includeFaces a family is a section with a row for each of its faces.
#import "Pickers_Private.h"
#import <CoreText/CoreText.h>
#import <UIKit/UIKit.h>

@implementation UIFontPickerViewControllerConfiguration
- (id)copyWithZone:(NSZone *)zone {
  UIFontPickerViewControllerConfiguration *c = [[[self class] alloc] init];
  c.includeFaces = _includeFaces, c.displayUsingSystemFont = _displayUsingSystemFont, c.filteredTraits = _filteredTraits, c.filteredLanguagesPredicate = _filteredLanguagesPredicate;
  return c;
}
+ (NSPredicate *)filterPredicateForFilteredLanguages:(NSArray<NSString *> *)wanted {
  NSArray *any = [wanted copy];
  return any.count ? [NSPredicate predicateWithFormat:@"ANY SELF IN %@", any] : nil;
}
@end

// The languages whose letters a font has. Letters that tell a language from its neighbours stand for all of its own.
static NSArray<NSString *> *languages_of(UIFont *font) {
  static NSString *const letters[][2] = {
    {@"en", @"AZaz"}, {@"de", @"ÄÖÜäöüß"}, {@"fr", @"ÀÇÉÊÎÔÛàçéèêëîïôùûœ"}, {@"es", @"ÁÉÍÑÓÚáéíñóúü¿¡"}, {@"it", @"ÀÈÌÒÙàèéìòù"}, {@"pt", @"ÃÕÇãõçáâê"},
    {@"nl", @"ëïéAZaz"}, {@"da", @"ÆØÅæøå"}, {@"nb", @"ÆØÅæøå"}, {@"sv", @"ÅÄÖåäö"}, {@"fi", @"ÄÖäö"}, {@"is", @"ÐÞðþæö"}, {@"pl", @"ĄĆĘŁŃŚŹŻąćęłńśźż"},
    {@"cs", @"ČĎĚŇŘŠŤŮŽčďěňřšťůž"}, {@"sk", @"ĹĽŔĺľŕčďť"}, {@"hu", @"ŐŰőű"}, {@"ro", @"ĂÂÎăâîșț"}, {@"hr", @"ČĆĐŠŽčćđšž"}, {@"sl", @"ČŠŽčšž"}, {@"tr", @"ĞİŞğış"},
    {@"lt", @"ĄČĘĖĮŠŲŪŽąčęėįšųūž"}, {@"lv", @"ĀČĒĢĪĶĻŅŠŪŽāčēģīķļņšūž"}, {@"et", @"ÄÕÖÜŠŽäõöü"}, {@"vi", @"ĂĐƠƯăđơưạếộữ"}, {@"el", @"ΑΩαωάέήίόύώ"},
    {@"ru", @"АЯаяЁёЫы"}, {@"uk", @"ҐЄІЇґєії"}, {@"bg", @"АЪЯаъя"}, {@"sr", @"ЂЋЏђћџ"}, {@"he", @"אבגשת"}, {@"ar", @"ابجصعي"}, {@"fa", @"پچژگ"},
    {@"hi", @"अकमह"}, {@"th", @"กขงอ"}, {@"ja", @"あいアイ日本"}, {@"ko", @"가나한"}, {@"zh-Hans", @"这国们"}, {@"zh-Hant", @"這國們"},
  };
  NSCharacterSet *has = CFBridgingRelease(CTFontCopyCharacterSet((__bridge CTFontRef)font));
  NSMutableArray *all = [NSMutableArray array];
  for (size_t i = 0; i < sizeof letters / sizeof *letters; i++) {
    BOOL every = YES;
    for (NSUInteger k = 0; every && k < letters[i][1].length; k++) every = [has characterIsMember:[letters[i][1] characterAtIndex:k]];
    if (every) [all addObject:letters[i][0]];
  }
  return all;
}

@interface UIFontPickerViewController () <UITableViewDataSource, UITableViewDelegate, UISearchBarDelegate>
@end
@implementation UIFontPickerViewController {
  NSArray<NSArray<NSString *> *> *_all, *_shown;  // {family, face, face ...}
  UITableView *_table;
  BOOL _told;
}
- (instancetype)init { return [self initWithConfiguration:[[UIFontPickerViewControllerConfiguration alloc] init]]; }
- (instancetype)initWithConfiguration:(UIFontPickerViewControllerConfiguration *)configuration {
  if ((self = [super initWithNibName:nil bundle:nil])) _configuration = [configuration copy];
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) _configuration = [[UIFontPickerViewControllerConfiguration alloc] init];
  return self;
}
- (void)_apxFind {
  NSMutableArray *all = [NSMutableArray array];
  UIFontDescriptorSymbolicTraits traits = _configuration.filteredTraits;
  NSPredicate *spoken = _configuration.filteredLanguagesPredicate;
  for (NSString *family in [UIFont.familyNames sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)]) {
    if ([family hasPrefix:@"."]) continue;
    NSMutableArray *one = [NSMutableArray arrayWithObject:family];
    for (NSString *name in [UIFont fontNamesForFamilyName:family]) {
      UIFont *f = [UIFont fontWithName:name size:17];
      if (!f || (f.fontDescriptor.symbolicTraits & traits) != traits) continue;
      if (spoken && ![spoken evaluateWithObject:languages_of(f)]) continue;
      [one addObject:name];
    }
    if (one.count > 1) [all addObject:one];
  }
  _all = _shown = all;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = UIColor.systemBackgroundColor;
  [self _apxFind];
  UILabel *title = [[UILabel alloc] init];
  title.text = apx_kit_string(@"Choose Font");
  title.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
  title.accessibilityTraits = UIAccessibilityTraitHeader;
  __weak UIFontPickerViewController *me = self;
  UIButton *cancel = [UIButton buttonWithType:UIButtonTypeSystem primaryAction:[UIAction actionWithTitle:apx_kit_string(@"Cancel") image:nil identifier:nil handler:^(UIAction *a) {
    [me dismissViewControllerAnimated:YES completion:nil];  // the delegate hears of it when the page is gone
  }]];
  UISearchBar *search = [[UISearchBar alloc] init];
  search.searchBarStyle = UISearchBarStyleMinimal;
  search.delegate = self;
  _table = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
  _table.dataSource = self, _table.delegate = self;
  _table.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
  UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
  for (UIView *v in @[ cancel, title, search, _table ]) v.translatesAutoresizingMaskIntoConstraints = NO, [self.view addSubview:v];
  [NSLayoutConstraint activateConstraints:@[
    [title.topAnchor constraintEqualToAnchor:safe.topAnchor constant:12], [title.heightAnchor constraintEqualToConstant:32], [title.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
    [cancel.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16], [cancel.centerYAnchor constraintEqualToAnchor:title.centerYAnchor],
    [search.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:4], [search.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:8],
    [search.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-8],
    [_table.topAnchor constraintEqualToAnchor:search.bottomAnchor], [_table.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
    [_table.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor], [_table.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
  ]];
}
- (void)viewWillAppear:(BOOL)animated {
  [super viewWillAppear:animated];
  _told = NO;
}
- (void)viewDidDisappear:(BOOL)animated {
  [super viewDidDisappear:animated];
  if (_told || (self.presentingViewController && !self.beingDismissed)) return;
  _told = YES;
  id<UIFontPickerViewControllerDelegate> d = _delegate;
  if ([d respondsToSelector:@selector(fontPickerViewControllerDidCancel:)]) [d fontPickerViewControllerDidCancel:self];
}
- (void)setSelectedFontDescriptor:(UIFontDescriptor *)d {
  _selectedFontDescriptor = d;
  [_table reloadData];
}
- (void)searchBar:(UISearchBar *)bar textDidChange:(NSString *)text {
  _shown = !text.length ? _all : [_all filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSArray *one, NSDictionary *b) {
    return [one[0] localizedCaseInsensitiveContainsString:text];
  }]];
  [_table reloadData];
}
- (void)searchBarSearchButtonClicked:(UISearchBar *)bar { [bar resignFirstResponder]; }
// The font of a row: a family's is the one that says neither bold nor italic, if there is one.
- (UIFont *)_apxFontAt:(NSIndexPath *)at {
  if (_configuration.includeFaces) return [UIFont fontWithName:_shown[(NSUInteger)at.section][(NSUInteger)at.row + 1] size:17];
  NSArray<NSString *> *one = _shown[(NSUInteger)at.row];
  UIFont *first = nil;
  for (NSUInteger i = 1; i < one.count; i++) {
    UIFont *f = [UIFont fontWithName:one[i] size:17];
    if (!(f.fontDescriptor.symbolicTraits & (UIFontDescriptorTraitBold | UIFontDescriptorTraitItalic))) return f;
    first = first ?: f;
  }
  return first;
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return _configuration.includeFaces ? (NSInteger)_shown.count : 1; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return (NSInteger)(_configuration.includeFaces ? _shown[(NSUInteger)s].count - 1 : _shown.count); }
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s { return _configuration.includeFaces ? _shown[(NSUInteger)s][0] : nil; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)at {
  UITableViewCell *c = [t dequeueReusableCellWithIdentifier:@"font"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"font"];
  UIFont *f = [self _apxFontAt:at];
  BOOL faces = _configuration.includeFaces;
  c.textLabel.text = faces ? CFBridgingRelease(CTFontCopyFullName((__bridge CTFontRef)f)) : _shown[(NSUInteger)at.row][0];
  // A font of signs cannot write its own name.
  BOOL own = !_configuration.displayUsingSystemFont && [languages_of(f) containsObject:@"en"];
  c.textLabel.font = own ? f : [UIFont systemFontOfSize:17];
  UIFont *chosen = _selectedFontDescriptor ? [UIFont fontWithDescriptor:_selectedFontDescriptor size:17] : nil;
  BOOL is = faces ? [chosen.fontName isEqual:f.fontName] : [chosen.familyName isEqual:f.familyName];
  c.accessoryType = is ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
  return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)at {
  UIFont *f = [self _apxFontAt:at];
  if (!f) return;
  // Documented: it has no size.
  _selectedFontDescriptor = [UIFontDescriptor fontDescriptorWithFontAttributes:_configuration.includeFaces ? @{UIFontDescriptorNameAttribute : f.fontName}
                                                                                                         : @{UIFontDescriptorFamilyAttribute : f.familyName}];
  _told = YES;
  id<UIFontPickerViewControllerDelegate> d = _delegate;
  if ([d respondsToSelector:@selector(fontPickerViewControllerDidPickFont:)]) [d fontPickerViewControllerDidPickFont:self];
  [t reloadData];
  if (self.presentingViewController && !self.beingDismissed) [self dismissViewControllerAnimated:YES completion:nil];
}
@end
