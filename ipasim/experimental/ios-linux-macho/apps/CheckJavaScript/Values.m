// JSContext and JSValue: conversions both ways, subscripts, calls, exceptions, promises, structures.
#include "Check.h"
#import <UIKit/UIKit.h>

static void conversions(void) {
  JSContext *c = [[JSContext alloc] init];
  c[@"o"] = @{@"n": @1.5, @"s": @"text", @"yes": @YES, @"list": @[@1, @"two", [NSNull null], @[@3]], @"when": [NSDate dateWithTimeIntervalSince1970:86400]};
  CHECK(gives(c, @"JSON.stringify(o)", @"{\"n\":1.5,\"s\":\"text\",\"yes\":true,\"list\":[1,\"two\",null,[3]],\"when\":\"1970-01-02T00:00:00.000Z\"}") ||
        gives(c, @"[o.n, o.s, o.yes, o.list.length, o.list[3][0], o.when.getTime()].join()", @"1.5,text,true,4,3,86400000"));
  NSDictionary *d = [[c evaluateScript:@"({a: 1, b: [true, 'x', null, undefined, {c: 2.5}], d: new Date(5000), u: undefined, f: function() {}})"] toDictionary];
  CHECK([d[@"a"] isEqual:@1] && [d[@"b"][0] isEqual:@YES] && CFGetTypeID((__bridge CFTypeRef)d[@"b"][0]) == CFBooleanGetTypeID());
  CHECK(d[@"b"][2] == [NSNull null] && [d[@"b"][4][@"c"] doubleValue] == 2.5 && [d[@"d"] isEqual:[NSDate dateWithTimeIntervalSince1970:5]]);
  CHECK(!d[@"u"] && [d[@"f"] isEqual:@{}]);
  CHECK(![c evaluateScript:@"undefined"].toObject && [c evaluateScript:@"null"].toObject == [NSNull null] && [[c evaluateScript:@"'s'"].toObject isEqual:@"s"]);
  CHECK([[JSValue valueWithObject:nil inContext:c] isUndefined] && [[JSValue valueWithObject:[NSNull null] inContext:c] isNull]);
  CHECK(![c evaluateScript:@"null"].toArray && !c.exception && ![c evaluateScript:@"5"].toArray && [c.exception.toString hasPrefix:@"TypeError"]);
  c.exception = nil;
  CHECK([[c evaluateScript:@"({length: 2, 0: 'a', 1: 'b'})"].toArray isEqual:(@[@"a", @"b"])]);
  CHECK([[c evaluateScript:@"[{a: 1}]"] toDictionary].count == 1);

  // Many keys, and what one owner has many of, in a time that grows with their number.
  double start = seconds();
  NSDictionary *many = [c evaluateScript:@"let many = {}; for (let i = 0; i < 60000; i++) many['id' + i] = i; many"].toDictionary;
  CHECK(many.count == 60000 && [many[@"id59999"] isEqual:@59999] && seconds() - start < 5);

  // What holds itself, both ways.
  NSArray *loop = [c evaluateScript:@"let l = [1]; l.push(l); l"].toArray;
  CHECK(loop.count == 2 && loop[1] == loop);
  [(NSMutableArray *)loop removeLastObject];
  NSMutableDictionary *own = [NSMutableDictionary dictionary], *me = own;
  own[@"me"] = me;
  c[@"own"] = own;
  CHECK(gives(c, @"own.me.me === own", @"true"));
  [own removeAllObjects];

  JSValue *n = [c evaluateScript:@"-1.9"];
  CHECK(n.toInt32 == -1 && n.toUInt32 == 4294967295u && n.toDouble == -1.9 && n.toBool && [n.toNumber isEqual:@(-1.9)] && [n.toString isEqual:@"-1.9"]);
  CHECK(n.toInt64 == -1 && isnan([c evaluateScript:@"'x'"].toDouble) && [[c evaluateScript:@"({})"].toString isEqual:@"[object Object]"]);
  CHECK([[c evaluateScript:@"true"].toNumber isEqual:@YES] && [c evaluateScript:@"[]"].isArray && [c evaluateScript:@"new Date"].isDate && [c evaluateScript:@"1"].isNumber);
  CHECK([[c evaluateScript:@"90"].toDate isEqual:[NSDate dateWithTimeIntervalSince1970:90]]);
  CHECK([[c evaluateScript:@"'s'"] toObjectOfClass:[NSString class]] && ![[c evaluateScript:@"'s'"] toObjectOfClass:[NSNumber class]]);
  CHECK([[JSValue valueWithNewBigIntFromInt64:INT64_MIN inContext:c].toString isEqual:@"-9223372036854775808"] && [JSValue valueWithNewBigIntFromUInt64:UINT64_MAX inContext:c].toUInt64 == UINT64_MAX);
  CHECK(![JSValue valueWithNewBigIntFromString:@"seven" inContext:c] && [JSValue valueWithNewBigIntFromString:@"7" inContext:c].isBigInt);
  c.exception = nil;
  CHECK([[JSValue valueWithInt32:2 inContext:c] compareInt64:3] == kJSRelationConditionLessThan && [[JSValue valueWithDouble:2 inContext:c] compareJSValue:[c evaluateScript:@"2n"]] == kJSRelationConditionEqual);

  CHECK([[JSValue valueWithNewRegularExpressionFromPattern:@"^a+$" flags:@"i" inContext:c] invokeMethod:@"test" withArguments:@[@"AAA"]].toBool);
  CHECK([[JSValue valueWithNewErrorFromMessage:@"broken" inContext:c].toString isEqual:@"Error: broken"] && [JSValue valueWithNewArrayInContext:c].isArray && [JSValue valueWithNewObjectInContext:c].isObject);
  JSValue *symbol = [JSValue valueWithNewSymbolFromDescription:@"tag" inContext:c];
  c[@"tag"] = symbol;
  CHECK(symbol.isSymbol && gives(c, @"tag.toString()", @"Symbol(tag)"));

  // Structures.
  c[@"r"] = [JSValue valueWithRect:CGRectMake(1, 2, 3, 4) inContext:c];
  CHECK(gives(c, @"JSON.stringify(r)", @"{\"x\":1,\"y\":2,\"width\":3,\"height\":4}") && CGRectEqualToRect([c[@"r"] toRect], CGRectMake(1, 2, 3, 4)));
  CHECK(CGPointEqualToPoint([c[@"r"] toPoint], CGPointMake(1, 2)) && CGSizeEqualToSize([c[@"r"] toSize], CGSizeMake(3, 4)) && isnan([c evaluateScript:@"({x: 1})"].toPoint.y));
  CHECK(NSEqualRanges([[JSValue valueWithRange:NSMakeRange(5, 6) inContext:c] toRange], NSMakeRange(5, 6)) && [c evaluateScript:@"1"].toRange.location == NSNotFound);
}
static void access_(void) {
  JSContext *c = [[JSContext alloc] init];
  JSValue *o = [c evaluateScript:@"var o = {a: [1, 2, {deep: 'yes'}]}; o"];
  CHECK([o[@"a"][2][@"deep"].toString isEqual:@"yes"] && o[@"none"].isUndefined && o[@"a"][7].isUndefined);
  o[@"b"] = @"new";
  o[@"a"][0] = @"zero";
  CHECK(gives(c, @"o.b + o.a[0]", @"newzero") && [o hasProperty:@"b"] && [o deleteProperty:@"b"] && ![o hasProperty:@"b"]);
  JSValue *symbol = [c evaluateScript:@"Symbol.for('s')"];
  o[symbol] = @5;
  CHECK(gives(c, @"o[Symbol.for('s')]", @"5") && [o[symbol] toInt32] == 5);
  [o defineProperty:@"fixed" descriptor:@{JSPropertyDescriptorValueKey: @1, JSPropertyDescriptorEnumerableKey: @NO, JSPropertyDescriptorWritableKey: @NO}];
  CHECK(gives(c, @"o.fixed = 3; o.fixed + ' ' + Object.keys(o)", @"1 a"));
  [o defineProperty:@"seven" descriptor:@{JSPropertyDescriptorGetKey: ^{ return 7; }}];
  CHECK(gives(c, @"o.seven", @"7"));
  c.name = @"named";
  CHECK([c.name isEqual:@"named"] && !c.inspectable);
  CHECK(c[@"nothing"].isUndefined && [c.globalObject[@"o"] isEqualToObject:o] && [o isInstanceOf:c[@"Object"]] && ![o isEqualToObject:@{}] && [[c evaluateScript:@"'1'"] isEqualWithTypeCoercionToObject:@1]);
  CHECK(![c evaluateScript:@"let lexical = 1"].isObject && gives(c, @"lexical", @"1"));

  JSValue *f = [c evaluateScript:@"(function(a, b) { return [a, b].join('+') })"];
  CHECK([[f callWithArguments:@[@1, @"x"]].toString isEqual:@"1+x"] && [[f callWithArguments:nil].toString isEqual:@"+"] && ![o callWithArguments:@[]] && ![o constructWithArguments:@[]]);
  CHECK([[c[@"Date"] constructWithArguments:@[@0]].toDate isEqual:[NSDate dateWithTimeIntervalSince1970:0]]);
  CHECK([[[c evaluateScript:@"({n: 4, m(x) { return this.n * x }})"] invokeMethod:@"m" withArguments:@[@3]] toInt32] == 12);
}
static void exceptions(void) {
  JSContext *c = [[JSContext alloc] init];
  JSValue *v = [c evaluateScript:@"\nnowhere()" withSourceURL:[NSURL URLWithString:@"app://main.js"]];
  CHECK(v.isUndefined && [c.exception.toString containsString:@"nowhere"] && c.exception[@"line"].toInt32 == 2 && [c.exception[@"sourceURL"].toString isEqual:@"app://main.js"]);
  c.exception = nil;
  __block NSString *seen;
  __block JSContext *of;
  c.exceptionHandler = ^(JSContext *context, JSValue *exception) { seen = exception.toString; of = context; };
  [c evaluateScript:@"throw 'thrown'"];
  CHECK([seen isEqual:@"thrown"] && of == c && !c.exception);
  c.exceptionHandler = nil;
  [c evaluateScript:@"throw 'swallowed'"];
  CHECK(!c.exception);
  // An exception that a block leaves in its context is thrown in the script, and that of before is there again.
  c[@"fail"] = ^{ JSContext.currentContext.exception = [JSValue valueWithNewErrorFromMessage:@"from the app" inContext:JSContext.currentContext]; };
  c[@"look"] = ^{ return (BOOL)(JSContext.currentContext.exception == nil); };
  c.exception = [JSValue valueWithObject:@"before" inContext:c];
  CHECK(gives(c, @"try { fail(); 'no' } catch (e) { e.message }", @"from the app") && gives(c, @"look()", @"true") && [c.exception.toString isEqual:@"before"]);
  // The default handler puts what nested code throws into the exception, and so on to the caller.
  JSContext *d = [[JSContext alloc] init];
  d[@"nested"] = ^{ [JSContext.currentContext evaluateScript:@"throw 'inner'"]; };
  CHECK(gives(d, @"try { nested(); 'no' } catch (e) { e }", @"inner") && !d.exception);
}
static void blocks(void) {
  JSContext *c = [[JSContext alloc] init];
  c[@"add"] = ^(double a, int b) { return a + b; };
  CHECK(gives(c, @"add(1.5, 2.9)", @"3.5") && gives(c, @"add('4', true)", @"5") && gives(c, @"isNaN(add())", @"true") && gives(c, @"add.length", @"2"));
  c[@"kinds"] = ^NSString *(NSString *s, NSNumber *n, NSArray *a, NSDictionary *d, JSValue *v, BOOL b, id any, NSDate *when) {
    return [NSString stringWithFormat:@"%@|%@|%@|%@|%d|%d|%@|%.0f", s, n, [a componentsJoinedByString:@"/"], d[@"k"], v.isObject, b, [any class] == Nil ? @"nil" : @"some", when.timeIntervalSince1970];
  };
  CHECK(gives(c, @"kinds(12, '3', [1, 2], {k: 'v'}, {}, 'x', null, new Date(9000))", @"12|3|1/2|v|1|1|some|9") && gives(c, @"kinds(1, 1, null, null, 1, 0, undefined, 0)", @"1|1|(null)|(null)|0|0|nil|0"));
  c[@"rect"] = ^(CGRect r, CGPoint p, NSRange n) { return CGRectMake(p.x, p.y, r.size.width * 2, n.length); };
  CHECK(gives(c, @"JSON.stringify(rect({x: 0, y: 0, width: 5, height: 0}, {x: 1, y: 2}, {location: 0, length: 9}))", @"{\"x\":1,\"y\":2,\"width\":10,\"height\":9}"));
  __block NSString *what;
  c[@"look"] = ^{
    what = [NSString stringWithFormat:@"%@ %d %d %d", [JSContext.currentArguments componentsJoinedByString:@","], JSContext.currentThis.isObject, JSContext.currentThis[@"k"].toInt32,
                                      [JSContext.currentCallee isEqualToObject:JSContext.currentContext[@"look"]]];
  };
  [c evaluateScript:@"({k: 5, look}).look(1, 'b')"];
  CHECK([what isEqual:@"1,b 1 5 1"] && !JSContext.currentContext && !JSContext.currentThis && !JSContext.currentArguments);
  int (^block)(void) = ^{ return 3; };
  c[@"block"] = block;
  CHECK([c[@"block"].toObject isKindOfClass:NSClassFromString(@"NSBlock")] && ((int (^)(void))c[@"block"].toObject)() == 3);
  c[@"take"] = ^(int (^b)(void)) { return b ? b() : -1; };
  CHECK(gives(c, @"take(block) + ' ' + take(null)", @"3 -1") && gives(c, @"try { take(() => 1) } catch (e) { e.name }", @"TypeError"));
  // JavaScript calls the app, which calls JavaScript, and so on.
  __weak JSContext *weak = c;
  c[@"down"] = ^(int n) { return n ? [weak[@"again"] callWithArguments:@[@(n - 1)]].toInt32 + 1 : 0; };
  CHECK(gives(c, @"function again(n) { return down(n) } again(40)", @"40") && gives(c, @"[3, 1, 2].map(x => add(x, 1)).join()", @"4,2,3"));
}
static void promises(void) {
  JSContext *c = [[JSContext alloc] init];
  __block BOOL callee, this;
  __block JSValue *resolve;
  JSValue *p = [JSValue valueWithNewPromiseInContext:c fromExecutor:^(JSValue *yes, JSValue *no) { resolve = yes; callee = JSContext.currentCallee != nil; this = JSContext.currentThis.isObject; }];
  NSMutableArray *log = [NSMutableArray array];
  c[@"log"] = ^(NSString *s) { [log addObject:s]; };
  c[@"p"] = p;
  [c evaluateScript:@"p.then(v => log('got ' + v)); log('first')"];
  [resolve callWithArguments:@[@"it"]];
  CHECK([log isEqual:(@[@"first", @"got it"])] && !callee && this);
  c[@"q"] = [JSValue valueWithNewPromiseRejectedWithReason:@"no" inContext:c];
  c[@"r"] = [JSValue valueWithNewPromiseInContext:c fromExecutor:^(JSValue *yes, JSValue *no) { c.exception = [JSValue valueWithObject:@"thrown" inContext:c]; }];
  c[@"s"] = [JSValue valueWithNewPromiseResolvedWithResult:@8 inContext:c];
  [c evaluateScript:@"q.catch(e => log(e)); r.catch(e => log(e)); (async () => log(await s))()"];
  CHECK([log containsObject:@"thrown"] && [log containsObject:@"no"] && [log containsObject:@"8"]);
  [[p invokeMethod:@"then" withArguments:@[^(NSString *v) { [log addObject:[v uppercaseString]]; }]] description];
  CHECK([log.lastObject isEqual:@"IT"]);
}
static void language(void) {
  JSContext *c = [[JSContext alloc] init];
  // Options are whatever a script puts there: they become numbers, truths and words as in any other call.
  [c evaluateScript:@"function to(options, n = 1234.5678) { try { return n.toLocaleString('en-US', options) } catch (e) { return e.name } }"
                     "function when(options) { try { return new Date(Date.UTC(2024, 1, 3, 15, 4, 5)).toLocaleString('en-US', {timeZone: 'UTC', ...options}) } catch (e) { return e.name } }"
                     "function order(options, a = 'a10', b = 'a9') { try { return a.localeCompare(b, 'en', options) } catch (e) { return e.name } }"];
  CHECK(gives(c, @"to({maximumFractionDigits: '2'})", @"1,234.57") && gives(c, @"to({maximumFractionDigits: 1.9})", @"1,234.6") && gives(c, @"to({minimumFractionDigits: null})", @"1,234.568"));
  CHECK(gives(c, @"to({maximumFractionDigits: {valueOf() { return 1 }}})", @"1,234.6") && gives(c, @"to({minimumFractionDigits: '5', useGrouping: undefined})", @"1,234.56780"));
  CHECK(gives(c, @"to({useGrouping: null})", @"1234.568") && gives(c, @"to({useGrouping: false})", @"1234.568") && gives(c, @"to({useGrouping: 'always'})", @"1,234.568"));
  CHECK(gives(c, @"[-1, 'x', {}, NaN, 1e9, Infinity].map(n => to({maximumFractionDigits: n})).join()", @"RangeError,RangeError,RangeError,RangeError,RangeError,RangeError"));
  CHECK(gives(c, @"[to({minimumFractionDigits: 3, maximumFractionDigits: 2}), to({useGrouping: 'x'}), to({style: null}), to({style: 'currency'}), to({style: 'currency', currency: 5}), to(null)].join()",
              @"RangeError,RangeError,RangeError,TypeError,RangeError,TypeError"));
  CHECK(gives(c, @"to({style: 'currency', currency: 'usd'})", @"$1,234.57") && gives(c, @"to({style: 'currency', currency: 'USD', maximumFractionDigits: 0})", @"$1,235") && gives(c, @"to(5)", @"1,234.568"));
  CHECK(gives(c, @"to({get style() { throw new Error('mine') }})", @"Error") && gives(c, @"to({maximumFractionDigits: Symbol()})", @"TypeError"));
  CHECK(gives(c, @"when({hour12: null})", @"2/3/2024, 15:04:05") && gives(c, @"when({hour: 'numeric', minute: '2-digit', hour12: 0})", @"15:04"));
  CHECK(gives(c, @"[{timeZone: null}, {timeZone: 'Nowhere/None'}, {dateStyle: null}, {timeStyle: 5}, {month: null}, {year: 'long'}].map(when).join()", @"RangeError,RangeError,RangeError,RangeError,RangeError,RangeError"));
  CHECK(gives(c, @"order({numeric: null}) < 0 && order({numeric: 'yes'}) > 0 && order({numeric: true}) > 0 && order({sensitivity: 'base'}, 'a', 'A') === 0", @"true") && gives(c, @"order({sensitivity: null}) + order(null)", @"RangeErrorTypeError"));
  CHECK(gives(c, @"try { (5).toLocaleString(null) } catch (e) { e.name }", @"TypeError") && gives(c, @"(5.5).toLocaleString([]) === (5.5).toLocaleString() && (5.5).toLocaleString(7) === (5.5).toLocaleString()", @"true"));
  CHECK(gives(c, @"(1234567.891).toLocaleString('en-US')", @"1,234,567.891") && gives(c, @"(0.256).toLocaleString('en-US', {style: 'percent'})", @"26%"));
  CHECK(gives(c, @"(5).toLocaleString('en-US', {minimumFractionDigits: 2})", @"5.00") && gives(c, @"(1234.5).toLocaleString('de-DE')", @"1.234,5"));
  CHECK(gives(c, @"new Date(Date.UTC(2024, 1, 3, 15, 4, 5)).toLocaleDateString('en-US', {timeZone: 'UTC'})", @"2/3/2024"));
  CHECK(gives(c, @"new Date(Date.UTC(2024, 1, 3)).toLocaleDateString('en-US', {timeZone: 'UTC', month: 'long', day: 'numeric', year: 'numeric'})", @"February 3, 2024"));
  CHECK(gives(c, @"new Date(Date.UTC(2024, 1, 3, 15, 4, 5)).toLocaleTimeString('en-US', {timeZone: 'UTC', hour12: false})", @"15:04:05"));
  CHECK(gives(c, @"['b', 'a', 'C'].sort((x, y) => x.localeCompare(y)).join('')", @"abC") && gives(c, @"new Date(NaN).toLocaleString()", @"Invalid Date"));
}
void check_values(void) { conversions(); access_(); exceptions(); blocks(); promises(); language(); }
