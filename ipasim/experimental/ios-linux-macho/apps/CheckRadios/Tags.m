// A watch and NFC tags.
#import <CoreNFC/CoreNFC.h>
#import <WatchConnectivity/WatchConnectivity.h>
#import "Radios.h"

@interface Wrist : NSObject <WCSessionDelegate>
@end
@implementation Wrist
- (void)session:(WCSession *)s activationDidCompleteWithState:(WCSessionActivationState)state error:(NSError *)e {
  say(@"watch %ld %@ paired=%d installed=%d reachable=%d", (long)state, why(e), s.paired, s.watchAppInstalled, s.reachable);
}
- (void)sessionDidBecomeInactive:(WCSession *)s { say(@"watch inactive"); }
- (void)sessionDidDeactivate:(WCSession *)s {
  say(@"watch off");
  [s activateSession];
}
- (void)sessionWatchStateDidChange:(WCSession *)s { say(@"watch changed paired=%d installed=%d face=%d", s.paired, s.watchAppInstalled, s.complicationEnabled); }
- (void)sessionReachabilityDidChange:(WCSession *)s { say(@"watch reachable=%d", s.reachable); }
- (void)session:(WCSession *)s didReceiveMessage:(NSDictionary *)m { say(@"watch says %@", m[@"hello"]); }
- (void)session:(WCSession *)s didReceiveMessage:(NSDictionary *)m replyHandler:(void (^)(NSDictionary<NSString *, id> *))reply { reply(@{@"twice" : @([m[@"n"] intValue] * 2)}); }
- (void)session:(WCSession *)s didReceiveApplicationContext:(NSDictionary *)c { say(@"watch context %@ %d", c[@"page"], [s.receivedApplicationContext isEqual:c]); }
- (void)session:(WCSession *)s didReceiveFile:(WCSessionFile *)f { say(@"watch file %@ %@", f.fileURL.lastPathComponent, [NSString stringWithContentsOfURL:f.fileURL encoding:4 error:NULL]); }
- (void)session:(WCSession *)s didFinishUserInfoTransfer:(WCSessionUserInfoTransfer *)t error:(NSError *)e {
  say(@"info sent %@ left=%lu", why(e), (unsigned long)s.outstandingUserInfoTransfers.count);
}
- (void)session:(WCSession *)s didFinishFileTransfer:(WCSessionFileTransfer *)t error:(NSError *)e { say(@"file sent %@ %g", why(e), t.progress.fractionCompleted); }
@end

@interface Reader : NSObject <NFCNDEFReaderSessionDelegate>
@property BOOL writes;
@end
@interface Cards : NSObject <NFCTagReaderSessionDelegate>
@end
static void about(NFCNDEFMessage *m) {
  for (NFCNDEFPayload *p in m.records) {
    NSLocale *l = nil;
    NSString *t = [p wellKnownTypeTextPayloadWithLocale:&l];
    say(@"record %d %@", p.typeNameFormat, p.wellKnownTypeURIPayload ?: [NSString stringWithFormat:@"%@ %@", t, l.localeIdentifier]);
  }
}
@implementation Reader
- (void)readerSessionDidBecomeActive:(NFCNDEFReaderSession *)s { say(@"scanning"); }
- (void)readerSession:(NFCNDEFReaderSession *)s didDetectNDEFs:(NSArray<NFCNDEFMessage *> *)ms { about(ms[0]); }
- (void)readerSession:(NFCNDEFReaderSession *)s didInvalidateWithError:(NSError *)e { say(@"scan over %@", why(e)); }
@end
@interface Writer : Reader
@end
@implementation Writer
- (void)readerSession:(NFCNDEFReaderSession *)s didDetectTags:(NSArray<id<NFCNDEFTag>> *)tags {
  id<NFCNDEFTag> t = tags[0];
  [t readNDEFWithCompletionHandler:^(NFCNDEFMessage *m, NSError *e) { say(@"unconnected %@", why(e)); }];
  [s connectToTag:t completionHandler:^(NSError *e) {
    [t queryNDEFStatusWithCompletionHandler:^(NFCNDEFStatus status, NSUInteger capacity, NSError *e) {
      say(@"status %ld %lu", (long)status, (unsigned long)capacity);
      NFCNDEFMessage *m = [[NFCNDEFMessage alloc] initWithNDEFRecords:@[ [NFCNDEFPayload wellKnownTypeTextPayloadWithString:@"Grüße" locale:[NSLocale localeWithLocaleIdentifier:@"de"]] ]];
      [t writeNDEF:m completionHandler:^(NSError *e) {
        say(@"written %@ %lu", why(e), (unsigned long)m.length);
        [t writeLockWithCompletionHandler:^(NSError *e) {
          [t writeNDEF:m completionHandler:^(NSError *e) {
            say(@"locked %@", why(e));
            s.alertMessage = @"Done";
            [s invalidateSession];
          }];
        }];
      }];
    }];
  }];
}
@end
@implementation Cards
- (void)tagReaderSessionDidBecomeActive:(NFCTagReaderSession *)s {}
- (void)tagReaderSession:(NFCTagReaderSession *)s didDetectTags:(NSArray<id<NFCTag>> *)tags {
  id<NFCTag> t = tags[0];
  [s connectToTag:t completionHandler:^(NSError *e) {
    say(@"tag %lu %@ available=%d", (unsigned long)t.type, why(e), t.available);
    id<NFCISO15693Tag> v = [t asNFCISO15693Tag];
    if (v) [v readMultipleBlocksWithRequestFlags:NFCISO15693RequestFlagHighDataRate blockRange:NSMakeRange(0, 2) completionHandler:^(NSArray<NSData *> *b, NSError *e) {
      say(@"blocks %@ %@ maker=%lu", text(b[0]), text(b[1]), (unsigned long)v.icManufacturerCode);
      [v writeSingleBlockWithRequestFlags:0 blockNumber:1 dataBlock:[@"WXYZ" dataUsingEncoding:4] completionHandler:^(NSError *e) {
        say(@"block written %@", why(e));
        [v readSingleBlockWithRequestFlags:0 blockNumber:9 completionHandler:^(NSData *d, NSError *e) {
          say(@"block 9 %@", why(e));
          [s invalidateSession];
        }];
      }];
    }];
    id<NFCMiFareTag> m = [t asNFCMiFareTag];
    if (m) {
      const uint8_t bytes[] = {0x90, 0x60, 0, 0, 0};
      NFCISO7816APDU *a = [[NFCISO7816APDU alloc] initWithData:[NSData dataWithBytes:bytes length:5]];
      [m sendMiFareISO7816Command:a completionHandler:^(NSData *d, uint8_t sw1, uint8_t sw2, NSError *e) {
        say(@"answer %@ %02x%02x family=%lu le=%ld", text(d), sw1, sw2, (unsigned long)m.mifareFamily, (long)a.expectedResponseLength);
        [s invalidateSession];
      }];
    }
  }];
}
- (void)tagReaderSession:(NFCTagReaderSession *)s didInvalidateWithError:(NSError *)e { say(@"cards over %@", why(e)); }
@end

void tags(void) {
  static Wrist *wrist;
  static id reader;
  on(@"watch", ^(NSString *a) {
    WCSession *s = WCSession.defaultSession;
    NSError *e = nil;
    [s updateApplicationContext:@{} error:&e];
    say(@"watch early %d %@", WCSession.isSupported, why(e));
    s.delegate = wrist = [Wrist new];
    [s activateSession];
  });
  on(@"tell", ^(NSString *a) {
    NSDictionary *m = @{@"q" : a.length ? a : NSNull.null};
    [WCSession.defaultSession sendMessage:m replyHandler:^(NSDictionary *r) { say(@"answer %@", r[@"a"]); } errorHandler:^(NSError *e) { say(@"not told %@", why(e)); }];
  });
  on(@"telldata", ^(NSString *a) {
    [WCSession.defaultSession sendMessageData:[a dataUsingEncoding:4] replyHandler:^(NSData *d) { say(@"data answer %@", text(d)); } errorHandler:nil];
  });
  on(@"info", ^(NSString *a) {
    WCSession *s = WCSession.defaultSession;
    NSError *e = nil;
    say(@"context %d %@", [s updateApplicationContext:@{@"page" : @3} error:&e], why(e));
    [s transferUserInfo:@{@"d" : [@"ab" dataUsingEncoding:4]}];
    NSURL *u = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingString:@"note.txt"]];
    [@"hello" writeToURL:u atomically:YES encoding:4 error:NULL];
    [s transferFile:u metadata:@{@"k" : @1}];
  });
  on(@"nfc", ^(NSString *a) {
    if (!NFCNDEFReaderSession.readingAvailable) return say(@"no reader");
    NFCNDEFReaderSession *s = [[NFCNDEFReaderSession alloc] initWithDelegate:reader = a.length ? [Writer new] : [Reader new] queue:nil invalidateAfterFirstRead:!a.length];
    s.alertMessage = @"Hold it near the poster";
    [s beginSession];
  });
  on(@"cards", ^(NSString *a) {
    NFCTagReaderSession *s = [[NFCTagReaderSession alloc] initWithPollingOption:NFCPollingISO15693 | NFCPollingISO14443 delegate:reader = [Cards new] queue:dispatch_get_main_queue()];
    [s beginSession];
  });
}
