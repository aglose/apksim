#import "PBFieldCell.h"

@implementation PBFieldCell

- (instancetype)initWithCaption:(NSString *)caption {
  self = [super initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
  if (self) {
    UILabel *label = [[UILabel alloc] init];
    label.text = caption;
    label.font = [UIFont systemFontOfSize:14];
    label.textColor = [UIColor secondaryLabelColor];
    _textField = [[UITextField alloc] init];
    _textField.accessibilityLabel = caption;
    _textField.clearButtonMode = UITextFieldViewModeWhileEditing;
    _textField.placeholder = @"—";

    NSDictionary *views = NSDictionaryOfVariableBindings(label, _textField);
    for (UIView *view in views.allValues) {
      view.translatesAutoresizingMaskIntoConstraints = NO;
      [self.contentView addSubview:view];
    }
    [self.contentView addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"H:|-[label(90)]-[_textField]-|"
                                                                             options:NSLayoutFormatAlignAllFirstBaseline
                                                                             metrics:nil
                                                                               views:views]];
    [self.contentView addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"V:|[_textField(>=48)]|" options:0 metrics:nil views:views]];
  }
  return self;
}

@end
