#import "canvas.h"
#import <Accelerate/Accelerate.h>
#import <fcntl.h>
#import <sys/stat.h>

// The first window owns the popover. Mach port death removes a row, or elects another owner.
// All state lives on the main run loop. No control socket or background preview producer.
static NSString *service, *identity, *launcher;
enum { Join = 1, Show, Hide, Sample, PreviewFrame };
static CFMessagePortRef server, inbox, host;
static NSWindow *simulator;
static void (^present)(BOOL);
static IOSurfaceRef (^screen)(long *);
static NSStatusItem *status;
static BOOL waiting, pending, sharePreview;
static NSDictionary *lastAnnouncement;
static NSMutableDictionary<NSString *, NSDictionary *> *instances;
static NSMutableDictionary<NSString *, id> *peers;  // retained CFMessagePortRefs

// Don't publish screens to the old well-known, unauthenticated label service. Scope this version's
// rendezvous to processes with access to the login user's private temporary directory. Only a random
// name lives there, never a frame. If unavailable, keep this instance's canvas local.
static NSString *servicePath(void) {
  char dir[PATH_MAX];
  size_t length = confstr(_CS_DARWIN_USER_TEMP_DIR, dir, sizeof(dir));
  if (!length || length > sizeof(dir)) return nil;
  return [@(dir) stringByAppendingPathComponent:@"dev.apksim.canvas.2"];
}

static NSString *serviceNameAt(NSString *path) {
  if (!path) return nil;
  int fd = open(path.fileSystemRepresentation, O_RDWR | O_CREAT | O_NOFOLLOW | O_EXLOCK | O_NONBLOCK, 0600);
  if (fd < 0) return nil;
  struct stat st;
  uuid_t bytes;
  NSString *name = nil;
  if (!fstat(fd, &st) && S_ISREG(st.st_mode) && st.st_uid == geteuid() && !(st.st_mode & 077)) {
    if (st.st_size < (off_t)sizeof(bytes)) {
      uuid_generate_random(bytes);
      if (pwrite(fd, bytes, sizeof(bytes), 0) != sizeof(bytes)) { close(fd); return nil; }
    }
    if (pread(fd, bytes, sizeof(bytes), 0) == sizeof(bytes))
      name = [@"dev.apksim.canvas.2." stringByAppendingString:[[NSUUID alloc] initWithUUIDBytes:bytes].UUIDString];
  }
  close(fd);
  return name;
}

// A single, bounded, aspect-fit BGRA thumbnail. Sample the already presented surface only on demand.
// Include the last serial seen in each request, so a parked, idle app costs no copies or frame messages.
enum { PreviewWidth = 248, PreviewHeight = 304 };
typedef struct {
  uuid_t sender;
  long serial;
  uint32_t width, height;
} PictureHeader;

static NSData *thumbnail(long previous) {
  if (!screen) return nil;  // The producer enforces the opt-out, even for a direct request.
  PictureHeader h = {0};
  IOSurfaceRef s = screen(&h.serial);
  if (!s || h.serial == previous) return nil;
  size_t w = IOSurfaceGetWidth(s), height = IOSurfaceGetHeight(s);
  double scale = MIN((double)PreviewWidth / w, (double)PreviewHeight / height);
  h.width = MAX(1, lround(w * scale));
  h.height = MAX(1, lround(height * scale));
  [[[NSUUID alloc] initWithUUIDString:identity] getUUIDBytes:h.sender];
  NSMutableData *data = [NSMutableData dataWithLength:sizeof(h) + h.width * h.height * 4];
  memcpy(data.mutableBytes, &h, sizeof(h));
  if (IOSurfaceLock(s, kIOSurfaceLockReadOnly, NULL) != kIOReturnSuccess) return nil;
  vImage_Buffer src = {IOSurfaceGetBaseAddress(s), height, w, IOSurfaceGetBytesPerRow(s)};
  vImage_Buffer dst = {(uint8_t *)data.mutableBytes + sizeof(h), h.height, h.width, h.width * 4};
  vImage_Error error = vImageScale_ARGB8888(&src, &dst, NULL, kvImageNoFlags);
  IOSurfaceUnlock(s, kIOSurfaceLockReadOnly, NULL);
  return error ? nil : data;
}

static BOOL sendMessage(CFMessagePortRef port, SInt32 op, NSData *data) {
  // Drop preview traffic immediately under pressure. Give a user's action a short chance to queue.
  CFTimeInterval timeout = (op == Sample || op == PreviewFrame) ? 0 : .05;
  return CFMessagePortSendRequest(port, op, (__bridge CFDataRef)data, timeout, 0, NULL, NULL) == 0;
}

static NSDictionary *details(void) {
  return @{@"id":identity, @"owner":launcher, @"title":simulator.title, @"pid":@(getpid()),
           @"preview":@(screen && (status || sharePreview)),
           @"waiting":@(waiting), @"shown":@(simulator.visible && !simulator.miniaturized && !NSApp.hidden)};
}

static void choose(NSString *chosen) {
  if (chosen && !instances[chosen]) return;
  BOOL hide = chosen && [instances[chosen][@"shown"] boolValue];
  for (NSString *key in instances.allKeys) {
    BOOL selected = [key isEqual:chosen];
    if (hide && !selected) continue;  // Hide just this window, even if a script showed several.
    BOOL show = selected && !hide;
    if ([key isEqual:identity]) present(show);
    else sendMessage((__bridge CFMessagePortRef)peers[key], show ? Show : Hide, nil);
  }
}

// A native button per simulator keeps the preview, description and action one keyboard and VoiceOver target.
enum { Width = 400, Header = 48, RowHeight = 178 };
static void rounded(NSRect r, CGFloat radius, NSColor *color) {
  [color setFill];
  [[NSBezierPath bezierPathWithRoundedRect:r xRadius:radius yRadius:radius] fill];
}

static void label(NSString *text, NSRect rect, NSFont *font, NSColor *color) {
  NSMutableParagraphStyle *style = [NSMutableParagraphStyle new];
  style.lineBreakMode = NSLineBreakByTruncatingMiddle;
  [text drawInRect:rect withAttributes:@{NSFontAttributeName:font, NSForegroundColorAttributeName:color,
                                        NSParagraphStyleAttributeName:style}];
}

static void symbol(NSString *name, NSRect box, NSColor *color) {
  NSImage *image = [NSImage imageWithSystemSymbolName:name accessibilityDescription:nil];
  if (!image) return;
  NSImageSymbolConfiguration *config = [NSImageSymbolConfiguration configurationWithHierarchicalColor:color];
  image = [image imageWithSymbolConfiguration:config];
  CGFloat scale = MIN(box.size.width / image.size.width, box.size.height / image.size.height);
  NSSize size = NSMakeSize(image.size.width * scale, image.size.height * scale);
  [image drawInRect:NSMakeRect(NSMidX(box) - size.width/2, NSMidY(box) - size.height/2, size.width, size.height)
           fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];
}

@interface CanvasRow : NSButton
@property NSDictionary *info;
@property NSImage *picture;
@property long serial;
@end

@implementation CanvasRow {
  NSTrackingArea *_tracking;
  BOOL _over;
}
- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
- (void)keyDown:(NSEvent *)event {
  if (event.keyCode == 36 || event.keyCode == 76) { [self performClick:nil]; return; }
  if (event.keyCode == 125 || event.keyCode == 126) {
    CGFloat y = NSMidY(self.frame) + (event.keyCode == 125 ? RowHeight : -RowHeight);
    for (NSView *other in self.superview.subviews) {
      if (!NSPointInRect(NSMakePoint(1, y), other.frame)) continue;
      [self.window makeFirstResponder:other];
      [other scrollRectToVisible:other.bounds];
      break;
    }
    return;
  }
  [super keyDown:event];
}
- (void)updateTrackingAreas {
  [super updateTrackingAreas];
  if (_tracking) [self removeTrackingArea:_tracking];
  _tracking = [[NSTrackingArea alloc] initWithRect:NSZeroRect options:NSTrackingMouseEnteredAndExited |
                  NSTrackingActiveAlways | NSTrackingInVisibleRect owner:self userInfo:nil];
  [self addTrackingArea:_tracking];
}
- (void)mouseEntered:(NSEvent *)event { _over = YES; self.needsDisplay = YES; }
- (void)mouseExited:(NSEvent *)event { _over = NO; self.needsDisplay = YES; }
- (void)drawRect:(NSRect)dirty {
  BOOL shown = [_info[@"shown"] boolValue], pending = [_info[@"waiting"] boolValue];
  NSColor *accent = NSColor.controlAccentColor;
  NSColor *ink = NSColor.labelColor, *muted = NSColor.secondaryLabelColor;
  if (_over || self.highlighted) rounded(NSInsetRect(self.bounds, 0, 2), 16,
                                         [accent colorWithAlphaComponent:self.highlighted ? .17 : .09]);

  // A dotted work surface behind the display keeps even an all-white app distinct from the popover.
  NSRect well = NSMakeRect(8, 6, 136, 166);
  rounded(well, 13, [ink colorWithAlphaComponent:.055]);
  [[ink colorWithAlphaComponent:.12] setFill];
  for (int x = 16; x < 144; x += 12)
    for (int y = 17; y < 170; y += 12)
      [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(x, y, 1.5, 1.5)] fill];
  if (_picture) {
    NSSize size = _picture.size;
    NSRect r = NSMakeRect(NSMidX(well) - size.width/2, NSMidY(well) - size.height/2, size.width, size.height);
    CGFloat radius = MIN(9, MIN(size.width, size.height) * .11);
    [NSGraphicsContext saveGraphicsState];
    NSShadow *shadow = [NSShadow new];
    shadow.shadowBlurRadius = 5;
    shadow.shadowOffset = NSMakeSize(0, -2);
    shadow.shadowColor = [NSColor.blackColor colorWithAlphaComponent:.24];
    [shadow set];
    rounded(NSInsetRect(r, -2, -2), radius+2, [NSColor colorWithWhite:.13 alpha:1]);
    [NSGraphicsContext restoreGraphicsState];
    [NSGraphicsContext saveGraphicsState];
    [[NSBezierPath bezierPathWithRoundedRect:r xRadius:radius yRadius:radius] addClip];
    [_picture drawInRect:r fromRect:NSZeroRect operation:NSCompositingOperationCopy fraction:1 respectFlipped:YES hints:nil];
    [NSGraphicsContext restoreGraphicsState];
  } else if ([_info[@"preview"] boolValue]) {
    symbol(@"iphone", NSInsetRect(well, 44, 58), muted);
  } else {
    symbol(@"eye.slash", NSMakeRect(61, 65, 30, 25), muted);
    label(@"Preview off", NSMakeRect(45, 96, 80, 18), [NSFont systemFontOfSize:12], muted);
  }

  NSString *title = _info[@"title"];
  NSRange split = [title rangeOfString:@" - " options:NSBackwardsSearch];
  NSString *app = split.length ? [title substringToIndex:split.location] : title;
  NSString *device = split.length ? [title substringFromIndex:NSMaxRange(split)] : @"";
  label(app, NSMakeRect(161, 19, 212, 21), [NSFont systemFontOfSize:16 weight:NSFontWeightSemibold], ink);
  label(_info[@"owner"], NSMakeRect(161, 44, 212, 18), [NSFont systemFontOfSize:13], ink);
  label(device, NSMakeRect(161, 65, 212, 17), [NSFont systemFontOfSize:12], muted);
  NSColor *dot = pending ? NSColor.systemOrangeColor : shown ? NSColor.systemGreenColor : muted;
  rounded(NSMakeRect(162, 97, 7, 7), 3.5, dot);
  label(pending ? @"Waiting for input" : shown ? @"Window open" : @"In canvas", NSMakeRect(175, 92, 198, 18),
        [NSFont systemFontOfSize:12 weight:NSFontWeightMedium], pending ? ink : muted);

  rounded(NSMakeRect(161, 125, 90, 31), 15.5, shown ? [ink colorWithAlphaComponent:.10] : accent);
  NSColor *action = shown ? ink : NSColor.alternateSelectedControlTextColor;
  symbol(shown ? @"arrow.down.left.square" : @"arrow.up.right.square", NSMakeRect(176, 133, 15, 15), action);
  label(shown ? @"Hide" : @"Show", NSMakeRect(198, 132, 48, 19),
        [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold], action);
  label([NSString stringWithFormat:@"PID %@", _info[@"pid"]], NSMakeRect(267, 134, 109, 16),
        [NSFont monospacedDigitSystemFontOfSize:11 weight:NSFontWeightRegular], muted);
}
@end

@interface CanvasList : NSView
@end
@implementation CanvasList
- (BOOL)isFlipped { return YES; }
@end

@interface CanvasMenu : NSViewController <NSPopoverDelegate>
- (void)reload;
- (void)displayPicture:(NSData *)data;
@end
static CanvasMenu *menu;

@implementation CanvasMenu {
  NSPopover *_popover;
  NSScrollView *_scroll;
  NSTextField *_heading;
  NSButton *_hideAll;
  NSMutableDictionary<NSString *, CanvasRow *> *_rows;
  NSTimer *_timer;
}

- (void)loadView {
  self.view = [[CanvasList alloc] initWithFrame:NSMakeRect(0, 0, Width, Header + RowHeight + 8)];
  _heading = [NSTextField labelWithString:@""];
  _heading.font = [NSFont systemFontOfSize:17 weight:NSFontWeightSemibold];
  _heading.frame = NSMakeRect(20, 15, 235, 23);
  [self.view addSubview:_heading];
  _hideAll = [NSButton buttonWithTitle:@"Hide All" target:self action:@selector(selectInstance:)];
  _hideAll.frame = NSMakeRect(Width - 100, 10, 85, 30);
  _hideAll.bezelStyle = NSBezelStyleRounded;
  [self.view addSubview:_hideAll];
  _scroll = [NSScrollView new];
  _scroll.drawsBackground = NO;
  _scroll.hasVerticalScroller = YES;
  _scroll.autohidesScrollers = YES;
  _scroll.scrollerStyle = NSScrollerStyleOverlay;
  _scroll.documentView = [CanvasList new];
  [self.view addSubview:_scroll];
}

- (void)toggle:(id)sender {
  if (_popover.shown) { [_popover close]; return; }
  [self prepareRows];
  [_popover showRelativeToRect:status.button.bounds ofView:status.button preferredEdge:NSRectEdgeMinY];
  if (!_popover.shown) { [self clearPreviews]; return; }
  [self.view.window makeFirstResponder:_scroll.documentView.subviews.firstObject];
  [self sample];
  _timer = [NSTimer timerWithTimeInterval:.2 repeats:YES block:^(NSTimer *timer) { [menu sample]; }];
  [NSRunLoop.mainRunLoop addTimer:_timer forMode:NSRunLoopCommonModes];
}

- (void)prepareRows {
  _popover = [NSPopover new];
  _popover.behavior = NSPopoverBehaviorTransient;
  _popover.delegate = self;
  _popover.contentViewController = self;
  (void)self.view;  // Load the controls before sizing the popover and adding its first rows.
  _rows = [NSMutableDictionary new];
  [self reload];
  [_scroll.contentView scrollToPoint:NSZeroPoint];
}

- (void)popoverWillClose:(NSNotification *)note {
  [self clearPreviews];
}

- (void)clearPreviews {
  [_timer invalidate];
  _timer = nil;
  _scroll.documentView.subviews = @[];
  _rows = nil;
  _popover.delegate = nil;
  _popover = nil;
}

- (void)reload {
  if (!_rows) return;
  NSArray *keys = [instances.allKeys sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
    NSComparisonResult order = [instances[a][@"owner"] localizedStandardCompare:instances[b][@"owner"]];
    return order ?: [instances[a][@"pid"] compare:instances[b][@"pid"]];
  }];
  _heading.stringValue = keys.count == 1 ? @"1 simulator" : [NSString stringWithFormat:@"%lu simulators", (unsigned long)keys.count];
  _hideAll.hidden = keys.count == 1;
  for (NSString *key in _rows.allKeys) {
    if (instances[key]) continue;
    [_rows[key] removeFromSuperview];
    [_rows removeObjectForKey:key];
  }
  CGFloat y = 0;
  for (NSString *key in keys) {
    NSDictionary *info = instances[key];
    CanvasRow *row = _rows[key];
    if (!row) {
      _rows[key] = row = [CanvasRow new];
      row.bordered = NO;
      row.target = self;
      row.action = @selector(selectInstance:);
      row.serial = -1;
      [_scroll.documentView addSubview:row];
    }
    row.frame = NSMakeRect(0, y, Width-16, RowHeight);
    row.info = info;
    BOOL shown = [info[@"shown"] boolValue];
    row.toolTip = [NSString stringWithFormat:@"%@ %@ — %@ (PID %@)%@", shown ? @"Hide" : @"Show",
                   info[@"title"], info[@"owner"], info[@"pid"], [info[@"waiting"] boolValue] ? @", waiting for input" : @""];
    [row setAccessibilityLabel:row.toolTip];
    row.needsDisplay = YES;
    y += RowHeight;
  }
  CGFloat available = (status.button.window.screen ?: NSScreen.mainScreen).visibleFrame.size.height - Header - 80;
  CGFloat height = MIN(y, MIN(3 * RowHeight, MAX(RowHeight, available)));
  _scroll.frame = NSMakeRect(8, Header, Width-16, height);
  _scroll.documentView.frame = NSMakeRect(0, 0, Width-16, y);
  self.view.frame = NSMakeRect(0, 0, Width, Header + height + 8);
  _popover.contentSize = NSMakeSize(Width, Header + height + 8);
}

- (void)selectInstance:(NSButton *)sender {
  NSString *key = sender == _hideAll ? nil : ((CanvasRow *)sender).info[@"id"];
  [_popover close];
  choose(key);
}

- (void)sample {
  for (NSString *key in _rows) {
    CanvasRow *row = _rows[key];
    if (![row.info[@"preview"] boolValue] || NSIsEmptyRect(row.visibleRect)) continue;
    long previous = row.serial;
    if ([key isEqual:identity]) [self displayPicture:thumbnail(previous)];
    else sendMessage((__bridge CFMessagePortRef)peers[key], Sample, [NSData dataWithBytes:&previous length:sizeof(previous)]);
  }
}

- (void)displayPicture:(NSData *)data {
  PictureHeader h;
  if (!_rows || data.length < sizeof(h)) return;
  [data getBytes:&h length:sizeof(h)];
  CanvasRow *row = _rows[[[NSUUID alloc] initWithUUIDBytes:h.sender].UUIDString];
  if (![row.info[@"preview"] boolValue] || h.serial <= row.serial || !h.width || h.width > PreviewWidth || !h.height || h.height > PreviewHeight ||
      data.length != sizeof(h) + h.width * h.height * 4) return;
  CGDataProviderRef provider = CGDataProviderCreateWithCFData((__bridge CFDataRef)[data subdataWithRange:
    NSMakeRange(sizeof(h), data.length - sizeof(h))]);
  CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
  CGImageRef image = CGImageCreate(h.width, h.height, 8, 32, h.width * 4, cs, kCGBitmapByteOrder32Little |
      kCGImageAlphaNoneSkipFirst, provider, NULL, YES, kCGRenderingIntentDefault);
  CGColorSpaceRelease(cs);
  CGDataProviderRelease(provider);
  if (image) {
    row.picture = [[NSImage alloc] initWithCGImage:image size:NSMakeSize(h.width/2., h.height/2.)];
    row.serial = h.serial;
    row.needsDisplay = YES;
    CGImageRelease(image);
  }
}
@end

static void connectMenu(void);

static void refresh(void) {
  pending = NO;
  for (NSDictionary *info in instances.allValues) pending |= [info[@"waiting"] boolValue];
  status.button.title = [NSString stringWithFormat:@" %lu", (unsigned long)instances.count];
  status.button.image = [NSImage imageWithSystemSymbolName:pending ? @"exclamationmark.circle" : @"rectangle.stack"
                                 accessibilityDescription:@"apksim"];
  status.button.toolTip = pending ? @"apksim — Waiting for input" : @"apksim — Running instances";
  [menu reload];
}

static void updateRow(NSDictionary *info) {
  if ([instances[info[@"id"]] isEqual:info]) return;
  instances[info[@"id"]] = info;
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
        [instances removeObjectForKey:key];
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
  NSData *body = (__bridge NSData *)data;
  if (port == inbox) {
    if (op == Show || op == Hide) present(op == Show);
    // Only this launch can authorize sending pixels. A host's request cannot enable sharing.
    if (op == Sample && sharePreview && host && body.length == sizeof(long)) {
      long previous;
      [body getBytes:&previous length:sizeof(previous)];
      NSData *picture = thumbnail(previous);
      if (picture) sendMessage(host, PreviewFrame, picture);
    }
  } else if (op == PreviewFrame) {
    [menu displayPicture:body];
  } else if (op == Join && body.length && body.length <= 16384) {
    NSDictionary *info = [NSJSONSerialization JSONObjectWithData:body options:0 error:nil];
    if (![info isKindOfClass:NSDictionary.class]) return NULL;
    for (NSString *field in @[@"id", @"owner", @"title"])
      if (![info[field] isKindOfClass:NSString.class]) return NULL;
    for (NSString *field in @[@"shown", @"waiting", @"pid", @"preview"])
      if (![info[field] isKindOfClass:NSNumber.class]) return NULL;
    NSString *key = info[@"id"];
    if (![[[NSUUID alloc] initWithUUIDString:key].UUIDString isEqual:key] || [key isEqual:identity]) return NULL;
    id peer = peers[key] ?: CFBridgingRelease(remote([service stringByAppendingPathExtension:key]));
    if (peer) {
      peers[key] = peer;
      updateRow(info);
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

static BOOL announce(void) {
  NSDictionary *info = details();
  if ([lastAnnouncement isEqual:info]) return YES;
  if (!sendMessage(host, Join, [NSJSONSerialization dataWithJSONObject:info options:0 error:nil])) return NO;
  lastAnnouncement = info;
  return YES;
}

void canvasAttention(BOOL needsInput) {
  if (waiting == needsInput) return;
  waiting = needsInput;
  canvasChanged();
}

void canvasChanged(void) {
  if (status) updateRow(details());
  else if (host && !announce()) {
    CFRelease(host);
    host = NULL;
    connectMenu();
  }
}

static void connectMenu(void) {
  static int retries;
  if (!service) service = serviceNameAt(servicePath());
  if (service && !inbox) inbox = listenOn([service stringByAppendingPathExtension:identity]);
  if (inbox && (host = remote(service))) {
    // A busy menu has a valid owner. Don't open a competing menu just because its queue is full.
    retries = 0;
    lastAnnouncement = nil;  // A newly elected host has never seen this row.
    if (announce()) return;
    CFRelease(host);
    host = NULL;
  } else if (service) {
    server = listenOn(service);
  }
  // A Mac that refuses Mach registration still gets a way to reach the window.
  if (server || ++retries >= 5) {
    instances = [NSMutableDictionary new];
    peers = [NSMutableDictionary new];
    menu = [CanvasMenu new];
    status = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    status.button.target = menu;
    status.button.action = @selector(toggle:);
    updateRow(details());
    return;
  }
  // Another process may have won between lookup and registration, or the previous owner just exited.
  [NSTimer scheduledTimerWithTimeInterval:0.5 repeats:NO block:^(NSTimer *timer) {
    if (!host && !server) connectMenu();
  }];
}

void canvasJoin(NSString *owner, NSWindow *window, BOOL share, void (^show)(BOOL), IOSurfaceRef (^frame)(long *)) {
  identity = NSUUID.UUID.UUIDString;
  launcher = owner;
  simulator = window;
  present = [show copy];
  screen = [frame copy];
  sharePreview = share;
  connectMenu();
}

NSString *canvasState(void) {
  if (!identity) return @"";
  NSString *role = status ? [NSString stringWithFormat:@", canvas menu (%lu)%@", (unsigned long)instances.count,
                                         pending ? @", needs input" : @""]
                          : host ? @", canvas member" : @", canvas connecting";
  if (!screen) return [role stringByAppendingString:@", preview off"];
  return sharePreview ? [role stringByAppendingString:@", preview shared"] : [role stringByAppendingString:@", preview local"];
}
