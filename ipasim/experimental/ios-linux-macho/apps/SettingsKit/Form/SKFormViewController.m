#import "SKFormViewController.h"

@implementation SKRow

+ (instancetype)row:(NSString *)identifier configure:(void (^)(UITableViewCell *))configure {
    SKRow *row = [[self alloc] init];
    row->_identifier = [identifier copy];
    row.configure = configure;
    row.height = UITableViewAutomaticDimension;
    return row;
}

+ (instancetype)row:(NSString *)identifier title:(NSString *)title accessory:(UIView *)accessory {
    SKRow *row = [self row:identifier configure:^(UITableViewCell *cell) { cell.textLabel.text = title; }];
    row.accessory = accessory;
    return row;
}

@end

@implementation SKSection

+ (instancetype)section:(NSString *)title rows:(NSArray<SKRow *> *)rows {
    SKSection *section = [[self alloc] init];
    section->_title = [title copy];
    section->_rows = [rows copy];
    return section;
}

@end

@implementation SKFormViewController {
    NSArray<SKSection *> *_shown;
}

- (instancetype)init {
    return [super initWithStyle:UITableViewStyleGrouped];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    _shown = [self sections];
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
}

- (NSArray<SKSection *> *)sections {
    return @[];
}

- (void)updateForm {
    if (!self.isViewLoaded) return;
    NSArray<SKSection *> *old = _shown, *new = [self sections];
    NSAssert(old.count == new.count, @"the rows of a form change, its sections do not");
    NSMutableArray<NSIndexPath *> *removed = [NSMutableArray array], *added = [NSMutableArray array];
    [new enumerateObjectsUsingBlock:^(SKSection *section, NSUInteger index, BOOL *stop) {
        NSArray *before = [old[index].rows valueForKey:@"identifier"], *after = [section.rows valueForKey:@"identifier"];
        [before enumerateObjectsUsingBlock:^(NSString *identifier, NSUInteger row, BOOL *innerStop) {
            if (![after containsObject:identifier]) [removed addObject:[NSIndexPath indexPathForRow:row inSection:index]];
        }];
        [after enumerateObjectsUsingBlock:^(NSString *identifier, NSUInteger row, BOOL *innerStop) {
            if (![before containsObject:identifier]) [added addObject:[NSIndexPath indexPathForRow:row inSection:index]];
        }];
    }];
    _shown = new;
    if (removed.count + added.count > 0) {
        [self.tableView beginUpdates];
        [self.tableView deleteRowsAtIndexPaths:removed withRowAnimation:UITableViewRowAnimationFade];
        [self.tableView insertRowsAtIndexPaths:added withRowAnimation:UITableViewRowAnimationFade];
        [self.tableView endUpdates];
    }
    for (NSIndexPath *indexPath in self.tableView.indexPathsForVisibleRows) {
        UITableViewCell *cell = [self.tableView cellForRowAtIndexPath:indexPath];
        SKRow *row = _shown[indexPath.section].rows[indexPath.row];
        if (cell && !row.content) row.configure(cell);
    }
    [_shown enumerateObjectsUsingBlock:^(SKSection *section, NSUInteger index, BOOL *stop) {
        UITableViewHeaderFooterView *footer = [self.tableView footerViewForSection:index];
        if (section.footer && ![footer.textLabel.text isEqualToString:section.footer]) {
            footer.textLabel.text = section.footer;
            [footer setNeedsLayout];
        }
    }];
}

#pragma mark - Table

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return _shown.count;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return _shown[section].rows.count;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return _shown[section].title;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return _shown[section].footer;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    return _shown[indexPath.section].rows[indexPath.row].height;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    SKRow *row = _shown[indexPath.section].rows[indexPath.row];
    // One cell per row: the controls keep their state, and there are few of them.
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:row.identifier];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:row.identifier];
    if (row.content && row.content.superview != cell.contentView) {
        row.content.frame = cell.contentView.bounds;
        row.content.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [cell.contentView addSubview:row.content];
    }
    if (row.accessory) cell.accessoryView = row.accessory;
    cell.selectionStyle = row.select ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;
    if (row.configure) row.configure(cell);
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    SKRow *row = _shown[indexPath.section].rows[indexPath.row];
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (row.select) row.select();
}

@end
