#import "CHRoomsViewController.h"

#import "CHChatService.h"
#import "CHRoomViewController.h"

/// Name, server, connection and the number on the icon.
@interface CHAccountViewController : UITableViewController
@end

@implementation CHAccountViewController

- (instancetype)init {
  self = [super initWithStyle:UITableViewStyleInsetGrouped];
  self.title = CHLocalized(@"Account");
  return self;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  [NSNotificationCenter.defaultCenter addObserver:self.tableView selector:@selector(reloadData) name:CHRoomsDidChangeNotification object:nil];
}

- (void)dealloc {
  [NSNotificationCenter.defaultCenter removeObserver:self.tableView];
}

- (NSArray<NSArray<NSString *> *> *)rows {
  CHChatService *service = CHChatService.sharedService;
  return @[
    @[ CHLocalized(@"Name"), service.userName ?: @"" ],
    @[ CHLocalized(@"Server"), service.serverURL.host ?: @"" ],
    @[ CHLocalized(@"Connection"), service.isConnected ? CHLocalized(@"Connected") : CHLocalized(@"Waiting for the server\u2026") ],
    @[ CHLocalized(@"Icon badge"), @(UIApplication.sharedApplication.applicationIconBadgeNumber).stringValue ],
  ];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
  return 2;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
  return section == 0 ? (NSInteger)self.rows.count : 1;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
  BOOL leave = indexPath.section == 1;
  NSString *identifier = leave ? @"leave" : @"value";
  UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier]
      ?: [[UITableViewCell alloc] initWithStyle:leave ? UITableViewCellStyleDefault : UITableViewCellStyleValue1 reuseIdentifier:identifier];
  cell.textLabel.text = leave ? CHLocalized(@"Leave Chat") : self.rows[indexPath.row][0];
  cell.detailTextLabel.text = leave ? nil : self.rows[indexPath.row][1];
  cell.textLabel.textColor = leave ? UIColor.systemRedColor : UIColor.labelColor;
  cell.selectionStyle = leave ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;
  return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
  [tableView deselectRowAtIndexPath:indexPath animated:YES];
  if (indexPath.section == 1) [CHChatService.sharedService leave];
}

@end

@implementation CHRoomsViewController {
  NSDateFormatter *_timeFormatter;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  self.title = CHLocalized(@"Chats");
  self.navigationController.navigationBar.prefersLargeTitles = YES;
  _timeFormatter = [NSDateFormatter new];
  _timeFormatter.dateStyle = NSDateFormatterNoStyle;
  _timeFormatter.timeStyle = NSDateFormatterShortStyle;
  self.tableView.rowHeight = 72;
  UIBarButtonItem *account = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"person.crop.circle"]
                                                              style:UIBarButtonItemStylePlain
                                                             target:self
                                                             action:@selector(showAccount)];
  account.accessibilityLabel = CHLocalized(@"Account");
  self.navigationItem.rightBarButtonItem = account;
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(update) name:CHRoomsDidChangeNotification object:nil];
  [self update];
}

- (void)viewWillAppear:(BOOL)animated {
  [super viewWillAppear:animated];
  [self update];
}

- (void)update {
  [self.tableView reloadData];
  NSUInteger unread = CHChatService.sharedService.totalUnread;
  self.navigationItem.title = CHLocalized(@"Chats");
  self.navigationItem.backButtonTitle = unread > 0 ? @(unread).stringValue : CHLocalized(@"Chats");
}

- (void)showAccount {
  [self.navigationController pushViewController:[CHAccountViewController new] animated:YES];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
  return (NSInteger)CHChatService.sharedService.rooms.count;
}

- (NSString *)previewOfMessage:(CHMessage *)message {
  if (!message) return CHLocalized(@"No messages yet");
  NSString *text = message.text.length > 0 ? message.text : CHLocalized(@"Picture");
  text = [text stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
  return [NSString stringWithFormat:@"%@: %@", message.isOutgoing ? CHLocalized(@"You") : message.sender, text];
}

- (UILabel *)pillWithCount:(NSUInteger)count {
  UILabel *pill = [UILabel new];
  pill.text = count > 99 ? @"99+" : @(count).stringValue;
  pill.font = [UIFont monospacedDigitSystemFontOfSize:14 weight:UIFontWeightSemibold];
  pill.textColor = UIColor.whiteColor;
  pill.textAlignment = NSTextAlignmentCenter;
  pill.backgroundColor = UIColor.systemRedColor;
  CGSize size = [pill sizeThatFits:CGSizeMake(80, 22)];
  pill.frame = CGRectMake(0, 0, MAX(22, size.width + 12), 22);
  pill.layer.cornerRadius = 11;
  pill.layer.masksToBounds = YES;
  return pill;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
  UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"room"]
      ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"room"];
  CHRoom *room = CHChatService.sharedService.rooms[indexPath.row];
  CHMessage *last = room.messages.lastObject;
  cell.textLabel.text = room.title;
  cell.textLabel.font = [UIFont systemFontOfSize:17 weight:room.unread > 0 ? UIFontWeightBold : UIFontWeightRegular];
  cell.detailTextLabel.text = [self previewOfMessage:last];
  cell.detailTextLabel.textColor = UIColor.secondaryLabelColor;
  cell.imageView.image = [UIImage systemImageNamed:@"bubble.left.and.bubble.right.fill"];
  cell.accessoryView = room.unread > 0 ? [self pillWithCount:room.unread] : nil;
  cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
  return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
  CHRoom *room = CHChatService.sharedService.rooms[indexPath.row];
  [self.navigationController pushViewController:[[CHRoomViewController alloc] initWithRoom:room] animated:YES];
}

@end
