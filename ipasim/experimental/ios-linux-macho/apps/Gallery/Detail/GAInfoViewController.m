#import "GAInfoViewController.h"
#import "GAPhotoLibrary.h"

@interface GAInfoRow : NSObject
@property (nonatomic, copy) NSString *name, *value;
+ (instancetype)rowWithName:(NSString *)name value:(NSString *)value;
@end

@implementation GAInfoRow
+ (instancetype)rowWithName:(NSString *)name value:(NSString *)value {
  GAInfoRow *row = [[self alloc] init];
  row.name = name;
  row.value = value;
  return row;
}
@end

@implementation GAInfoViewController {
  GAPhoto *_photo;
  UIImage *_image;
  NSArray<GAInfoRow *> *_facts, *_files;
}

- (instancetype)initWithPhoto:(GAPhoto *)photo image:(UIImage *)image filter:(GAFilter)filter {
  if ((self = [super initWithStyle:UITableViewStyleGrouped])) {
    _photo = photo;
    _image = image;
    self.title = @"Info";
    NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
    formatter.dateStyle = NSDateFormatterLongStyle;
    formatter.timeStyle = NSDateFormatterNoStyle;
    _facts = @[
      [GAInfoRow rowWithName:@"Title" value:photo.title],
      [GAInfoRow rowWithName:@"Taken" value:[formatter stringFromDate:photo.date]],
      [GAInfoRow rowWithName:@"Size" value:[NSString stringWithFormat:@"%zu × %zu", CGImageGetWidth(image.CGImage),
                                                                      CGImageGetHeight(image.CGImage)]],
      [GAInfoRow rowWithName:@"Filter" value:[GAPixelFilter nameOfFilter:filter]],
    ];
    _files = @[];
  }
  return self;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  self.tableView.allowsSelection = NO;
  self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone
                                                                                         target:self
                                                                                         action:@selector(close)];
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
    NSArray<GAInfoRow *> *rows = [self writeAndCompare];
    dispatch_async(dispatch_get_main_queue(), ^{
      self->_files = rows;
      [self.tableView insertSections:[NSIndexSet indexSetWithIndex:1] withRowAnimation:UITableViewRowAnimationFade];
    });
  });
}

- (void)close {
  [self.presentingViewController dismissViewControllerAnimated:YES completion:nil];
}

- (NSArray<GAInfoRow *> *)writeAndCompare {
  NSURL *documents = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
  NSURL *folder = [documents URLByAppendingPathComponent:@"Exports" isDirectory:YES];
  NSError *error;
  if (![NSFileManager.defaultManager createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:&error]) {
    return @[ [GAInfoRow rowWithName:@"Export" value:error.localizedDescription] ];
  }

  NSMutableArray<GAInfoRow *> *rows = [NSMutableArray array];
  NSDictionary<NSString *, NSData *> *files = @{@"png" : UIImagePNGRepresentation(_image),
                                                @"jpg" : UIImageJPEGRepresentation(_image, 0.9)};
  for (NSString *type in [files.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
    NSURL *url = [[folder URLByAppendingPathComponent:_photo.identifier] URLByAppendingPathExtension:type];
    if (![files[type] writeToURL:url options:NSDataWritingAtomic error:&error]) {
      [rows addObject:[GAInfoRow rowWithName:type.uppercaseString value:error.localizedDescription]];
      continue;
    }
    UIImage *again = [UIImage imageWithContentsOfFile:url.path];
    double largest, mean;
    [GAPixelFilter compareImage:_image withImage:again largest:&largest mean:&mean];
    NSString *difference = isnan(mean)    ? @"unreadable"
                           : largest == 0 ? @"identical"
                                          : [NSString stringWithFormat:@"off by %.1f", mean];
    [rows addObject:[GAInfoRow rowWithName:type.uppercaseString value:difference]];
    NSNumber *size;
    [url getResourceValue:&size forKey:NSURLFileSizeKey error:NULL];
    NSString *text = [NSByteCountFormatter stringFromByteCount:size.longLongValue countStyle:NSByteCountFormatterCountStyleFile];
    [rows addObject:[GAInfoRow rowWithName:[type.uppercaseString stringByAppendingString:@" file"] value:text]];
  }
  return rows;
}

#pragma mark - Table

- (NSArray<GAInfoRow *> *)rowsInSection:(NSInteger)section {
  return section == 0 ? _facts : _files;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
  return _files.count ? 2 : 1;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
  return (NSInteger)[self rowsInSection:section].count;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
  return section == 0 ? nil : @"Exported files";
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
  UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"row"]
                              ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:@"row"];
  GAInfoRow *row = [self rowsInSection:indexPath.section][(NSUInteger)indexPath.row];
  cell.textLabel.text = row.name;
  cell.detailTextLabel.text = row.value;
  return cell;
}

@end
