#import "BRMenuController.h"
#import "BRLevelPack.h"
#import "BRSound.h"

NSString * const BRScoresKey = @"Scores";
#define MAX_SCORES 5

@interface BRMenuController ()
- (UIButton *)buttonWithTitle:(NSString *)title action:(SEL)action;
- (void)updateTexts;
@end

@implementation BRMenuController

- (void)dealloc
{
  [titleLabel release];
  [buttons release];
  [scoreLabels release];
  [soundButton release];
  [super dealloc];
}

- (BOOL)prefersStatusBarHidden
{
  return YES;
}

- (void)loadView
{
  UIView *root = [[UIView alloc] initWithFrame:[[UIScreen mainScreen] bounds]];
  root.backgroundColor = [UIColor colorWithRed:0.043 green:0.075 blue:0.169 alpha:1];
  self.view = root;
  [root release];

  titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
  titleLabel.textAlignment = NSTextAlignmentCenter;
  NSMutableAttributedString *title = [[NSMutableAttributedString alloc] initWithString:@"BRICKS"];
  [title addAttribute:NSFontAttributeName value:[UIFont systemFontOfSize:56 weight:UIFontWeightBlack] range:NSMakeRange(0, 6)];
  [title addAttribute:NSKernAttributeName value:[NSNumber numberWithFloat:4] range:NSMakeRange(0, 6)];
  const char kinds[] = "ROYGBS";
  for (NSUInteger i = 0; i < 6; i++)
    [title addAttribute:NSForegroundColorAttributeName value:[[BRLevelPack mainPack] colorOfBrick:kinds[i]] range:NSMakeRange(i, 1)];
  titleLabel.attributedText = title;
  [title release];
  [root addSubview:titleLabel];

  UIButton *play = [self buttonWithTitle:@"Play" action:@selector(play:)];
  UIButton *demo = [self buttonWithTitle:@"Demo" action:@selector(demo:)];
  soundButton = [[self buttonWithTitle:@"Sound" action:@selector(toggleSound:)] retain];
  buttons = [[NSArray alloc] initWithObjects:play, demo, soundButton, nil];

  NSMutableArray *labels = [NSMutableArray arrayWithCapacity:MAX_SCORES];
  for (int i = 0; i < MAX_SCORES; i++) {
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectZero];
    label.textAlignment = NSTextAlignmentCenter;
    label.font = [UIFont monospacedDigitSystemFontOfSize:17 weight:UIFontWeightRegular];
    label.textColor = [UIColor colorWithWhite:1 alpha:0.7];
    [root addSubview:label];
    [labels addObject:label];
    [label release];
  }
  scoreLabels = [labels copy];
}

- (UIButton *)buttonWithTitle:(NSString *)title action:(SEL)action
{
  UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
  [button setTitle:title forState:UIControlStateNormal];
  [button setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
  [button setTitleColor:[UIColor colorWithWhite:1 alpha:0.5] forState:UIControlStateHighlighted];
  button.titleLabel.font = [UIFont boldSystemFontOfSize:22];
  button.layer.borderColor = [[UIColor colorWithWhite:1 alpha:0.4] CGColor];
  button.layer.borderWidth = 1.5;
  button.layer.cornerRadius = 8;
  [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
  [self.view addSubview:button];
  return button;
}

- (void)viewWillLayoutSubviews
{
  [super viewWillLayoutSubviews];
  CGSize size = self.view.bounds.size;
  titleLabel.frame = CGRectMake(0, size.height * 0.16, size.width, 70);
  CGFloat y = size.height * 0.36;
  for (UIButton *button in buttons) {
    button.frame = CGRectMake(size.width / 2 - 110, y, 220, 52);
    y += 68;
  }
  y += 16;
  for (UILabel *label in scoreLabels) {
    [label sizeToFit];
    label.frame = CGRectMake(20, y, size.width - 40, label.frame.size.height);
    y += 26;
  }
}

- (void)viewWillAppear:(BOOL)animated
{
  [super viewWillAppear:animated];
  [self updateTexts];
}

- (void)updateTexts
{
  [soundButton setTitle:([[BRSound sharedSound] isEnabled] ? @"Sound: On" : @"Sound: Off") forState:UIControlStateNormal];

  NSArray *scores = [[NSUserDefaults standardUserDefaults] arrayForKey:BRScoresKey];
  NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
  [formatter setDateStyle:NSDateFormatterMediumStyle];
  for (NSUInteger i = 0; i < [scoreLabels count]; i++) {
    UILabel *label = [scoreLabels objectAtIndex:i];
    NSDictionary *entry = i < [scores count] ? [scores objectAtIndex:i] : nil;
    label.text = entry == nil ? nil : [NSString stringWithFormat:@"%lu. %@ points, level %@, %@", (unsigned long)i + 1,
                                       [entry objectForKey:@"score"], [entry objectForKey:@"level"],
                                       [formatter stringFromDate:[entry objectForKey:@"date"]]];
  }
  [formatter release];
  if ([scores count] == 0)
    [[scoreLabels objectAtIndex:0] setText:@"No games yet"];
  [self.view setNeedsLayout];
}

#pragma mark Actions

- (void)startWithDemo:(BOOL)demo
{
  BRGameController *game = [[BRGameController alloc] initWithPack:[BRLevelPack mainPack] level:1];
  game.delegate = self;
  game.demo = demo;
  [self presentViewController:game animated:YES completion:nil];
  [game release];
}

- (void)play:(id)sender
{
  [self startWithDemo:NO];
}

- (void)demo:(id)sender
{
  [self startWithDemo:YES];
}

- (void)toggleSound:(id)sender
{
  BRSound *sound = [BRSound sharedSound];
  sound.enabled = !sound.enabled;
  [self updateTexts];
}

- (void)gameController:(BRGameController *)controller didEndWithScore:(NSInteger)score level:(NSUInteger)level
{
  if (score > 0) {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSMutableArray *scores = [[[defaults arrayForKey:BRScoresKey] mutableCopy] autorelease];
    [scores addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                       [NSNumber numberWithInteger:score], @"score",
                       [NSNumber numberWithUnsignedInteger:level], @"level",
                       [NSDate date], @"date",
                       nil]];
    NSSortDescriptor *best = [[[NSSortDescriptor alloc] initWithKey:@"score" ascending:NO] autorelease];
    NSSortDescriptor *newest = [[[NSSortDescriptor alloc] initWithKey:@"date" ascending:NO] autorelease];
    [scores sortUsingDescriptors:[NSArray arrayWithObjects:best, newest, nil]];
    if ([scores count] > MAX_SCORES)
      [scores removeObjectsInRange:NSMakeRange(MAX_SCORES, [scores count] - MAX_SCORES)];
    [defaults setObject:scores forKey:BRScoresKey];
  }
  [self dismissViewControllerAnimated:YES completion:nil];
}

@end
