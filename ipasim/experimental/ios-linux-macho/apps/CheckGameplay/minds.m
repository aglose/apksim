// Players that think, questions, things that move by themselves.
#import "Check.h"

@interface Player : NSObject <GKGameModelPlayer>
@property(nonatomic) NSInteger playerId;
@end
@implementation Player
@end
@interface Move : NSObject <GKGameModelUpdate>
@property(nonatomic) NSInteger value;
@property(nonatomic) int cell;
@end
@implementation Move
@end
static Player *one, *two;
// Three in a row.
@interface Board : NSObject <GKGameModel> {
 @public
  int _cells[9];
  Player *_active;
}
@end
@implementation Board
- (NSArray *)players { return @[one, two]; }
- (id<GKGameModelPlayer>)activePlayer { return _active; }
- (void)setGameModel:(Board *)b { memcpy(_cells, b->_cells, sizeof _cells), _active = b->_active; }
- (id)copyWithZone:(NSZone *)zone {
  Board *b = [Board new];
  [b setGameModel:self];
  return b;
}
- (BOOL)isWinForPlayer:(Player *)p {
  static const int rows[8][3] = {{0, 1, 2}, {3, 4, 5}, {6, 7, 8}, {0, 3, 6}, {1, 4, 7}, {2, 5, 8}, {0, 4, 8}, {2, 4, 6}};
  for (int i = 0; i < 8; i++) if (_cells[rows[i][0]] == p.playerId && _cells[rows[i][1]] == p.playerId && _cells[rows[i][2]] == p.playerId) return YES;
  return NO;
}
- (BOOL)isLossForPlayer:(Player *)p { return [self isWinForPlayer:p == one ? two : one]; }
- (NSArray *)gameModelUpdatesForPlayer:(Player *)p {
  NSMutableArray *all = [NSMutableArray new];
  for (int i = 0; i < 9; i++) if (!_cells[i]) {
    Move *m = [Move new];
    m.cell = i;
    [all addObject:m];
  }
  return all;
}
- (void)applyGameModelUpdate:(Move *)m { _cells[m.cell] = (int)_active.playerId, _active = _active == one ? two : one; }
- (void)unapplyGameModelUpdate:(Move *)m { _cells[m.cell] = 0, _active = _active == one ? two : one; }
@end
static Board *board(const char *cells) {  // the turn is player one's
  Board *b = [Board new];
  for (int i = 0; i < 9; i++) b->_cells[i] = cells[i] == 'x' ? 1 : cells[i] == 'o' ? 2 : 0;
  b->_active = one;
  return b;
}
void players(void) {
  one = [Player new], two = [Player new];
  one.playerId = 1, two.playerId = 2;
  GKMinmaxStrategist *sharp = [GKMinmaxStrategist new];
  sharp.maxLookAheadDepth = 9;
  sharp.gameModel = board("xx.oo....");
  CHECK([(Move *)[sharp bestMoveForActivePlayer] cell] == 2);  // win
  sharp.gameModel = board("x..oo....");
  Board *was = [(Board *)sharp.gameModel copy];
  CHECK([(Move *)[sharp bestMoveForPlayer:one] cell] == 5);  // or lose
  CHECK(!memcmp(was->_cells, ((Board *)sharp.gameModel)->_cells, sizeof was->_cells));
  Board *game = board(".........");
  for (int turn = 0; turn < 9; turn++) {
    sharp.gameModel = game;
    Move *m = [sharp bestMoveForActivePlayer];
    if (!m) break;
    [game applyGameModelUpdate:m];
  }
  CHECK(![game isWinForPlayer:one] && ![game isWinForPlayer:two] && ![game gameModelUpdatesForPlayer:one].count);  // two good players: a draw
  sharp.gameModel = game;
  CHECK(![sharp bestMoveForActivePlayer]);
  sharp.gameModel = board("xx.oo...."), sharp.randomSource = [[GKLinearCongruentialRandomSource alloc] initWithSeed:3];
  NSMutableSet *seen = [NSMutableSet new];
  for (int i = 0; i < 20; i++) [seen addObject:@([(Move *)[sharp randomMoveForPlayer:one fromNumberOfBestMoves:2] cell])];
  CHECK(seen.count == 2 && [seen containsObject:@2] && [seen containsObject:@5]);

  GKMonteCarloStrategist *lucky = [GKMonteCarloStrategist new];
  lucky.budget = 600, lucky.explorationParameter = 1, lucky.randomSource = [[GKMersenneTwisterRandomSource alloc] initWithSeed:7];
  lucky.gameModel = board("xx.oo....");
  CHECK([(Move *)[lucky bestMoveForActivePlayer] cell] == 2);
  lucky.gameModel = board("x..oo....");
  CHECK([(Move *)[lucky bestMoveForActivePlayer] cell] == 5);

  GKDecisionTree *tree = [[GKDecisionTree alloc] initWithAttribute:@"distance"];
  GKDecisionNode *far = [tree.rootNode createBranchWithPredicate:[NSPredicate predicateWithFormat:@"SELF > 10"] attribute:@"armed"];
  [tree.rootNode createBranchWithPredicate:[NSPredicate predicateWithFormat:@"SELF <= 10"] attribute:@"flee"];
  [far createBranchWithValue:@YES attribute:@"shoot"];
  GKDecisionNode *chance = [far createBranchWithValue:@NO attribute:@"chance"];
  [chance createBranchWithWeight:9 attribute:@"hide"], [chance createBranchWithWeight:1 attribute:@"shout"];
  tree.randomSource = [[GKMersenneTwisterRandomSource alloc] initWithSeed:1];
  SAME([tree findActionForAnswers:(@{@"distance": @5})], @"flee");
  SAME([tree findActionForAnswers:(@{@"distance": @50, @"armed": @YES})], @"shoot");
  CHECK(![tree findActionForAnswers:@{}]);
  NSCountedSet *done = [NSCountedSet new];
  for (int i = 0; i < 500; i++) [done addObject:[tree findActionForAnswers:(@{@"distance": @50, @"armed": @NO})]];
  NEAR([done countForObject:@"hide"], 450, 40), CHECK(done.count == 2);
  NSArray *rows = @[@[@"sun", @"dry", @"calm"], @[@"sun", @"wet", @"calm"], @[@"rain", @"wet", @"wind"], @[@"rain", @"wet", @"calm"], @[@"sun", @"dry", @"wind"]];
  GKDecisionTree *learned = [[GKDecisionTree alloc] initWithExamples:rows actions:@[@"walk", @"walk", @"stay", @"read", @"walk"] attributes:@[@"sky", @"ground", @"air"]];
  SAME([learned findActionForAnswers:(@{@"sky": @"sun", @"ground": @"wet", @"air": @"wind"})], @"walk");
  SAME([learned findActionForAnswers:(@{@"sky": @"rain", @"air": @"calm"})], @"read");
  NSURL *file = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:@"tree"];
  NSError *e = nil;
  CHECK([learned exportToURL:file error:&e]);
  GKDecisionTree *again = [[GKDecisionTree alloc] initWithURL:file error:&e];
  SAME([again findActionForAnswers:(@{@"sky": @"rain", @"air": @"wind"})], @"stay");
  CHECK(![[GKDecisionTree alloc] initWithURL:[file URLByAppendingPathExtension:@"no"] error:&e] && e);
}

@interface Watcher : NSObject <GKAgentDelegate> {
 @public
  int _will, _did;
}
@end
@implementation Watcher
- (void)agentWillUpdate:(GKAgent *)a { _will++; }
- (void)agentDidUpdate:(GKAgent *)a { _did++; }
@end
static GKAgent2D *agent(float x, float y, GKGoal *g) {
  GKAgent2D *a = [GKAgent2D new];
  a.position = at(x, y), a.maxSpeed = 10, a.maxAcceleration = 40;
  if (g) a.behavior = [GKBehavior behaviorWithGoal:g weight:1];
  return a;
}
static double gap(GKAgent2D *a, GKAgent2D *b) { return hypot(a.position.x - b.position.x, a.position.y - b.position.y); }
static void run(GKAgent2D *a, double seconds, void (^each)(void)) {
  for (int i = 0; i < seconds * 60; i++) {
    [a updateWithDeltaTime:1 / 60.];
    if (each) each();
  }
}
void agents(void) {
  GKAgent2D *mark = agent(50, 0, nil), *a = agent(0, 0, [GKGoal goalToSeekAgent:mark]);
  Watcher *w = [Watcher new];
  a.delegate = w;
  run(a, 2, nil);
  CHECK(w->_will == 120 && w->_did == 120 && gap(a, mark) < 35 && a.speed <= 10.001);
  NEAR(a.rotation, 0, .01), NEAR(a.velocity.x, 10, .5);
  GKAgent2D *shy = agent(45, 5, [GKGoal goalToFleeAgent:mark]);
  run(shy, 2, nil);
  CHECK(gap(shy, mark) > 20);
  GKAgent2D *steady = agent(0, 0, [GKGoal goalToReachTargetSpeed:4]);
  run(steady, 3, nil);
  NEAR(steady.speed, 4, .1);
  GKAgent2D *lost = agent(0, 0, [GKGoal goalToWander:5]);
  run(lost, 3, nil);
  CHECK(lost.speed > 1 && lost.speed < 6);

  // Round something in the way.
  GKCircleObstacle *rock = [GKCircleObstacle obstacleWithRadius:4];
  rock.position = at(25, 0);
  GKAgent2D *careful = agent(0, 0, nil);
  careful.behavior = [GKBehavior behaviorWithGoals:@[[GKGoal goalToSeekAgent:mark], [GKGoal goalToAvoidObstacles:@[rock] maxPredictionTime:1]] andWeights:@[@1, @5]];
  __block double least = 1e9, end = 1e9;
  run(careful, 12, ^{ least = MIN(least, hypot(careful.position.x - 25, careful.position.y)), end = MIN(end, gap(careful, mark)); });
  if (least < 4 || end > 3) NSLog(@"%g from the rock, %g from the end", least, end);
  CHECK(least > 4 && end < 3);

  GKAgent2D *prey = agent(30, -20, nil), *hunter = agent(0, 0, [GKGoal goalToInterceptAgent:prey maxPredictionTime:3]);
  prey.rotation = M_PI_2, prey.speed = 5;
  prey.behavior = [GKBehavior behaviorWithGoal:[GKGoal goalToReachTargetSpeed:5] weight:1];
  end = 1e9;
  run(hunter, 6, ^{ [prey updateWithDeltaTime:1 / 60.], end = MIN(end, gap(hunter, prey)); });
  CHECK(end < 2);

  vector_float2 corners[] = {at(0, 0), at(20, 0), at(20, 20)};
  GKPath *path = [GKPath pathWithPoints:corners count:3 radius:1 cyclical:NO];
  CHECK(path.numPoints == 3 && [path float2AtIndex:1].x == 20);
  GKAgent2D *walker = agent(0, 1, [GKGoal goalToFollowPath:path maxPredictionTime:.5 forward:YES]);
  __block double corner = 1e9;
  run(walker, 10, ^{ corner = MIN(corner, hypot(walker.position.x - 20, walker.position.y)); });
  NEAR(walker.position.x, 20, 1.5), NEAR(walker.position.y, 20, 1.5), CHECK(corner < 3);
  GKAgent2D *strayed = agent(10, 8, [GKGoal goalToStayOnPath:path maxPredictionTime:.2]);
  run(strayed, 2, nil);
  CHECK(fabs(strayed.position.y) < 8);

  // A flock: apart when too near, together when far, all one way.
  GKAgent2D *b1 = agent(0, 0, nil), *b2 = agent(1, 0, nil);
  b1.behavior = [GKBehavior behaviorWithGoal:[GKGoal goalToSeparateFromAgents:@[b1, b2] maxDistance:10 maxAngle:M_PI] weight:1];
  run(b1, 1, nil);
  CHECK(b1.position.x < -3);
  b1.behavior = [GKBehavior behaviorWithGoal:[GKGoal goalToCohereWithAgents:@[b2] maxDistance:100 maxAngle:M_PI] weight:1];
  least = 1e9;
  run(b1, 3, ^{ least = MIN(least, gap(b1, b2)); });
  CHECK(least < 1);
  b2.rotation = M_PI_2, b2.speed = 6;
  b1.behavior = [GKBehavior behaviorWithGoal:[GKGoal goalToAlignWithAgents:@[b2] maxDistance:100 maxAngle:M_PI] weight:1];
  run(b1, 3, nil);
  NEAR(b1.velocity.y, 6, .2);

  GKGoal *g = [GKGoal goalToWander:1], *k = [GKGoal goalToReachTargetSpeed:1];
  GKBehavior *mood = [GKBehavior behaviorWithWeightedGoals:@{g: @2, k: @3}];
  CHECK(mood.goalCount == 2 && [mood weightForGoal:g] == 2 && [mood[k] isEqual:@3]);
  mood[g] = @7, [mood removeGoal:k];
  CHECK(mood.goalCount == 1 && [mood weightForGoal:g] == 7 && mood[0] == g);
  GKCompositeBehavior *moods = [GKCompositeBehavior behaviorWithBehaviors:@[mood] andWeights:@[@.5]];
  CHECK(moods.behaviorCount == 1 && [moods weightForBehavior:mood] == .5);
}
