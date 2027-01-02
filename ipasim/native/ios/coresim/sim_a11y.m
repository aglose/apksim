// CoreSimulator Accessibility bridge via dynamically-loaded
// AccessibilityPlatformTranslation.framework (`AXPTranslator`) and CoreSimulator's
// `SimDevice -sendAccessibilityRequestAsync:completionQueue:completionHandler:`.
// Compiles cleanly with standard macOS SDK headers only.
#import "sim_a11y.h"
#include "sim_app.h"

#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>
#import <dispatch/dispatch.h>

#include <dlfcn.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define APKSIM_A11Y_MAX_DEPTH 48
#define APKSIM_A11Y_MAX_NODES 2000

// Minimal @protocol mirrors for private CoreSimulator & AXPTranslator classes.
@protocol ApksimSimDeviceA11yProto <NSObject>
@optional
- (NSString *)accessibilityPlatformTranslationToken;
- (void)sendAccessibilityRequestAsync:(id)request
                      completionQueue:(dispatch_queue_t)queue
                    completionHandler:(void (^)(id response))handler;
@end

@protocol ApksimAXPTranslatorProto <NSObject>
@optional
+ (id)sharedInstance;
+ (id)sharedmacOSInstance;
- (void)setBridgeDelegate:(id)delegate;
- (void)setBridgeTokenDelegate:(id)delegate;
- (void)setSupportsDelegateTokens:(BOOL)supports;
- (void)setAccessibilityEnabled:(BOOL)enabled;
- (void)enableAccessibility;
- (id)frontmostApplicationWithDisplayId:(unsigned int)displayId bridgeDelegateToken:(NSString *)token;
- (id)frontmostProcessWithbridgeDelegateToken:(NSString *)token;
- (id)frontmostProcessWithBridgeDelegateToken:(NSString *)token;
- (id)translationApplicationObjectForPid:(int)pid;
- (id)processFrontMostApp:(id)request;
- (id)processAttributeRequest:(id)request;
- (id)sendTranslatorRequest:(id)request;
- (id)macPlatformElementFromTranslation:(id)translation;
- (id)platformElementFromTranslation:(id)translation;
@end

@protocol ApksimMacPlatformElemProto <NSObject>
@optional
- (id)accessibilityAttributeValue:(NSString *)attribute;
- (NSArray *)accessibilityChildren;
- (NSString *)accessibilityRole;
- (NSString *)accessibilitySubrole;
- (NSString *)accessibilityLabel;
- (NSString *)accessibilityTitle;
- (id)accessibilityValue;
- (NSString *)accessibilityIdentifier;
- (NSString *)accessibilityHelp;
- (CGRect)accessibilityFrame;
- (BOOL)isAccessibilityEnabled;
@end

@protocol ApksimAXPRequestProto <NSObject>
@optional
+ (id)requestWithTranslation:(id)translation;
- (void)setRequestType:(unsigned long long)type;
- (void)setAttributeType:(unsigned long long)type;
- (void)setParameters:(NSDictionary *)params;
@end

@protocol ApksimAXPResponseProto <NSObject>
@optional
- (id)resultData;
- (NSArray *)translationsResponse;
- (unsigned long long)error;
@end

@protocol ApksimAXPTranslationObjProto <NSObject>
@optional
- (unsigned long long)objectID;
- (int)pid;
- (NSString *)bridgeDelegateToken;
- (void)setBridgeDelegateToken:(NSString *)token;
@end

// Bridge delegate forwarding AXPTranslator requests to SimDevice IPC.
@interface ApksimSimA11yDelegate : NSObject {
  id _simDevice;
  dispatch_queue_t _ipcQueue;
}
- (instancetype)initWithSimDevice:(id)device queue:(dispatch_queue_t)queue;
- (id)accessibilityTranslationForwardRequest:(id)request;
@end

@implementation ApksimSimA11yDelegate
- (instancetype)initWithSimDevice:(id)device queue:(dispatch_queue_t)queue {
  self = [super init];
  if (self) {
    _simDevice = device;
    _ipcQueue = queue;
  }
  return self;
}

- (id)accessibilityTranslationForwardRequest:(id)request {
  if (!_simDevice || !request) return nil;
  if (![_simDevice respondsToSelector:@selector(sendAccessibilityRequestAsync:completionQueue:completionHandler:)]) {
    return nil;
  }
  dispatch_semaphore_t sem = dispatch_semaphore_create(0);
  __block id resp = nil;
  [(id<ApksimSimDeviceA11yProto>)_simDevice sendAccessibilityRequestAsync:request
                                                          completionQueue:_ipcQueue
                                                        completionHandler:^(id response) {
                                                          resp = response;
                                                          dispatch_semaphore_signal(sem);
                                                        }];
  if (dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 3LL * NSEC_PER_SEC)) != 0) {
    return nil;
  }
  return resp;
}

// AXPTranslationTokenDelegateHelper required callbacks (macOS 12-26 / Xcode 26).
- (id (^)(id request))accessibilityTranslationDelegateBridgeCallbackWithToken:(NSString *)token {
  (void)token;
  __weak ApksimSimA11yDelegate *weakSelf = self;
  return ^id(id request) {
    ApksimSimA11yDelegate *strongSelf = weakSelf;
    return strongSelf ? [strongSelf accessibilityTranslationForwardRequest:request] : nil;
  };
}

- (id (^)(id request))accessibilityTranslationDelegateBridgeCallback {
  return [self accessibilityTranslationDelegateBridgeCallbackWithToken:nil];
}

- (CGRect)accessibilityTranslationConvertPlatformFrameToSystem:(CGRect)rect withToken:(NSString *)token {
  (void)token;
  return rect;
}

// Legacy selector variants invoked by older AXPTranslator versions.
- (id)accessibilityTranslationBridge:(id)translator request:(id)request {
  (void)translator;
  return [self accessibilityTranslationForwardRequest:request];
}

- (id)accessibilityTranslationBridge:(id)translator request:(id)request token:(NSString *)token {
  (void)translator;
  (void)token;
  return [self accessibilityTranslationForwardRequest:request];
}

- (id)accessibilityTranslationRootParentWithToken:(NSString *)token {
  (void)token;
  return nil;
}

- (CGRect)accessibilityTranslationConvertPlatformFrame:(CGRect)rect toContextId:(unsigned int)ctxId {
  (void)ctxId;
  return rect;
}
@end

// Normalized accessibility node for formatting `nodes`, `viewtree`, and `tap-text`.
@interface ApksimA11yNodeObj : NSObject
@property(nonatomic) int depth;
@property(nonatomic) int nodeIndex;
@property(nonatomic) int left;
@property(nonatomic) int top;
@property(nonatomic) int right;
@property(nonatomic) int bottom;
@property(nonatomic, copy) NSString *role;
@property(nonatomic, copy) NSString *text;
@property(nonatomic, copy) NSString *desc;
@property(nonatomic, copy) NSString *hint;
@property(nonatomic, copy) NSString *resId;
@property(nonatomic) BOOL clickable;
@property(nonatomic) BOOL editable;
@property(nonatomic) BOOL password;
@property(nonatomic) BOOL scrollable;
@property(nonatomic) BOOL enabled;
@property(nonatomic) BOOL visible;
@end

@implementation ApksimA11yNodeObj
@end

struct ApksimSimA11y {
  ApksimSimPool *pool;
  ApksimSimCapture *capture;
  void *axp_dl;
  CFTypeRef translator_cf;
  CFTypeRef delegate_cf;
  CFTypeRef ipc_queue_cf;
  bool available;
};

ApksimSimA11y *sim_a11y_create(ApksimSimPool *pool, ApksimSimCapture *capture) {
  if (!pool) return NULL;
  ApksimSimA11y *a = (ApksimSimA11y *)calloc(1, sizeof(ApksimSimA11y));
  if (!a) return NULL;
  a->pool = pool;
  a->capture = capture;

  dispatch_queue_t q = dispatch_queue_create("dev.apksim.coresim.a11y", DISPATCH_QUEUE_SERIAL);
  a->ipc_queue_cf = CFBridgingRetain(q);

  @autoreleasepool {
    const char *paths[] = {
        "/System/Library/PrivateFrameworks/AccessibilityPlatformTranslation.framework/AccessibilityPlatformTranslation",
        NULL};
    for (int i = 0; paths[i]; i++) {
      a->axp_dl = dlopen(paths[i], RTLD_LAZY | RTLD_GLOBAL);
      if (a->axp_dl) break;
    }

    void *dev_ptr = sim_pool_sim_device(pool);
    Class trans_cls = NSClassFromString(@"AXPTranslator");
    if (dev_ptr && trans_cls && [trans_cls respondsToSelector:@selector(sharedInstance)]) {
      id dev = (__bridge id)dev_ptr;
      if ([dev respondsToSelector:@selector(sendAccessibilityRequestAsync:completionQueue:completionHandler:)]) {
        id trans = [trans_cls respondsToSelector:@selector(sharedmacOSInstance)]
                       ? [(id<ApksimAXPTranslatorProto>)trans_cls sharedmacOSInstance]
                       : [(id<ApksimAXPTranslatorProto>)trans_cls sharedInstance];
        if (trans) {
          ApksimSimA11yDelegate *del = [[ApksimSimA11yDelegate alloc] initWithSimDevice:dev queue:q];
          if ([trans respondsToSelector:@selector(setSupportsDelegateTokens:)]) {
            [(id<ApksimAXPTranslatorProto>)trans setSupportsDelegateTokens:YES];
          }
          if ([trans respondsToSelector:@selector(setBridgeTokenDelegate:)]) {
            [(id<ApksimAXPTranslatorProto>)trans setBridgeTokenDelegate:del];
          }
          if ([trans respondsToSelector:@selector(setBridgeDelegate:)]) {
            [(id<ApksimAXPTranslatorProto>)trans setBridgeDelegate:del];
          }
          if ([trans respondsToSelector:@selector(setAccessibilityEnabled:)]) {
            [(id<ApksimAXPTranslatorProto>)trans setAccessibilityEnabled:YES];
          }
          if ([trans respondsToSelector:@selector(enableAccessibility)]) {
            [(id<ApksimAXPTranslatorProto>)trans enableAccessibility];
          }
          a->translator_cf = CFBridgingRetain(trans);
          a->delegate_cf = CFBridgingRetain(del);
          a->available = true;
        }
      }
    }
  }
  return a;
}

bool sim_a11y_available(const ApksimSimA11y *a11y) {
  return a11y && a11y->available;
}

static NSString *safe_str(id v) {
  if ([v isKindOfClass:[NSString class]]) return (NSString *)v;
  if ([v isKindOfClass:[NSNumber class]]) return [(NSNumber *)v stringValue];
  return @"";
}

// Queries one attribute dictionary (or children) from an AXPTranslationObject using
// AXPTranslatorRequest -> SimDevice IPC.
static id query_axp_attr(ApksimSimA11y *a, id translation_obj, unsigned long long attr_type) {
  Class req_cls = NSClassFromString(@"AXPTranslatorRequest");
  if (!req_cls || ![req_cls respondsToSelector:@selector(requestWithTranslation:)]) return nil;
  id req = [(id<ApksimAXPRequestProto>)req_cls requestWithTranslation:translation_obj];
  if (!req) return nil;
  if ([req respondsToSelector:@selector(setRequestType:)]) {
    [(id<ApksimAXPRequestProto>)req setRequestType:1 /* AXPRequestTypeAttribute */];
  }
  if ([req respondsToSelector:@selector(setAttributeType:)]) {
    [(id<ApksimAXPRequestProto>)req setAttributeType:attr_type];
  }
  ApksimSimA11yDelegate *del = (__bridge ApksimSimA11yDelegate *)a->delegate_cf;
  id resp = [del accessibilityTranslationForwardRequest:req];
  if (!resp) return nil;
  if ([resp respondsToSelector:@selector(translationsResponse)]) {
    NSArray *arr = [(id<ApksimAXPResponseProto>)resp translationsResponse];
    if ([arr isKindOfClass:[NSArray class]] && arr.count > 0) return arr;
  }
  if ([resp respondsToSelector:@selector(resultData)]) {
    return [(id<ApksimAXPResponseProto>)resp resultData];
  }
  return nil;
}

static void parse_dict_node(NSDictionary *dict,
                            int depth,
                            double scale,
                            NSMutableArray<ApksimA11yNodeObj *> *out_nodes) {
  if (![dict isKindOfClass:[NSDictionary class]] || depth > APKSIM_A11Y_MAX_DEPTH ||
      out_nodes.count >= APKSIM_A11Y_MAX_NODES) {
    return;
  }

  ApksimA11yNodeObj *n = [[ApksimA11yNodeObj alloc] init];
  n.depth = depth;
  n.nodeIndex = (int)out_nodes.count + 1;
  n.role = safe_str(dict[@"AXRole"] ?: dict[@"role"] ?: dict[@"type"]);
  if (n.role.length == 0) n.role = @"Element";
  n.text = safe_str(dict[@"AXLabel"] ?: dict[@"AXTitle"] ?: dict[@"title"] ?: dict[@"label"]);
  n.desc = safe_str(dict[@"AXValue"] ?: dict[@"AXDescription"] ?: dict[@"value"]);
  if ([n.desc isEqualToString:n.text]) n.desc = @"";
  n.hint = safe_str(dict[@"AXHelp"] ?: dict[@"help"]);
  n.resId = safe_str(dict[@"AXUniqueId"] ?: dict[@"AXIdentifier"] ?: dict[@"identifier"]);

  CGRect frame = CGRectZero;
  id frame_val = dict[@"AXFrame"] ?: dict[@"frame"];
  if ([frame_val isKindOfClass:[NSValue class]]) {
    NSRect nr = [(NSValue *)frame_val rectValue];
    frame = NSRectToCGRect(nr);
  } else if ([frame_val isKindOfClass:[NSDictionary class]]) {
    NSDictionary *fd = (NSDictionary *)frame_val;
    frame.origin.x = [fd[@"x"] doubleValue];
    frame.origin.y = [fd[@"y"] doubleValue];
    frame.size.width = [fd[@"width"] doubleValue];
    frame.size.height = [fd[@"height"] doubleValue];
  }

  n.left = (int)llround(frame.origin.x * scale);
  n.top = (int)llround(frame.origin.y * scale);
  n.right = (int)llround((frame.origin.x + frame.size.width) * scale);
  n.bottom = (int)llround((frame.origin.y + frame.size.height) * scale);

  NSString *role_low = [n.role lowercaseString];
  n.clickable = [role_low containsString:@"button"] || [role_low containsString:@"link"] ||
                [role_low containsString:@"cell"] || [role_low containsString:@"tab"] ||
                [role_low containsString:@"switch"] || [role_low containsString:@"checkbox"];
  n.editable = [role_low containsString:@"textfield"] || [role_low containsString:@"textview"] ||
               [role_low containsString:@"searchfield"] || [role_low containsString:@"textarea"];
  n.password = [role_low containsString:@"secure"];
  n.scrollable = [role_low containsString:@"scroll"] || [role_low containsString:@"table"] ||
                 [role_low containsString:@"collection"];
  NSNumber *en = dict[@"AXEnabled"] ?: dict[@"enabled"];
  n.enabled = en ? [en boolValue] : YES;
  n.visible = (n.right > n.left && n.bottom > n.top);

  [out_nodes addObject:n];

  NSArray *children = dict[@"AXChildren"] ?: dict[@"children"];
  if ([children isKindOfClass:[NSArray class]]) {
    for (id ch in children) {
      if ([ch isKindOfClass:[NSDictionary class]]) {
        parse_dict_node((NSDictionary *)ch, depth + 1, scale, out_nodes);
      }
    }
  }
}

static void walk_axp_object(ApksimSimA11y *a,
                            id obj,
                            int depth,
                            double scale,
                            NSMutableSet<NSNumber *> *visited,
                            NSMutableArray<ApksimA11yNodeObj *> *out_nodes) {
  if (!obj || depth > APKSIM_A11Y_MAX_DEPTH || out_nodes.count >= APKSIM_A11Y_MAX_NODES) return;

  if ([obj isKindOfClass:[NSDictionary class]]) {
    parse_dict_node((NSDictionary *)obj, depth, scale, out_nodes);
    return;
  }

  if ([obj respondsToSelector:@selector(objectID)]) {
    unsigned long long oid = [(id<ApksimAXPTranslationObjProto>)obj objectID];
    NSNumber *key = @(oid);
    if (oid != 0 && [visited containsObject:key]) return;
    if (oid != 0) [visited addObject:key];
  }

  // Request standard iOS accessibility snapshot / attributes from the object.
  // Attribute type 20 = AXFrame/properties dictionary in AXPTranslator (version-dependent).
  id snap = query_axp_attr(a, obj, 40 /* AXPAttributeTypeSnapshot / element tree */);
  if ([snap isKindOfClass:[NSDictionary class]]) {
    parse_dict_node((NSDictionary *)snap, depth, scale, out_nodes);
    return;
  }
  if ([snap isKindOfClass:[NSArray class]]) {
    for (id item in (NSArray *)snap) {
      walk_axp_object(a, item, depth + 1, scale, visited, out_nodes);
    }
  }
}

static id mac_elem_attr(id<ApksimMacPlatformElemProto> e, NSString *attr) {
  if ([e respondsToSelector:@selector(accessibilityAttributeValue:)]) {
    return [e accessibilityAttributeValue:attr];
  }
  return nil;
}

static void walk_mac_platform_elem(id elem,
                                   int depth,
                                   double scale,
                                   NSMutableSet<NSValue *> *visited,
                                   NSMutableArray<ApksimA11yNodeObj *> *out_nodes) {
  if (!elem || depth > APKSIM_A11Y_MAX_DEPTH || out_nodes.count >= APKSIM_A11Y_MAX_NODES) return;

  NSValue *ptrKey = [NSValue valueWithPointer:(__bridge const void *)elem];
  if ([visited containsObject:ptrKey]) return;
  [visited addObject:ptrKey];

  id<ApksimMacPlatformElemProto> e = (id<ApksimMacPlatformElemProto>)elem;
  NSString *role = [e respondsToSelector:@selector(accessibilityRole)] ? safe_str([e accessibilityRole]) : @"";
  if (role.length == 0) role = safe_str(mac_elem_attr(e, @"AXRole"));

  NSString *label = [e respondsToSelector:@selector(accessibilityLabel)] ? safe_str([e accessibilityLabel]) : @"";
  if (label.length == 0) label = safe_str(mac_elem_attr(e, @"AXLabel"));
  if (label.length == 0) label = safe_str(mac_elem_attr(e, @"AXDescription"));

  NSString *title = safe_str(mac_elem_attr(e, @"AXTitle"));
  if (title.length == 0 && [e respondsToSelector:@selector(accessibilityTitle)]) {
    title = safe_str([e accessibilityTitle]);
  }

  NSString *val = safe_str(mac_elem_attr(e, @"AXValue"));
  if (val.length == 0 && [e respondsToSelector:@selector(accessibilityValue)]) {
    val = safe_str([e accessibilityValue]);
  }

  NSString *ident = safe_str(mac_elem_attr(e, @"AXIdentifier"));
  if (ident.length == 0) ident = safe_str(mac_elem_attr(e, @"AXUniqueId"));
  if (ident.length == 0 && [e respondsToSelector:@selector(accessibilityIdentifier)]) {
    ident = safe_str([e accessibilityIdentifier]);
  }

  NSString *help = safe_str(mac_elem_attr(e, @"AXHelp"));
  if (help.length == 0 && [e respondsToSelector:@selector(accessibilityHelp)]) {
    help = safe_str([e accessibilityHelp]);
  }

  CGRect frame = [e respondsToSelector:@selector(accessibilityFrame)] ? [e accessibilityFrame] : CGRectZero;
  if (CGRectIsEmpty(frame)) {
    id fv = mac_elem_attr(e, @"AXFrame");
    if ([fv isKindOfClass:[NSValue class]]) {
      frame = NSRectToCGRect([(NSValue *)fv rectValue]);
    }
  }

  id enObj = mac_elem_attr(e, @"AXEnabled");
  BOOL enabled = [enObj isKindOfClass:[NSNumber class]]
                     ? [(NSNumber *)enObj boolValue]
                     : ([e respondsToSelector:@selector(isAccessibilityEnabled)] ? [e isAccessibilityEnabled] : YES);

  NSString *text = label.length > 0 ? label : title;
  NSString *desc = val;
  if ([desc isEqualToString:text]) desc = @"";

  ApksimA11yNodeObj *n = [[ApksimA11yNodeObj alloc] init];
  n.depth = depth;
  n.nodeIndex = (int)out_nodes.count + 1;
  n.role = role.length > 0 ? role : @"Element";
  n.text = text;
  n.desc = desc;
  n.hint = help;
  n.resId = ident;
  n.left = (int)llround(frame.origin.x * scale);
  n.top = (int)llround(frame.origin.y * scale);
  n.right = (int)llround((frame.origin.x + frame.size.width) * scale);
  n.bottom = (int)llround((frame.origin.y + frame.size.height) * scale);

  NSString *role_low = [n.role lowercaseString];
  n.clickable = [role_low containsString:@"button"] || [role_low containsString:@"link"] ||
                [role_low containsString:@"cell"] || [role_low containsString:@"tab"] ||
                [role_low containsString:@"switch"] || [role_low containsString:@"checkbox"];
  n.editable = [role_low containsString:@"textfield"] || [role_low containsString:@"textview"] ||
               [role_low containsString:@"searchfield"] || [role_low containsString:@"textarea"];
  n.password = [role_low containsString:@"secure"];
  n.scrollable = [role_low containsString:@"scroll"] || [role_low containsString:@"table"] ||
                 [role_low containsString:@"collection"];
  n.enabled = enabled;
  n.visible = (n.right > n.left && n.bottom > n.top);
  [out_nodes addObject:n];

  // AXPMacPlatformElement overrides -accessibilityAttributeValue:@"AXChildren" (not -accessibilityChildren).
  id rawChildren = mac_elem_attr(e, @"AXChildren");
  NSArray *children = [rawChildren isKindOfClass:[NSArray class]] ? (NSArray *)rawChildren : nil;
  if ((!children || children.count == 0) && [e respondsToSelector:@selector(accessibilityChildren)]) {
    id propChildren = [e accessibilityChildren];
    if ([propChildren isKindOfClass:[NSArray class]]) children = (NSArray *)propChildren;
  }
  for (id ch in children) {
    walk_mac_platform_elem(ch, depth + 1, scale, visited, out_nodes);
  }
}

static NSArray<ApksimA11yNodeObj *> *collect_nodes(ApksimSimA11y *a) {
  NSMutableArray<ApksimA11yNodeObj *> *nodes = [NSMutableArray array];
  if (!a || !a->available || !a->translator_cf) return nodes;

  @autoreleasepool {
    double scale = sim_capture_scale(a->capture);
    if (scale < 1.0) scale = 1.0;

    id<ApksimAXPTranslatorProto> trans = (__bridge id<ApksimAXPTranslatorProto>)a->translator_cf;
    NSString *token = nil;
    void *dev_ptr = sim_pool_sim_device(a->pool);
    if (dev_ptr) {
      id<ApksimSimDeviceA11yProto> dev = (__bridge id<ApksimSimDeviceA11yProto>)dev_ptr;
      if ([dev respondsToSelector:@selector(accessibilityPlatformTranslationToken)]) {
        id t = [dev accessibilityPlatformTranslationToken];
        if ([t isKindOfClass:[NSString class]] && [(NSString *)t length] > 0) {
          token = (NSString *)t;
        }
      }
    }
    if (!token) {
      token = [NSString stringWithUTF8String:sim_pool_udid(a->pool)];
    }

    id root = nil;
    if ([trans respondsToSelector:@selector(frontmostApplicationWithDisplayId:bridgeDelegateToken:)]) {
      root = [trans frontmostApplicationWithDisplayId:0 bridgeDelegateToken:token];
    }
    if (!root && [trans respondsToSelector:@selector(frontmostProcessWithbridgeDelegateToken:)]) {
      root = [trans frontmostProcessWithbridgeDelegateToken:token];
    }
    if (!root && [trans respondsToSelector:@selector(frontmostProcessWithBridgeDelegateToken:)]) {
      root = [trans frontmostProcessWithBridgeDelegateToken:token];
    }
    if (!root) {
      pid_t appPid = sim_pool_app_pid(a->pool);
      if (appPid > 0 && [trans respondsToSelector:@selector(translationApplicationObjectForPid:)]) {
        root = [trans translationApplicationObjectForPid:(int)appPid];
        if (root && [root respondsToSelector:@selector(setBridgeDelegateToken:)]) {
          [(id<ApksimAXPTranslationObjProto>)root setBridgeDelegateToken:token];
        }
      }
    }
    if (root) {
      // Primary path (macOS 12-26): convert AXPTranslationObject to AXPMacPlatformElement
      // and walk NSAccessibility attributes/children via accessibilityAttributeValue:.
      id macElem = nil;
      if ([trans respondsToSelector:@selector(macPlatformElementFromTranslation:)]) {
        macElem = [trans macPlatformElementFromTranslation:root];
      }
      if (!macElem && [trans respondsToSelector:@selector(platformElementFromTranslation:)]) {
        macElem = [trans platformElementFromTranslation:root];
      }
      if (macElem) {
        NSMutableSet<NSValue *> *seenPtrs = [NSMutableSet set];
        walk_mac_platform_elem(macElem, 0, scale, seenPtrs, nodes);
      }
      // Fallback: raw AXPTranslatorRequest attribute traversal.
      if (nodes.count == 0) {
        NSMutableSet<NSNumber *> *visited = [NSMutableSet set];
        walk_axp_object(a, root, 0, scale, visited, nodes);
      }
    }
  }
  return nodes;
}

static NSString *quote_node_val(NSString *s) {
  if (!s || s.length == 0) return @"";
  NSMutableString *m = [s mutableCopy];
  [m replaceOccurrencesOfString:@"\\" withString:@"\\\\" options:0 range:NSMakeRange(0, m.length)];
  [m replaceOccurrencesOfString:@"\"" withString:@"\\\"" options:0 range:NSMakeRange(0, m.length)];
  [m replaceOccurrencesOfString:@"\n" withString:@"\\n" options:0 range:NSMakeRange(0, m.length)];
  [m replaceOccurrencesOfString:@"\r" withString:@"\\r" options:0 range:NSMakeRange(0, m.length)];
  return m;
}

static NSString *flat_tree_val(NSString *s) {
  if (!s || s.length == 0) return @"";
  NSMutableString *m = [s mutableCopy];
  [m replaceOccurrencesOfString:@"\t" withString:@" " options:0 range:NSMakeRange(0, m.length)];
  [m replaceOccurrencesOfString:@"\n" withString:@" " options:0 range:NSMakeRange(0, m.length)];
  [m replaceOccurrencesOfString:@"\r" withString:@" " options:0 range:NSMakeRange(0, m.length)];
  [m replaceOccurrencesOfString:@"\x1e" withString:@" " options:0 range:NSMakeRange(0, m.length)];
  return m;
}

// What to say when the shim is there and silent. The bridge can still speak for another app in front, but without
// Simulator.app it has only an application of no size for ours: passed on, that reads as an app with an empty screen.
static NSArray<ApksimA11yNodeObj *> *bridge_nodes(ApksimSimA11y *a11y, bool silent, char **error) {
  NSArray<ApksimA11yNodeObj *> *nodes = collect_nodes(a11y);
  if (!silent) return nodes;
  for (ApksimA11yNodeObj *n in nodes) {
    if (n.right > n.left && n.bottom > n.top) return nodes;
  }
  *error = strdup(SIM_A11Y_SILENT);
  return nodes;
}

char *sim_a11y_nodes(ApksimSimA11y *a11y, bool tree_mode, bool include_all, bool include_ids) {
  bool silent = false;
  if (a11y && a11y->pool) {
    char q[128];
    snprintf(q, sizeof(q), "nodes%s%s%s",
             tree_mode ? " tree" : "",
             include_all ? " all" : "",
             include_ids ? " ids" : "");
    char *shim_out = sim_app_ask(a11y->pool, q, &silent);
    if (shim_out) return shim_out;
  }
  (void)include_all;
  @autoreleasepool {
    char *error = NULL;
    NSArray<ApksimA11yNodeObj *> *nodes = bridge_nodes(a11y, silent, &error);
    if (error) return error;
    NSMutableString *out = [NSMutableString string];

    if (tree_mode) {
      for (ApksimA11yNodeObj *n in nodes) {
        NSMutableString *flags = [NSMutableString string];
        if (n.clickable) [flags appendString:@"c"];
        if (n.editable) [flags appendString:@"e"];
        if (n.scrollable) [flags appendString:@"s"];
        if (n.password) [flags appendString:@"p"];
        if (!n.enabled) [flags appendString:@"d"];
        if (n.visible) [flags appendString:@"v"];
        [out appendFormat:@"%d\t%@\t%@\t%@\t%d,%d,%d,%d\t%@\t%@\t%@",
                          n.depth, flat_tree_val(n.role), flat_tree_val(n.resId), flags,
                          n.left, n.top, n.right, n.bottom,
                          n.password ? @"" : flat_tree_val(n.text),
                          flat_tree_val(n.desc),
                          flat_tree_val(n.hint)];
        if (include_ids) {
          [out appendFormat:@"\tn%d", n.nodeIndex];
        }
        [out appendString:@"\x1e"];
      }
    } else {
      for (ApksimA11yNodeObj *n in nodes) {
        BOOL useful = (n.text.length > 0 || n.hint.length > 0 || n.desc.length > 0 ||
                       n.editable || n.clickable || n.resId.length > 0);
        if (!useful) continue;
        [out appendFormat:@"[%d,%d,%d,%d] ", n.left, n.top, n.right, n.bottom];
        if (n.editable) [out appendString:(n.password ? @"password-field " : @"field ")];
        if (n.clickable) [out appendString:@"clickable "];
        if (!n.visible) [out appendString:@"offscreen "];
        if (n.text.length > 0) {
          [out appendFormat:@"text=\"%@\" ", n.password ? @"•••" : quote_node_val(n.text)];
        }
        if (n.hint.length > 0) [out appendFormat:@"hint=\"%@\" ", quote_node_val(n.hint)];
        if (n.desc.length > 0) [out appendFormat:@"desc=\"%@\" ", quote_node_val(n.desc)];
        if (n.resId.length > 0) [out appendFormat:@"id=\"%@\" ", quote_node_val(n.resId)];
        [out appendFormat:@"role=\"%@\" ", quote_node_val(n.role)];
        NSMutableArray<NSString *> *acts = [NSMutableArray array];
        if (n.clickable) [acts addObject:@"click"];
        if (n.editable) [acts addObject:@"set-text"];
        if (n.scrollable) [acts addObject:@"scroll"];
        if (acts.count > 0) {
          [out appendFormat:@"actions=\"%@\" ", [acts componentsJoinedByString:@","]];
        }
        [out appendString:@"; "];
      }
    }

    return strdup([out UTF8String]);
  }
}

char *sim_a11y_viewtree(ApksimSimA11y *a11y) {
  bool silent = false;
  if (a11y && a11y->pool) {
    char *shim_out = sim_app_ask(a11y->pool, "viewtree", &silent);
    if (shim_out) return shim_out;
  }
  @autoreleasepool {
    if (!silent && (!a11y || !a11y->available)) {
      return strdup("(accessibility bridge unavailable)\n");
    }
    char *error = NULL;
    NSArray<ApksimA11yNodeObj *> *nodes = bridge_nodes(a11y, silent, &error);
    if (error) return error;
    int w = sim_capture_width(a11y->capture);
    int h = sim_capture_height(a11y->capture);
    NSMutableString *out = [NSMutableString string];
    [out appendFormat:@"window 0: SimulatorWindow@0,0 %dx%d focused\n", w, h];
    for (ApksimA11yNodeObj *n in nodes) {
      int indent = n.depth + 1;
      for (int i = 0; i < indent; i++) [out appendString:@"  "];
      [out appendString:n.role];
      if (n.resId.length > 0) [out appendFormat:@" #%@", n.resId];
      [out appendFormat:@" @%d,%d %dx%d", n.left, n.top,
                        n.right > n.left ? (n.right - n.left) : 0,
                        n.bottom > n.top ? (n.bottom - n.top) : 0];
      if (n.clickable) [out appendString:@" click"];
      if (!n.enabled) [out appendString:@" disabled"];
      if (n.text.length > 0) [out appendFormat:@" \"%@\"", quote_node_val(n.text)];
      [out appendString:@"\n"];
    }
    [out appendFormat:@"  (%lu %s)\n", (unsigned long)nodes.count,
                      nodes.count == 1 ? "view" : "views"];
    return strdup([out UTF8String]);
  }
}

bool sim_a11y_find_text(ApksimSimA11y *a11y, const char *text, int *out_x, int *out_y) {
  if (!a11y || !text || !text[0] || !out_x || !out_y) return false;
  @autoreleasepool {
    NSString *want = [[[NSString stringWithUTF8String:text]
        stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]
        lowercaseString];
    if (want.length == 0) return false;

    NSArray<ApksimA11yNodeObj *> *nodes = collect_nodes(a11y);
    ApksimA11yNodeObj *partial = nil;
    for (ApksimA11yNodeObj *n in nodes) {
      if (n.right <= n.left || n.bottom <= n.top) continue;
      NSString *t = [[n.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
      NSString *d = [[n.desc stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
      if ([t isEqualToString:want] || [d isEqualToString:want]) {
        *out_x = (n.left + n.right) / 2;
        *out_y = (n.top + n.bottom) / 2;
        return true;
      }
      if (!partial && ([t containsString:want] || [d containsString:want])) {
        partial = n;
      }
    }
    if (partial) {
      *out_x = (partial.left + partial.right) / 2;
      *out_y = (partial.top + partial.bottom) / 2;
      return true;
    }
    return false;
  }
}

int sim_a11y_tap_text(ApksimSimA11y *a11y, const char *text, int *out_x, int *out_y) {
  if (!a11y || !text || !text[0] || !out_x || !out_y) return 0;
  if (a11y->pool) {
    size_t len = strlen(text);
    char *cmd = (char *)malloc(len + 16);
    if (cmd) {
      snprintf(cmd, len + 16, "tap-text %s", text);
      bool silent = false;
      char *resp = sim_app_ask(a11y->pool, cmd, &silent);
      free(cmd);
      if (silent) return -1;
      if (resp) {
        int x = 0, y = 0;
        if (sscanf(resp, "activated %d,%d", &x, &y) == 2) {
          *out_x = x;
          *out_y = y;
          free(resp);
          return 2;
        }
        if (sscanf(resp, "hidtap %d,%d", &x, &y) == 2 || sscanf(resp, "tapped %d,%d", &x, &y) == 2) {
          *out_x = x;
          *out_y = y;
          free(resp);
          return 1;
        }
        free(resp);
      }
    }
  }
  return sim_a11y_find_text(a11y, text, out_x, out_y) ? 1 : 0;
}

int sim_a11y_tap_id(ApksimSimA11y *a11y, const char *res_id, int *out_x, int *out_y) {
  if (!a11y || !res_id || !res_id[0] || !out_x || !out_y) return 0;
  if (a11y->pool) {
    size_t len = strlen(res_id);
    char *cmd = (char *)malloc(len + 16);
    if (cmd) {
      snprintf(cmd, len + 16, "tap-id %s", res_id);
      bool silent = false;
      char *resp = sim_app_ask(a11y->pool, cmd, &silent);
      free(cmd);
      if (silent) return -1;
      if (resp) {
        int x = 0, y = 0;
        if (sscanf(resp, "activated %d,%d", &x, &y) == 2) {
          *out_x = x;
          *out_y = y;
          free(resp);
          return 2;
        }
        if (sscanf(resp, "hidtap %d,%d", &x, &y) == 2 || sscanf(resp, "tapped %d,%d", &x, &y) == 2) {
          *out_x = x;
          *out_y = y;
          free(resp);
          return 1;
        }
        free(resp);
      }
    }
  }
  @autoreleasepool {
    NSString *want = [[NSString stringWithUTF8String:res_id]
        stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (want.length == 0) return 0;
    for (ApksimA11yNodeObj *n in collect_nodes(a11y)) {
      if (n.right <= n.left || n.bottom <= n.top) continue;
      if ([n.resId isEqualToString:want]) {
        *out_x = (n.left + n.right) / 2;
        *out_y = (n.top + n.bottom) / 2;
        return 1;
      }
    }
  }
  return 0;
}

void sim_a11y_destroy(ApksimSimA11y *a11y) {
  if (!a11y) return;
  if (a11y->translator_cf) {
    @autoreleasepool {
      id<ApksimAXPTranslatorProto> trans = (__bridge id<ApksimAXPTranslatorProto>)a11y->translator_cf;
      if ([trans respondsToSelector:@selector(setBridgeTokenDelegate:)]) {
        [trans setBridgeTokenDelegate:nil];
      }
      if ([trans respondsToSelector:@selector(setBridgeDelegate:)]) {
        [trans setBridgeDelegate:nil];
      }
    }
    CFRelease(a11y->translator_cf);
  }
  if (a11y->delegate_cf) CFRelease(a11y->delegate_cf);
  if (a11y->ipc_queue_cf) CFRelease(a11y->ipc_queue_cf);
  if (a11y->axp_dl) dlclose(a11y->axp_dl);
  free(a11y);
}
