#import "RDRArticleViewController.h"
#import "RDRImageLoader.h"

static NSString *const kTextScaleKey = @"TextScale";

@interface RDRArticleViewController () <UITextViewDelegate>
@property (nonatomic, strong) RDRArticle *article;
@property (nonatomic, strong) RDRArticleStore *store;
@property (nonatomic, strong) UITextView *textView;
@property (nonatomic, strong) UIImage *heroImage;
@property (nonatomic) BOOL heroRequested;
@property (nonatomic, strong) id<NSObject> imageToken;
@end

@implementation RDRArticleViewController

- (instancetype)initWithArticle:(RDRArticle *)article store:(RDRArticleStore *)store {
    if ((self = [super initWithNibName:nil bundle:nil])) {
        _article = article;
        _store = store;
        self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    }
    return self;
}

- (void)loadView {
    self.textView = [[UITextView alloc] initWithFrame:CGRectZero];
    self.textView.editable = NO;
    self.textView.delegate = self;
    self.textView.alwaysBounceVertical = YES;
    self.textView.textContainerInset = UIEdgeInsetsMake(20, 16, 40, 16);
    self.textView.backgroundColor = [UIColor systemBackgroundColor];
    self.textView.linkTextAttributes = @{ NSForegroundColorAttributeName : [UIColor systemIndigoColor] };
    self.textView.accessibilityIdentifier = @"article-text";
    self.view = self.textView;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    UIBarButtonItem *smaller = [[UIBarButtonItem alloc] initWithTitle:@"A\u2212" style:UIBarButtonItemStylePlain target:self action:@selector(makeSmaller:)];
    smaller.accessibilityLabel = NSLocalizedString(@"Smaller Text", nil);
    UIBarButtonItem *larger = [[UIBarButtonItem alloc] initWithTitle:@"A+" style:UIBarButtonItemStylePlain target:self action:@selector(makeLarger:)];
    larger.accessibilityLabel = NSLocalizedString(@"Larger Text", nil);
    self.navigationItem.rightBarButtonItems = @[ larger, smaller ];

    UIBarButtonItem *space = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:nil];
    UIBarButtonItem *unread = [[UIBarButtonItem alloc] initWithTitle:NSLocalizedString(@"Mark as Unread", nil)
                                                               style:UIBarButtonItemStylePlain
                                                              target:self
                                                              action:@selector(markUnread:)];
    self.toolbarItems = @[ space, unread, space ];
    [self showText];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.navigationController setToolbarHidden:NO animated:animated];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [self.navigationController setToolbarHidden:YES animated:animated];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat width = [self textWidth];
    if (!self.heroRequested && self.article.imageURL && width > 0) {
        self.heroRequested = YES;
        __weak typeof(self) weakSelf = self;
        self.imageToken = [[self heroLoader] loadImageAtURL:self.article.imageURL
                                                  pointSize:CGSizeMake(width, floor(width * 9 / 16))
                                                 completion:^(UIImage *image) {
            weakSelf.imageToken = nil;
            weakSelf.heroImage = image;
            [weakSelf showText];
        }];
    }
}

- (void)dealloc {
    [[self heroLoader] cancelLoad:_imageToken];
}

/// Not the list's loader, which keeps the same addresses at the size of a thumbnail.
- (RDRImageLoader *)heroLoader {
    static RDRImageLoader *loader;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        loader = [[RDRImageLoader alloc] init];
    });
    return loader;
}

- (CGFloat)textWidth {
    UIEdgeInsets insets = self.textView.textContainerInset;
    return self.textView.bounds.size.width - insets.left - insets.right - 2 * self.textView.textContainer.lineFragmentPadding;
}

#pragma mark - Text

- (UIFont *)fontWithSize:(CGFloat)size traits:(UIFontDescriptorSymbolicTraits)traits {
    CGFloat scale = [[NSUserDefaults standardUserDefaults] doubleForKey:kTextScaleKey];
    UIFont *font = [UIFont systemFontOfSize:round(size * scale)];
    UIFontDescriptor *descriptor = traits ? [font.fontDescriptor fontDescriptorWithSymbolicTraits:traits] : nil;
    return descriptor ? [UIFont fontWithDescriptor:descriptor size:0] : font;
}

/// `**strong**` and `*emphasis*` become bold and italic.
- (NSAttributedString *)stringWithMarkup:(NSString *)markup attributes:(NSDictionary<NSAttributedStringKey, id> *)attributes size:(CGFloat)size {
    static NSRegularExpression *expression;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        expression = [NSRegularExpression regularExpressionWithPattern:@"(\\*{1,2})(\\S(?:.*?\\S)?)\\1" options:0 error:NULL];
    });
    NSMutableAttributedString *result = [[NSMutableAttributedString alloc] initWithString:markup attributes:attributes];
    NSArray<NSTextCheckingResult *> *matches = [expression matchesInString:markup options:0 range:NSMakeRange(0, markup.length)];
    // From the end, so that the ranges before stay right.
    for (NSTextCheckingResult *match in matches.reverseObjectEnumerator) {
        BOOL strong = [match rangeAtIndex:1].length == 2;
        UIFont *font = [self fontWithSize:size traits:strong ? UIFontDescriptorTraitBold : UIFontDescriptorTraitItalic];
        [result addAttribute:NSFontAttributeName value:font range:match.range];
        [result replaceCharactersInRange:match.range withString:[markup substringWithRange:[match rangeAtIndex:2]]];
    }
    return result;
}

- (void)appendText:(NSString *)text to:(NSMutableAttributedString *)target size:(CGFloat)size traits:(UIFontDescriptorSymbolicTraits)traits
             color:(UIColor *)color spacing:(CGFloat)spacing indent:(CGFloat)indent link:(NSURL *)link {
    NSMutableParagraphStyle *paragraph = [[NSMutableParagraphStyle alloc] init];
    paragraph.lineSpacing = 3;
    paragraph.paragraphSpacing = spacing;
    paragraph.firstLineHeadIndent = indent;
    paragraph.headIndent = indent;
    NSMutableDictionary<NSAttributedStringKey, id> *attributes = [NSMutableDictionary dictionary];
    attributes[NSFontAttributeName] = [self fontWithSize:size traits:traits];
    attributes[NSForegroundColorAttributeName] = color;
    attributes[NSParagraphStyleAttributeName] = paragraph;
    attributes[NSLinkAttributeName] = link;
    if (target.length > 0) {
        [target appendAttributedString:[[NSAttributedString alloc] initWithString:@"\n"]];
    }
    [target appendAttributedString:[self stringWithMarkup:text attributes:attributes size:size]];
}

- (NSAttributedString *)articleText {
    RDRArticle *article = self.article;
    UIColor *color = [UIColor labelColor], *gray = [UIColor secondaryLabelColor];
    NSMutableAttributedString *text = [[NSMutableAttributedString alloc] init];
    [self appendText:article.title to:text size:28 traits:UIFontDescriptorTraitBold color:color spacing:6 indent:0 link:nil];

    NSMutableArray<NSString *> *byline = [NSMutableArray array];
    if (article.author) {
        [byline addObject:[NSString stringWithFormat:NSLocalizedString(@"By %@", nil), article.author]];
    }
    if (article.publishedDate) {
        [byline addObject:[NSDateFormatter localizedStringFromDate:article.publishedDate dateStyle:NSDateFormatterLongStyle timeStyle:NSDateFormatterNoStyle]];
    }
    if (byline.count > 0) {
        [self appendText:[byline componentsJoinedByString:@", "] to:text size:13 traits:0 color:gray spacing:14 indent:0 link:nil];
    }
    if (self.heroImage) {
        NSTextAttachment *attachment = [[NSTextAttachment alloc] init];
        attachment.image = self.heroImage;
        attachment.bounds = (CGRect){CGPointZero, self.heroImage.size};
        [text appendAttributedString:[[NSAttributedString alloc] initWithString:@"\n"]];
        NSUInteger start = text.length;
        [text appendAttributedString:[NSAttributedString attributedStringWithAttachment:attachment]];
        NSMutableParagraphStyle *style = [[NSMutableParagraphStyle alloc] init];
        style.paragraphSpacing = 14;
        [text addAttribute:NSParagraphStyleAttributeName value:style range:NSMakeRange(start, text.length - start)];
    }
    for (RDRBlock *block in article.body) {
        switch (block.kind) {
            case RDRBlockKindHeading:
                [self appendText:block.text to:text size:20 traits:UIFontDescriptorTraitBold color:color spacing:6 indent:0 link:nil];
                break;
            case RDRBlockKindQuote:
                [self appendText:block.text to:text size:18 traits:UIFontDescriptorTraitItalic color:gray spacing:12 indent:20 link:nil];
                break;
            case RDRBlockKindLink:
                [self appendText:block.text to:text size:17 traits:0 color:color spacing:12 indent:0 link:block.URL];
                break;
            case RDRBlockKindParagraph:
                [self appendText:block.text to:text size:17 traits:0 color:color spacing:12 indent:0 link:nil];
                break;
        }
    }
    if (article.body.count == 0) {
        [self appendText:article.summary ?: NSLocalizedString(@"This article has no text.", nil) to:text size:17 traits:0 color:color spacing:0 indent:0 link:nil];
    }
    return text;
}

- (void)showText {
    CGPoint offset = self.textView.contentOffset;
    self.textView.attributedText = [self articleText];
    self.textView.contentOffset = offset;
}

#pragma mark - Actions

- (void)changeScaleBy:(double)step {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    double scale = MIN(MAX([defaults doubleForKey:kTextScaleKey] + step, 0.8), 1.6);
    [defaults setDouble:scale forKey:kTextScaleKey];
    [self showText];
}

- (void)makeSmaller:(id)sender {
    [self changeScaleBy:-0.2];
}

- (void)makeLarger:(id)sender {
    [self changeScaleBy:0.2];
}

- (void)markUnread:(id)sender {
    [self.store setRead:NO forArticle:self.article];
    [self.navigationController popViewControllerAnimated:YES];
}

#pragma mark - UITextViewDelegate

- (BOOL)textView:(UITextView *)textView shouldInteractWithURL:(NSURL *)url inRange:(NSRange)range interaction:(UITextItemInteraction)interaction {
    if (interaction != UITextItemInteractionInvokeDefaultAction) {
        return YES;
    }
    // Links to another article of this feed open here, all others in the browser.
    for (RDRArticle *article in self.store.articles) {
        if ([url.lastPathComponent isEqualToString:article.identifier] && [url.host isEqual:self.store.feedURL.host]) {
            [self.store setRead:YES forArticle:article];
            RDRArticleViewController *next = [[RDRArticleViewController alloc] initWithArticle:article store:self.store];
            [self.navigationController pushViewController:next animated:YES];
            return NO;
        }
    }
    return YES;
}

@end
