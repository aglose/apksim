#import "canvas.h"

// The first window owns the menu. Each other window registers a private return port with that instance.
// Mach port death removes a row, or elects another menu owner. No daemon, polling, frame copies or control socket.
// All state lives on the main run loop, including changes queued by a port invalidation on another thread.
static NSString *const service = @"dev.apksim.canvas.1";
enum { Join = 1, Show, Hide, JoinWaiting };
static CFMessagePortRef server, inbox, host;
static NSString *identity, *caption;
static void (^present)(BOOL);
static NSStatusItem *status;
static BOOL waiting;
static NSMutableSet<NSString *> *pending;
static NSMutableDictionary<NSString *, NSString *> *labels;
static NSMutableDictionary<NSString *, id> *peers;  // retained CFMessagePortRefs

static void connectMenu(void);

static void refresh(void) {
  status.button.title = [NSString stringWithFormat:@" %lu", (unsigned long)labels.count];
  status.button.image = [NSImage imageWithSystemSymbolName:pending.count ? @"exclamationmark.circle" : @"rectangle.stack"
                                 accessibilityDescription:@"apksim"];
  status.button.toolTip = pending.count ? @"apksim — Waiting for input" : @"apksim — Running instances";
}

static void updateRow(NSString *key, NSString *label, BOOL needsInput) {
  labels[key] = label;
  if (needsInput) [pending addObject:key];
  else [pending removeObject:key];
  refresh();
}

static void disconnected(CFMessagePortRef port, void *unused) {
  CFRetain(port);
  CFRunLoopPerformBlock(CFRunLoopGetMain(), kCFRunLoopCommonModes, ^{
    if (host == port) {
      CFRelease(host);
      host = NULL;
      connectMenu();
    } else {
      for (NSString *key in peers.allKeys) {
        if (peers[key] != (__bridge id)port) continue;
        [peers removeObjectForKey:key];
        [labels removeObjectForKey:key];
        [pending removeObject:key];
        refresh();
      }
    }
    CFRelease(port);
  });
  CFRunLoopWakeUp(CFRunLoopGetMain());
}

static CFMessagePortRef remote(NSString *name) {
  CFMessagePortRef p = CFMessagePortCreateRemote(NULL, (__bridge CFStringRef)name);
  if (p) CFMessagePortSetInvalidationCallBack(p, disconnected);
  return p;
}

static CFDataRef receive(CFMessagePortRef port, SInt32 op, CFDataRef data, void *unused) {
  if (port == inbox) {
    if (op == Show || op == Hide) present(op == Show);
  } else if ((op == Join || op == JoinWaiting) && data && CFDataGetLength(data) <= 4096) {
    NSString *line = [[NSString alloc] initWithData:(__bridge NSData *)data encoding:NSUTF8StringEncoding];
    if (line.length <= 37 || [line characterAtIndex:36] != '\n') return NULL;
    NSString *key = [line substringToIndex:36];
    if (![[NSUUID alloc] initWithUUIDString:key] || [key isEqual:identity]) return NULL;
    id peer = peers[key] ?: CFBridgingRelease(remote([service stringByAppendingPathExtension:key]));
    if (peer) {
      peers[key] = peer;
      updateRow(key, [line substringFromIndex:37], op == JoinWaiting);
    }
  }
  return NULL;
}

static CFMessagePortRef listenOn(NSString *name) {
  CFMessagePortRef port = CFMessagePortCreateLocal(NULL, (__bridge CFStringRef)name, receive, NULL, NULL);
  if (port) {
    CFRunLoopSourceRef source = CFMessagePortCreateRunLoopSource(NULL, port, 0);
    CFRunLoopAddSource(CFRunLoopGetMain(), source, kCFRunLoopCommonModes);
    CFRelease(source);
  }
  return port;
}

@interface CanvasMenu : NSObject <NSMenuDelegate>
@end
@implementation CanvasMenu
- (void)menuNeedsUpdate:(NSMenu *)menu {
  [menu removeAllItems];
  [menu addItemWithTitle:@"apksim  ·  Running instances" action:nil keyEquivalent:@""];
  for (NSString *key in [labels keysSortedByValueUsingSelector:@selector(localizedStandardCompare:)]) {
    NSMenuItem *row = [menu addItemWithTitle:labels[key] action:@selector(selectInstance:) keyEquivalent:@""];
    if ([pending containsObject:key])
      row.image = [NSImage imageWithSystemSymbolName:@"exclamationmark.circle" accessibilityDescription:@"Waiting for input"];
    row.representedObject = key;
    row.target = self;
  }
  [menu addItem:NSMenuItem.separatorItem];
  [menu addItemWithTitle:@"Hide All Simulators" action:@selector(selectInstance:) keyEquivalent:@""].target = self;
}

- (void)selectInstance:(NSMenuItem *)row {
  NSString *chosen = row.representedObject;
  if (chosen && !labels[chosen]) return;
  for (NSString *key in peers) {
    CFMessagePortSendRequest((__bridge CFMessagePortRef)peers[key], [key isEqual:chosen] ? Show : Hide,
                             NULL, 0, 0, NULL, NULL);
  }
  present([identity isEqual:chosen]);
}
@end

// Reuse registration for sheet changes. Only the pending bit crosses processes, never the prompt or answer.
static BOOL announce(void) {
  NSData *hello = [[NSString stringWithFormat:@"%@\n%@", identity, caption] dataUsingEncoding:NSUTF8StringEncoding];
  return CFMessagePortSendRequest(host, waiting ? JoinWaiting : Join, (__bridge CFDataRef)hello, 0.05, 0, NULL, NULL) == 0;
}

void canvasAttention(BOOL needsInput) {
  if (waiting == needsInput) return;
  waiting = needsInput;
  if (status) updateRow(identity, caption, waiting);
  else if (host && !announce()) {
    CFRelease(host);
    host = NULL;
    connectMenu();
  }
}

static void connectMenu(void) {
  static int retries;
  if (!inbox) inbox = listenOn([service stringByAppendingPathExtension:identity]);
  if (inbox && (host = remote(service))) {
    // A busy menu has a valid owner. Don't open a competing menu just because its queue is full.
    retries = 0;
    if (announce()) return;
    CFRelease(host);
    host = NULL;
  } else {
    server = listenOn(service);
  }
  // A Mac that refuses Mach registration still gets a way to reach the window.
  if (server || ++retries >= 5) {
    static CanvasMenu *delegate;
    delegate = [CanvasMenu new];
    labels = [NSMutableDictionary new];
    pending = [NSMutableSet new];
    peers = [NSMutableDictionary new];
    status = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    status.menu = [NSMenu new];
    status.menu.delegate = delegate;
    updateRow(identity, caption, waiting);
    return;
  }
  // Another process may have won between lookup and registration, or the previous owner just exited.
  [NSTimer scheduledTimerWithTimeInterval:0.5 repeats:NO block:^(NSTimer *timer) {
    if (!host && !server) connectMenu();
  }];
}

void canvasJoin(NSString *label, void (^show)(BOOL)) {
  identity = NSUUID.UUID.UUIDString;
  caption = label;
  present = [show copy];
  connectMenu();
}

NSString *canvasState(void) {
  if (!identity) return @"";
  return status ? [NSString stringWithFormat:@", canvas menu (%lu)%@", (unsigned long)labels.count,
                                            pending.count ? @", needs input" : @""]
                : host ? @", canvas member" : @", canvas connecting";
}
