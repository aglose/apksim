#import "BRGameController.h"
#import "BRGameView.h"
#import "BRLevelPack.h"
#import "BRSound.h"

@interface BRGameController ()
@property (nonatomic, retain) BRGameView *gameView;
@property (nonatomic, retain) UIView *pausePanel;
- (void)startLevel;
- (void)updateLabels;
- (void)updateLink;
- (void)pause;
- (void)handleEvents:(unsigned)events;
@end

@implementation BRGameController

@synthesize delegate, demo, gameView, pausePanel;

- (id)initWithPack:(BRLevelPack *)aPack level:(NSUInteger)aLevel
{
  self = [super initWithNibName:nil bundle:nil];
  if (self) {
    pack = [aPack retain];
    level = aLevel;
    lives = 3;
    self.modalPresentationStyle = UIModalPresentationFullScreen;
    self.modalTransitionStyle = UIModalTransitionStyleCrossDissolve;
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(applicationWillResignActive:)
                                                 name:UIApplicationWillResignActiveNotification
                                               object:nil];
  }
  return self;
}

- (void)dealloc
{
  [[NSNotificationCenter defaultCenter] removeObserver:self];
  [link invalidate];
  [link release];
  gameView.world = NULL;
  [gameView release];
  [pausePanel release];
  [scoreLabel release];
  [levelLabel release];
  [livesLabel release];
  [messageLabel release];
  [hintLabel release];
  [pauseButton release];
  [tick release];
  [pack release];
  [super dealloc];
}

- (BOOL)prefersStatusBarHidden
{
  return YES;
}

#pragma mark -
#pragma mark View

- (UILabel *)newLabelAligned:(NSTextAlignment)alignment
{
  UILabel *label = [[UILabel alloc] initWithFrame:CGRectZero];
  label.font = [UIFont fontWithName:@"AvenirNext-DemiBold" size:17] ?: [UIFont boldSystemFontOfSize:17];
  label.textColor = [UIColor whiteColor];
  label.backgroundColor = [UIColor clearColor];
  label.textAlignment = alignment;
  [self.view addSubview:label];
  return label;
}

- (void)viewDidLoad
{
  [super viewDidLoad];
  self.view.backgroundColor = [UIColor colorWithRed:0.02 green:0.03 blue:0.08 alpha:1];

  self.gameView = [[[BRGameView alloc] initWithFrame:CGRectZero pack:pack] autorelease];
  self.gameView.world = &world;
  self.gameView.userInteractionEnabled = NO;
  [self.view addSubview:self.gameView];

  scoreLabel = [self newLabelAligned:NSTextAlignmentLeft];
  levelLabel = [self newLabelAligned:NSTextAlignmentCenter];
  livesLabel = [self newLabelAligned:NSTextAlignmentRight];
  messageLabel = [self newLabelAligned:NSTextAlignmentCenter];
  messageLabel.font = [messageLabel.font fontWithSize:26];
  hintLabel = [self newLabelAligned:NSTextAlignmentCenter];

  pauseButton = [[UIButton buttonWithType:UIButtonTypeSystem] retain];
  [pauseButton setTitle:(demo ? @"End Demo" : @"Pause") forState:UIControlStateNormal];
  pauseButton.titleLabel.font = [UIFont systemFontOfSize:17];
  pauseButton.tintColor = [UIColor whiteColor];
  [pauseButton addTarget:self action:@selector(pauseTapped:) forControlEvents:UIControlEventTouchUpInside];
  [self.view addSubview:pauseButton];

  tick = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleRigid];
  [self startLevel];
}

- (void)viewDidLayoutSubviews
{
  [super viewDidLayoutSubviews];
  CGRect all = UIEdgeInsetsInsetRect(self.view.bounds, self.view.safeAreaInsets);
  CGRect hud, buttons, field;
  CGRectDivide(all, &hud, &field, 30, CGRectMinYEdge);
  CGRectDivide(field, &buttons, &field, 44, CGRectMaxYEdge);
  hud = CGRectInset(hud, 16, 0);
  scoreLabel.frame = levelLabel.frame = livesLabel.frame = hud;
  [pauseButton sizeToFit];
  pauseButton.center = CGPointMake(CGRectGetMidX(buttons), CGRectGetMidY(buttons));

  /* As large as fits, at the field's proportions, below the labels. */
  CGFloat width = MIN(field.size.width, field.size.height * BR_WIDTH / BR_HEIGHT);
  width = floor(width);
  gameView.frame = CGRectMake(floor(CGRectGetMidX(field) - width / 2), field.origin.y, width, floor(width * BR_HEIGHT / BR_WIDTH));
  messageLabel.frame = CGRectMake(gameView.frame.origin.x, CGRectGetMidY(gameView.frame) - 20, width, 40);
  hintLabel.frame = CGRectOffset(messageLabel.frame, 0, 36);
  pausePanel.frame = self.view.bounds;
}

- (void)viewDidAppear:(BOOL)animated
{
  [super viewDidAppear:animated];
  /* The link retains its target: it lives from here to viewWillDisappear:, or the controller would never go away. */
  link = [[CADisplayLink displayLinkWithTarget:self selector:@selector(frame:)] retain];
  link.preferredFramesPerSecond = 60;
  [link addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
  if (demo)
    BRWorldLaunch(&world);
  [self updateLabels];
  [self updateLink];
}

- (void)viewWillDisappear:(BOOL)animated
{
  [super viewWillDisappear:animated];
  [link invalidate];
  [link release];
  link = nil;
}

#pragma mark -
#pragma mark Game

- (void)startLevel
{
  [pack loadLevel:level intoWorld:&world];
  demoBounces = 0;
  [gameView setNeedsDisplay];
  [gameView worldMoved];
  [self updateLabels];
}

- (void)updateLabels
{
  scoreLabel.text = [NSString stringWithFormat:@"Score %ld", (long)score];
  levelLabel.text = [NSString stringWithFormat:@"Level %lu", (unsigned long)level];
  livesLabel.text = demo ? @"Demo" : [NSString stringWithFormat:@"Lives %ld", (long)lives];
  messageLabel.text = over ? @"Game Over" : [pack nameOfLevel:level];
  hintLabel.text = over ? @"Tap to go on" : @"Tap to launch";
  messageLabel.hidden = hintLabel.hidden = !over && world.launched;
}

/* The link rests while nothing moves. */
- (void)updateLink
{
  BOOL paddleRests = fabsf(world.paddle.x + world.paddle.w / 2 - world.paddle_target) < 0.01f;
  BOOL rest = pausePanel != nil || over || (!world.launched && !touching && paddleRests);
  if (link.paused && !rest)
    lastFrame = 0;
  link.paused = rest;
}

- (void)frame:(CADisplayLink *)sender
{
  CFTimeInterval passed = lastFrame > 0 ? sender.timestamp - lastFrame : 1.0 / 60;
  lastFrame = sender.timestamp;
  if (demo) {
    static const float offsets[] = { -18, 12, 24, -8, 20, -25, 5 };
    BRWorldAimPaddle(&world, world.ball_x + offsets[demoBounces % 7]);
  }
  unsigned events = BRWorldAdvance(&world, MIN(passed, 0.1));
  [gameView worldMoved];
  if (events)
    [self handleEvents:events];
  [self updateLink];
}

- (void)handleEvents:(unsigned)events
{
  if (events & BR_EVENT_BRICK) {
    [[BRSound sharedSound] play:BRSoundBrick];
    score += world.points;
  }
  if (events & BR_EVENT_PADDLE) {
    [[BRSound sharedSound] play:BRSoundPaddle];
    [tick impactOccurredWithIntensity:0.5];
    demoBounces++;
  }
  if (events & BR_EVENT_CLEARED) {
    level++;
    [self startLevel];
    if (demo)
      BRWorldLaunch(&world);
  } else if (events & BR_EVENT_LOST) {
    [[BRSound sharedSound] play:BRSoundLost];
    if (demo) {
      BRWorldLaunch(&world);
    } else {
      UINotificationFeedbackGenerator *generator = [[UINotificationFeedbackGenerator alloc] init];
      [generator notificationOccurred:UINotificationFeedbackTypeError];
      [generator release];
      over = --lives == 0;
      [gameView worldMoved];
    }
  }
  [self updateLabels];
}

- (void)leave
{
  [delegate gameController:self didEndWithScore:(demo ? 0 : score) level:level];
}

#pragma mark -
#pragma mark Touches

- (void)touchesBegan:(NSSet *)touches withEvent:(UIEvent *)event
{
  if (demo || over || pausePanel)
    return;
  touching = YES;
  [self touchesMoved:touches withEvent:event];
}

- (void)touchesMoved:(NSSet *)touches withEvent:(UIEvent *)event
{
  if (!touching)
    return;
  BRWorldAimPaddle(&world, [gameView fieldXForPoint:[[touches anyObject] locationInView:gameView]]);
  [self updateLink];
}

- (void)touchesEnded:(NSSet *)touches withEvent:(UIEvent *)event
{
  if (demo || over) {
    /* Not for the finger that was down when the last ball fell. */
    if (!touching)
      [self leave];
    touching = NO;
    return;
  }
  if (!touching)
    return;
  touching = NO;
  if (!world.launched) {
    BRWorldLaunch(&world);
    [self updateLabels];
  }
  [self updateLink];
}

- (void)touchesCancelled:(NSSet *)touches withEvent:(UIEvent *)event
{
  touching = NO;
  [self updateLink];
}

#pragma mark -
#pragma mark Pause

- (void)pauseTapped:(id)sender
{
  if (demo || over)
    [self leave];
  else
    [self pause];
}

- (void)applicationWillResignActive:(NSNotification *)notification
{
  if (world.launched && !demo)
    [self pause];
}

- (UIButton *)addButton:(NSString *)title to:(UIView *)panel action:(SEL)action y:(CGFloat)y
{
  UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
  [button setTitle:title forState:UIControlStateNormal];
  [button setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
  button.titleLabel.font = [UIFont boldSystemFontOfSize:20];
  button.backgroundColor = [UIColor colorWithRed:0.16 green:0.62 blue:0.56 alpha:1];
  button.layer.cornerRadius = 22;
  button.frame = CGRectMake(CGRectGetMidX(panel.bounds) - 90, CGRectGetMidY(panel.bounds) + y, 180, 44);
  button.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin
                          | UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
  [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
  [panel addSubview:button];
  return button;
}

- (void)pause
{
  if (pausePanel)
    return;
  UIView *panel = [[UIView alloc] initWithFrame:self.view.bounds];
  panel.backgroundColor = [UIColor colorWithWhite:0 alpha:0.6];
  panel.accessibilityViewIsModal = YES;
  UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(0, CGRectGetMidY(panel.bounds) - 100, panel.bounds.size.width, 50)];
  title.text = @"Paused";
  title.textAlignment = NSTextAlignmentCenter;
  title.textColor = [UIColor whiteColor];
  title.font = [UIFont boldSystemFontOfSize:36];
  title.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
  [panel addSubview:title];
  [title release];
  [self addButton:@"Resume" to:panel action:@selector(resumeTapped:) y:-20];
  [self addButton:@"Give Up" to:panel action:@selector(giveUpTapped:) y:40];
  [self.view addSubview:panel];
  self.pausePanel = panel;
  [panel release];
  [self updateLink];
}

- (void)resumeTapped:(id)sender
{
  [pausePanel removeFromSuperview];
  self.pausePanel = nil;
  [self updateLink];
}

- (void)giveUpTapped:(id)sender
{
  [self leave];
}

@end
