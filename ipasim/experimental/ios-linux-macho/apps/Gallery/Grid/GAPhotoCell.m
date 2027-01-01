#import "GAPhotoCell.h"

@implementation GAPhotoCell

+ (NSString *)reuseIdentifier { return @"GAPhotoCell"; }

- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) {
    _imageView = [[UIImageView alloc] initWithFrame:self.contentView.bounds];
    _imageView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _imageView.contentMode = UIViewContentModeScaleAspectFill;
    _imageView.clipsToBounds = YES;
    [self.contentView addSubview:_imageView];
    self.contentView.backgroundColor = UIColor.tertiarySystemFillColor;
    self.isAccessibilityElement = YES;
    self.accessibilityTraits = UIAccessibilityTraitImage | UIAccessibilityTraitButton;
  }
  return self;
}

- (void)prepareForReuse {
  [super prepareForReuse];
  self.photoIdentifier = nil;
  [self.imageView.layer removeAllAnimations];
  self.imageView.image = nil;
}

- (void)setImage:(UIImage *)image animated:(BOOL)animated {
  self.imageView.image = image;
  if (animated && image) {
    self.imageView.alpha = 0;
    [UIView animateWithDuration:0.2
                          delay:0
                        options:UIViewAnimationOptionAllowUserInteraction
                     animations:^{ self.imageView.alpha = 1; }
                     completion:nil];
  } else {
    self.imageView.alpha = 1;
  }
}

- (void)setHighlighted:(BOOL)highlighted {
  [super setHighlighted:highlighted];
  self.contentView.alpha = highlighted ? 0.6 : 1;
}

@end

@implementation GAAlbumHeader

+ (NSString *)reuseIdentifier { return @"GAAlbumHeader"; }

- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) {
    _titleLabel = [[UILabel alloc] init];
    _titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleTitle2];
    _titleLabel.accessibilityTraits |= UIAccessibilityTraitHeader;
    _countLabel = [[UILabel alloc] init];
    _countLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
    _countLabel.textColor = UIColor.secondaryLabelColor;
    NSDictionary *views = NSDictionaryOfVariableBindings(_titleLabel, _countLabel);
    for (UIView *view in views.allValues) {
      view.translatesAutoresizingMaskIntoConstraints = NO;
      [self addSubview:view];
    }
    [_countLabel setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [NSLayoutConstraint activateConstraints:
        [NSLayoutConstraint constraintsWithVisualFormat:@"H:|-pad-[_titleLabel]-(>=8)-[_countLabel]-pad-|"
                                                options:NSLayoutFormatAlignAllLastBaseline
                                                metrics:@{@"pad" : @16}
                                                  views:views]];
    [NSLayoutConstraint activateConstraints:
        [NSLayoutConstraint constraintsWithVisualFormat:@"V:[_titleLabel]-10-|" options:0 metrics:nil views:views]];
  }
  return self;
}

@end
