#import "Pages.h"

// Text of the app's own that can be copied, as chat bubbles do it: a long press asks for the edit menu.
@interface CTTag : UILabel
@end
@implementation CTTag
- (BOOL)canBecomeFirstResponder { return YES; }
- (BOOL)canPerformAction:(SEL)action withSender:(id)sender {
  return action == @selector(copy:) || action == @selector(flag:);
}
- (void)copy:(id)sender {
  UIPasteboard.generalPasteboard.string = self.text;
  event(@"copied, %@", UIMenuController.sharedMenuController.menuVisible ? @"visible" : @"hidden");
}
- (void)flag:(id)sender { event(@"flagged"); }
- (void)pressed:(UILongPressGestureRecognizer *)press {
  if (press.state != UIGestureRecognizerStateBegan) return;
  [self becomeFirstResponder];
  UIMenuController *menu = UIMenuController.sharedMenuController;
  menu.menuItems = @[
    [[UIMenuItem alloc] initWithTitle:@"Flag" action:@selector(flag:)],
    [[UIMenuItem alloc] initWithTitle:@"Nobody does this" action:NSSelectorFromString(@"nobodyDoesThis:")]
  ];
  [menu setTargetRect:self.bounds inView:self];
  [menu setMenuVisible:YES animated:YES];
  CGRect frame = menu.menuFrame, own = [self convertRect:self.bounds toView:nil];
  event(@"%@",
        CGRectGetMaxY(frame) <= own.origin.y && CGRectGetWidth(frame) > 80 ? @"above" : NSStringFromCGRect(frame));
}
@end

@interface CTShouter : NSObject <UITextViewDelegate, UITextFieldDelegate>
@end
@implementation CTShouter
- (UIMenu *)textView:(UITextView *)v
    editMenuForTextInRange:(NSRange)range
          suggestedActions:(NSArray<UIMenuElement *> *)suggested {
  UIAction *shout = [UIAction actionWithTitle:@"Shout" image:nil identifier:nil handler:^(UIAction *a) {
    [v replaceRange:v.selectedTextRange withText:[v textInRange:v.selectedTextRange].uppercaseString];
  }];
  return [UIMenu menuWithChildren:[@[ shout ] arrayByAddingObjectsFromArray:suggested]];
}
@end

// Rows and items that can be copied by the old methods of their delegates, and marked by one of their own.
@interface CTRow : UITableViewCell
@end
@implementation CTRow
- (void)mark:(id)sender {
  event(@"mark %@%@", self.textLabel.text, sender == UIMenuController.sharedMenuController ? @"" : @" from nowhere");
}
@end
@interface CTLists : NSObject <UITableViewDataSource, UITableViewDelegate, UICollectionViewDataSource,
                               UICollectionViewDelegate>
@end
@implementation CTLists
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)section { return 2; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)path {
  CTRow *row = [[CTRow alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
  row.textLabel.text = path.row ? @"second row" : @"first row";
  return row;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)path { event(@"selected %ld", path.row); }
- (BOOL)tableView:(UITableView *)t shouldShowMenuForRowAtIndexPath:(NSIndexPath *)path {
  UIMenuController.sharedMenuController.menuItems = @[
    [[UIMenuItem alloc] initWithTitle:@"Mark" action:@selector(mark:)],
    [[UIMenuItem alloc] initWithTitle:@"Not of the cell" action:NSSelectorFromString(@"nobodyDoesThis:")]
  ];
  return path.row == 1;
}
- (BOOL)tableView:(UITableView *)t
     canPerformAction:(SEL)action
    forRowAtIndexPath:(NSIndexPath *)path
           withSender:(id)sender {
  return action != @selector(cut:);
}
- (void)tableView:(UITableView *)t
        performAction:(SEL)action
    forRowAtIndexPath:(NSIndexPath *)path
           withSender:(id)sender {
  event(@"%@ row %ld", NSStringFromSelector(action), path.row);
}
- (NSInteger)collectionView:(UICollectionView *)c numberOfItemsInSection:(NSInteger)section { return 3; }
- (UICollectionViewCell *)collectionView:(UICollectionView *)c cellForItemAtIndexPath:(NSIndexPath *)path {
  UICollectionViewCell *cell = [c dequeueReusableCellWithReuseIdentifier:@"item" forIndexPath:path];
  cell.backgroundColor = UIColor.systemTealColor;
  cell.isAccessibilityElement = YES;
  cell.accessibilityLabel = [NSString stringWithFormat:@"item %ld", path.item];
  return cell;
}
- (BOOL)collectionView:(UICollectionView *)c shouldShowMenuForItemAtIndexPath:(NSIndexPath *)path { return YES; }
- (BOOL)collectionView:(UICollectionView *)c
      canPerformAction:(SEL)action
    forItemAtIndexPath:(NSIndexPath *)path
            withSender:(id)sender {
  return action == @selector(copy:);
}
- (void)collectionView:(UICollectionView *)c
         performAction:(SEL)action
    forItemAtIndexPath:(NSIndexPath *)path
            withSender:(id)sender {
  event(@"%@ item %ld", NSStringFromSelector(action), path.item);
}
@end

// The way since iOS 16: the view asks an interaction, and is not the first responder.
@interface CTNewTag : CTTag <UIEditMenuInteractionDelegate>
@end
@implementation CTNewTag {
  UIEditMenuInteraction *_menu;
}
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame]))
    [self addInteraction:_menu = [[UIEditMenuInteraction alloc] initWithDelegate:self]];
  return self;
}
- (void)copy:(id)sender {
  event(@"copied");
}
- (void)pressed:(UILongPressGestureRecognizer *)press {
  if (press.state != UIGestureRecognizerStateBegan) return;
  UIEditMenuConfiguration *c = [UIEditMenuConfiguration configurationWithIdentifier:@"mine"
                                                                        sourcePoint:[press locationInView:self]];
  [_menu presentEditMenuWithConfiguration:c];
}
- (UIMenu *)editMenuInteraction:(UIEditMenuInteraction *)interaction
           menuForConfiguration:(UIEditMenuConfiguration *)c
               suggestedActions:(NSArray<UIMenuElement *> *)suggested {
  UIAction *star = [UIAction actionWithTitle:@"Star" image:nil identifier:nil handler:^(UIAction *a) {
    event(@"starred");
  }];
  return [UIMenu menuWithChildren:[suggested arrayByAddingObject:star]];
}
- (CGRect)editMenuInteraction:(UIEditMenuInteraction *)i targetRectForConfiguration:(UIEditMenuConfiguration *)c {
  return self.bounds;
}
- (void)editMenuInteraction:(UIEditMenuInteraction *)interaction
    willPresentMenuForConfiguration:(UIEditMenuConfiguration *)c
                           animator:(id<UIEditMenuInteractionAnimating>)animator {
  event(@"%@ comes", c.identifier);
  [animator addAnimations:^{ self.alpha = 0.5; }];
  [animator addCompletion:^{ event(@"is there"); }];
}
- (void)editMenuInteraction:(UIEditMenuInteraction *)interaction
    willDismissMenuForConfiguration:(UIEditMenuConfiguration *)c
                           animator:(id<UIEditMenuInteractionAnimating>)animator {
  event(@"%@ goes", c.identifier);
  [animator addAnimations:^{ self.alpha = 1; }];
}
@end

// A view that asks for the menu of whatever in it was pressed.
@interface CTBox : UIView
@end
@implementation CTBox
- (void)pressed:(UILongPressGestureRecognizer *)press {
  if (press.state != UIGestureRecognizerStateBegan) return;
  UIEditMenuInteraction *menu = (UIEditMenuInteraction *)self.interactions.firstObject;
  CGPoint at = [press locationInView:self];
  [menu presentEditMenuWithConfiguration:[UIEditMenuConfiguration configurationWithIdentifier:nil sourcePoint:at]];
}
@end

// Context menus with nothing in them: the first row has none, the second one a preview alone, the third one actions that turn out to be none.
@interface CTPreviews : NSObject <UITableViewDataSource, UITableViewDelegate, UICollectionViewDataSource,
                                  UICollectionViewDelegate, UIContextMenuInteractionDelegate>
@end
@implementation CTPreviews
static UIContextMenuConfiguration *previews(NSInteger i) {
  if (!i) return nil;
  return [UIContextMenuConfiguration
      configurationWithIdentifier:nil
                  previewProvider:^{ return [[UIViewController alloc] init]; }
                   actionProvider:i == 1 ? nil : ^UIMenu *(NSArray<UIMenuElement *> *suggested) { return nil; }];
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)section { return 3; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)path {
  UITableViewCell *row = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
  row.textLabel.text = [NSString stringWithFormat:@"preview row %ld", path.row];
  return row;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)path { event(@"selected row %ld", path.row); }
- (UIContextMenuConfiguration *)tableView:(UITableView *)t
    contextMenuConfigurationForRowAtIndexPath:(NSIndexPath *)path
                                        point:(CGPoint)point {
  return previews(path.row);
}
- (NSInteger)collectionView:(UICollectionView *)c numberOfItemsInSection:(NSInteger)section { return 3; }
- (UICollectionViewCell *)collectionView:(UICollectionView *)c cellForItemAtIndexPath:(NSIndexPath *)path {
  UICollectionViewCell *cell = [c dequeueReusableCellWithReuseIdentifier:@"item" forIndexPath:path];
  cell.backgroundColor = UIColor.systemTealColor;
  cell.isAccessibilityElement = YES;
  cell.accessibilityLabel = [NSString stringWithFormat:@"preview item %ld", path.item];
  return cell;
}
- (void)collectionView:(UICollectionView *)c didSelectItemAtIndexPath:(NSIndexPath *)path { event(@"selected item %ld", path.item); }
- (UIContextMenuConfiguration *)collectionView:(UICollectionView *)c
     contextMenuConfigurationForItemAtIndexPath:(NSIndexPath *)path
                                          point:(CGPoint)point {
  return previews(path.item);
}
- (UIContextMenuConfiguration *)contextMenuInteraction:(UIContextMenuInteraction *)interaction
                        configurationForMenuAtLocation:(CGPoint)location {
  return previews(interaction.view.tag);
}
@end

@implementation CTPagesController (Menu)
- (void)showPreview {
  static CTPreviews *all;
  all = [[CTPreviews alloc] init];
  UITableView *t = [[UITableView alloc] initWithFrame:CGRectMake(0, 60, 320, 150)];
  t.rowHeight = 50;
  t.dataSource = all;
  t.delegate = all;
  [self.page addSubview:t];
  UICollectionViewFlowLayout *flow = [[UICollectionViewFlowLayout alloc] init];
  UICollectionView *c = [[UICollectionView alloc] initWithFrame:CGRectMake(0, 220, 320, 60) collectionViewLayout:flow];
  [c registerClass:[UICollectionViewCell class] forCellWithReuseIdentifier:@"item"];
  c.dataSource = all;
  c.delegate = all;
  [self.page addSubview:c];
  for (NSInteger i = 0; i < 3; i++) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    b.frame = CGRectMake(10 + 100 * i, 290, 90, 40);
    b.tag = i;
    [b setTitle:[NSString stringWithFormat:@"button %ld", i] forState:UIControlStateNormal];
    [b addAction:[UIAction actionWithHandler:^(UIAction *a) { event(@"fired %ld", i); }]
        forControlEvents:UIControlEventTouchUpInside];
    [b addInteraction:[[UIContextMenuInteraction alloc] initWithDelegate:all]];
    [self.page addSubview:b];
  }
}
- (void)showNewer {
  UITextField *draft = [[UITextField alloc] initWithFrame:CGRectMake(20, 20, 300, 40)];
  draft.borderStyle = UITextBorderStyleRoundedRect;
  draft.accessibilityIdentifier = @"draft";
  [self.page addSubview:draft];
  CTBox *box = [[CTBox alloc] initWithFrame:CGRectMake(20, 200, 300, 60)];
  box.backgroundColor = UIColor.secondarySystemBackgroundColor;
  [box addInteraction:[[UIEditMenuInteraction alloc] initWithDelegate:nil]];
  [box addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:box action:@selector(pressed:)]];
  CTTag *inner = [[CTTag alloc] initWithFrame:CGRectMake(10, 10, 120, 40)];
  inner.text = @"An inner bubble";
  inner.userInteractionEnabled = YES;
  [box addSubview:inner];
  [self.page addSubview:box];
  UITextView *said = [[UITextView alloc] initWithFrame:CGRectMake(20, 330, 200, 40)];
  said.text = @"what was said";
  said.editable = NO;
  UIEditMenuInteraction *menu = [[UIEditMenuInteraction alloc] initWithDelegate:nil];
  [said addInteraction:menu];
  [self.page addSubview:said];
  UIButton *ask = [UIButton buttonWithType:UIButtonTypeSystem];
  ask.frame = CGRectMake(230, 330, 100, 40);
  [ask setTitle:@"Ask it" forState:UIControlStateNormal];
  UIEditMenuConfiguration *c = [UIEditMenuConfiguration configurationWithIdentifier:nil sourcePoint:CGPointMake(50, 5)];
  [ask addAction:[UIAction actionWithHandler:^(UIAction *a) { [menu presentEditMenuWithConfiguration:c]; }]
      forControlEvents:UIControlEventTouchUpInside];
  [self.page addSubview:ask];
  CTNewTag *tag = [[CTNewTag alloc] initWithFrame:CGRectMake(120, 120, 120, 40)];
  tag.text = @"A new bubble";
  tag.userInteractionEnabled = YES;
  [tag addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:tag action:@selector(pressed:)]];
  [self.page addSubview:tag];
}
- (void)showRows {
  static CTLists *lists;
  static __weak UITableView *shown;
  __weak UITableView *last = shown;
  if (lists)
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(),
                   ^{ event(@"the last table is %@", last ? @"still there" : @"gone"); });
  else lists = [[CTLists alloc] init];
  UITableView *t = [[UITableView alloc] initWithFrame:CGRectMake(0, 100, 320, 120)];
  shown = t;
  t.rowHeight = 50;
  t.dataSource = lists;
  t.delegate = lists;
  [self.page addSubview:t];
  UICollectionViewFlowLayout *flow = [[UICollectionViewFlowLayout alloc] init];
  UICollectionView *c = [[UICollectionView alloc] initWithFrame:CGRectMake(0, 260, 320, 60) collectionViewLayout:flow];
  [c registerClass:[UICollectionViewCell class] forCellWithReuseIdentifier:@"item"];
  c.dataSource = lists;
  c.delegate = lists;
  [self.page addSubview:c];
}
- (void)showMenu {
  static NSMutableArray *observers;  // the callbacks of a page come from the menu in the order it sends them
  if (!observers) {
    observers = [NSMutableArray array];
    for (NSString *name in @[ UIMenuControllerWillShowMenuNotification, UIMenuControllerDidHideMenuNotification ])
      [observers
          addObject:[NSNotificationCenter.defaultCenter
                        addObserverForName:name
                                    object:nil
                                     queue:nil
                                usingBlock:^(NSNotification *n) {
                                  if (((UIView *)self.page).subviews.count && self.page.subviews.lastObject.tag == 5)
                                    event([n.name isEqual:UIMenuControllerWillShowMenuNotification] ? @"show"
                                                                                                    : @"hide");
                                }]];
  }
  CTTag *tag = [[CTTag alloc] initWithFrame:CGRectMake(40, 110, 200, 40)];
  tag.text = @"A bubble";
  tag.backgroundColor = UIColor.systemYellowColor;
  tag.accessibilityIdentifier = @"bubble";
  tag.userInteractionEnabled = YES;
  [tag addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:tag action:@selector(pressed:)]];
  [self.page addSubview:tag];
  static CTShouter *shouter;
  shouter = [[CTShouter alloc] init];
  UITextView *v = [[UITextView alloc] initWithFrame:CGRectMake(20, 220, 300, 60)];
  v.font = [UIFont systemFontOfSize:20];
  v.text = @"words to say aloud";
  v.accessibilityIdentifier = @"words";
  v.delegate = shouter;
  [self.page addSubview:v];
  UITextField *f = [[UITextField alloc] initWithFrame:CGRectMake(20, 320, 300, 40)];
  f.borderStyle = UITextBorderStyleRoundedRect;
  f.accessibilityIdentifier = @"line";
  f.tag = 5;
  [self.page addSubview:f];
}
@end
