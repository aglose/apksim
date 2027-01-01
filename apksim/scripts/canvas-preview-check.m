// Exercise the real canvas rows and port messages without ordering a window in, even for Show.
// `--menu`: host the real menu for one launch, print its row once it names the session, and close it from there.
#import "../native/canvas.m"
#import "../native/agentsession.m"
#import <assert.h>

@interface TestWindow : NSWindow
@property BOOL shown;
@end
@implementation TestWindow
- (BOOL)isVisible { return self.shown; }
@end

static void within(NSTimeInterval seconds, BOOL (^done)(void)) {
  NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:seconds];
  while (!done()) {
    assert(deadline.timeIntervalSinceNow > 0);
    [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.02]];
  }
}

static void until(BOOL (^done)(void)) { within(10, done); }

static NSString *folder(void) {
  NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
  assert([NSFileManager.defaultManager createDirectoryAtPath:path withIntermediateDirectories:NO attributes:nil error:nil]);
  return path;
}

static void put(NSString *home, NSString *name, NSString *text) {
  NSString *path = [home stringByAppendingPathComponent:name];
  assert([NSFileManager.defaultManager createDirectoryAtPath:path.stringByDeletingLastPathComponent
                                 withIntermediateDirectories:YES attributes:nil error:nil]);
  assert([text writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil]);
}

static NSString *filler(NSUInteger bytes) {
  NSString *line = [NSString stringWithFormat:@"{\"type\":\"user\",\"text\":\"%@\"}\n",
                    [@"" stringByPaddingToLength:1000 withString:@"x" startingAtIndex:0]];
  return [@"" stringByPaddingToLength:bytes / line.length * line.length withString:line startingAtIndex:0];
}

// Sessions as Claude Code and Codex write them, with made-up names.
static void sessions(void) {
  NSString *home = folder(), *id = @"0a1b2c3d-session", *file = @"projects/-src-shop/0a1b2c3d-session.jsonl";
  NSString *reply = @"{\"type\":\"assistant\",\"isSidechain\":%@,\"message\":{\"model\":\"%@\"}}\n";
  NSString *title = @"{\"type\":\"custom-title\",\"customTitle\":\"%@\"}\n";
  NSString *automatic = @"{\"type\":\"ai-title\",\"aiTitle\":\"Automatic\"}\n";
  NSString *model = [NSString stringWithFormat:reply, @"false", @"model-b"];
  NSDictionary *(^claude)(void) = ^{ return agentSession(@"Claude Code", id, home); };
  assert(!claude().count);
  // The newest values win. A subagent's model and a message Claude Code wrote itself don't count, nor a half-written line.
  put(home, file, [@[[NSString stringWithFormat:title, @"Old"], [NSString stringWithFormat:reply, @"false", @"model-a"],
                     [NSString stringWithFormat:title, @"Fix\\u0007 the\\ncart"], automatic, model,
                     [NSString stringWithFormat:reply, @"true", @"model-c"],
                     [NSString stringWithFormat:reply, @"false", @"<synthetic>"], @"{\"type\":\"assistant\",\"mess"]
                   componentsJoinedByString:@""]);
  assert(([claude() isEqual:@{@"session":@"Fix  the cart", @"model":@"model-b"}]));
  put(home, file, [automatic stringByAppendingString:model]);
  assert([claude()[@"automatic"] isEqual:@"Automatic"] && !claude()[@"session"]);
  // Across blocks, and one line longer than a block. Then too far back to look.
  NSString *wide = [NSString stringWithFormat:@"{\"type\":\"user\",\"text\":\"%@\"}\n",
                    [@"" stringByPaddingToLength:3 * Block withString:@"y" startingAtIndex:0]];
  put(home, file, [@[automatic, wide, model, filler(2 * Block)] componentsJoinedByString:@""]);
  assert(([claude() isEqual:@{@"automatic":@"Automatic", @"model":@"model-b"}]));
  put(home, file, [@[[NSString stringWithFormat:title, @"Mine"], filler(2 * Block), automatic, model] componentsJoinedByString:@""]);
  assert(([claude() isEqual:@{@"session":@"Mine", @"model":@"model-b"}]));
  assert([agentText(@"\U0001F468\u200D\U0001F4BB a\u202Eb") isEqual:@"\U0001F468\u200D\U0001F4BB a b"]);
  put(home, file, [@[automatic, filler(Limit + Block), model] componentsJoinedByString:@""]);
  assert([claude() isEqual:@{@"model":@"model-b"}]);
  // Not what these files hold today.
  put(home, file, @"[1]\nnull\n{\"type\":\"assistant\",\"message\":3}\n{\"type\":\"custom-title\",\"customTitle\":[]}\n");
  assert(!claude().count);
  assert(!agentSession(@"Claude Code", @"../-src-shop/0a1b2c3d-session", home).count);
  assert(!agentSession(@"Claude Code", @"0a1b2c3d-session\n", home).count);
  assert(!agentSession(@"Claude Code", id, @"relative").count && !agentSession(@"Cursor", id, home).count);
  assert(!agentSession(@"Claude Code", nil, nil).count);

  put(home, @"session_index.jsonl", @"{\"id\":\"0a1b2c3d-session\",\"thread_name\":\"Old\"}\n"
      "{\"id\":\"0a1b2c3d-session\",\"thread_name\":\"Coupons\"}\n{\"id\":\"other-session\",\"thread_name\":\"Other\"}\n");
  assert([agentSession(@"Codex", id, home) isEqual:@{@"session":@"Coupons"}]);
  put(home, @"sessions/2026/01/31/rollout-2026-01-31T10-00-00-0a1b2c3d-session.jsonl",
      @"{\"type\":\"turn_context\",\"payload\":{\"model\":\"model-d\"}}\n"
      "{\"type\":\"token_usage_record\",\"payload\":{\"model\":\"model-e\"}}\n{\"type\":\"compacted\",\"payload\":{}}\n");
  assert(([agentSession(@"Codex", id, home) isEqual:@{@"session":@"Coupons", @"model":@"model-e"}]));
  [NSFileManager.defaultManager removeItemAtPath:home error:nil];
}

static CanvasLaunch *launchedBy(NSString *owner, NSString *home) {
  CanvasLaunch *by = [CanvasLaunch new];
  by.owner = owner;
  by.harness = home ? @"T3 Code" : @"";
  by.agent = home ? @"Claude Code" : @"";
  by.session = home ? @"0a1b2c3d-session" : @"";
  by.home = home ?: @"";
  return by;
}

static NSString *text(NSDictionary *info) {
  NSMutableArray *lines = [NSMutableArray new];
  for (NSArray *line in origin(info)) [lines addObject:line[1]];
  return [lines componentsJoinedByString:@"|"];
}

static int hostMenu(void) {
  TestWindow *window = [[TestWindow alloc] initWithContentRect:NSMakeRect(0, 0, 400, 400)
                            styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
  canvasJoin(launchedBy(@"Check", nil), window, NO, ^(BOOL show) {}, NULL, NULL);
  assert(server);  // Another canvas is open.
  puts("ready");
  fflush(stdout);
  NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:120];
  while (instances.count < 2 && deadline.timeIntervalSinceNow > 0)
    [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.05]];
  assert(instances.count == 2);
  NSString *peer = peers.allKeys.firstObject;
  assert(!instances[peer][@"session"]);  // Nothing is read before a menu opens.
  [menu prepareRows];
  [menu ask];
  until(^BOOL{ return instances[peer][@"session"] && instances[peer][@"model"]; });
  puts([[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:instances[peer] options:0 error:nil]
                             encoding:NSUTF8StringEncoding].UTF8String);
  fflush(stdout);
  CanvasRow *row = [menu valueForKey:@"rows"][peer];
  [row.closeButton performClick:nil];
  within(90, ^BOOL{ return instances.count == 1; });  // The app may still be starting, for the first time on this Mac.
  assert(!row.superview && !row.closeButton.superview);
  return 0;
}

int main(int argc, char **argv) {
  @autoreleasepool {
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
    if (argc > 1 && !strcmp(argv[1], "--menu")) return hostMenu();
    TestWindow *window = [[TestWindow alloc] initWithContentRect:NSMakeRect(0, 0, 400, 400)
                              styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
    BOOL child = argc > 1;
    service = child ? @(argv[1]) : [@"dev.apksim.test." stringByAppendingString:NSUUID.UUID.UUIDString];
    IOSurfaceRef surface = IOSurfaceCreate((__bridge CFDictionaryRef)@{
      (id)kIOSurfaceWidth:@(child ? 800 : 400), (id)kIOSurfaceHeight:@(child ? 400 : 800),
      (id)kIOSurfaceBytesPerElement:@4});
    assert(surface);
    __block long serial = 1;
    BOOL share = argc > 2;
    __block int quits = 0;
    canvasJoin(launchedBy(child ? @"T3 Code / Claude Code #0a1b2c3d" : @"Host", share ? @(argv[2]) : nil), window, share, ^(BOOL show) {
      window.shown = show;
      serial++;
      canvasChanged();
    }, child && !share ? NULL : ^{
      quits++;
      if (child) exit(0);
    }, ^IOSurfaceRef(long *value) {
      assert(!child || share);  // A local-only peer must never read the surface for the host.
      *value = serial;
      return surface;
    });
    if (child) {
      // Exit on host death, including a failed assertion in the parent.
      until(^BOOL{ return getppid() == 1; });
      return 0;
    }
    sessions();
    // Interrupted creation leaves a short file. Only its owner, holding the lock, can repair it.
    NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    int fd = open(path.fileSystemRepresentation, O_CREAT | O_EXCL | O_RDWR | O_EXLOCK, 0600);
    assert(fd >= 0 && write(fd, "x", 1) == 1);
    assert(!serviceNameAt(path));
    close(fd);
    NSString *name = serviceNameAt(path);
    assert(name && [name isEqual:serviceNameAt(path)]);
    assert(chmod(path.fileSystemRepresentation, 0644) == 0 && !serviceNameAt(path));
    unlink(path.fileSystemRepresentation);
    NSURL *executable = [NSURL fileURLWithPath:@(argv[0])];
    NSTask *privatePeer = [NSTask launchedTaskWithExecutableURL:executable arguments:@[service]
                                    error:nil terminationHandler:nil];
    assert(privatePeer);
    until(^BOOL{ return instances.count == 2; });
    [menu prepareRows];
    CanvasRow *privateRow = [menu valueForKey:@"rows"][peers.allKeys.firstObject];
    assert(privateRow && ![privateRow.info[@"preview"] boolValue]);
    assert(!privateRow.closeButton);  // It said it would not answer, like a test run's viewer or an older build.
    // Bypass the menu's own check. Show travels on the same port and confirms the request was processed.
    long previous = -1;
    assert(sendMessage((__bridge CFMessagePortRef)peers.allValues.firstObject, Sample,
                       [NSData dataWithBytes:&previous length:sizeof(previous)]));
    [privateRow performClick:nil];
    until(^BOOL{ return [privateRow.info[@"shown"] boolValue]; });
    assert(!privateRow.picture);
    [menu clearPreviews];
    [privatePeer terminate];
    [privatePeer waitUntilExit];
    until(^BOOL{ return instances.count == 1; });

    NSString *home = folder();
    put(home, @"projects/-src/0a1b2c3d-session.jsonl", @"{\"type\":\"custom-title\",\"customTitle\":\"Fix the cart\"}\n");
    NSTask *peer = [NSTask launchedTaskWithExecutableURL:executable arguments:@[service, home]
                             error:nil terminationHandler:nil];
    assert(peer);
    until(^BOOL{ return instances.count == 2; });
    [menu prepareRows];
    NSDictionary *rows = [menu valueForKey:@"rows"];
    CanvasRow *local = rows[identity], *remoteRow = rows[peers.allKeys.firstObject];
    assert(local.superview && remoteRow.superview);
    [menu sample];
    until(^BOOL{ return local.picture && remoteRow.picture; });
    assert(local.picture.size.height == PreviewHeight / 2 && remoteRow.picture.size.width == PreviewWidth / 2);
    assert(!thumbnail(local.serial));
    // Until the menu asks, a row only has the launch's label. A model that shows up later joins the name found before.
    assert([text(remoteRow.info) isEqual:@"T3 Code / Claude Code #0a1b2c3d"] && [text(local.info) isEqual:@"Host"]);
    [menu ask];
    until(^BOOL{ return [text(remoteRow.info) isEqual:@"Fix the cart|T3 Code · Claude Code"]; });
    put(home, @"projects/-src/0a1b2c3d-session.jsonl", @"{\"type\":\"ai-title\",\"aiTitle\":\"Automatic\"}\n"
        "{\"type\":\"assistant\",\"message\":{\"model\":\"model-a\"}}\n");
    [menu ask];
    until(^BOOL{ return [text(remoteRow.info) isEqual:@"Fix the cart|T3 Code · Claude Code|model-a"]; });
    assert([remoteRow.toolTip containsString:@"Fix the cart, T3 Code · Claude Code, model-a"]);
    NSMutableDictionary *named = [remoteRow.info mutableCopy];
    named[@"owner"] = @"Nightly";
    assert([text(named) isEqual:@"Fix the cart|Nightly|T3 Code · Claude Code|model-a"]);
    named[@"owner"] = @"T3 Code / Claude Code nightly";
    assert([text(named) isEqual:@"Fix the cart|T3 Code / Claude Code nightly|T3 Code · Claude Code|model-a"]);
    // Invalid metadata and incomplete frames must leave the last good row and picture intact.
    NSMutableDictionary *bad = [remoteRow.info mutableCopy];
    bad[@"title"] = @42;
    NSData *body = [NSJSONSerialization dataWithJSONObject:bad options:0 error:nil];
    receive(server, Join, (__bridge CFDataRef)body, NULL);
    assert(![remoteRow.info isEqual:bad]);
    bad = [remoteRow.info mutableCopy];
    bad[@"model"] = @[@"model-a"];
    body = [NSJSONSerialization dataWithJSONObject:bad options:0 error:nil];
    receive(server, Join, (__bridge CFDataRef)body, NULL);
    assert(![remoteRow.info isEqual:bad]);
    PictureHeader header = { .serial = 100, .width = PreviewWidth + 1, .height = 1 };
    [[[NSUUID alloc] initWithUUIDString:identity] getUUIDBytes:header.sender];
    NSMutableData *data = [NSMutableData dataWithBytes:&header length:sizeof(header)];
    [data increaseLengthBy:header.width * 4];
    [menu displayPicture:data];
    header.width = 42;
    [menu displayPicture:[NSData dataWithBytes:&header length:sizeof(header)]];
    assert(local.serial == serial && local.picture);
    [remoteRow performClick:nil];
    until(^BOOL{ return [remoteRow.info[@"shown"] boolValue]; });
    [menu sample];
    until(^BOOL{ return remoteRow.serial == 2; });
    [remoteRow performClick:nil];
    until(^BOOL{ return ![remoteRow.info[@"shown"] boolValue]; });
    [local performClick:nil];
    assert(window.shown);
    [remoteRow performClick:nil];
    until(^BOOL{ return [remoteRow.info[@"shown"] boolValue]; });
    assert(!window.shown);
    choose(nil);
    until(^BOOL{ return ![remoteRow.info[@"shown"] boolValue]; });
    // Close ends that one and leaves the menu open.
    assert(remoteRow.closeButton.enabled && local.closeButton.enabled);
    [remoteRow.closeButton performClick:nil];
    until(^BOOL{ return instances.count == 1; });
    [peer waitUntilExit];
    assert(peer.terminationStatus == 0 && !remoteRow.superview && !remoteRow.closeButton.superview && !quits);
    assert(menu.open && local.superview);
    // The menu's own instance: once, however often it's pressed.
    [local.closeButton performClick:nil];
    assert(quits == 1 && [local.info[@"closing"] boolValue] && !local.closeButton.enabled);
    closeSelf();
    assert(quits == 1);
    [NSFileManager.defaultManager removeItemAtPath:home error:nil];
    screen = nil;
    canvasChanged();
    assert(!thumbnail(-1) && ![local.info[@"preview"] boolValue]);
    [menu clearPreviews];
    assert(!local.superview);
    CFRelease(surface);
    puts("Canvas previews, show, hide, switch, hide all, sessions and close passed");
  }
}
