#import "PBPersonCell.h"

#import "PBPerson.h"
#import "UIImage+PBAvatar.h"

@interface PBPersonCell ()
@property(nonatomic, strong) UIImageView *avatarView;
@property(nonatomic, strong) UILabel *nameLabel;
@property(nonatomic, strong) UILabel *companyLabel;
@property(nonatomic, strong) UILabel *starLabel;
@property(nonatomic, strong) NSLayoutConstraint *companyGap;
@end

@implementation PBPersonCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
  self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
  if (self) {
    _avatarView = [[UIImageView alloc] init];
    _nameLabel = [[UILabel alloc] init];
    _nameLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightMedium];
    _nameLabel.numberOfLines = 0;
    _companyLabel = [[UILabel alloc] init];
    _companyLabel.font = [UIFont systemFontOfSize:13];
    _companyLabel.textColor = [UIColor secondaryLabelColor];
    _companyLabel.numberOfLines = 0;
    _starLabel = [[UILabel alloc] init];
    _starLabel.text = @"★";
    _starLabel.textColor = [UIColor systemYellowColor];
    _starLabel.accessibilityLabel = @"Favourite";
    [_starLabel setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [_starLabel setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];

    NSDictionary *views = @{
      @"avatar" : _avatarView,
      @"name" : _nameLabel,
      @"company" : _companyLabel,
      @"star" : _starLabel,
    };
    for (UIView *view in views.objectEnumerator) {
      view.translatesAutoresizingMaskIntoConstraints = NO;
      [self.contentView addSubview:view];
    }
    NSDictionary *metrics = @{@"side" : @16, @"size" : @40, @"gap" : @12};
    void (^add)(NSString *, NSLayoutFormatOptions) = ^(NSString *format, NSLayoutFormatOptions options) {
      [NSLayoutConstraint activateConstraints:[NSLayoutConstraint constraintsWithVisualFormat:format options:options metrics:metrics views:views]];
    };
    add(@"H:|-side-[avatar(size)]-gap-[name]-(>=8)-[star]-28-|", 0);
    add(@"H:[avatar]-gap-[company]-(>=28)-|", 0);
    add(@"V:|-10-[avatar(size)]-(>=10)-|", 0);
    add(@"V:|-10-[name]", 0);
    add(@"V:[company]-(>=10@999)-|", 0);
    self.companyGap = [_companyLabel.topAnchor constraintEqualToAnchor:_nameLabel.bottomAnchor constant:3];
    self.companyGap.active = YES;
    [_starLabel.firstBaselineAnchor constraintEqualToAnchor:_nameLabel.firstBaselineAnchor].active = YES;
  }
  return self;
}

- (void)showPerson:(PBPerson *)person company:(BOOL)company favourite:(BOOL)favourite {
  self.nameLabel.text = person.displayName;
  self.companyLabel.text = company && ![person.company isEqualToString:person.displayName] ? person.company : nil;
  self.companyGap.constant = self.companyLabel.text.length > 0 ? 3 : 0;
  self.starLabel.hidden = !favourite;
  self.avatarView.image = [UIImage pb_avatarWithInitials:person.initials hue:(person.identifier * 37 % 100) / 100.0 size:40];
}

@end
