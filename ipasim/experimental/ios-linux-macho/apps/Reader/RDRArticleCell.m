#import "RDRArticleCell.h"
#import "RDRImageLoader.h"

static const CGFloat kThumbnailSide = 72;
static const CGFloat kDotSide = 8;

@interface RDRArticleCell ()
@property (nonatomic, strong) UIView *unreadDot;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *summaryLabel;
@property (nonatomic, strong) UILabel *metaLabel;
@property (nonatomic, strong) UIImageView *thumbnailView;
@property (nonatomic, strong) NSLayoutConstraint *thumbnailWidth;
@property (nonatomic, strong) NSLayoutConstraint *thumbnailGap;
@property (nonatomic, strong, nullable) id<NSObject> imageToken;
@end

@implementation RDRArticleCell

+ (NSString *)reuseIdentifier {
    return @"RDRArticleCell";
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    if ((self = [super initWithStyle:UITableViewCellStyleDefault reuseIdentifier:reuseIdentifier])) {
        [self buildViews];
        [self buildConstraints];
        self.separatorInset = UIEdgeInsetsMake(0, 32, 0, 0);
    }
    return self;
}

- (UILabel *)labelWithTextStyle:(UIFontTextStyle)style lines:(NSInteger)lines {
    UILabel *label = [[UILabel alloc] init];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    label.font = [UIFont preferredFontForTextStyle:style];
    label.adjustsFontForContentSizeCategory = YES;
    label.numberOfLines = lines;
    [self.contentView addSubview:label];
    return label;
}

- (void)buildViews {
    self.titleLabel = [self labelWithTextStyle:UIFontTextStyleHeadline lines:3];
    self.summaryLabel = [self labelWithTextStyle:UIFontTextStyleSubheadline lines:2];
    self.summaryLabel.textColor = [UIColor secondaryLabelColor];
    self.metaLabel = [self labelWithTextStyle:UIFontTextStyleCaption1 lines:1];
    self.metaLabel.textColor = [UIColor tertiaryLabelColor];

    self.unreadDot = [[UIView alloc] init];
    self.unreadDot.translatesAutoresizingMaskIntoConstraints = NO;
    self.unreadDot.backgroundColor = [UIColor systemBlueColor];
    self.unreadDot.layer.cornerRadius = kDotSide / 2;
    [self.contentView addSubview:self.unreadDot];

    self.thumbnailView = [[UIImageView alloc] init];
    self.thumbnailView.translatesAutoresizingMaskIntoConstraints = NO;
    self.thumbnailView.backgroundColor = [UIColor systemGray5Color];
    self.thumbnailView.tintColor = [UIColor systemGray2Color];
    self.thumbnailView.contentMode = UIViewContentModeCenter;
    self.thumbnailView.layer.cornerRadius = 8;
    self.thumbnailView.clipsToBounds = YES;
    [self.contentView addSubview:self.thumbnailView];
}

- (void)buildConstraints {
    UIView *content = self.contentView;
    self.thumbnailWidth = [self.thumbnailView.widthAnchor constraintEqualToConstant:kThumbnailSide];
    self.thumbnailGap = [self.thumbnailView.leadingAnchor constraintEqualToAnchor:self.titleLabel.trailingAnchor constant:12];
    // The table gives the cell a height of its own while it measures: the picture's bottom yields to it.
    NSLayoutConstraint *thumbnailBottom = [content.bottomAnchor constraintGreaterThanOrEqualToAnchor:self.thumbnailView.bottomAnchor constant:14];
    thumbnailBottom.priority = UILayoutPriorityDefaultHigh;
    [NSLayoutConstraint activateConstraints:@[
        [self.unreadDot.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:14],
        [self.unreadDot.centerYAnchor constraintEqualToAnchor:self.titleLabel.topAnchor constant:self.titleLabel.font.lineHeight / 2],
        [self.unreadDot.widthAnchor constraintEqualToConstant:kDotSide],
        [self.unreadDot.heightAnchor constraintEqualToConstant:kDotSide],

        [self.titleLabel.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:32],
        [self.titleLabel.topAnchor constraintEqualToAnchor:content.topAnchor constant:12],
        [self.summaryLabel.leadingAnchor constraintEqualToAnchor:self.titleLabel.leadingAnchor],
        [self.summaryLabel.trailingAnchor constraintEqualToAnchor:self.titleLabel.trailingAnchor],
        [self.summaryLabel.topAnchor constraintEqualToAnchor:self.titleLabel.bottomAnchor constant:3],
        [self.metaLabel.leadingAnchor constraintEqualToAnchor:self.titleLabel.leadingAnchor],
        [self.metaLabel.trailingAnchor constraintEqualToAnchor:self.titleLabel.trailingAnchor],
        [self.metaLabel.topAnchor constraintEqualToAnchor:self.summaryLabel.bottomAnchor constant:6],
        [content.bottomAnchor constraintGreaterThanOrEqualToAnchor:self.metaLabel.bottomAnchor constant:12],

        self.thumbnailGap,
        self.thumbnailWidth,
        [self.thumbnailView.heightAnchor constraintEqualToConstant:kThumbnailSide],
        [self.thumbnailView.topAnchor constraintEqualToAnchor:content.topAnchor constant:14],
        [content.trailingAnchor constraintEqualToAnchor:self.thumbnailView.trailingAnchor constant:16],
        thumbnailBottom,
    ]];
}

- (void)prepareForReuse {
    [super prepareForReuse];
    [[RDRImageLoader sharedLoader] cancelLoad:self.imageToken];
    self.imageToken = nil;
    self.thumbnailView.image = nil;
}

- (NSString *)metaTextForArticle:(RDRArticle *)article {
    static NSRelativeDateTimeFormatter *formatter;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        formatter = [[NSRelativeDateTimeFormatter alloc] init];
        formatter.unitsStyle = NSRelativeDateTimeFormatterUnitsStyleFull;
    });
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    if (article.author) {
        [parts addObject:article.author];
    }
    if (article.publishedDate) {
        [parts addObject:[formatter localizedStringForDate:article.publishedDate relativeToDate:[NSDate date]]];
    }
    return [parts componentsJoinedByString:@" \u00B7 "];
}

- (void)configureWithArticle:(RDRArticle *)article read:(BOOL)read {
    self.titleLabel.text = article.title;
    self.titleLabel.textColor = read ? [UIColor secondaryLabelColor] : [UIColor labelColor];
    self.summaryLabel.text = article.summary;
    self.metaLabel.text = [self metaTextForArticle:article];
    self.unreadDot.hidden = read;

    BOOL hasImage = article.imageURL != nil;
    self.thumbnailView.hidden = !hasImage;
    self.thumbnailWidth.constant = hasImage ? kThumbnailSide : 0;
    self.thumbnailGap.constant = hasImage ? 12 : 0;
    if (!hasImage) {
        return;
    }
    RDRImageLoader *loader = [RDRImageLoader sharedLoader];
    [loader cancelLoad:self.imageToken];
    self.imageToken = nil;
    UIImage *cached = [loader cachedImageForURL:article.imageURL];
    self.thumbnailView.image = cached;
    if (cached) {
        return;
    }
    __weak typeof(self) weakSelf = self;
    self.imageToken = [loader loadImageAtURL:article.imageURL
                                   pointSize:CGSizeMake(kThumbnailSide, kThumbnailSide)
                                  completion:^(UIImage *image) {
        __strong typeof(weakSelf) self = weakSelf;
        self.imageToken = nil;
        self.thumbnailView.image = image ?: [UIImage systemImageNamed:@"photo"];
        if (image && self.window) {
            [UIView transitionWithView:self.thumbnailView
                              duration:0.2
                               options:UIViewAnimationOptionTransitionCrossDissolve
                            animations:^{}
                            completion:nil];
        }
    }];
}

@end

@implementation RDRListHeaderView

- (instancetype)initWithReuseIdentifier:(NSString *)reuseIdentifier {
    if ((self = [super initWithReuseIdentifier:reuseIdentifier])) {
        _countLabel = [[UILabel alloc] init];
        _countLabel.translatesAutoresizingMaskIntoConstraints = NO;
        _countLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
        _countLabel.textColor = [UIColor secondaryLabelColor];
        [self.contentView addSubview:_countLabel];
        NSDictionary *views = @{ @"count" : _countLabel };
        [NSLayoutConstraint activateConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"H:|-16-[count]-(>=16)-|" options:0 metrics:nil views:views]];
        [NSLayoutConstraint activateConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"V:|-6-[count]-6-|" options:0 metrics:nil views:views]];
    }
    return self;
}

@end
