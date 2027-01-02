// The effects of symbols, for Objective-C.
#import "Check.h"
void symbols(UIView *page) {
  UIImageView *v = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"star.fill"]];
  v.frame = CGRectMake(300, 60, 40, 40);
  [page addSubview:v];
  __block int told = 0;
  NSSymbolBounceEffect *down = [NSSymbolBounceEffect.bounceDownEffect effectWithWholeSymbol];
  [v addSymbolEffect:down options:[NSSymbolEffectOptions optionsWithSpeed:100] animated:YES completion:^(UISymbolEffectCompletionContext *c) {
    told++;
    CHECK(c.finished && c.sender == v && [c.effect isEqual:down] && !c.contentTransition);
  }];
  CHECK(v.layer.animationKeys.count == 1);
  [v addSymbolEffect:NSSymbolPulseEffect.effect];
  CHECK(v.layer.animationKeys.count == 2 && isinf([v.layer animationForKey:v.layer.animationKeys.lastObject].repeatCount));
  [v removeSymbolEffectOfType:NSSymbolPulseEffect.effect];
  CHECK(v.layer.animationKeys.count == 1);
  [v addSymbolEffect:NSSymbolScaleEffect.scaleUpEffect options:NSSymbolEffectOptions.options animated:NO];
  NEAR([[v.layer valueForKeyPath:@"transform.scale"] doubleValue], 1.25, .001);
  [v addSymbolEffect:NSSymbolDisappearEffect.effect options:NSSymbolEffectOptions.options animated:NO];
  NEAR(v.layer.opacity, 0, 0);
  [v removeAllSymbolEffectsWithOptions:NSSymbolEffectOptions.options animated:NO];
  NEAR([[v.layer valueForKeyPath:@"transform.scale"] doubleValue], 1, .001);
  NEAR(v.layer.opacity, 1, 0);
  UIImage *heart = [UIImage systemImageNamed:@"heart.fill"];
  [v setSymbolImage:heart withContentTransition:NSSymbolReplaceContentTransition.replaceUpUpTransition options:[NSSymbolEffectOptions optionsWithSpeed:50] completion:^(UISymbolEffectCompletionContext *c) {
    told++;
    CHECK([c.contentTransition isKindOfClass:NSSymbolReplaceContentTransition.class] && !c.effect);
  }];
  CHECK(v.image == heart && [v.layer animationForKey:@"symbolContent"]);
  [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.3]];
  NEAR(told, 2, 0);
  // They are values.
  NSSymbolVariableColorEffect *e = [NSSymbolVariableColorEffect.effect.effectWithCumulative effectWithReversing];
  SAME(e, [NSSymbolVariableColorEffect.effect.effectWithReversing.effectWithIterative effectWithCumulative]);
  CHECK(![e isEqual:NSSymbolVariableColorEffect.effect]);
  NSSymbolEffectOptions *o = [[NSSymbolEffectOptions optionsWithRepeatBehavior:[NSSymbolEffectOptionsRepeatBehavior behaviorPeriodicWithCount:3 delay:2]] optionsWithSpeed:2];
  SAME([NSKeyedUnarchiver unarchivedObjectOfClass:NSSymbolEffectOptions.class fromData:[NSKeyedArchiver archivedDataWithRootObject:o requiringSecureCoding:YES error:nil] error:nil], o);
  SAME([NSKeyedUnarchiver unarchivedObjectOfClass:NSSymbolVariableColorEffect.class fromData:[NSKeyedArchiver archivedDataWithRootObject:e requiringSecureCoding:YES error:nil] error:nil], e);
  UISymbolContentTransition *t = [UISymbolContentTransition transitionWithContentTransition:[NSSymbolReplaceContentTransition magicTransitionWithFallback:NSSymbolReplaceContentTransition.transition] options:o];
  CHECK([t.contentTransition isKindOfClass:NSSymbolMagicReplaceContentTransition.class]);
  SAME(t.options, o);
  [v removeFromSuperview];
  // Each has a drawing: check.py finds a gap otherwise.
  for (NSString *name in @[ @"film.stack", @"film.stack.fill" ]) CHECK([UIImage systemImageNamed:name].size.width > 0);
}
