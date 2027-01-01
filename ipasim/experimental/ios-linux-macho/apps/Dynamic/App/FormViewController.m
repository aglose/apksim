#import "FormViewController.h"
#import "DYModel.h"
#import "DYRuntime.h"
#import "Deal.h"

typedef UIView * (^RowBuilder)(DYProperty *property, id value);
typedef id (^RowReader)(UIView *editor);

@interface FormViewController () <UITextFieldDelegate>
@property (nonatomic, strong) DYModel *model;
@property (nonatomic, copy) NSArray<DYProperty *> *rows;
@property (nonatomic, copy) NSDictionary<NSString *, RowBuilder> *builders;  // by class name or type encoding
@property (nonatomic, copy) NSDictionary<NSString *, RowReader> *readers;
@property (nonatomic, strong) NSMutableDictionary<NSString *, UIView *> *editors;
@end

@implementation FormViewController

- (instancetype)initWithModel:(DYModel *)model {
  if ((self = [super initWithStyle:UITableViewStyleInsetGrouped])) {
    _model = model;
    _editors = [NSMutableDictionary dictionary];
    self.title = @"Edit";
    self.hidesBottomBarWhenPushed = YES;
  }
  return self;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
  self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone
                                                                                         target:self
                                                                                         action:@selector(commit)];
  __weak typeof(self) weakSelf = self;
  UITextField * (^field)(NSString *, UIKeyboardType) = ^(NSString *text, UIKeyboardType keyboard) {
    UITextField *view = [[UITextField alloc] initWithFrame:CGRectMake(0, 0, 200, 32)];
    view.text = text;
    view.keyboardType = keyboard;
    view.textAlignment = NSTextAlignmentRight;
    view.delegate = weakSelf;
    view.returnKeyType = UIReturnKeyDone;
    return view;
  };
  self.builders = @{
    @"NSString" : ^UIView *(DYProperty *property, id value) { return field(value, UIKeyboardTypeDefault); },
    @(@encode(double)) : ^UIView *(DYProperty *property, id value) { return field([value stringValue], UIKeyboardTypeDecimalPad); },
    @(@encode(BOOL)) : ^UIView *(DYProperty *property, id value) {
      UISwitch *view = [UISwitch new];
      view.on = [value boolValue];
      return view;
    },
    @(@encode(DealStage)) : ^UIView *(DYProperty *property, id value) {
      UIStepper *view = [UIStepper new];
      view.maximumValue = DealStageCount - 1;
      view.value = [value doubleValue];
      [view addTarget:weakSelf action:@selector(stageStepped:) forControlEvents:UIControlEventValueChanged];
      return view;
    },
  };
  self.readers = @{
    @"UITextField" : ^id(UIView *editor) { return [(UITextField *)editor text]; },
    @"UISwitch" : ^id(UIView *editor) { return @([(UISwitch *)editor isOn]); },
    @"UIStepper" : ^id(UIView *editor) { return @((NSInteger)[(UIStepper *)editor value]); },
  };
  NSMutableArray *rows = [NSMutableArray array];
  for (NSString *key in [self.model.class propertyKeys]) {
    DYProperty *property = [DYProperty propertyNamed:key ofClass:self.model.class];
    RowBuilder builder = self.builders[[self kindOf:property]];
    if (!builder) continue;
    UIView *editor = builder(property, [self.model valueForKey:key]);
    editor.accessibilityIdentifier = key;
    editor.accessibilityLabel = key.capitalizedString;
    self.editors[key] = editor;
    [rows addObject:property];
  }
  self.rows = rows;
}

- (NSString *)kindOf:(DYProperty *)property {
  return property.objectClass ? NSStringFromClass(property.objectClass) : property.typeEncoding;
}

- (void)stageStepped:(UIStepper *)sender {
  NSUInteger row = [[self.rows valueForKey:@"name"] indexOfObject:@"stage"];
  UITableViewCell *cell = [self.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:row inSection:0]];
  cell.detailTextLabel.text = DealStageName((DealStage)sender.value);
}

- (void)commit {
  [self.view endEditing:YES];
  NSError *error = nil;
  NSMutableDictionary *values = [NSMutableDictionary dictionary];
  for (DYProperty *property in self.rows) {
    UIView *editor = self.editors[property.name];
    RowReader reader = nil;
    for (Class cls = editor.class; cls && !reader; cls = class_getSuperclass(cls)) reader = self.readers[NSStringFromClass(cls)];
    id value = reader(editor);
    if ([property.typeEncoding isEqualToString:@(@encode(double))]) value = @([value doubleValue]);
    if (![self.model validateValue:&value forKey:property.name error:&error]) {
      UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Not saved"
                                                                     message:error.localizedDescription
                                                              preferredStyle:UIAlertControllerStyleAlert];
      [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
      return [self presentViewController:alert animated:YES completion:nil];
    }
    values[property.name] = value;
  }
  [self.model setValuesForKeysWithDictionary:values];
  [self.navigationController popViewControllerAnimated:YES];
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
  [textField resignFirstResponder];
  return YES;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return self.rows.count; }

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
  UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"row"]
                              ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:@"row"];
  DYProperty *property = self.rows[indexPath.row];
  UIView *editor = self.editors[property.name];
  cell.selectionStyle = UITableViewCellSelectionStyleNone;
  cell.textLabel.text = property.name.capitalizedString;
  cell.detailTextLabel.text = [editor isKindOfClass:UIStepper.class] ? DealStageName((DealStage)[(UIStepper *)editor value]) : nil;
  cell.accessoryView = editor;
  return cell;
}

@end
