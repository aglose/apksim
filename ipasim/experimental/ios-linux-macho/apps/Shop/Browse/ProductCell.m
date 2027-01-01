#import "ProductCell.h"
#import "BrowseViewController.h"
#import "ShopStore.h"

@implementation ProductCell {
  UILabel *_name, *_price, *_sale;
  UIImageView *_heart;
}

- (instancetype)initWithFrame:(CGRect)frame {
  if (!(self = [super initWithFrame:frame])) return nil;
  self.contentView.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
  self.contentView.layer.cornerRadius = 12;
  self.contentView.layer.masksToBounds = YES;
  _swatch = [UIView new];
  _name = [UILabel new];
  _name.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
  _name.numberOfLines = 2;
  _price = [UILabel new];
  _price.font = [UIFont monospacedDigitSystemFontOfSize:15 weight:UIFontWeightSemibold];
  _sale = [UILabel new];
  _sale.text = [L(@"product.sale") uppercaseString];
  _sale.font = [UIFont systemFontOfSize:11 weight:UIFontWeightHeavy];
  _sale.textColor = UIColor.whiteColor;
  _sale.backgroundColor = UIColor.systemRedColor;
  _sale.textAlignment = NSTextAlignmentCenter;
  _heart = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"heart.fill"]];
  _heart.tintColor = UIColor.whiteColor;
  for (UIView *view in @[ _swatch, _name, _price, _sale, _heart ]) {
    view.translatesAutoresizingMaskIntoConstraints = NO;
    [self.contentView addSubview:view];
  }
  UIView *box = self.contentView;
  [_price setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisVertical];
  [NSLayoutConstraint activateConstraints:@[
    [_swatch.topAnchor constraintEqualToAnchor:box.topAnchor], [_swatch.leadingAnchor constraintEqualToAnchor:box.leadingAnchor],
    [_swatch.trailingAnchor constraintEqualToAnchor:box.trailingAnchor], [_swatch.heightAnchor constraintEqualToConstant:110],
    [_name.topAnchor constraintEqualToAnchor:_swatch.bottomAnchor constant:8],
    [_name.leadingAnchor constraintEqualToAnchor:box.leadingAnchor constant:12],
    [_name.trailingAnchor constraintEqualToAnchor:box.trailingAnchor constant:-12],
    [_price.topAnchor constraintEqualToAnchor:_name.bottomAnchor constant:4],
    [_price.leadingAnchor constraintEqualToAnchor:_name.leadingAnchor],
    [_price.bottomAnchor constraintLessThanOrEqualToAnchor:box.bottomAnchor constant:-12],
    [_sale.leadingAnchor constraintEqualToAnchor:box.leadingAnchor constant:8], [_sale.topAnchor constraintEqualToAnchor:box.topAnchor constant:8],
    [_sale.widthAnchor constraintGreaterThanOrEqualToConstant:44], [_sale.heightAnchor constraintEqualToConstant:18],
    [_heart.trailingAnchor constraintEqualToAnchor:box.trailingAnchor constant:-8],
    [_heart.topAnchor constraintEqualToAnchor:box.topAnchor constant:8],
  ]];
  return self;
}

- (void)showProduct:(Product *)product favourite:(BOOL)favourite {
  _swatch.backgroundColor = ColorFromHex(product.colorHex);
  _name.text = product.name;
  _price.text = [Catalog.shared priceText:product.price];
  _price.textColor = product.onSale ? UIColor.systemRedColor : UIColor.labelColor;
  _sale.hidden = !product.onSale;
  _heart.hidden = !favourite;
}

- (void)setHighlighted:(BOOL)highlighted {
  [super setHighlighted:highlighted];
  [UIView animateWithDuration:0.15 animations:^{
    self.transform = highlighted ? CGAffineTransformMakeScale(0.97, 0.97) : CGAffineTransformIdentity;
  }];
}

@end

@implementation ChipCell

- (instancetype)initWithFrame:(CGRect)frame {
  if (!(self = [super initWithFrame:frame])) return nil;
  _label = [UILabel new];
  _label.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
  _label.translatesAutoresizingMaskIntoConstraints = NO;
  [self.contentView addSubview:_label];
  self.contentView.layer.cornerRadius = 17;
  [NSLayoutConstraint activateConstraints:@[
    [_label.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:14],
    [_label.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-14],
    [_label.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
    [self.contentView.heightAnchor constraintEqualToConstant:34],
  ]];
  [self setSelected:NO];
  return self;
}

- (void)setSelected:(BOOL)selected {
  [super setSelected:selected];
  self.contentView.backgroundColor = selected ? [UIColor colorWithRed:0.24 green:0.49 blue:0.35 alpha:1] : UIColor.secondarySystemFillColor;
  self.label.textColor = selected ? UIColor.whiteColor : UIColor.labelColor;
}

@end

@implementation CountHeader
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) {
    _label = [[UILabel alloc] initWithFrame:self.bounds];
    _label.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _label.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    _label.textColor = UIColor.secondaryLabelColor;
    [self addSubview:_label];
  }
  return self;
}
@end
