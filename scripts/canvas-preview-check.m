// Exercise the real canvas rows and port messages without ordering a window in, even for Show.
#import "../native/canvas.m"
#import <assert.h>

@interface TestWindow : NSWindow
@property BOOL shown;
@end
@implementation TestWindow
- (BOOL)isVisible { return self.shown; }
@end

static void until(BOOL (^done)(void)) {
  NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:10];
  while (!done()) {
    assert(deadline.timeIntervalSinceNow > 0);
    [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.02]];
  }
}

int main(int argc, char **argv) {
  @autoreleasepool {
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
    TestWindow *window = [[TestWindow alloc] initWithContentRect:NSMakeRect(0, 0, 400, 400)
                              styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
    BOOL child = argc > 1;
    service = child ? @(argv[1]) : [@"dev.apksim.test." stringByAppendingString:NSUUID.UUID.UUIDString];
    IOSurfaceRef surface = IOSurfaceCreate((__bridge CFDictionaryRef)@{
      (id)kIOSurfaceWidth:@(child ? 800 : 400), (id)kIOSurfaceHeight:@(child ? 400 : 800),
      (id)kIOSurfaceBytesPerElement:@4});
    assert(surface);
    __block long serial = 1;
    canvasJoin(child ? @"Peer" : @"Host", window, ^(BOOL show) {
      window.shown = show;
      serial++;
      canvasChanged();
    }, ^IOSurfaceRef(long *value) {
      *value = serial;
      return surface;
    });
    if (child) {
      // Exit on host death, including a failed assertion in the parent.
      until(^BOOL{ return getppid() == 1; });
      return 0;
    }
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
    NSTask *peer = [NSTask launchedTaskWithExecutableURL:[NSURL fileURLWithPath:@(argv[0])]
                       arguments:@[service] error:nil terminationHandler:nil];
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
    // Invalid metadata and incomplete frames must leave the last good row and picture intact.
    NSMutableDictionary *bad = [remoteRow.info mutableCopy];
    bad[@"title"] = @42;
    NSData *body = [NSJSONSerialization dataWithJSONObject:bad options:0 error:nil];
    receive(server, Join, (__bridge CFDataRef)body, NULL);
    assert(![remoteRow.info isEqual:bad]);
    PictureHeader header = { .serial = 100, .width = PreviewWidth + 1, .height = 1 };
    [[[NSUUID alloc] initWithUUIDString:identity] getUUIDBytes:header.sender];
    NSMutableData *data = [NSMutableData dataWithBytes:&header length:sizeof(header)];
    [data increaseLengthBy:header.width * 4];
    [menu displayPicture:data];
    header.width = 42;
    [menu displayPicture:[NSData dataWithBytes:&header length:sizeof(header)]];
    assert(local.serial == 1 && local.picture);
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
    [peer terminate];
    [peer waitUntilExit];
    until(^BOOL{ return instances.count == 1; });
    assert(!remoteRow.superview);
    screen = nil;
    canvasChanged();
    assert(!thumbnail(-1) && ![local.info[@"preview"] boolValue]);
    [menu clearPreviews];
    assert(!local.superview);
    CFRelease(surface);
    puts("Canvas previews, show, hide, switch and hide all passed");
  }
}
