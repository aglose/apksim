// https://developer.apple.com/documentation/linkpresentation/lplinkview
// A card: the picture over the title and the address, or a small icon beside them. Its sizes and colours are guesses (UNDOCUMENTED).
#import <LinkPresentation/LinkPresentation.h>
#import "apx.h"

static const CGFloat kWidth = 300, kPad = 12, kIcon = 40;

@implementation LPLinkView {
  UIImageView *_image, *_icon;
  UILabel *_title, *_address;
  UIView *_bar;
}

- (instancetype)initWithFrame:(CGRect)frame {
  if (!(self = [super initWithFrame:frame])) return nil;
  self.backgroundColor = UIColor.secondarySystemFillColor;
  self.layer.cornerRadius = 14;
  self.clipsToBounds = YES;
  self.isAccessibilityElement = YES;
  self.accessibilityTraits = UIAccessibilityTraitLink;
  _image = [UIImageView new];
  _image.contentMode = UIViewContentModeScaleAspectFill;
  _image.clipsToBounds = YES;
  _bar = [UIView new];
  _icon = [UIImageView new];
  _icon.contentMode = UIViewContentModeScaleAspectFit;
  _icon.tintColor = UIColor.secondaryLabelColor;
  _title = [UILabel new];
  _title.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
  _title.font = [UIFont systemFontOfSize:_title.font.pointSize weight:UIFontWeightSemibold];
  _title.numberOfLines = 2;
  _address = [UILabel new];
  _address.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
  _address.textColor = UIColor.secondaryLabelColor;
  for (UIView *view in @[ _icon, _title, _address ]) [_bar addSubview:view];
  [self addSubview:_image];
  [self addSubview:_bar];
  [self addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(_apxOpen)]];
  return self;
}

- (instancetype)initWithURL:(NSURL *)url {
  if (!(self = [self initWithFrame:CGRectZero])) return nil;
  LPLinkMetadata *metadata = [LPLinkMetadata new];
  metadata.URL = metadata.originalURL = url;
  self.metadata = metadata;
  [self sizeToFit];
  return self;
}

- (instancetype)initWithMetadata:(LPLinkMetadata *)metadata {
  if (!(self = [self initWithFrame:CGRectZero])) return nil;
  self.metadata = metadata;
  [self sizeToFit];
  return self;
}

- (void)setMetadata:(LPLinkMetadata *)metadata {
  _metadata = [metadata copy];
  NSURL *url = metadata.originalURL ?: metadata.URL;
  NSString *host = url.host ?: url.lastPathComponent;
  _address.text = [host hasPrefix:@"www."] ? [host substringFromIndex:4] : host;
  _title.text = metadata.title;
  _image.image = nil;
  _icon.image = [UIImage systemImageNamed:@"safari"];
  [self _apxLoad:metadata.imageProvider
            into:^(LPLinkView *view, UIImage *image) {
              view->_image.image = image;
            }];
  [self _apxLoad:metadata.iconProvider
            into:^(LPLinkView *view, UIImage *image) {
              view->_icon.image = image;
            }];
  if (metadata.videoProvider || metadata.remoteVideoURL) apx_gap("LPLinkView: a link's video is not played in it");
  self.accessibilityLabel = metadata.title ? [NSString stringWithFormat:@"%@, %@", metadata.title, _address.text] : _address.text;
  [self _apxChanged];
}

- (void)_apxLoad:(NSItemProvider *)provider into:(void (^)(LPLinkView *view, UIImage *image))take {
  if (!provider) return;
  LPLinkMetadata *of = _metadata;
  __weak LPLinkView *weak = self;
  [provider loadObjectOfClass:UIImage.class
            completionHandler:^(id image, NSError *error) {
              if (!image) return;
              dispatch_async(dispatch_get_main_queue(), ^{
                LPLinkView *view = weak;
                if (!view || view->_metadata != of) return;
                take(view, image);
                [view _apxChanged];
              });
            }];
}

- (void)_apxChanged {
  [self invalidateIntrinsicContentSize];
  [self setNeedsLayout];
}

- (CGFloat)_apxPictureHeight:(CGFloat)width {
  CGSize size = _image.image.size;
  if (size.width <= 0 || size.height <= 0) return 0;
  return round(MIN(MAX(width * size.height / size.width, width * 0.4), width));
}

- (CGFloat)_apxTextWidth:(CGFloat)width {
  return MAX(width - 2 * kPad - (_image.image ? 0 : kIcon + kPad), 1);
}

- (CGFloat)_apxBarHeight:(CGFloat)width {
  CGSize room = CGSizeMake([self _apxTextWidth:width], CGFLOAT_MAX);
  CGFloat text = ceil([_address sizeThatFits:room].height) + (_title.text.length ? ceil([_title sizeThatFits:room].height) + 2 : 0);
  return MAX(text, _image.image ? 0 : kIcon) + 2 * kPad;
}

- (CGSize)sizeThatFits:(CGSize)size {
  CGFloat width = size.width > 0 && size.width < 10000 ? size.width : kWidth;
  return CGSizeMake(width, [self _apxPictureHeight:width] + [self _apxBarHeight:width]);
}

- (CGSize)intrinsicContentSize {
  return [self sizeThatFits:CGSizeMake(self.bounds.size.width, 0)];
}

- (void)layoutSubviews {
  [super layoutSubviews];
  CGFloat width = self.bounds.size.width, bar = MIN([self _apxBarHeight:width], self.bounds.size.height);
  _image.frame = CGRectMake(0, 0, width, self.bounds.size.height - bar);
  _image.hidden = !_image.image;
  _bar.frame = _image.image ? CGRectMake(0, self.bounds.size.height - bar, width, bar) : self.bounds;
  _icon.hidden = _image.image != nil;
  CGFloat height = _bar.bounds.size.height, textWidth = [self _apxTextWidth:width];
  _icon.frame = CGRectMake(width - kPad - kIcon, (height - kIcon) / 2, kIcon, kIcon);
  CGFloat title = _title.text.length ? ceil([_title sizeThatFits:CGSizeMake(textWidth, CGFLOAT_MAX)].height) : 0;
  CGFloat address = ceil([_address sizeThatFits:CGSizeMake(textWidth, CGFLOAT_MAX)].height);
  CGFloat y = (height - title - (title ? 2 : 0) - address) / 2;
  _title.frame = CGRectMake(kPad, y, textWidth, title);
  _address.frame = CGRectMake(kPad, y + title + (title ? 2 : 0), textWidth, address);
  // A width that Auto Layout gave asks for another height.
  if (fabs(self.intrinsicContentSize.height - self.bounds.size.height) > 1) [self invalidateIntrinsicContentSize];
}

- (void)_apxOpen {
  NSURL *url = _metadata.originalURL ?: _metadata.URL;
  if (url) [UIApplication.sharedApplication openURL:url options:@{} completionHandler:nil];
}
@end
