#import "SKTLayersViewController.h"

#import "SKTDocument.h"

static NSString *const CellID = @"Layer";

@interface SKTLayersViewController ()
@property (nonatomic) SKTDocument *document;
@end

@implementation SKTLayersViewController

- (instancetype)initWithDocument:(SKTDocument *)document {
    if (self = [super initWithStyle:UITableViewStyleInsetGrouped]) {
        _document = document;
        self.title = @"Layers";
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [self.tableView registerClass:UITableViewCell.class forCellReuseIdentifier:CellID];
    __weak typeof(self) weakSelf = self;
    UIAction *add = [UIAction actionWithTitle:@"Add Layer" image:nil identifier:nil handler:^(UIAction *action) {
        [weakSelf.document addLayer];
        [weakSelf.tableView reloadSections:[NSIndexSet indexSetWithIndex:0] withRowAnimation:UITableViewRowAnimationAutomatic];
    }];
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithPrimaryAction:add];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone
                                                                                          target:self
                                                                                          action:@selector(done)];
}

- (void)done {
    [self dismissViewControllerAnimated:YES completion:nil];
}

// The top layer is the first row.
- (NSUInteger)layerIndexForRow:(NSInteger)row {
    return self.document.layers.count - 1 - (NSUInteger)row;
}

- (void)visibilityChanged:(UISwitch *)sender {
    CGPoint middle = [self.tableView convertPoint:CGPointMake(CGRectGetMidX(sender.bounds), CGRectGetMidY(sender.bounds))
                                         fromView:sender];
    NSIndexPath *path = [self.tableView indexPathForRowAtPoint:middle];
    if (path) [self.document setLayerAtIndex:[self layerIndexForRow:path.row] visible:sender.on];
}

#pragma mark - Table

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)self.document.layers.count;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return @"New strokes go to the selected layer.";
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:CellID forIndexPath:indexPath];
    SKTLayer *layer = self.document.layers[[self layerIndexForRow:indexPath.row]];
    BOOL active = layer == self.document.activeLayer;

    UIListContentConfiguration *content = [UIListContentConfiguration subtitleCellConfiguration];
    content.text = layer.name;
    content.textProperties.font = active ? [UIFont boldSystemFontOfSize:17] : [UIFont systemFontOfSize:17];
    content.textProperties.color = active ? self.view.tintColor : UIColor.labelColor;
    content.secondaryText = layer.strokeCountText;
    content.secondaryTextProperties.color = UIColor.secondaryLabelColor;
    cell.contentConfiguration = content;

    UISwitch *visible = [UISwitch new];
    visible.on = layer.isVisible;
    visible.accessibilityLabel = [NSString stringWithFormat:@"Show %@", layer.name];
    [visible addTarget:self action:@selector(visibilityChanged:) forControlEvents:UIControlEventValueChanged];
    cell.accessoryView = visible;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [self.document selectLayerAtIndex:[self layerIndexForRow:indexPath.row]];
    [tableView reloadData];
}

- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath {
    return self.document.layers.count > 1;
}

- (void)tableView:(UITableView *)tableView
    commitEditingStyle:(UITableViewCellEditingStyle)editingStyle
     forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (editingStyle != UITableViewCellEditingStyleDelete) return;
    [self.document removeLayerAtIndex:[self layerIndexForRow:indexPath.row]];
    [tableView performBatchUpdates:^{
        [tableView deleteRowsAtIndexPaths:@[ indexPath ] withRowAnimation:UITableViewRowAnimationAutomatic];
    } completion:^(BOOL finished) {
        [tableView reloadData];  // another layer may be the active one now
    }];
}

@end
