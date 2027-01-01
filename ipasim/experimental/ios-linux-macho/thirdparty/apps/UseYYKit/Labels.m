// YYLabel and TTTAttributedLabel: links, pictures in the text, a hole in it, tokens where it is cut off, columns.
#import <TTTAttributedLabel/TTTAttributedLabel.h>
#import <YYKit/YYKit.h>
#import "Screens.h"

@interface ValuesController ()
@end
@implementation ValuesController
- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = UIColor.whiteColor;
  UILabel *label = [[UILabel alloc] initWithFrame:CGRectMake(16, 120, 340, 500)];
  label.numberOfLines = 0;
  label.text = Values();
  [self.view addSubview:label];
}
@end

@interface LabelController () <TTTAttributedLabelDelegate>
@end
@implementation LabelController {
  UILabel *_state;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = UIColor.whiteColor;
  _state = [[UILabel alloc] initWithFrame:CGRectMake(16, 110, 340, 24)];
  _state.text = @"nothing yet";
  [self.view addSubview:_state];
  [self addRich];
  [self addColumns];
  [self addLinks];
}
- (void)say:(NSString *)what { _state.text = what; }

- (void)addRich {
  NSMutableAttributedString *text = [[NSMutableAttributedString alloc]
      initWithString:@"Tap HERE for one thing, or go on reading what stands around the blue disc, which goes on for "
                     @"some more lines than "
                      "there is room for, so that the end of it is cut off and says so."];
  text.font = [UIFont systemFontOfSize:16];
  text.lineSpacing = 3;
  __weak LabelController *weak = self;
  [text setTextHighlightRange:[text.string rangeOfString:@"HERE"]
                        color:UIColor.redColor
              backgroundColor:UIColor.yellowColor
                    tapAction:^(UIView *view, NSAttributedString *all, NSRange range, CGRect rect) {
                      [weak say:[NSString stringWithFormat:@"tapped %@", [all.string substringWithRange:range]]];
                    }];
  NSAttributedString *picture = [NSAttributedString
      attachmentStringWithContent:[UIImage imageWithColor:UIColor.greenColor size:CGSizeMake(24, 24)]
                      contentMode:UIViewContentModeCenter
                   attachmentSize:CGSizeMake(24, 24)
                      alignToFont:text.font
                        alignment:YYTextVerticalAlignmentCenter];
  [text insertAttributedString:picture atIndex:0];
  YYLabel *label = [[YYLabel alloc] initWithFrame:CGRectMake(16, 150, 340, 88)];
  label.accessibilityIdentifier = @"rich";
  label.displaysAsynchronously = YES;
  label.numberOfLines = 0;
  label.textVerticalAlignment = YYTextVerticalAlignmentTop;
  UIBezierPath *disc = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(270, 2, 50, 50)];
  label.exclusionPaths = @[ disc ];
  CAShapeLayer *shape = [CAShapeLayer layer];
  shape.path = disc.CGPath;
  shape.fillColor = UIColor.blueColor.CGColor;
  [label.layer addSublayer:shape];
  NSMutableAttributedString *more = [[NSMutableAttributedString alloc] initWithString:@"… MORE"];
  more.font = [UIFont systemFontOfSize:16];
  YYTextHighlight *press = [YYTextHighlight highlightWithBackgroundColor:UIColor.yellowColor];
  press.tapAction = ^(UIView *view, NSAttributedString *all, NSRange range, CGRect rect) {
    weak.view.subviews[1].height = 200;
    [weak say:@"all of it"];
  };
  [more setColor:UIColor.blueColor range:NSMakeRange(2, 4)];
  [more setTextHighlight:press range:NSMakeRange(2, 4)];
  YYLabel *token = [YYLabel new];
  token.attributedText = more;
  [token sizeToFit];
  label.truncationToken = [NSAttributedString attachmentStringWithContent:token
                                                              contentMode:UIViewContentModeCenter
                                                           attachmentSize:token.size
                                                              alignToFont:text.font
                                                                alignment:YYTextVerticalAlignmentCenter];
  label.attributedText = text;
  [self.view addSubview:label];
}

- (void)addColumns {
  YYLabel *label = [[YYLabel alloc] initWithFrame:CGRectMake(16, 360, 340, 110)];
  label.accessibilityIdentifier = @"columns";
  label.verticalForm = YES;
  // Without a path YYText asks for columns in a very wide box since iOS 10 and then finds none in its own.
  label.exclusionPaths = @[ [UIBezierPath bezierPathWithRect:CGRectMake(0, 105, 2, 2)] ];
  label.numberOfLines = 0;
  label.backgroundColor = [UIColor colorWithWhite:0.95 alpha:1];
  label.font = [UIFont systemFontOfSize:20];
  label.text = @"白日依山盡，黃河入海流。\nLatin letters lie on their side.";
  [self.view addSubview:label];
}

- (void)addLinks {
  TTTAttributedLabel *label = [[TTTAttributedLabel alloc] initWithFrame:CGRectMake(16, 490, 340, 60)];
  label.accessibilityIdentifier = @"links";
  label.delegate = self;
  label.font = [UIFont systemFontOfSize:17];
  label.numberOfLines = 0;
  label.lineSpacing = 6;
  label.enabledTextCheckingTypes = NSTextCheckingTypeLink;
  label.text = @"Write to help@example.com or read https://example.com/docs first.";
  [self.view addSubview:label];

  TTTAttributedLabel *cut = [[TTTAttributedLabel alloc] initWithFrame:CGRectMake(16, 570, 340, 48)];
  cut.accessibilityIdentifier = @"cut";
  cut.delegate = self;
  cut.numberOfLines = 2;
  cut.verticalAlignment = TTTAttributedLabelVerticalAlignmentTop;
  cut.attributedTruncationToken = [[NSAttributedString alloc] initWithString:@"… read on" attributes:@{
    NSFontAttributeName : [UIFont boldSystemFontOfSize:15], NSForegroundColorAttributeName : UIColor.redColor,
    NSLinkAttributeName : [NSURL URLWithString:@"more:"],
  }];
  [cut setText:[@"" stringByPaddingToLength:400
                                 withString:@"Nothing much to see here, but a lot of it. "
                            startingAtIndex:0]
      afterInheritingLabelAttributesAndConfiguringWithBlock:^NSMutableAttributedString *(NSMutableAttributedString *s) {
        [s addAttribute:kTTTStrikeOutAttributeName value:@YES range:NSMakeRange(0, 7)];
        [s addAttribute:kTTTBackgroundFillColorAttributeName
                  value:(id)UIColor.yellowColor.CGColor
                  range:NSMakeRange(8, 4)];
        [s addAttribute:NSFontAttributeName value:[UIFont systemFontOfSize:15] range:NSMakeRange(0, s.length)];
        return s;
      }];
  [self.view addSubview:cut];
}
- (void)attributedLabel:(TTTAttributedLabel *)label didSelectLinkWithURL:(NSURL *)url {
  [self say:[NSString stringWithFormat:@"link %@", url.absoluteString]];
}
@end
