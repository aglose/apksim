// Programs (https://apple.github.io/coremltools/mlmodel/Format/MIL.html): functions of blocks of operations. What is known when the model is loaded is put
// into its place then; the rest is worked off in order. An operation that is not here refuses the model when it is compiled.
#import "ML_Tensor.h"

static NSString *const kChances = @" chances";  // among the values: what `classify` was given
static NSString *const kRounds = @"@rounds";  // of all loops of one prediction: one in another would multiply them
NSString *const kApxMLStates = @" states";
enum { kMostBlocks = 16 };
int ApxMLMostRounds(void) {
  static int most;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    const char *set = getenv("APKSIM_COREML_ROUNDS");
    most = set && atoi(set) > 0 ? atoi(set) : 1 << 20;
  });
  return most;
}
enum { kBool = 1, kString = 2, kFloat16 = 10, kFloat32, kFloat64, kBFloat16, kInt8 = 21, kInt16, kInt32, kInt64, kInt4, kUInt8 = 31, kUInt16, kUInt32, kUInt64, kUInt4, kUInt2, kUInt1, kUInt6, kUInt3 };  // DataType
static int bitsOf(int64_t type) {
  switch (type) {
    case kBool: case kInt8: case kUInt8: return 8;
    case kFloat16: case kBFloat16: case kInt16: case kUInt16: return 16;
    case kFloat32: case kInt32: case kUInt32: return 32;
    case kFloat64: case kInt64: case kUInt64: return 64;
    case kInt4: case kUInt4: return 4;
    case kUInt1: return 1;
    case kUInt2: return 2;
    case kUInt3: return 3;
    case kUInt6: return 6;
  }
  return 0;
}
// Numbers as they lie in a file; those of fewer than 8 bits are packed, the lowest bits first.
static BOOL unpacked(int64_t type, const uint8_t *p, NSUInteger length, ApxTensor *to) {
  int bits = bitsOf(type);
  if (!bits || (uint64_t)to->count * (uint64_t)bits > (uint64_t)length * 8) return NO;
#define AS(T) for (NSInteger i = 0; i < to->count; i++) { T v; memcpy(&v, p + (size_t)i * sizeof v, sizeof v); to->v[i] = (float)v; } return YES;
  switch (type) {
    case kFloat16: AS(__fp16)
    case kFloat32: memcpy(to->v, p, (size_t)to->count * 4); return YES;
    case kFloat64: AS(double)
    case kInt8: AS(int8_t)
    case kInt16: AS(int16_t)
    case kInt32: AS(int32_t)
    case kInt64: AS(int64_t)
    case kBool: case kUInt8: AS(uint8_t)
    case kUInt16: AS(uint16_t)
    case kUInt32: AS(uint32_t)
    case kUInt64: AS(uint64_t)
    case kBFloat16:
      for (NSInteger i = 0; i < to->count; i++) {
        uint32_t whole = (uint32_t)(p[2 * i] | p[2 * i + 1] << 8) << 16;
        memcpy(to->v + i, &whole, 4);
      }
      return YES;
  }
  for (NSInteger i = 0; i < to->count; i++) {
    NSInteger bit = i * bits, byte = bit / 8;
    unsigned two = p[byte];
    if (bit % 8 + bits > 8) two |= (unsigned)p[byte + 1] << 8;
    int v = (int)(two >> bit % 8 & ((1u << bits) - 1));
    to->v[i] = (float)(type == kInt4 && v > 7 ? v - 16 : v);
  }
  return YES;
}

// ---- Weights in a file of their own: ModelComponentsBlob storage, version 2 ----
// A header of 64 bytes (how many, and the version), then for each piece 64 bytes about it at the offset that the program gives, and its bytes elsewhere.
static BOOL stored(NSData *file, uint64_t offset, int64_t type, ApxTensor *to) {
  static const int64_t types[] = {0, kFloat16, kFloat32, kUInt8, kInt8, kBFloat16, kInt16, kUInt16, kInt4, kUInt1, kUInt2, kUInt4, kUInt3, kUInt6, kInt32, kUInt32};
  struct { uint32_t mark, type; uint64_t size, offset, padding, reserved[4]; } about;
  uint32_t version;
  if (file.length < 64 || offset > file.length || file.length - offset < sizeof about) return NO;
  memcpy(&version, (const char *)file.bytes + 4, 4);
  memcpy(&about, (const char *)file.bytes + offset, sizeof about);
  if (version != 2 || about.mark != 0xDEADBEEF || about.offset > file.length || about.size > file.length - about.offset) return NO;
  if (about.type >= sizeof types / sizeof *types) return NO;
  // Whole numbers of 8 bits hold the logical ones and those that are packed too.
  int64_t own = types[about.type];
  if (own != type && bitsOf(own) != bitsOf(type)) return NO;
  return unpacked(type, (const uint8_t *)file.bytes + about.offset, about.size, to);
}

// ---- Types and values ----
// The type of an array; `dims` where it is all known, else count is 0.
static int64_t typeOf(ApxPB type, int *rank, NSInteger *dims, BOOL *known) {
  ApxPB t;
  *rank = 0, *known = YES;
  if (!ApxPBHas(type, 1, &t)) return 0;
  int64_t data = ApxPBInt(t, 1, 0);
  for (ApxPBField f; ApxPBNext(&t, &f);) {
    if (f.field != 3 || f.wire != 2) continue;
    if (*rank == kMostRank) return -1;
    int64_t n = ApxPBInt(ApxPBSub(f.bytes, 1), 1, 0);
    if (n < 1 || n > kMostNumbers) *known = NO;
    dims[(*rank)++] = (NSInteger)MIN(MAX(n, 0), kMostNumbers);
  }
  return data;
}
static id value(ApxPB m, ApxMLFile files, int depth, NSString **wrong) {  // an array, a text, or a list of values
  ApxPB now = ApxPBSub(m, 3), blob, sub, type = ApxPBSub(m, 2);
  int rank;
  NSInteger dims[kMostRank];
  BOOL known;
  if (depth > kMostBlocks) return refuse(wrong, @"The program is nested too deeply");
  if (ApxPBHas(now, 2, &sub) || ApxPBHas(now, 3, &sub)) {
    NSMutableArray *all = [NSMutableArray array];
    for (ApxPBField f; ApxPBNext(&sub, &f);) {
      if (f.field != 1 || f.wire != 2) continue;
      id one = value(f.bytes, files, depth + 1, wrong);
      if (!one) return nil;
      [all addObject:one];
    }
    return all;
  }
  int64_t data = typeOf(type, &rank, dims, &known);
  sub = ApxPBSub(now, 1);
  if (data == kString) {
    NSArray *texts = ApxPBTexts(ApxPBSub(sub, 4), 1);
    return rank ? texts : texts.firstObject ?: @"";
  }
  if (data <= 0) return refuse(wrong, @"A constant of the program is of no known type");
  if (!known) return ApxPBHas(m, 5, NULL) ? refuse(wrong, @"A constant of the program has no size") : @[];  // an array without numbers
  ApxTensor *t = tensor(rank, dims, wrong);
  if (!t) return nil;
  t->type = (int)data;
  if (ApxPBHas(m, 5, &blob)) {
    NSString *name = ApxPBText(blob, 1) ?: @"";
    NSData *file = files ? files(name) : nil;
    if (!file) return refuse(wrong, [NSString stringWithFormat:@"The model's file %@ is missing", name.lastPathComponent]);
    return stored(file, (uint64_t)ApxPBInt(blob, 2, 0), data, t) ? t : refuse(wrong, @"The weights of the program are not where it says, or of another size");
  }
  ApxPB bytes;
  if (ApxPBHas(sub, 7, &bytes)) {
    bytes = ApxPBSub(bytes, 1);
    return unpacked(data, bytes.at, (NSUInteger)(bytes.end - bytes.at), t) ? t : refuse(wrong, @"A constant of the program has fewer numbers than its size");
  }
  NSData *reals = ApxPBFloats(ApxPBSub(sub, 1), 1), *doubles = ApxPBDoubles(ApxPBSub(sub, 6), 1), *ints = nil;
  for (uint32_t f = 2; !ints.length && f <= 5; f += f == 3 ? 2 : 1) ints = ApxPBInts(ApxPBSub(sub, f), 1);  // whole, logical and long ones
  NSUInteger n = reals.length ? reals.length / 4 : doubles.length ? doubles.length / 8 : ints.length / 8;
  if (n != (NSUInteger)t->count && n != 1) return refuse(wrong, @"A constant of the program has fewer numbers than its size");
  for (NSInteger i = 0; i < t->count; i++) {
    NSUInteger at = n == 1 ? 0 : (NSUInteger)i;
    t->v[i] = reals.length ? ((const float *)reals.bytes)[at] : doubles.length ? (float)((const double *)doubles.bytes)[at] : (float)((const int64_t *)ints.bytes)[at];
  }
  return t;
}

// ---- Blocks ----
@class ApxBlock;
@interface ApxName : NSObject {  // of a value that is there only when the program runs
@public
  NSString *name;
}
@end
@implementation ApxName
@end
@interface ApxDone : NSObject {  // an operation
@public
  NSString *type;
  ApxOperation run;
  NSArray<NSString *> *needs, *outs, *done;
  NSArray<NSNumber *> *types;
  NSDictionary<NSString *, id> *in;  // ApxNames, values, and lists of both
  NSArray<ApxBlock *> *inner;
  uint64_t dice;
}
@end
@implementation ApxDone
@end
@interface ApxBlock : NSObject {
@public
  NSArray<NSString *> *ins, *outs;
  NSDictionary<NSString *, id> *known;  // the outputs that are constants
  NSArray<ApxDone *> *all;
}
@end
@implementation ApxBlock
@end
@implementation ApxMLHeld
@end
@implementation ApxMLStates
@end
static NSArray<NSString *> *named(ApxPB m, uint32_t field, NSMutableArray<NSNumber *> *types) {
  NSMutableArray *all = [NSMutableArray array];
  for (ApxPBField f; ApxPBNext(&m, &f);) {
    if (f.field != field || f.wire != 2) continue;
    int rank;
    NSInteger dims[kMostRank];
    BOOL known;
    [all addObject:ApxPBText(f.bytes, 1) ?: @""];
    [types addObject:@(typeOf(ApxPBSub(f.bytes, 2), &rank, dims, &known))];
  }
  return all;
}
static id resolved(id given, NSDictionary *now) {
  if ([given isKindOfClass:ApxName.class]) return now[((ApxName *)given)->name];
  if (![given isKindOfClass:NSArray.class]) return given;
  NSMutableArray *all = [NSMutableArray array];
  for (id one in given) {
    id v = resolved(one, now);
    if (!v) return nil;
    [all addObject:v];
  }
  return all;
}
static BOOL constant(id v) {
  if ([v isKindOfClass:ApxName.class]) return NO;
  if ([v isKindOfClass:NSArray.class]) for (id one in v) if (!constant(one)) return NO;
  return YES;
}
static NSArray *work(ApxDone *o, NSDictionary *in, NSString **why) {
  for (NSString *n in o->needs) if (![in[n] isKindOfClass:ApxTensor.class]) return refuse(why, [NSString stringWithFormat:@"The operation %@ was not given its %@", o->type, n]);
  ApxMLCall *c = [ApxMLCall new];
  c->in = in, c->outs = o->outs.count, c->why = why, c->dice = &o->dice;
  id made = o->run(c);
  if (!made) return refuse(why, [NSString stringWithFormat:@"The operation %@ does not run", o->type]);
  NSArray *all = [made isKindOfClass:NSArray.class] ? made : @[ made ];
  if (all.count < o->outs.count) return refuse(why, [NSString stringWithFormat:@"The operation %@ did not make all of its outputs", o->type]);
  for (NSUInteger i = 0; i < o->outs.count; i++) {
    if (![all[i] isKindOfClass:ApxTensor.class]) continue;
    ApxTensor *t = all[i];
    int type = o->types[i].intValue;
    if (t->type == type) continue;
    if (t->type) {  // it is somebody else's: a constant, or what an operation passes on
      if (!(t = shaped(t, t->rank, t->dims, why))) return nil;
      NSMutableArray *own = [all mutableCopy];
      own[i] = t, all = own;
    }
    if (type >= kInt8 && type <= kUInt3) for (NSInteger k = 0; k < t->count; k++) t->v[k] = truncf(t->v[k]);
    t->type = type;
  }
  return all;
}
static ApxBlock *block(ApxPB m, NSDictionary *around, ApxMLFile files, int depth, NSArray **labels, NSString **wrong) {
  NSMutableDictionary *known = [around mutableCopy];
  NSMutableArray<ApxDone *> *all = [NSMutableArray array];
  ApxBlock *b = [ApxBlock new];
  if (depth > kMostBlocks) return refuse(wrong, @"The program is nested too deeply");
  b->ins = named(m, 1, nil), b->outs = ApxPBTexts(m, 2);
  [known removeObjectsForKeys:b->ins];
  NSString *bad;  // outlives the pools, as what comes next
  NSArray *chosen;
  for (ApxPBField f; ApxPBNext(&m, &f);) {
    if (f.field != 3 || f.wire != 2) continue;
    @autoreleasepool {
      ApxDone *o = [ApxDone new];
      NSMutableDictionary *in = [NSMutableDictionary dictionary];
      NSMutableArray *types = [NSMutableArray array], *inner = [NSMutableArray array];
      NSArray<NSString *> *needs;
      NSString *problem;
      BOOL fixed = YES;
      o->type = ApxPBText(f.bytes, 1) ?: @"", o->outs = named(f.bytes, 3, types), o->types = types;
      for (ApxPB all = f.bytes, *at = &all; at && !problem; at = NULL)
        for (ApxPBField g; !problem && ApxPBNext(at, &g);) {
          NSString *key = g.wire == 2 && (g.field == 2 || g.field == 5) ? ApxPBText(g.bytes, 1) ?: @"" : nil;
          if (g.field == 5 && g.wire == 2 && !in[key]) {  // up to iOS 17 the weights in fewer bits are attributes
            id v = value(ApxPBSub(g.bytes, 2), files, 0, &problem);
            if (v) in[key] = v;
          } else if (g.field == 2 && g.wire == 2) {
            NSMutableArray *given = [NSMutableArray array];
            ApxPB args = ApxPBSub(g.bytes, 2), one;
            for (ApxPBField h; !problem && ApxPBNext(&args, &h);) {
              if (h.field != 1 || h.wire != 2) continue;
              NSString *name = ApxPBText(h.bytes, 1);
              id v = nil;
              if (ApxPBHas(h.bytes, 2, &one)) v = value(one, files, 0, &problem);
              else if (!(v = known[name ?: @""])) {
                ApxName *n = [ApxName new];
                n->name = name ?: @"", v = n;
              }
              if (v) [given addObject:v];
            }
            // Several bindings make a tuple.
            if (given.count) in[key] = given.count == 1 ? given[0] : given;
          }
        }
      if (!problem && [o->type isEqual:@"const"]) {
        if (o->outs.count != 1 || !in[@"val"]) problem = @"A constant of the program has no value";
        else known[o->outs[0]] = in[@"val"];
        if (!problem) continue;
      }
      for (NSString *k in in) fixed = fixed && constant(in[k]);
      o->in = in;
      if (!problem && [o->type isEqual:@"classify"]) {
        NSMutableArray *names = [NSMutableArray array];
        id classes = in[@"classes"];
        for (id one in [classes isKindOfClass:NSArray.class] ? classes : @[]) [names addObject:[one isKindOfClass:ApxTensor.class] ? @((long long)((ApxTensor *)one)->v[0]) : one];
        if ([classes isKindOfClass:ApxTensor.class]) for (NSInteger i = 0; i < ((ApxTensor *)classes)->count; i++) [names addObject:@((long long)((ApxTensor *)classes)->v[i])];
        if (!names.count || !in[@"probabilities"] || o->outs.count != 2) problem = @"The program has no classes";
        else chosen = names, fixed = NO;
      } else if (!problem && [@[ @"cond", @"while_loop", @"read_state", @"write_state", @"coreml_update_state" ] containsObject:o->type]) {
        for (ApxPB all = f.bytes, *at = &all; at; at = NULL)
          for (ApxPBField g; !problem && ApxPBNext(at, &g);) {
            if (g.field != 4 || g.wire != 2) continue;
            NSArray *within;
            ApxBlock *one = block(g.bytes, known, files, depth + 1, &within, &problem);
            if (within) chosen = within;
            if (one) [inner addObject:one];
          }
        if (!problem && [o->type hasSuffix:@"d"] && inner.count != 2) problem = @"A condition of the program has not two ways";
        if (!problem && [o->type hasSuffix:@"p"] && inner.count != 2) problem = @"A loop of the program has no condition or no body";
        fixed = NO;
      } else if (!problem && !(o->run = ApxMLOperation(o->type, &needs))) {
        apx_gap([NSString stringWithFormat:@"CoreML: the operation %@ of a program does not run", o->type].UTF8String);
        problem = [NSString stringWithFormat:@"This Core ML does not run the operation %@", o->type];
      }
      o->inner = inner;
      if (needs) o->needs = needs;
      if (!problem && fixed && ![o->type hasPrefix:@"random_"]) {
        NSArray *made = work(o, in, &problem);
        for (NSUInteger i = 0; made && i < o->outs.count; i++) known[o->outs[i]] = made[i];
        if (made) continue;
      }
      if ((bad = problem)) break;
      [known removeObjectsForKeys:o->outs];
      [all addObject:o];
    }
  }
  if (bad) return refuse(wrong, bad);
  if (chosen) *labels = chosen;
  NSMutableDictionary *outs = [NSMutableDictionary dictionary];
  for (NSString *n in b->outs) if (known[n]) outs[n] = known[n];
  b->all = all, b->known = outs;
  return b;
}
static void reads(id given, NSMutableSet *names) {
  if ([given isKindOfClass:ApxName.class]) [names addObject:((ApxName *)given)->name];
  if ([given isKindOfClass:NSArray.class]) for (id one in given) reads(one, names);
}
static void blockReads(ApxBlock *b, NSMutableSet *names) {
  [names addObjectsFromArray:b->outs];
  for (ApxDone *o in b->all) {
    for (NSString *k in o->in) reads(o->in[k], names);
    for (ApxBlock *i in o->inner) blockReads(i, names);
  }
}
static void release(ApxBlock *b) {  // what no later operation reads goes; within a loop all stays
  NSMutableSet *read = [NSMutableSet setWithArray:b->outs];
  for (ApxDone *o in b->all.reverseObjectEnumerator) {
    NSMutableSet *own = [NSMutableSet setWithArray:o->outs];
    for (NSString *k in o->in) reads(o->in[k], own);
    for (ApxBlock *i in o->inner) blockReads(i, own);
    [own minusSet:read];
    o->done = own.allObjects;
    [read unionSet:own];
  }
}
static NSArray *through(ApxBlock *b, NSArray *given, NSMutableDictionary<NSString *, id> *now, NSString **why);
static ApxMLHeld *heldBy(ApxDone *o, NSDictionary *in) {
  id s = in[[o->type isEqual:@"read_state"] ? @"input" : @"state"];
  return [s isKindOfClass:ApxMLHeld.class] ? s : nil;
}
static int roundOf(NSMutableDictionary *now) {
  NSNumber *n = now[kRounds] = @([now[kRounds] intValue] + 1);
  return n.intValue;
}
static NSArray *step(ApxDone *o, NSDictionary *in, NSMutableDictionary *now, NSString **why) {
  if (o->run) return work(o, in, why);
  if ([o->type isEqual:@"classify"]) {
    ApxTensor *p = in[@"probabilities"];
    if ([p isKindOfClass:ApxTensor.class]) now[kChances] = p;
    return now[kChances] ? @[ p, p ] : refuse(why, @"The program does not make a chance for each class");
  }
  if ([o->type isEqual:@"cond"]) {
    ApxTensor *p = in[@"pred"];
    return [p isKindOfClass:ApxTensor.class] ? through(o->inner[p->v[0] != 0 ? 0 : 1], @[], now, why) : refuse(why, @"A condition of the program is missing");
  }
  if ([o->type isEqual:@"while_loop"]) {
    NSArray *vars = in[@"loop_vars"];
    if (vars && ![vars isKindOfClass:NSArray.class]) vars = @[ vars ];
    else if (vars.count && o->inner[0]->ins.count == 1 && vars.count != 1) vars = @[ vars ];  // a list alone
    while (vars) {
      @autoreleasepool {
        NSString *problem;
        NSArray *more = roundOf(now) <= ApxMLMostRounds() ? through(o->inner[0], vars, now, &problem) : refuse(&problem, @"A loop of the program does not end"), *next = nil;
        ApxTensor *go = more.firstObject;
        if (more && ![go isKindOfClass:ApxTensor.class]) problem = @"A loop of the program has no condition or no body", more = nil;
        if (more && go->v[0] == 0) return vars;
        if (more) next = through(o->inner[1], vars, now, &problem);
        if (next && next.count != vars.count) problem = @"A loop of the program does not make what it takes", next = nil;
        vars = next;
        if (!next) in = @{@"" : problem ?: @""};
      }
    }
    return refuse(why, in[@""] ?: @"A loop of the program was given nothing");
  }
  ApxMLHeld *s = heldBy(o, in);
  ApxTensor *v = in[@"value"];
  if (!s) return refuse(why, @"The program reads a state that is none");
  if ([o->type isEqual:@"read_state"]) return @[ s->t ];
  if (![v isKindOfClass:ApxTensor.class] || v->count != s->t->count) return refuse(why, @"A state of the program was given a value of another size");
  s->t = v;
  return @[ v ];
}
static NSArray *through(ApxBlock *b, NSArray *given, NSMutableDictionary<NSString *, id> *now, NSString **why) {
  NSString *problem;
  if (given.count != b->ins.count) return refuse(why, @"A block of the program was given another number of values than it takes");
  for (NSUInteger i = 0; i < given.count; i++) now[b->ins[i]] = given[i];
  for (ApxDone *o in b->all) {
    @autoreleasepool {
      NSMutableDictionary *in = [NSMutableDictionary dictionary];
      for (NSString *k in o->in) if (!(in[k] = resolved(o->in[k], now))) problem = [NSString stringWithFormat:@"The program has no value for %@ of an operation %@", k, o->type];
      NSArray *made = problem ? nil : step(o, in, now, &problem);
      if (!made && !problem) problem = @"The program does not run";
      if (made && made.count < o->outs.count) problem = @"A block of the program makes fewer values than it says";
      if (problem) break;
      for (NSUInteger i = 0; i < o->outs.count; i++) now[o->outs[i]] = made[i];
      [now removeObjectsForKeys:o->done];
    }
  }
  if (problem) return refuse(why, problem);
  NSMutableArray *all = [NSMutableArray array];
  for (NSString *n in b->outs) {
    id v = b->known[n] ?: now[n];
    if (!v) return refuse(why, [@"The program does not make " stringByAppendingString:n]);
    [all addObject:v];
  }
  return all;
}

ApxPB ApxMLActive(ApxPB function) {  // of its opset, else the first
  ApxPB code = {0};
  NSString *kind = ApxPBText(function, 2) ?: @"";
  for (ApxPBField f; ApxPBNext(&function, &f);) if (f.field == 3 && f.wire == 2 && (code.at == code.end || [ApxPBText(f.bytes, 1) isEqual:kind])) code = ApxPBSub(f.bytes, 2);
  return code;
}
ApxMLRun ApxMLMakeProgram(ApxPB m, MLModelDescription *d, ApxMLAbout *about, NSString **wrong) {
  ApxPB body = {0};
  NSString *function = about->function ?: @"main";
  for (ApxPBField f; ApxPBNext(&m, &f);) if (f.field == 2 && f.wire == 2 && [ApxPBText(f.bytes, 1) isEqual:function]) body = ApxPBSub(f.bytes, 2);
  if (body.at == body.end) return refuse(wrong, [NSString stringWithFormat:@"The program has no function %@", function]);
  NSArray<NSString *> *ins = named(body, 1, nil), *labels = nil;
  ApxPB code = ApxMLActive(body);
  *wrong = nil;
  ApxBlock *b = code.at == code.end ? refuse(wrong, @"The program is empty") : block(code, @{}, about->files, 0, &labels, wrong);
  if (!b) return nil;
  release(b);
  if (labels) [d _apxLabels:labels updatable:NO];
  return ^ApxMLFeatures *(ApxMLFeatures *in, NSString **why) {
    NSMutableDictionary<NSString *, id> *now = [NSMutableDictionary dictionary];
    ApxMLStates *states = (ApxMLStates *)in[kApxMLStates];
    *why = nil;
    for (MLFeatureDescription *f in d._apxInputs) {
      MLFeatureValue *v = in[f.name];
      if (!v || v.undefined) continue;
      if (!(now[f.name] = entering(f, v, YES, YES, (ApxPB){0}, why))) return nil;
    }
    for (NSString *n in d.stateDescriptionsByName)
      if (!(now[n] = states ? states->all[n] : nil) && !(now[n] = [d _apxHeld:n why:why])) return nil;  // a state that the app did not give begins with zeros
    for (NSString *n in ins) if (!now[n]) return refuse(why, [n stringByAppendingString:@" is not given to the program"]);
    NSArray *made = through(b, [now objectsForKeys:b->ins notFoundMarker:NSNull.null], now, why);
    if (!made) return nil;
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    if (labels) {
      ApxTensor *t = now[kChances];
      if (!t || t->count != (NSInteger)labels.count) return refuse(why, @"The program does not make a chance for each class");
      NSMutableData *p = [NSMutableData dataWithLength:labels.count * 8];
      for (NSInteger i = 0; i < t->count; i++) ((double *)p.mutableBytes)[i] = t->v[i];
      [out addEntriesFromDictionary:ApxMLClassified(d, labels, p.bytes)];
    }
    for (MLFeatureDescription *f in d._apxOutputs) {
      NSUInteger at = [b->outs indexOfObject:f.name];
      if (out[f.name] || at == NSNotFound) continue;
      if (![made[at] isKindOfClass:ApxTensor.class]) return refuse(why, [f.name stringByAppendingString:@" is no array"]);
      ApxTensor *t = made[at];
      if (!t->rank && f.type == MLFeatureTypeMultiArray && !(t = shaped(t, 1, (NSInteger[]){1}, why))) return nil;
      MLFeatureValue *v = leaving(f, t, YES, why);
      if (!v) return nil;
      out[f.name] = v;
    }
    return out;
  };
}

// ---- States ----
@implementation MLModelDescription (ApxStates)
- (ApxMLHeld *)_apxHeld:(NSString *)name why:(NSString **)why {
  NSArray<NSNumber *> *shape = self.stateDescriptionsByName[name].stateConstraint.bufferShape;
  NSInteger dims[kMostRank];
  if (!shape.count || shape.count > kMostRank) return refuse(why, [name stringByAppendingString:@" is a state of no known size"]);
  for (NSUInteger i = 0; i < shape.count; i++) dims[i] = shape[i].integerValue;
  ApxMLHeld *h = [ApxMLHeld new];
  return (h->t = tensor((int)shape.count, dims, why)) ? h : nil;
}
- (void)_apxCopy:(ApxMLStates *)states name:(NSString *)name array:(MLMultiArray *)a back:(BOOL)back {
  ApxMLHeld *h = states->all[name];
  if (!h || a.count != h->t->count) return;
  // What a prediction gave out may still be the state's own numbers.
  ApxTensor *t = back ? h->t = shaped(h->t, h->t->rank, h->t->dims, NULL) ?: h->t : h->t;
  ApxMLEach(a, ^(NSInteger i, void *at) {
    if (back) t->v[i] = (float)ApxMLGet(at, a.dataType);
    else ApxMLPut(at, a.dataType, t->v[i]);
  });
}
@end
