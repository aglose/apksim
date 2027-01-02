// Players that think: one that looks at all moves some turns ahead, one that plays many games by chance; and trees of questions.
#import "GameplayKit_Private.h"

static BOOL same(id<GKGameModelPlayer> a, id<GKGameModelPlayer> b) { return a == b || (a && b && a.playerId == b.playerId); }
static BOOL wins(id<GKGameModel> m, id<GKGameModelPlayer> p) { return [m respondsToSelector:@selector(isWinForPlayer:)] && [m isWinForPlayer:p]; }
static BOOL loses(id<GKGameModel> m, id<GKGameModelPlayer> p) { return [m respondsToSelector:@selector(isLossForPlayer:)] && [m isLossForPlayer:p]; }

@implementation GKMinmaxStrategist
@synthesize gameModel = _gameModel, randomSource = _randomSource;
// What the state is worth to `me` when all play as well as they can, that far ahead. `low` and `high`: what is certain already, so that
// moves which cannot matter are not looked at. A win soon is worth a little more than one later.
static double worth(id<GKGameModel> model, id<GKGameModelPlayer> me, NSInteger depth, double low, double high, int turn) {
  if (wins(model, me)) return GKGameModelMaxScore - turn * 0.001;
  if (loses(model, me)) return GKGameModelMinScore + turn * 0.001;
  id<GKGameModelPlayer> mover = model.activePlayer;
  NSArray<id<GKGameModelUpdate>> *moves = depth > 0 && mover ? [model gameModelUpdatesForPlayer:mover] : nil;
  if (!moves.count) return [model respondsToSelector:@selector(scoreForPlayer:)] ? [model scoreForPlayer:me] : 0;
  BOOL mine = same(mover, me), undo = [model respondsToSelector:@selector(unapplyGameModelUpdate:)];
  double best = mine ? -INFINITY : INFINITY;
  for (id<GKGameModelUpdate> move in moves) {
    @autoreleasepool {
      id<GKGameModel> next = undo ? model : [(id)model copyWithZone:nil];
      [next applyGameModelUpdate:move];
      double v = worth(next, me, depth - 1, low, high, turn + 1);
      if (undo) [next unapplyGameModelUpdate:move];
      if (mine) best = MAX(best, v), low = MAX(low, v);
      else best = MIN(best, v), high = MIN(high, v);
    }
    if (low >= high) break;
  }
  return best;
}
// All moves of the player, the best first; each has its value.
- (NSArray<id<GKGameModelUpdate>> *)_apxRank:(id<GKGameModelPlayer>)player only:(BOOL)one {
  id<GKGameModel> model = [(id)_gameModel copyWithZone:nil];
  NSArray<id<GKGameModelUpdate>> *moves = player ? [model gameModelUpdatesForPlayer:player] : nil;
  if (!moves.count) return nil;
  NSMutableArray *ranked = [NSMutableArray new];
  NSMutableArray<NSNumber *> *values = [NSMutableArray new];
  double low = -INFINITY;
  for (id<GKGameModelUpdate> move in moves) {
    id<GKGameModel> next = [(id)model copyWithZone:nil];
    [next applyGameModelUpdate:move];
    double v = worth(next, player, MAX(1, _maxLookAheadDepth) - 1, low, INFINITY, 1);
    if (one) low = MAX(low, v);  // the others need no exact value
    move.value = (NSInteger)llround(MAX(-1e15, MIN(1e15, v)));
    NSUInteger i = values.count;
    while (i && values[i - 1].doubleValue < v) i--;
    [ranked insertObject:move atIndex:i];
    [values insertObject:@(v) atIndex:i];
  }
  return ranked;
}
- (id<GKGameModelUpdate>)bestMoveForPlayer:(id<GKGameModelPlayer>)p { return [self _apxRank:p only:YES].firstObject; }
- (id<GKGameModelUpdate>)bestMoveForActivePlayer { return [self bestMoveForPlayer:_gameModel.activePlayer]; }
- (id<GKGameModelUpdate>)randomMoveForPlayer:(id<GKGameModelPlayer>)p fromNumberOfBestMoves:(NSInteger)n {
  if (!_randomSource || n < 2) return [self bestMoveForPlayer:p];
  NSArray *all = [self _apxRank:p only:NO];
  return all.count ? all[[_randomSource nextIntWithUpperBound:MIN((NSUInteger)n, all.count)]] : nil;
}
@end

@interface ApxTry : NSObject {  // a state in the tree of the games that were played
 @package
  id<GKGameModelUpdate> _move;
  id<GKGameModelPlayer> _mover;  // who came here
  NSMutableArray<id<GKGameModelUpdate>> *_untried;
  NSMutableArray<ApxTry *> *_tried;
  double _won;
  int _played;
}
@end
@implementation ApxTry
@end
@implementation GKMonteCarloStrategist
@synthesize gameModel = _gameModel, randomSource = _randomSource;
- (instancetype)init {
  if ((self = [super init])) _budget = 15, _explorationParameter = 4;
  return self;
}
- (NSUInteger)_apxPick:(NSUInteger)n { return _randomSource ? [_randomSource nextIntWithUpperBound:n] : arc4random_uniform((uint32_t)n); }
static ApxTry *tryAt(id<GKGameModel> m, id<GKGameModelUpdate> move, id<GKGameModelPlayer> mover, BOOL over) {
  ApxTry *t = [ApxTry new];
  t->_move = move, t->_mover = mover, t->_tried = [NSMutableArray new];
  t->_untried = over || !m.activePlayer ? [NSMutableArray new] : [[m gameModelUpdatesForPlayer:m.activePlayer] mutableCopy] ?: [NSMutableArray new];
  return t;
}
static BOOL over(id<GKGameModel> m, NSArray<id<GKGameModelPlayer>> *players) {
  for (id<GKGameModelPlayer> p in players) if (wins(m, p) || loses(m, p)) return YES;
  return NO;
}
- (id<GKGameModelUpdate>)bestMoveForActivePlayer {
  NSArray<id<GKGameModelPlayer>> *players = _gameModel.players;
  if (!_gameModel.activePlayer) return nil;
  ApxTry *root = tryAt([(id)_gameModel copyWithZone:nil], nil, nil, NO);
  if (!root->_untried.count) return nil;
  for (NSUInteger round = 0; round < MAX(1, _budget); round++) {
    @autoreleasepool {
      id<GKGameModel> m = [(id)_gameModel copyWithZone:nil];
      NSMutableArray<ApxTry *> *way = [NSMutableArray arrayWithObject:root];
      ApxTry *t = root;
      while (!t->_untried.count && t->_tried.count) {  // the known move that won most, or that was tried least
        ApxTry *best = nil;
        double most = -INFINITY;
        for (ApxTry *k in t->_tried) {
          double v = k->_won / k->_played + sqrt(_explorationParameter * log(t->_played) / k->_played) / 2;
          if (!best || v > most) most = v, best = k;
        }
        [m applyGameModelUpdate:best->_move];
        [way addObject:t = best];
      }
      if (t->_untried.count) {
        NSUInteger i = [self _apxPick:t->_untried.count];
        id<GKGameModelUpdate> move = t->_untried[i];
        [t->_untried removeObjectAtIndex:i];
        id<GKGameModelPlayer> mover = m.activePlayer;
        [m applyGameModelUpdate:move];
        ApxTry *next = tryAt(m, move, mover, over(m, players));
        [t->_tried addObject:next];
        [way addObject:t = next];
      }
      for (int turn = 0; turn < 1000 && !over(m, players); turn++) {  // the rest by chance
        NSArray<id<GKGameModelUpdate>> *moves = m.activePlayer ? [m gameModelUpdatesForPlayer:m.activePlayer] : nil;
        if (!moves.count) break;
        [m applyGameModelUpdate:moves[[self _apxPick:moves.count]]];
      }
      for (ApxTry *k in way) {
        k->_played++;
        if (!k->_mover) continue;
        BOOL lost = loses(m, k->_mover);
        for (id<GKGameModelPlayer> p in players) lost |= !same(p, k->_mover) && wins(m, p);
        k->_won += wins(m, k->_mover) ? 1 : lost ? 0 : 0.5;
      }
    }
  }
  ApxTry *best = nil;
  for (ApxTry *k in root->_tried) if (!best || k->_played > best->_played || (k->_played == best->_played && k->_won > best->_won)) best = k;
  return best->_move;
}
@end

// ---- Questions, answers, actions ----
@interface GKDecisionNode () <NSSecureCoding> {
 @package
  id _attribute, _value;  // the question, or at an end the action; the answer that leads here
  NSPredicate *_test;
  NSInteger _weight;
  int _kind;  // how one comes here: 0 the root, 1 a value, 2 a test, 3 by chance
  NSMutableArray<GKDecisionNode *> *_below;
}
@end
@implementation GKDecisionNode
static NSSet *plain(void) { return [NSSet setWithObjects:NSString.class, NSNumber.class, NSArray.class, NSDictionary.class, NSDate.class, NSNull.class, GKDecisionNode.class, NSPredicate.class, nil]; }
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)init {
  if ((self = [super init])) _below = [NSMutableArray new];
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [self init])) {
    _attribute = [c decodeObjectOfClasses:plain() forKey:@"attribute"], _value = [c decodeObjectOfClasses:plain() forKey:@"value"];
    _test = [c decodeObjectOfClass:NSPredicate.class forKey:@"test"], _weight = [c decodeIntegerForKey:@"weight"], _kind = [c decodeIntForKey:@"kind"];
    [_test allowEvaluation];
    NSArray *below = [c decodeObjectOfClasses:plain() forKey:@"below"];
    for (GKDecisionNode *n in [below isKindOfClass:NSArray.class] ? below : @[]) if ([n isKindOfClass:GKDecisionNode.class]) [_below addObject:n];
  }
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeObject:_attribute forKey:@"attribute"], [c encodeObject:_value forKey:@"value"], [c encodeObject:_test forKey:@"test"];
  [c encodeInteger:_weight forKey:@"weight"], [c encodeInt:_kind forKey:@"kind"], [c encodeObject:_below forKey:@"below"];
}
static GKDecisionNode *branch(GKDecisionNode *up, id attribute, int kind) {
  GKDecisionNode *n = [GKDecisionNode new];
  n->_attribute = attribute, n->_kind = kind;
  [up->_below addObject:n];
  return n;
}
- (instancetype)createBranchWithValue:(id)v attribute:(id<NSObject>)a {
  GKDecisionNode *n = branch(self, a, 1);
  n->_value = v;
  return n;
}
- (instancetype)createBranchWithPredicate:(NSPredicate *)p attribute:(id<NSObject>)a {
  GKDecisionNode *n = branch(self, a, 2);
  n->_test = p;
  return n;
}
- (instancetype)createBranchWithWeight:(NSInteger)w attribute:(id<NSObject>)a {
  GKDecisionNode *n = branch(self, a, 3);
  n->_weight = MAX(0, w);
  return n;
}
@end
@implementation GKDecisionTree
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithAttribute:(id<NSObject>)a {
  if ((self = [super init])) _rootNode = [GKDecisionNode new], _rootNode->_attribute = a;
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super init])) _rootNode = [c decodeObjectOfClass:GKDecisionNode.class forKey:@"root"], _randomSource = [c decodeObjectOfClass:GKRandomSource.class forKey:@"randomSource"];
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c { [c encodeObject:_rootNode forKey:@"root"], [c encodeObject:_randomSource forKey:@"randomSource"]; }
// The files are archives of this class, and none of another maker's.
- (instancetype)initWithURL:(NSURL *)url error:(NSError **)error {
  NSData *data = [NSData dataWithContentsOfURL:url options:0 error:error];
  return data ? [NSKeyedUnarchiver unarchivedObjectOfClass:GKDecisionTree.class fromData:data error:error] : nil;
}
- (BOOL)exportToURL:(NSURL *)url error:(NSError **)error {
  NSData *data = [NSKeyedArchiver archivedDataWithRootObject:self requiringSecureCoding:YES error:error];
  return data && [data writeToURL:url options:NSDataWritingAtomic error:error];
}
// ---- Learning: the question whose answers tell most about the action comes first (the published ID3 method) ----
static double doubt(NSArray *actions) {
  NSCountedSet *all = [NSCountedSet setWithArray:actions];
  double sum = 0;
  for (id a in all) {
    double p = [all countForObject:a] / (double)actions.count;
    sum -= p * log2(p);
  }
  return sum;
}
static void learn(GKDecisionNode *node, NSArray<NSArray *> *examples, NSArray *actions, NSArray *attributes, NSArray<NSNumber *> *left) {
  NSCountedSet *all = [NSCountedSet setWithArray:actions];
  NSNumber *best = nil;
  double most = 1e-9;
  for (NSNumber *i in all.count > 1 ? left : @[]) {
    NSMutableDictionary<id, NSMutableArray *> *by = [NSMutableDictionary new];
    for (NSUInteger k = 0; k < examples.count; k++) [by[examples[k][i.intValue]] ?: (by[examples[k][i.intValue]] = [NSMutableArray new]) addObject:actions[k]];
    double after = 0;
    for (id v in by) after += doubt(by[v]) * by[v].count / actions.count;
    if (doubt(actions) - after > most) most = doubt(actions) - after, best = i;
  }
  if (!best) {  // nothing to ask any more: what was done most often
    id often = nil;
    for (id a in actions) if (!often || [all countForObject:a] > [all countForObject:often]) often = a;
    node->_attribute = often;
    return;
  }
  node->_attribute = attributes[best.intValue];
  NSMutableArray *rest = [left mutableCopy];
  [rest removeObject:best];
  NSMutableOrderedSet *answers = [NSMutableOrderedSet new];
  for (NSArray *e in examples) [answers addObject:e[best.intValue]];
  for (id v in answers) {
    NSMutableArray *e = [NSMutableArray new], *a = [NSMutableArray new];
    for (NSUInteger k = 0; k < examples.count; k++) if ([examples[k][best.intValue] isEqual:v]) [e addObject:examples[k]], [a addObject:actions[k]];
    learn([node createBranchWithValue:v attribute:NSNull.null], e, a, attributes, rest);
  }
}
- (instancetype)initWithExamples:(NSArray<NSArray *> *)examples actions:(NSArray *)actions attributes:(NSArray *)attributes {
  if (examples.count != actions.count || !actions.count) [NSException raise:NSInvalidArgumentException format:@"Each example needs an action"];
  for (NSArray *e in examples) if (e.count != attributes.count) [NSException raise:NSInvalidArgumentException format:@"Each example needs a value for every attribute"];
  if ((self = [self initWithAttribute:nil])) {
    NSMutableArray *left = [NSMutableArray new];
    for (NSUInteger i = 0; i < attributes.count; i++) [left addObject:@(i)];
    learn(_rootNode, examples, actions, attributes, left);
  }
  return self;
}
- (id<NSObject>)findActionForAnswers:(NSDictionary *)answers {
  GKDecisionNode *n = _rootNode;
  for (int depth = 0; n->_below.count && depth < 10000; depth++) {
    id answer = answers[n->_attribute];
    GKDecisionNode *next = nil;
    NSInteger sum = 0;
    for (GKDecisionNode *b in n->_below) {
      if (b->_kind == 3) sum += b->_weight;
      else if (!next && answer && (b->_kind == 1 ? [b->_value isEqual:answer] : [b->_test evaluateWithObject:answer])) next = b;
    }
    if (!next && sum > 0) {
      NSInteger at = _randomSource ? (NSInteger)[_randomSource nextIntWithUpperBound:sum] : arc4random_uniform((uint32_t)MIN(sum, UINT32_MAX));
      for (GKDecisionNode *b in n->_below) if (b->_kind == 3 && !next && (at -= b->_weight) < 0) next = b;
    }
    if (!next) return nil;
    n = next;
  }
  return n->_attribute;
}
@end
