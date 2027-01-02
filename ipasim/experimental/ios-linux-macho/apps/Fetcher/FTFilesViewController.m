#import "FTFilesViewController.h"
#import "FTDigest.h"
#import "FTDownload.h"
#import "FTPreviewViewController.h"

typedef NS_ENUM(NSInteger, FTFileOrder) { FTFileOrderName, FTFileOrderDate, FTFileOrderSize };
static NSString *const FTFileOrderKey = @"FileOrder";

@interface FTFileEntry : NSObject
@property (strong, nonatomic) NSURL *URL;
@property (copy, nonatomic) NSString *name;
@property (nonatomic) BOOL isFolder;
@property (nonatomic) long long size;
@property (strong, nonatomic) NSDate *date;
@end

@implementation FTFileEntry
@end

@implementation FTFilesViewController {
	NSURL *_folder;
	NSArray<FTFileEntry *> *_entries;
	UILabel *_summaryLabel;
	NSUInteger _generation;
}

- (instancetype)initWithFolder:(NSURL *)folder {
	self = [super initWithStyle:UITableViewStylePlain];
	if (self) {
		_folder = folder;
		self.title = [folder.lastPathComponent isEqualToString:@"Downloads"] ? NSLocalizedString(@"Files", nil) : folder.lastPathComponent;
	}
	return self;
}

- (void)viewDidLoad {
	[super viewDidLoad];
	UIBarButtonItem *newFolder = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"folder.badge.plus"] style:UIBarButtonItemStylePlain target:self action:@selector(askForFolder)];
	newFolder.accessibilityLabel = NSLocalizedString(@"New Folder", nil);
	UIBarButtonItem *sort = [[UIBarButtonItem alloc] initWithTitle:NSLocalizedString(@"Sort", nil) style:UIBarButtonItemStylePlain target:nil action:nil];
	self.navigationItem.rightBarButtonItems = @[newFolder, sort];
	[self buildSortMenu];

	_summaryLabel = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 0, 44)];
	_summaryLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
	_summaryLabel.textColor = UIColor.secondaryLabelColor;
	_summaryLabel.textAlignment = NSTextAlignmentCenter;
	self.tableView.tableFooterView = _summaryLabel;
	self.refreshControl = [[UIRefreshControl alloc] init];
	[self.refreshControl addTarget:self action:@selector(reload) forControlEvents:UIControlEventValueChanged];
}

- (void)viewWillAppear:(BOOL)animated {
	[super viewWillAppear:animated];
	[self reload];
}

- (void)buildSortMenu {
	FTFileOrder current = [NSUserDefaults.standardUserDefaults integerForKey:FTFileOrderKey];
	NSArray<NSString *> *titles = @[NSLocalizedString(@"Name", nil), NSLocalizedString(@"Date", nil), NSLocalizedString(@"Size", nil)];
	NSMutableArray<UIAction *> *actions = [NSMutableArray array];
	__weak FTFilesViewController *weakSelf = self;
	[titles enumerateObjectsUsingBlock:^(NSString *title, NSUInteger i, BOOL *stop) {
		UIAction *action = [UIAction actionWithTitle:title image:nil identifier:nil handler:^(UIAction *sender) {
			[NSUserDefaults.standardUserDefaults setInteger:(NSInteger)i forKey:FTFileOrderKey];
			[weakSelf buildSortMenu];
			[weakSelf reload];
		}];
		action.state = (FTFileOrder)i == current ? UIMenuElementStateOn : UIMenuElementStateOff;
		[actions addObject:action];
	}];
	self.navigationItem.rightBarButtonItems.lastObject.menu = [UIMenu menuWithTitle:NSLocalizedString(@"Sort by", nil) children:actions];
}

- (NSArray<NSSortDescriptor *> *)sortDescriptors {
	NSSortDescriptor *folders = [NSSortDescriptor sortDescriptorWithKey:@"isFolder" ascending:NO];
	NSSortDescriptor *name = [NSSortDescriptor sortDescriptorWithKey:@"name" ascending:YES selector:@selector(localizedStandardCompare:)];
	switch ((FTFileOrder)[NSUserDefaults.standardUserDefaults integerForKey:FTFileOrderKey]) {
		case FTFileOrderDate: return @[folders, [NSSortDescriptor sortDescriptorWithKey:@"date" ascending:NO], name];
		case FTFileOrderSize: return @[folders, [NSSortDescriptor sortDescriptorWithKey:@"size" ascending:NO], name];
		case FTFileOrderName: break;
	}
	return @[folders, name];
}

- (void)reload {
	NSArray *keys = @[NSURLIsDirectoryKey, NSURLFileSizeKey, NSURLContentModificationDateKey];
	NSError *error;
	NSArray<NSURL *> *URLs = [NSFileManager.defaultManager contentsOfDirectoryAtURL:_folder includingPropertiesForKeys:keys options:NSDirectoryEnumerationSkipsHiddenFiles error:&error];
	if (!URLs) [self showError:error];
	NSMutableArray<FTFileEntry *> *entries = [NSMutableArray arrayWithCapacity:URLs.count];
	for (NSURL *URL in URLs) {
		NSDictionary<NSURLResourceKey, id> *values = [URL resourceValuesForKeys:keys error:NULL];
		FTFileEntry *entry = [[FTFileEntry alloc] init];
		entry.URL = URL;
		entry.name = URL.lastPathComponent;
		entry.isFolder = [values[NSURLIsDirectoryKey] boolValue];
		entry.size = entry.isFolder ? 0 : [values[NSURLFileSizeKey] longLongValue];
		entry.date = values[NSURLContentModificationDateKey];
		[entries addObject:entry];
	}
	_entries = [entries sortedArrayUsingDescriptors:[self sortDescriptors]];
	[self.tableView reloadData];
	[self.refreshControl endRefreshing];
	[self updateSummary];
}

- (void)updateSummary {
	NSUInteger generation = ++_generation;
	[FTFileInspector.sharedInspector measureFolder:_folder completion:^(NSUInteger files, unsigned long long bytes) {
		if (generation != self->_generation) return; // an older answer
		if (files == 0) self->_summaryLabel.text = NSLocalizedString(@"No files", nil);
		else self->_summaryLabel.text = [NSString stringWithFormat:files == 1 ? NSLocalizedString(@"%tu file, %@", nil) : NSLocalizedString(@"%tu files, %@", nil), files, FTStringFromByteCount((long long)bytes)];
	}];
}

- (void)showError:(NSError *)error {
	UIAlertController *alert = [UIAlertController alertControllerWithTitle:NSLocalizedString(@"That Did Not Work", nil) message:error.localizedDescription preferredStyle:UIAlertControllerStyleAlert];
	[alert addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"OK", nil) style:UIAlertActionStyleDefault handler:nil]];
	[self presentViewController:alert animated:YES completion:nil];
}

- (void)askForNameWithTitle:(NSString *)title text:(NSString *)text action:(NSString *)actionTitle handler:(void (^)(NSString *name))handler {
	UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:nil preferredStyle:UIAlertControllerStyleAlert];
	[alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
		field.text = text;
		field.placeholder = NSLocalizedString(@"Name", nil);
		field.clearButtonMode = UITextFieldViewModeAlways;
	}];
	__weak UIAlertController *weakAlert = alert;
	[alert addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"Cancel", nil) style:UIAlertActionStyleCancel handler:nil]];
	[alert addAction:[UIAlertAction actionWithTitle:actionTitle style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
		NSString *name = [weakAlert.textFields.firstObject.text stringByReplacingOccurrencesOfString:@"/" withString:@"-"];
		if (name.length > 0) handler(name);
	}]];
	[self presentViewController:alert animated:YES completion:nil];
}

- (void)askForFolder {
	[self askForNameWithTitle:NSLocalizedString(@"New Folder", nil) text:nil action:NSLocalizedString(@"Create", nil) handler:^(NSString *name) {
		NSError *error;
		NSURL *folder = [self->_folder URLByAppendingPathComponent:name isDirectory:YES];
		// Not with intermediate directories: an existing folder is an error then.
		if (![NSFileManager.defaultManager createDirectoryAtURL:folder withIntermediateDirectories:NO attributes:nil error:&error]) [self showError:error];
		[self reload];
	}];
}

- (void)moveEntry:(FTFileEntry *)entry toURL:(NSURL *)target {
	NSError *error;
	if (![NSFileManager.defaultManager moveItemAtURL:entry.URL toURL:target error:&error]) [self showError:error];
	[self reload];
}

- (void)chooseFolderForEntry:(FTFileEntry *)entry {
	UIAlertController *sheet = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:NSLocalizedString(@"Move \u201C%@\u201D", nil), entry.name] message:nil preferredStyle:UIAlertControllerStyleActionSheet];
	for (FTFileEntry *folder in _entries) {
		if (!folder.isFolder || folder == entry) continue;
		[sheet addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:NSLocalizedString(@"To %@", nil), folder.name] style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
			[self moveEntry:entry toURL:[folder.URL URLByAppendingPathComponent:entry.name]];
		}]];
	}
	[sheet addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"Rename", nil) style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
		[self askForNameWithTitle:NSLocalizedString(@"New Name", nil) text:entry.name action:NSLocalizedString(@"Rename", nil) handler:^(NSString *name) {
			[self moveEntry:entry toURL:[entry.URL.URLByDeletingLastPathComponent URLByAppendingPathComponent:name]];
		}];
	}]];
	[sheet addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"Cancel", nil) style:UIAlertActionStyleCancel handler:nil]];
	sheet.popoverPresentationController.sourceView = self.view;
	[self presentViewController:sheet animated:YES completion:nil];
}

#pragma mark - Table

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
	return (NSInteger)_entries.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
	UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"file"];
	if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:@"file"];
	FTFileEntry *entry = _entries[indexPath.row];
	cell.textLabel.text = entry.name;
	cell.textLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;
	cell.detailTextLabel.text = entry.isFolder ? nil : FTStringFromByteCount(entry.size);
	cell.imageView.image = [UIImage systemImageNamed:entry.isFolder ? @"folder.fill" : @"doc"];
	cell.accessoryType = entry.isFolder ? UITableViewCellAccessoryDisclosureIndicator : UITableViewCellAccessoryNone;
	return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
	FTFileEntry *entry = _entries[indexPath.row];
	UIViewController *next = entry.isFolder ? [[FTFilesViewController alloc] initWithFolder:entry.URL] : [[FTPreviewViewController alloc] initWithFile:entry.URL];
	[self.navigationController pushViewController:next animated:YES];
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath {
	FTFileEntry *entry = _entries[indexPath.row];
	UIContextualAction *delete = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive title:NSLocalizedString(@"Delete", nil) handler:^(UIContextualAction *action, UIView *view, void (^done)(BOOL)) {
		NSError *error;
		BOOL ok = [NSFileManager.defaultManager removeItemAtURL:entry.URL error:&error];
		if (ok) {
			NSMutableArray *rest = [self->_entries mutableCopy];
			[rest removeObjectAtIndex:(NSUInteger)indexPath.row];
			self->_entries = rest;
			[tableView deleteRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationAutomatic];
			[self updateSummary];
		} else {
			[self showError:error];
		}
		done(ok);
	}];
	UIContextualAction *more = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:NSLocalizedString(@"More", nil) handler:^(UIContextualAction *action, UIView *view, void (^done)(BOOL)) {
		done(YES);
		[self chooseFolderForEntry:entry];
	}];
	return [UISwipeActionsConfiguration configurationWithActions:@[delete, more]];
}

@end
