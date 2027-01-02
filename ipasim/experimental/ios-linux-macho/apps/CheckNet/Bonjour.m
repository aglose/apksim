// Same local registry and run loop as NSNetService, through CFNetwork.
#import "Net.h"
#import <CFNetwork/CFNetwork.h>
#include <arpa/inet.h>
#include <netinet/in.h>

typedef struct { int retained, released, calls; BOOL detach; CFStreamError last; } Client;
static const void *keep(const void *p) { ((Client *)p)->retained++; return p; }
static void drop(const void *p) { ((Client *)p)->released++; }
static void changed(CFNetServiceRef s, CFStreamError *error, void *p) {
  Client *c = p;
  c->calls++;
  if (error) c->last = *error;
  if (c->detach) {
    OK(CFNetServiceSetClient(s, NULL, NULL));
    EQI(c->released, 0);  // context is valid until this callback returns
  }
}
static CFNetServiceRef make(int port) {
  return CFNetServiceCreate(NULL, CFSTR("local."), CFSTR("_sample._tcp."), CFSTR("Desk"), port);
}
static void schedule(CFNetServiceRef s, Client *client) {
  CFNetServiceClientContext context = {0, client, keep, drop, NULL};
  OK(CFNetServiceSetClient(s, changed, &context));
  CFNetServiceScheduleWithRunLoop(s, CFRunLoopGetCurrent(), kCFRunLoopDefaultMode);
}
static void end(CFNetServiceRef s) {
  CFNetServiceUnscheduleFromRunLoop(s, CFRunLoopGetCurrent(), kCFRunLoopDefaultMode);
  OK(CFNetServiceSetClient(s, NULL, NULL));
  CFNetServiceCancel(s);
  CFRelease(s);
}
void CheckBonjour(void) {
  CFNetServiceRef publisher = make(4321);
  OK(publisher != NULL);
  if (!publisher) return;
  EQI(CFGetTypeID(publisher), CFNetServiceGetTypeID());
  EQ((__bridge NSString *)CFNetServiceGetDomain(publisher), @"local.");
  EQ((__bridge NSString *)CFNetServiceGetType(publisher), @"_sample._tcp.");
  EQ((__bridge NSString *)CFNetServiceGetName(publisher), @"Desk");
  NSDictionary *pairs = @{@"binary":[NSData dataWithBytes:"a\0\xff" length:3], @"text":@"hello"};
  CFDataRef txt = CFNetServiceCreateTXTDataWithDictionary(NULL, (__bridge CFDictionaryRef)pairs);
  OK(txt && CFNetServiceSetTXTData(publisher, txt));
  CFNetServiceRef copy = CFNetServiceCreateCopy(NULL, publisher);
  EQI(CFNetServiceGetPortNumber(copy), 4321);
  EQ((__bridge NSData *)CFNetServiceGetTXTData(copy), (__bridge NSData *)txt);
  CFRelease(txt);
  OK(!CFNetServiceCreateTXTDataWithDictionary(NULL, (__bridge CFDictionaryRef)@{@"k":[NSMutableData dataWithLength:255]}));
  OK(!CFNetServiceCreateDictionaryWithTXTData(NULL, (__bridge CFDataRef)[NSData dataWithBytes:"\005x" length:2]));
  __block Client published = {0}, duplicate = {0}, resolved = {0};
  schedule(publisher, &published);
  CFStreamError e = {0};
  OK(CFNetServiceRegisterWithOptions(publisher, 0, &e));
  OK(!CFNetServiceRegisterWithOptions(publisher, 0, &e));
  EQI(e.error, kCFNetServicesErrorInProgress);
  OK(Wait(3, ^BOOL { return published.calls == 1; }));
  EQI(published.last.error, 0);
  schedule(copy, &duplicate);
  OK(CFNetServiceRegisterWithOptions(copy, kCFNetServiceFlagNoAutoRename, &e));
  OK(Wait(3, ^BOOL { return duplicate.calls == 1; }));
  EQI(duplicate.last.error, kCFNetServicesErrorCollision);
  EQI(duplicate.last.domain, kCFStreamErrorDomainNetServices);
  end(copy);
  CFNetServiceRef query = make(-1);
  OK(!CFNetServiceGetAddressing(query));
  OK(CFNetServiceResolveWithTimeout(query, 2, &e));
  EQI(CFNetServiceGetPortNumber(query), 4321);
  EQ((__bridge NSString *)CFNetServiceGetTargetHost(query), @"localhost");
  NSArray *addresses = (__bridge NSArray *)CFNetServiceGetAddressing(query);
  EQI(addresses.count, 1);
  const struct sockaddr_in *address = [addresses.firstObject bytes];
  OK(address && ntohs(address->sin_port) == 4321 && ntohl(address->sin_addr.s_addr) == INADDR_LOOPBACK);
  NSDictionary *decoded = CFBridgingRelease(CFNetServiceCreateDictionaryWithTXTData(NULL, CFNetServiceGetTXTData(query)));
  EQ(decoded[@"binary"], pairs[@"binary"]);
  EQ(decoded[@"text"], [@"hello" dataUsingEncoding:NSUTF8StringEncoding]);
  resolved.detach = YES;
  schedule(query, &resolved);
  OK(CFNetServiceResolveWithTimeout(query, 2, &e));
  OK(Wait(3, ^BOOL { return resolved.calls == 1; }));
  EQI(resolved.last.error, 0);
  end(query);
  end(publisher);
  EQI(published.retained, 1);
  EQI(published.released, 1);
  EQI(resolved.released, 1);
  EQI(duplicate.released, 1);
  // A synchronous publisher remains registered until another callback cancels it.
  publisher = make(4322);
  CFRunLoopPerformBlock(CFRunLoopGetCurrent(), kCFRunLoopDefaultMode, ^{ CFNetServiceCancel(publisher); });
  OK(!CFNetServiceRegisterWithOptions(publisher, 0, &e));
  EQI(e.error, kCFNetServicesErrorCancel);
  CFRelease(publisher);
  publisher = make(0);
  __block Client reserved = {0};
  schedule(publisher, &reserved);
  OK(CFNetServiceRegisterWithOptions(publisher, 0, &e));
  OK(Wait(3, ^BOOL { return reserved.calls == 1; }));
  EQI(reserved.last.error, 0);
  query = make(-1);
  OK(!CFNetServiceResolveWithTimeout(query, 0.1, &e));
  EQI(e.error, kCFNetServicesErrorTimeout);
  CFRelease(query);
  end(publisher);
}
