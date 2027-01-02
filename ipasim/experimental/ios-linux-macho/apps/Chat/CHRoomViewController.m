#import "CHRoomViewController.h"

#import "CHChatService.h"
#import "CHComposerView.h"
#import "CHMessageCell.h"

static NSString *const kCellIdentifier = @"message";
static const NSTimeInterval kTypingTimeout = 3;

@interface CHRoomViewController () <UITableViewDelegate, CHComposerViewDelegate>
@end

@implementation CHRoomViewController {
  CHRoom *_room;
  UITableView *_tableView;
  UITableViewDiffableDataSource<NSString *, NSString *> *_dataSource;  // days, client ids
  CHComposerView *_composer;
  NSTimer *_typingTimer;
}

- (instancetype)initWithRoom:(CHRoom *)room {
  if (!(self = [super initWithNibName:nil bundle:nil])) return nil;
  _room = room;
  self.title = room.title;
  self.hidesBottomBarWhenPushed = YES;
  return self;
}

- (void)dealloc {
  [_typingTimer invalidate];
}

- (BOOL)canBecomeFirstResponder {
  return YES;
}

- (UIView *)inputAccessoryView {
  return _composer;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = UIColor.systemBackgroundColor;
  self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;

  _tableView = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStylePlain];
  _tableView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  _tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
  _tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
  _tableView.estimatedRowHeight = 60;
  _tableView.delegate = self;
  [_tableView registerClass:CHMessageCell.class forCellReuseIdentifier:kCellIdentifier];
  [_tableView registerClass:UITableViewHeaderFooterView.class forHeaderFooterViewReuseIdentifier:@"day"];
  [self.view addSubview:_tableView];

  _composer = [[CHComposerView alloc] initWithFrame:CGRectMake(0, 0, CGRectGetWidth(self.view.bounds), 50)];
  _composer.delegate = self;
  _composer.text = _room.draft;

  __weak CHRoomViewController *weakSelf = self;
  _dataSource = [[UITableViewDiffableDataSource alloc] initWithTableView:_tableView
                                                            cellProvider:^UITableViewCell *(UITableView *tableView, NSIndexPath *indexPath, NSString *clientID) {
    CHMessageCell *cell = [tableView dequeueReusableCellWithIdentifier:kCellIdentifier forIndexPath:indexPath];
    [weakSelf fillCell:cell withMessageID:clientID];
    return cell;
  }];
  _dataSource.defaultRowAnimation = UITableViewRowAnimationFade;

  NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
  [center addObserver:self selector:@selector(roomDidChange:) name:CHRoomDidChangeNotification object:_room];
  [center addObserver:self selector:@selector(messageDidChange:) name:CHMessageDidChangeNotification object:nil];
  [center addObserver:self selector:@selector(someoneIsTyping:) name:CHTypingNotification object:_room];
  [center addObserver:self selector:@selector(keyboardWillChange:) name:UIKeyboardWillChangeFrameNotification object:nil];
  [center addObserver:self selector:@selector(appDidBecomeActive:) name:UIApplicationDidBecomeActiveNotification object:nil];
  [center addObserver:self selector:@selector(keepDraft) name:UIApplicationWillResignActiveNotification object:nil];
  [self applySnapshotAnimated:NO];
}

- (void)viewWillAppear:(BOOL)animated {
  [super viewWillAppear:animated];
  CHChatService.sharedService.openRoom = _room;
  [self.view layoutIfNeeded];
  [self scrollToBottomAnimated:NO];
}

- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  [self becomeFirstResponder];  // shows the composer
}

- (void)viewWillDisappear:(BOOL)animated {
  [super viewWillDisappear:animated];
  CHChatService.sharedService.openRoom = nil;
  [self keepDraft];
}

- (void)keepDraft {
  _room.draft = _composer.text;
}

- (void)appDidBecomeActive:(NSNotification *)note {
  if (self.view.window) CHChatService.sharedService.openRoom = _room;  // what came meanwhile is on screen now
}

#pragma mark - Messages

- (NSString *)dayOfDate:(NSDate *)date {
  static NSDateFormatter *formatter;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    formatter = [NSDateFormatter new];
    formatter.dateStyle = NSDateFormatterMediumStyle;
    formatter.timeStyle = NSDateFormatterNoStyle;
    formatter.doesRelativeDateFormatting = YES;
  });
  return [formatter stringFromDate:date];
}

- (CHMessage *)lastOutgoing {
  for (CHMessage *message in _room.messages.reverseObjectEnumerator) {
    if (message.isOutgoing) return message;
  }
  return nil;
}

- (void)fillCell:(CHMessageCell *)cell withMessageID:(NSString *)clientID {
  CHMessage *message = [_room messageWithClientID:clientID];
  if (!message) return;
  NSUInteger index = [_room.messages indexOfObject:message];
  CHMessage *previous = index > 0 ? _room.messages[index - 1] : nil;
  BOOL showsStatus = message.isPending || message.state == CHMessageStateFailed || message == [self lastOutgoing];
  BOOL showsSender = !message.isOutgoing && ![message.sender isEqual:previous.sender];
  [cell showMessage:message
              image:[CHChatService.sharedService imageForMessage:message]
        showsStatus:showsStatus
        showsSender:showsSender];
}

- (void)applySnapshotAnimated:(BOOL)animated {
  NSDiffableDataSourceSnapshot<NSString *, NSString *> *snapshot = [NSDiffableDataSourceSnapshot new];
  for (CHMessage *message in _room.messages) {
    NSString *day = [self dayOfDate:message.date];
    if ([snapshot indexOfSectionIdentifier:day] == NSNotFound) [snapshot appendSectionsWithIdentifiers:@[ day ]];
    [snapshot appendItemsWithIdentifiers:@[ message.clientID ] intoSectionWithIdentifier:day];
  }
  [_dataSource applySnapshot:snapshot animatingDifferences:animated];
}

- (void)refreshItems:(NSArray<NSString *> *)clientIDs {
  NSDiffableDataSourceSnapshot<NSString *, NSString *> *snapshot = _dataSource.snapshot;
  NSPredicate *known = [NSPredicate predicateWithBlock:^BOOL(NSString *clientID, NSDictionary *bindings) {
    return [snapshot indexOfItemIdentifier:clientID] != NSNotFound;
  }];
  clientIDs = [clientIDs filteredArrayUsingPredicate:known];
  if (clientIDs.count == 0) return;
  [snapshot reloadItemsWithIdentifiers:clientIDs];
  [_dataSource applySnapshot:snapshot animatingDifferences:NO];
}

- (BOOL)isAtBottom {
  CGFloat end = _tableView.contentSize.height + _tableView.adjustedContentInset.bottom - CGRectGetHeight(_tableView.bounds);
  return _tableView.contentOffset.y >= end - 80;
}

- (void)scrollToBottomAnimated:(BOOL)animated {
  NSInteger section = _tableView.numberOfSections - 1;
  NSInteger row = section >= 0 ? [_tableView numberOfRowsInSection:section] - 1 : -1;
  if (row < 0) return;
  [_tableView scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:row inSection:section]
                    atScrollPosition:UITableViewScrollPositionBottom
                            animated:animated];
}

- (void)roomDidChange:(NSNotification *)note {
  BOOL follow = [self isAtBottom] || _room.messages.lastObject.isOutgoing;
  NSArray<NSString *> *outgoing = [[_room.messages filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"outgoing == YES"]]
      valueForKey:@"clientID"];
  [self applySnapshotAnimated:self.view.window != nil];
  // "Sent" stands below the last message only: the one before it loses the line.
  if (outgoing.count > 1) [self refreshItems:@[ outgoing[outgoing.count - 2] ]];
  if (follow) [self scrollToBottomAnimated:self.view.window != nil];
  [self hideTyping];
}

- (void)messageDidChange:(NSNotification *)note {
  CHMessage *message = note.object;
  if (![message.roomID isEqualToString:_room.roomID]) return;
  BOOL follow = [self isAtBottom];
  [self refreshItems:@[ message.clientID ]];
  if (follow) [self scrollToBottomAnimated:NO];
}

- (void)someoneIsTyping:(NSNotification *)note {
  self.navigationItem.prompt = [NSString stringWithFormat:CHLocalized(@"%@ is typing\u2026"), note.userInfo[@"from"]];
  [_typingTimer invalidate];
  _typingTimer = [NSTimer scheduledTimerWithTimeInterval:kTypingTimeout target:self selector:@selector(hideTyping) userInfo:nil repeats:NO];
}

- (void)hideTyping {
  [_typingTimer invalidate];
  _typingTimer = nil;
  self.navigationItem.prompt = nil;
}

#pragma mark - Keyboard

- (void)keyboardWillChange:(NSNotification *)note {
  CGRect keyboard = [self.view convertRect:[note.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue] fromView:nil];
  // The frame includes the composer; the safe area is in the table's own insets already.
  CGFloat covered = CGRectGetMaxY(self.view.bounds) - CGRectGetMinY(keyboard) - self.view.safeAreaInsets.bottom;
  UIEdgeInsets insets = _tableView.contentInset;
  if (fabs(insets.bottom - MAX(covered, 0)) < 0.5) return;
  BOOL follow = [self isAtBottom];
  insets.bottom = MAX(covered, 0);
  NSTimeInterval duration = [note.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue];
  UIViewAnimationOptions curve = [note.userInfo[UIKeyboardAnimationCurveUserInfoKey] unsignedIntegerValue] << 16;
  [UIView animateWithDuration:duration delay:0 options:curve | UIViewAnimationOptionBeginFromCurrentState animations:^{
    self->_tableView.contentInset = insets;
    self->_tableView.verticalScrollIndicatorInsets = insets;
    if (follow) [self scrollToBottomAnimated:NO];
  } completion:nil];
}

#pragma mark - Composer

- (void)composer:(CHComposerView *)composer didSubmitText:(NSString *)text {
  [CHChatService.sharedService sendText:text toRoom:_room];
}

- (void)composerDidTapAttach:(CHComposerView *)composer {
  UIAlertController *sheet = [UIAlertController alertControllerWithTitle:nil message:nil preferredStyle:UIAlertControllerStyleActionSheet];
  for (NSString *name in @[ @"Sunset", @"Forest" ]) {
    NSString *title = [NSString stringWithFormat:CHLocalized(@"Send \u201C%@\u201D Card"), name];
    [sheet addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
      [CHChatService.sharedService sendImage:[self cardNamed:name] toRoom:self->_room];
    }]];
  }
  [sheet addAction:[UIAlertAction actionWithTitle:CHLocalized(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
  sheet.popoverPresentationController.sourceView = composer.attachButton;
  [self presentViewController:sheet animated:YES completion:nil];
}

/// A greeting card, drawn at the size of a photo.
- (UIImage *)cardNamed:(NSString *)name {
  BOOL sunset = [name isEqualToString:@"Sunset"];
  NSArray *colors = sunset ? @[ (id)UIColor.systemOrangeColor.CGColor, (id)UIColor.systemPurpleColor.CGColor ]
                           : @[ (id)UIColor.systemGreenColor.CGColor, (id)UIColor.systemTealColor.CGColor ];
  CGSize size = CGSizeMake(1600, 1200);
  UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat new];
  format.scale = 1;
  return [[[UIGraphicsImageRenderer alloc] initWithSize:size format:format] imageWithActions:^(UIGraphicsImageRendererContext *context) {
    CGContextRef cg = context.CGContext;
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGGradientRef gradient = CGGradientCreateWithColors(space, (__bridge CFArrayRef)colors, NULL);
    CGContextDrawLinearGradient(cg, gradient, CGPointZero, CGPointMake(0, size.height), 0);
    CGGradientRelease(gradient);
    CGColorSpaceRelease(space);
    [[UIColor colorWithWhite:1 alpha:0.9] setFill];
    CGContextFillEllipseInRect(cg, CGRectMake(600, 400, 400, 400));
  }];
}

#pragma mark - UITableViewDelegate

- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
  UITableViewHeaderFooterView *header = [tableView dequeueReusableHeaderFooterViewWithIdentifier:@"day"];
  UIListContentConfiguration *content = UIListContentConfiguration.plainHeaderConfiguration;
  content.text = _dataSource.snapshot.sectionIdentifiers[section];
  content.textProperties.alignment = UIListContentTextAlignmentCenter;
  content.textProperties.color = UIColor.secondaryLabelColor;
  content.textProperties.font = [UIFont preferredFontForTextStyle:UIFontTextStyleCaption1];
  header.contentConfiguration = content;
  return header;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
  CHMessage *message = [_room messageWithClientID:[_dataSource itemIdentifierForIndexPath:indexPath]];
  [CHChatService.sharedService retryMessage:message];
}

- (UIContextMenuConfiguration *)tableView:(UITableView *)tableView
    contextMenuConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath
                                        point:(CGPoint)point {
  CHMessage *message = [_room messageWithClientID:[_dataSource itemIdentifierForIndexPath:indexPath]];
  if (message.text.length == 0) return nil;
  return [UIContextMenuConfiguration configurationWithIdentifier:message.clientID
                                                 previewProvider:nil
                                                  actionProvider:^UIMenu *(NSArray<UIMenuElement *> *suggested) {
    UIAction *copy = [UIAction actionWithTitle:CHLocalized(@"Copy")
                                         image:[UIImage systemImageNamed:@"doc.on.doc"]
                                    identifier:nil
                                       handler:^(UIAction *action) { UIPasteboard.generalPasteboard.string = message.text; }];
    return [UIMenu menuWithTitle:@"" children:@[ copy ]];
  }];
}

@end
