#import "FTDownloadsViewController.h"
#import "FTDownloadCell.h"
#import "FTPreviewViewController.h"

@implementation FTDownloadsViewController {
	FTDownloadManager *_manager;
	NSArray<FTDownload *> *_rows;
	UIProgressView *_overallView;
	UIBarButtonItem *_clearItem;
	UILabel *_emptyLabel;
}

- (instancetype)initWithManager:(FTDownloadManager *)manager {
	self = [super initWithStyle:UITableViewStylePlain];
	if (self) {
		_manager = manager;
		_rows = manager.downloads;
		self.title = NSLocalizedString(@"Downloads", nil);
	}
	return self;
}

- (void)viewDidLoad {
	[super viewDidLoad];
	self.tableView.rowHeight = 72;
	[self.tableView registerClass:FTDownloadCell.class forCellReuseIdentifier:@"download"];
	self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(add)];
	_clearItem = [[UIBarButtonItem alloc] initWithTitle:NSLocalizedString(@"Clear", nil) style:UIBarButtonItemStylePlain target:_manager action:@selector(removeFinished)];
	self.navigationItem.leftBarButtonItem = _clearItem;

	_emptyLabel = [[UILabel alloc] init];
	_emptyLabel.text = NSLocalizedString(@"Nothing to download", nil);
	_emptyLabel.textAlignment = NSTextAlignmentCenter;
	_emptyLabel.textColor = UIColor.secondaryLabelColor;
	self.tableView.backgroundView = _emptyLabel;
	self.tableView.tableFooterView = [[UIView alloc] init];

	_overallView = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleBar];
	_overallView.accessibilityIdentifier = @"overall";
	[NSNotificationCenter.defaultCenter addObserver:self selector:@selector(update) name:FTDownloadsDidChangeNotification object:_manager];
	[self update];
}

- (void)viewWillAppear:(BOOL)animated {
	[super viewWillAppear:animated];
	UINavigationBar *bar = self.navigationController.navigationBar;
	_overallView.frame = CGRectMake(0, CGRectGetHeight(bar.bounds) - 2, CGRectGetWidth(bar.bounds), 2);
	_overallView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
	[bar addSubview:_overallView];
}

- (void)viewWillDisappear:(BOOL)animated {
	[super viewWillDisappear:animated];
	[_overallView removeFromSuperview];
}

- (void)update {
	NSArray<FTDownload *> *rows = _manager.downloads;
	if (![rows isEqualToArray:_rows]) {
		NSOrderedCollectionDifference *difference = [rows differenceFromArray:_rows];
		NSMutableArray *deleted = [NSMutableArray array], *inserted = [NSMutableArray array];
		for (NSOrderedCollectionChange *change in difference) {
			NSIndexPath *path = [NSIndexPath indexPathForRow:(NSInteger)change.index inSection:0];
			[change.changeType == NSCollectionChangeInsert ? inserted : deleted addObject:path];
		}
		[self.tableView performBatchUpdates:^{
			self->_rows = rows;
			[self.tableView deleteRowsAtIndexPaths:deleted withRowAnimation:UITableViewRowAnimationFade];
			[self.tableView insertRowsAtIndexPaths:inserted withRowAnimation:UITableViewRowAnimationTop];
		} completion:nil];
	}
	_emptyLabel.hidden = rows.count > 0;
	_clearItem.enabled = [[rows valueForKey:@"state"] containsObject:@(FTDownloadStateFinished)];
	_overallView.observedProgress = _manager.overallProgress;
	_overallView.hidden = _manager.activeCount == 0;
}

- (void)add {
	UIAlertController *alert = [UIAlertController alertControllerWithTitle:NSLocalizedString(@"New Download", nil) message:nil preferredStyle:UIAlertControllerStyleAlert];
	[alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
		field.placeholder = NSLocalizedString(@"Address", nil);
		field.keyboardType = UIKeyboardTypeURL;
		field.autocorrectionType = UITextAutocorrectionTypeNo;
		field.autocapitalizationType = UITextAutocapitalizationTypeNone;
	}];
	[alert addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"Cancel", nil) style:UIAlertActionStyleCancel handler:nil]];
	__weak UIAlertController *weakAlert = alert;
	[alert addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"Download", nil) style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
		[self addAddress:weakAlert.textFields[0].text];
	}]];
	[self presentViewController:alert animated:YES completion:nil];
}

- (void)addAddress:(NSString *)address {
	NSURL *URL = [NSURL URLWithString:[address stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]];
	if ([@[@"http", @"https"] containsObject:URL.scheme.lowercaseString ?: @""] && URL.host.length > 0) {
		[_manager addURL:URL];
		return;
	}
	UIAlertController *alert = [UIAlertController alertControllerWithTitle:NSLocalizedString(@"This Is Not a Web Address", nil)
		message:NSLocalizedString(@"Addresses start with http:// or https://.", nil) preferredStyle:UIAlertControllerStyleAlert];
	[alert addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"OK", nil) style:UIAlertActionStyleDefault handler:nil]];
	[self presentViewController:alert animated:YES completion:nil];
}

#pragma mark - Table

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
	return (NSInteger)_rows.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
	FTDownloadCell *cell = [tableView dequeueReusableCellWithIdentifier:@"download" forIndexPath:indexPath];
	FTDownloadManager *manager = _manager;
	cell.download = _rows[indexPath.row];
	cell.buttonHandler = ^(FTDownload *download) {
		if (download.state == FTDownloadStateWaiting || download.state == FTDownloadStateRunning) [manager pause:download];
		else [manager resume:download];
	};
	return cell;
}

- (NSIndexPath *)tableView:(UITableView *)tableView willSelectRowAtIndexPath:(NSIndexPath *)indexPath {
	return _rows[indexPath.row].state == FTDownloadStateFinished ? indexPath : nil;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
	NSURL *file = [_manager.folder URLByAppendingPathComponent:_rows[indexPath.row].fileName];
	[self.navigationController pushViewController:[[FTPreviewViewController alloc] initWithFile:file] animated:YES];
}

- (NSString *)tableView:(UITableView *)tableView titleForDeleteConfirmationButtonForRowAtIndexPath:(NSIndexPath *)indexPath {
	return NSLocalizedString(@"Remove", nil);
}

- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)style forRowAtIndexPath:(NSIndexPath *)indexPath {
	if (style == UITableViewCellEditingStyleDelete) [_manager remove:_rows[indexPath.row]];
}

@end
