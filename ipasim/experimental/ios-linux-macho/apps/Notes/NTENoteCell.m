#import "NTENoteCell.h"
#import "NTENote.h"
#import "NSDate+NTEListing.h"

@interface NTENoteCell ()
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *dateLabel;
@property (nonatomic, strong) UILabel *snippetLabel;
@end

@implementation NTENoteCell

+ (NSString *)reuseIdentifier {
    return NSStringFromClass(self);
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    if ((self = [super initWithStyle:UITableViewCellStyleDefault reuseIdentifier:reuseIdentifier])) {
        _titleLabel = [[UILabel alloc] init];
        _titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
        _dateLabel = [[UILabel alloc] init];
        _dateLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
        [_dateLabel setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [_dateLabel setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        _snippetLabel = [[UILabel alloc] init];
        _snippetLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
        _snippetLabel.textColor = [UIColor secondaryLabelColor];

        UIStackView *detail = [[UIStackView alloc] initWithArrangedSubviews:@[ _dateLabel, _snippetLabel ]];
        detail.spacing = 8;
        detail.alignment = UIStackViewAlignmentFirstBaseline;
        UIStackView *lines = [[UIStackView alloc] initWithArrangedSubviews:@[ _titleLabel, detail ]];
        lines.axis = UILayoutConstraintAxisVertical;
        lines.spacing = 3;
        lines.translatesAutoresizingMaskIntoConstraints = NO;
        [self.contentView addSubview:lines];

        UILayoutGuide *margins = self.contentView.layoutMarginsGuide;
        [NSLayoutConstraint activateConstraints:@[
            [lines.leadingAnchor constraintEqualToAnchor:margins.leadingAnchor],
            [lines.trailingAnchor constraintEqualToAnchor:margins.trailingAnchor],
            [lines.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:10],
            [lines.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-10],
        ]];
    }
    return self;
}

- (void)prepareForReuse {
    [super prepareForReuse];
    self.titleLabel.attributedText = nil;
    self.snippetLabel.text = nil;
}

- (void)configureWithNote:(NTENote *)note highlighting:(NSString *)query {
    NSMutableAttributedString *title = [[NSMutableAttributedString alloc]
        initWithString:note.title
            attributes:@{NSFontAttributeName : self.titleLabel.font, NSForegroundColorAttributeName : [UIColor labelColor]}];
    if (query.length > 0) {
        NSRange match = [note.title rangeOfString:query options:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch];
        if (match.location != NSNotFound) {
            [title addAttribute:NSForegroundColorAttributeName value:[UIColor systemOrangeColor] range:match];
        }
    }
    self.titleLabel.attributedText = title;
    self.dateLabel.text = [note.modified nte_listDescription];
    self.snippetLabel.text = note.snippet;
}

@end
