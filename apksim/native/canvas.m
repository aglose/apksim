#import "canvas.h"
#import "agentsession.h"
#import <Accelerate/Accelerate.h>
#import <fcntl.h>
#import <sys/stat.h>

// The first window owns the popover. Mach port death removes a row, or elects another owner.
// All state lives on the main run loop. No control socket or background preview producer.
static NSString *service, *identity;
static CanvasLaunch *launch;
static NSDictionary *session;  // Its name and model, once a menu has asked.
enum { Join = 1, Show, Hide, Sample, PreviewFrame, Close, Describe };
static CFMessagePortRef server, inbox, host;
static NSWindow *simulator;
static void (^present)(BOOL), (^quit)(void);
static IOSurfaceRef (^screen)(long *);
static NSStatusItem *status;
static BOOL waiting, pending, sharePreview, closing;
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
  NSMutableDictionary *d = [@{@"id":identity, @"owner":launch.owner, @"title":simulator.title, @"pid":@(getpid()),
           @"preview":@(screen && (status || sharePreview)),
           @"waiting":@(waiting), @"shown":@(simulator.visible && !simulator.miniaturized && !NSApp.hidden)} mutableCopy];
  if (quit) d[@"closing"] = @(closing);  // Its presence is what gives the row a Close button.
  d[@"harness"] = agentText(launch.harness);
  d[@"agent"] = agentText(launch.agent);
  d[@"session"] = session[@"session"] ?: session[@"automatic"];  // A name of the user's stays, however old it gets.
  d[@"model"] = session[@"model"];
  return d;
}

// Each instance looks up only its own session, when a menu opens: a launch reads nothing, and a rename or another model
// shows the next time. A name found once stays when a later look finds none (it can be too far back in a long session).
static void describe(void) {
  static BOOL reading;
  if (reading || !launch.session.length) return;
  reading = YES;
  NSString *agent = launch.agent, *key = launch.session, *home = launch.home;
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    NSDictionary *found = agentSession(agent, key, home);
    CFRunLoopPerformBlock(CFRunLoopGetMain(), kCFRunLoopCommonModes, ^{
      reading = NO;
      NSMutableDictionary *merged = [NSMutableDictionary dictionaryWithDictionary:session ?: @{}];
      [merged addEntriesFromDictionary:found];
      if ([merged isEqual:session ?: @{}]) return;
      session = merged;
      canvasChanged();
    });
    CFRunLoopWakeUp(CFRunLoopGetMain());
  });
}

// As Quit in the instance's own menu: its main thread ends the app and saves what it has to first.
static void closeSelf(void) {
  if (closing || !quit) return;
  closing = YES;
  canvasChanged();
  quit();
  // An app stuck on its main thread is the ANR watchdog's to end. Where that is off, Close can be tried again.
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
    closing = NO;
    canvasChanged();
  });
}

static void closeInstance(NSString *key) {
  if ([key isEqual:identity]) closeSelf();
  else if (peers[key]) sendMessage((__bridge CFMessagePortRef)peers[key], Close, nil);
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

static void cut(NSString *text, NSLineBreakMode mode, NSRect rect, NSFont *font, NSColor *color) {
  NSMutableParagraphStyle *style = [NSMutableParagraphStyle new];
  style.lineBreakMode = mode;
  [text drawInRect:rect withAttributes:@{NSFontAttributeName:font, NSForegroundColorAttributeName:color,
                                        NSParagraphStyleAttributeName:style}];
}

static void label(NSString *text, NSRect rect, NSFont *font, NSColor *color) {
  cut(text, NSLineBreakByTruncatingMiddle, rect, font, color);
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
@property NSButton *closeButton;
@end

// Beside the row, not inside it: the whole row is one button, which would hide this one from VoiceOver.
@interface CanvasClose : NSButton
@property NSString *key;
@end
@implementation CanvasClose {
  NSTrackingArea *_tracking;
  BOOL _over;
}
- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstResponder { return self.enabled; }
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
- (void)keyDown:(NSEvent *)event {
  if (event.keyCode == 36 || event.keyCode == 76) [self performClick:nil];
  else [super keyDown:event];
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
  NSColor *red = NSColor.systemRedColor, *ink = NSColor.labelColor;
  BOOL hot = self.enabled && (_over || self.highlighted);
  CGFloat radius = self.bounds.size.height / 2;
  rounded(self.bounds, radius, hot ? [red colorWithAlphaComponent:self.highlighted ? .34 : .22]
                                   : [ink colorWithAlphaComponent:.10]);
  NSColor *text = self.enabled ? hot ? red : ink : NSColor.tertiaryLabelColor;
  symbol(@"xmark", NSMakeRect(15, 9, 11, 11), text);
  label(@"Close", NSMakeRect(33, 6, 44, 19), [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold], text);
}
@end

// What the row says about the launch, as symbol and text: the agent's session, a label of the user's own (APKSIM_OWNER),
// the harness with the agent it runs, and the model. The default label only repeats these, so it's there to tell runs
// apart by the end of their ID until the session's name is known.
static NSArray<NSArray<NSString *> *> *origin(NSDictionary *info) {
  NSString *owner = info[@"owner"], *name = info[@"session"], *model = info[@"model"];
  NSArray *parts = info[@"harness"] ? info[@"agent"] ? @[info[@"harness"], info[@"agent"]] : @[info[@"harness"]]
                                    : info[@"agent"] ? @[info[@"agent"]] : @[];
  NSString *usual = [parts componentsJoinedByString:@" / "];
  NSString *rest = parts.count && [owner hasPrefix:usual] ? [owner substringFromIndex:usual.length] : nil;
  BOOL own = !rest || (rest.length && !([rest hasPrefix:@" #"] && rest.length == 10));  // The launcher's " #12345678".
  NSMutableArray *lines = [NSMutableArray new];
  if (name) [lines addObject:@[@"text.bubble", name]];
  if (owner.length && (own || !name)) [lines addObject:@[own ? @"tag" : @"terminal", owner]];
  if (parts.count && (own || name)) [lines addObject:@[@"terminal", [parts componentsJoinedByString:@" · "]]];
  if (model) [lines addObject:@[@"cpu", model]];
  return lines;
}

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
  BOOL leaving = [_info[@"closing"] boolValue];
  NSFont *small = [NSFont systemFontOfSize:12];
  label(app, NSMakeRect(161, 8, 212, 21), [NSFont systemFontOfSize:16 weight:NSFontWeightSemibold], ink);
  label(device, NSMakeRect(161, 30, 212, 17), small, muted);
  NSColor *dot = pending ? NSColor.systemOrangeColor : shown ? NSColor.systemGreenColor : muted;
  rounded(NSMakeRect(162, 53, 7, 7), 3.5, dot);
  NSString *state = leaving ? @"Closing…" : pending ? @"Waiting for input" : shown ? @"Window open" : @"In canvas";
  label([NSString stringWithFormat:@"%@ · PID %@", state, _info[@"pid"]], NSMakeRect(175, 48, 198, 18),
        [NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightMedium], pending ? ink : muted);
  CGFloat y = 72;
  for (NSArray<NSString *> *line in origin(_info)) {
    BOOL first = y == 72;
    symbol(line[0], NSMakeRect(160, y + 2, 12, 12), muted);
    cut(line[1], NSLineBreakByTruncatingTail, NSMakeRect(178, y, 195, 17),
        first ? [NSFont systemFontOfSize:12 weight:NSFontWeightMedium] : small, first ? ink : muted);
    y += 17;
  }

  rounded(NSMakeRect(161, 143, 84, 29), 14.5, shown ? [ink colorWithAlphaComponent:.10] : accent);
  NSColor *action = shown ? ink : NSColor.alternateSelectedControlTextColor;
  symbol(shown ? @"arrow.down.left.square" : @"arrow.up.right.square", NSMakeRect(173, 150, 15, 15), action);
  label(shown ? @"Hide" : @"Show", NSMakeRect(194, 149, 46, 19),
        [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold], action);
}
@end

@interface CanvasList : NSView
@end
@implementation CanvasList
- (BOOL)isFlipped { return YES; }
@end

@interface CanvasMenu : NSViewController <NSPopoverDelegate>
- (void)reload;
- (BOOL)open;
- (void)ask;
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
  [self ask];
  [self sample];
  _timer = [NSTimer timerWithTimeInterval:.2 repeats:YES block:^(NSTimer *timer) { [menu sample]; }];
  [NSRunLoop.mainRunLoop addTimer:_timer forMode:NSRunLoopCommonModes];
}

- (void)ask {
  describe();
  for (NSString *key in peers) sendMessage((__bridge CFMessagePortRef)peers[key], Describe, nil);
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

- (BOOL)open { return _rows != nil; }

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
    [_rows[key].closeButton removeFromSuperview];
    [_rows[key] removeFromSuperview];
    [_rows removeObjectForKey:key];
  }
  // Taking a focused button away leaves the keyboard with the window itself.
  NSWindow *window = self.view.window;
  BOOL unfocused = _popover.shown && window.firstResponder == window;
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
      if (info[@"closing"]) {  // Not an older build or a test run's viewer, which would not answer.
        CanvasClose *button = [CanvasClose new];
        button.bordered = NO;
        button.key = key;
        button.target = self;
        button.action = @selector(closeInstance:);
        [_scroll.documentView addSubview:button];
        row.closeButton = button;
      }
    }
    row.frame = NSMakeRect(0, y, Width-16, RowHeight);
    row.closeButton.frame = NSMakeRect(253, y + 143, 84, 29);
    row.closeButton.enabled = ![info[@"closing"] boolValue];
    row.closeButton.toolTip = [NSString stringWithFormat:@"Close %@ (PID %@)", info[@"title"], info[@"pid"]];
    [row.closeButton setAccessibilityLabel:row.closeButton.toolTip];
    row.closeButton.needsDisplay = YES;
    row.info = info;
    BOOL shown = [info[@"shown"] boolValue];
    NSMutableArray *from = [NSMutableArray new];
    for (NSArray *line in origin(info)) [from addObject:line[1]];
    row.toolTip = [NSString stringWithFormat:@"%@ %@ — %@ (PID %@)%@", shown ? @"Hide" : @"Show", info[@"title"],
                   [from componentsJoinedByString:@", "], info[@"pid"], [info[@"closing"] boolValue] ? @", closing" :
                   [info[@"waiting"] boolValue] ? @", waiting for input" : @""];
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
  if (unfocused) [window makeFirstResponder:_rows[keys.firstObject]];
}

- (void)selectInstance:(NSButton *)sender {
  NSString *key = sender == _hideAll ? nil : ((CanvasRow *)sender).info[@"id"];
  [_popover close];
  choose(key);
}

// The menu stays open, to close several. The row goes when its process has.
- (void)closeInstance:(CanvasClose *)sender { closeInstance(sender.key); }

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
  NSString *key = info[@"id"];
  if ([instances[key] isEqual:info]) return;
  // One that joins while the menu is open missed the request.
  if (!instances[key] && peers[key] && menu.open) sendMessage((__bridge CFMessagePortRef)peers[key], Describe, nil);
  instances[key] = info;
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
    if (op == Close) closeSelf();
    if (op == Describe) describe();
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
    // Builds before them send none of these.
    if (info[@"closing"] && ![info[@"closing"] isKindOfClass:NSNumber.class]) return NULL;
    for (NSString *field in @[@"harness", @"agent", @"session", @"model"])
      if (info[field] && ![info[field] isKindOfClass:NSString.class]) return NULL;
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

@implementation CanvasLaunch
@end

void canvasJoin(CanvasLaunch *from, NSWindow *window, BOOL share, void (^show)(BOOL), void (^end)(void),
                IOSurfaceRef (^frame)(long *)) {
  identity = NSUUID.UUID.UUIDString;
  launch = from;
  quit = [end copy];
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
