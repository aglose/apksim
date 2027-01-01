// The four kinds of tags. A tag answers a command with what the control command said that it answers, or refuses it.
#import "NFC_Private.h"

@implementation ApxNFCTag
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)coder {}
- (instancetype)initWithCoder:(NSCoder *)coder { return [super init]; }  // a tag that is not there
- (id)copyWithZone:(NSZone *)zone { return self; }
- (NFCTagType)type { return _type; }
- (id<NFCReaderSession>)session { return _session; }
- (BOOL)isAvailable {
  NFCReaderSession *s = _session;
  return s.apxActive && ApxNFCPresent() == _about && _about;
}
- (id)asNFCISO15693Tag { return _type == NFCTagTypeISO15693 ? self : nil; }
- (id)asNFCISO7816Tag { return _type == NFCTagTypeISO7816Compatible ? self : nil; }
- (id)asNFCFeliCaTag { return _type == NFCTagTypeFeliCa ? self : nil; }
- (id)asNFCMiFareTag { return _type == NFCTagTypeMiFare ? self : nil; }
- (NSData *)identifier { return ApxNFCBytes(_about[@"id"]) ?: [NSData data]; }
- (NSData *)historicalBytes { return ApxNFCBytes(_about[@"historicalBytes"]); }

// Runs on the session's queue. `block` gets why nothing can be sent, or nil.
- (void)_apxDo:(void (^)(NSError *e))block {
  NFCReaderSession *s = _session;
  dispatch_async(s.sessionQueue ?: dispatch_get_main_queue(), ^{
    NSInteger e = !s.apxActive ? NFCReaderTransceiveErrorSessionInvalidated : !self.isAvailable ? NFCReaderTransceiveErrorTagConnectionLost
                  : (id)s->_connected != self ? NFCReaderTransceiveErrorTagNotConnected : -1;
    block(e < 0 ? nil : ApxNFCError(e));
  });
}
- (NSData *)_apxAnswer:(NSData *)command {
  NSDictionary *all = _about[@"answers"];
  if (![all isKindOfClass:[NSDictionary class]]) return nil;
  NSString *hex = ApxNFCHex(command);
  for (NSString *key in all) if ([ApxNFCHex(ApxNFCBytes(key)) isEqual:hex]) return ApxNFCBytes(all[key]);
  return ApxNFCBytes(all[@"*"]);
}
- (void)_apxSend:(NSData *)command done:(void (^)(NSData *answer, NSError *e))done {
  [self _apxDo:^(NSError *e) {
    NSData *answer = e ? nil : [self _apxAnswer:command];
    if (!e && !answer) apx_log([NSString stringWithFormat:@"CoreNFC: the tag has no answer to %@", ApxNFCHex(command)].UTF8String);
    done(answer ?: [NSData data], e ?: answer ? nil : ApxNFCError(NFCReaderTransceiveErrorTagResponseError));
  }];
}

// ---- NDEF ----
- (NFCNDEFMessage *)apxMessage {
  @synchronized(_about) { return _about[@"message"]; }
}
- (NSUInteger)_apxCapacity { return [_about[@"capacity"] isKindOfClass:[NSNumber class]] ? [_about[@"capacity"] unsignedIntegerValue] : 888; }  // of an NTAG216
- (BOOL)_apxWritable { return ![_about[@"writable"] isEqual:@NO]; }
- (void)queryNDEFStatusWithCompletionHandler:(void (^)(NFCNDEFStatus, NSUInteger, NSError *))done {
  [self _apxDo:^(NSError *e) {
    BOOL has = !e && [self apxMessage];
    done(!has ? NFCNDEFStatusNotSupported : [self _apxWritable] ? NFCNDEFStatusReadWrite : NFCNDEFStatusReadOnly, has ? [self _apxCapacity] : 0, e);
  }];
}
- (void)readNDEFWithCompletionHandler:(void (^)(NFCNDEFMessage *, NSError *))done {
  [self _apxDo:^(NSError *e) {
    NFCNDEFMessage *m = e ? nil : [self apxMessage];
    done(m.records.count ? m : nil, e ?: m.records.count ? nil : ApxNFCError(m ? NFCNdefReaderSessionErrorZeroLengthMessage : NFCReaderErrorUnsupportedFeature));
  }];
}
- (void)writeNDEF:(NFCNDEFMessage *)message completionHandler:(void (^)(NSError *))done {
  [self _apxDo:^(NSError *e) {
    if (!e && (![self apxMessage] || ![self _apxWritable])) e = ApxNFCError(NFCNdefReaderSessionErrorTagNotWritable);
    if (!e && message.length > [self _apxCapacity]) e = ApxNFCError(NFCNdefReaderSessionErrorTagSizeTooSmall);
    if (!e) @synchronized(self->_about) { self->_about[@"message"] = [[NFCNDEFMessage alloc] initWithNDEFRecords:message.records]; }
    done(e);
  }];
}
- (void)writeLockWithCompletionHandler:(void (^)(NSError *))done {
  [self _apxDo:^(NSError *e) {
    if (!e && (![self apxMessage] || ![self _apxWritable])) e = ApxNFCError(NFCNdefReaderSessionErrorTagUpdateFailure);
    if (!e) @synchronized(self->_about) { self->_about[@"writable"] = @NO; }
    done(e);
  }];
}
@end

// ---- ISO 7816 and MIFARE ----
@interface ApxNFC7816 : ApxNFCTag <NFCISO7816Tag>
@end
static NSArray *listed(NSString *key) {
  id all = [NSBundle.mainBundle objectForInfoDictionaryKey:key];
  return [all isKindOfClass:[NSArray class]] ? [all valueForKey:@"uppercaseString"] : @[];
}
static NSString *const kSelectable = @"com.apple.developer.nfc.readersession.iso7816.select-identifiers";
static NSData *bytesOf(NFCISO7816APDU *a) {
  uint8_t head[] = {a.instructionClass, a.instructionCode, a.p1Parameter, a.p2Parameter};
  NSMutableData *d = [NSMutableData dataWithBytes:head length:4];
  NSUInteger n = a.data.length;
  NSInteger le = a.expectedResponseLength;
  BOOL extended = n > 255 || le > 256;
  uint8_t zero = 0, lc[] = {(uint8_t)(n >> 8), (uint8_t)n}, e[] = {(uint8_t)(le >> 8), (uint8_t)le};
  if (extended) [d appendBytes:&zero length:1];
  if (n) {
    [d appendBytes:extended ? lc : lc + 1 length:extended ? 2 : 1];
    [d appendData:a.data];
  }
  if (le > 0) [d appendBytes:extended ? e : e + 1 length:extended ? 2 : 1];
  return d;
}
@implementation ApxNFC7816
@dynamic identifier, historicalBytes;
- (NSString *)initialSelectedAID { return _aid ?: @""; }
- (NSData *)applicationData { return nil; }
- (BOOL)proprietaryApplicationDataCoding { return NO; }
- (BOOL)supportsPACE { return NO; }
- (void)sendCommandAPDU:(NFCISO7816APDU *)a completionHandler:(void (^)(NSData *, uint8_t, uint8_t, NSError *))done {
  [self _apxDo:^(NSError *e) {
    NSData *none = [NSData data];
    if (e) return done(none, 0, 0, e);
    if (a.instructionCode == 0xA4 && a.p1Parameter == 4 && ![listed(kSelectable) containsObject:ApxNFCHex(a.data)])
      return done(none, 0, 0, ApxNFCError(NFCReaderErrorSecurityViolation));
    NSData *answer = [self _apxAnswer:bytesOf(a)];
    NSUInteger n = answer.length;
    if (n < 2) {  // "instruction code not supported"
      apx_log([NSString stringWithFormat:@"CoreNFC: the tag has no answer to %@", ApxNFCHex(bytesOf(a))].UTF8String);
      return done(none, 0x6D, 0, nil);
    }
    const uint8_t *b = answer.bytes;
    done([answer subdataWithRange:NSMakeRange(0, n - 2)], b[n - 2], b[n - 1], nil);
  }];
}
@end
@interface ApxNFCMiFare : ApxNFC7816 <NFCMiFareTag>
@end
@implementation ApxNFCMiFare
@dynamic identifier, historicalBytes;
- (NFCMiFareFamily)mifareFamily {
  NSUInteger i = [@[ @"unknown", @"ultralight", @"plus", @"desfire" ] indexOfObject:_about[@"family"] ?: @"ultralight"];
  return i == NSNotFound ? NFCMiFareUnknown : (NFCMiFareFamily)i;
}
- (void)sendMiFareCommand:(NSData *)command completionHandler:(void (^)(NSData *, NSError *))done { [self _apxSend:command done:done]; }
- (void)sendMiFareISO7816Command:(NFCISO7816APDU *)a completionHandler:(void (^)(NSData *, uint8_t, uint8_t, NSError *))done {
  [self sendCommandAPDU:a completionHandler:done];
}
@end

// ---- ISO 15693 ----
@interface ApxNFC15693 : ApxNFCTag <NFCISO15693Tag>
@end
#define REFUSE(...) [self _apxDo:^(NSError *e) { done(__VA_ARGS__ e ?: ApxNFCError(NFCReaderErrorUnsupportedFeature)); }]
@implementation ApxNFC15693
@dynamic identifier;
- (NSUInteger)icManufacturerCode {
  NSData *d = self.identifier;
  return d.length == 8 ? ((const uint8_t *)d.bytes)[1] : 0;
}
- (NSData *)icSerialNumber {
  NSData *d = self.identifier;
  return d.length == 8 ? [d subdataWithRange:NSMakeRange(2, 6)] : [NSData data];
}
- (NSArray *)_apxBlocks { return [_about[@"blocks"] isKindOfClass:[NSArray class]] ? _about[@"blocks"] : @[]; }
- (void)_apxRead:(NSRange)range done:(void (^)(NSArray<NSData *> *, NSError *))done {
  [self _apxDo:^(NSError *e) {
    NSMutableArray *found = [NSMutableArray array];
    @synchronized(self->_about) {
      NSArray *all = [self _apxBlocks];
      if (!e && (range.location > all.count || range.length > all.count - range.location || !range.length)) e = ApxNFCError(NFCReaderTransceiveErrorTagResponseError);
      if (!e) for (id b in [all subarrayWithRange:range]) [found addObject:ApxNFCBytes(b) ?: [NSData data]];
    }
    done(found, e);
  }];
}
- (void)_apxWrite:(NSRange)range blocks:(NSArray<NSData *> *)blocks done:(void (^)(NSError *))done {
  [self _apxDo:^(NSError *e) {
    @synchronized(self->_about) {
      NSArray *all = [self _apxBlocks];
      if (!e && (range.location > all.count || range.length > all.count - range.location || range.length != blocks.count || ![self _apxWritable]))
        e = ApxNFCError(NFCReaderTransceiveErrorTagResponseError);
      for (NSUInteger i = 0; !e && i < blocks.count; i++)
        if (blocks[i].length != ApxNFCBytes(all[range.location + i]).length) e = ApxNFCError(NFCReaderErrorInvalidParameterLength);
      if (!e) {
        NSMutableArray *new = [all mutableCopy];
        [blocks enumerateObjectsUsingBlock:^(NSData *b, NSUInteger i, BOOL *stop) { new[range.location + i] = ApxNFCHex(b); }];
        self->_about[@"blocks"] = new;
      }
    }
    done(e);
  }];
}
- (void)getSystemInfoAndUIDWithRequestFlag:(NFCISO15693RequestFlag)flags
                         completionHandler:(void (^)(NSData *, NSInteger, NSInteger, NSInteger, NSInteger, NSInteger, NSError *))done {
  [self _apxDo:^(NSError *e) {
    NSArray *all = [self _apxBlocks];
    if (e) done([NSData data], -1, -1, -1, -1, -1, e);
    else done(self.identifier, 0, 0, (NSInteger)ApxNFCBytes(all.firstObject).length, (NSInteger)all.count, 0, nil);
  }];
}
- (void)getSystemInfoWithRequestFlag:(NFCISO15693RequestFlag)flags completionHandler:(void (^)(NSInteger, NSInteger, NSInteger, NSInteger, NSInteger, NSError *))done {
  [self getSystemInfoAndUIDWithRequestFlag:flags completionHandler:^(NSData *uid, NSInteger dsfid, NSInteger afi, NSInteger size, NSInteger count, NSInteger ic, NSError *e) {
    done(dsfid, afi, size, count, ic, e);
  }];
}
- (void)readSingleBlockWithRequestFlags:(NFCISO15693RequestFlag)flags blockNumber:(uint8_t)n completionHandler:(void (^)(NSData *, NSError *))done {
  [self extendedReadSingleBlockWithRequestFlags:flags blockNumber:n completionHandler:done];
}
- (void)extendedReadSingleBlockWithRequestFlags:(NFCISO15693RequestFlag)flags blockNumber:(NSInteger)n completionHandler:(void (^)(NSData *, NSError *))done {
  [self _apxRead:NSMakeRange((NSUInteger)n, 1) done:^(NSArray<NSData *> *b, NSError *e) { done(b.firstObject ?: [NSData data], e); }];
}
- (void)writeSingleBlockWithRequestFlags:(NFCISO15693RequestFlag)flags blockNumber:(uint8_t)n dataBlock:(NSData *)b completionHandler:(void (^)(NSError *))done {
  [self extendedWriteSingleBlockWithRequestFlags:flags blockNumber:n dataBlock:b completionHandler:done];
}
- (void)extendedWriteSingleBlockWithRequestFlags:(NFCISO15693RequestFlag)flags blockNumber:(NSInteger)n dataBlock:(NSData *)b
                               completionHandler:(void (^)(NSError *))done {
  [self _apxWrite:NSMakeRange((NSUInteger)n, 1) blocks:@[ b ] done:done];
}
- (void)readMultipleBlocksWithRequestFlags:(NFCISO15693RequestFlag)flags blockRange:(NSRange)r completionHandler:(void (^)(NSArray<NSData *> *, NSError *))done {
  [self _apxRead:r done:done];
}
- (void)extendedReadMultipleBlocksWithRequestFlags:(NFCISO15693RequestFlag)flags blockRange:(NSRange)r
                                 completionHandler:(void (^)(NSArray<NSData *> *, NSError *))done {
  [self _apxRead:r done:done];
}
- (void)fastReadMultipleBlocksWithRequestFlag:(NFCISO15693RequestFlag)flags blockRange:(NSRange)r completionHandler:(void (^)(NSArray<NSData *> *, NSError *))done {
  [self _apxRead:r done:done];
}
- (void)extendedFastReadMultipleBlocksWithRequestFlag:(NFCISO15693RequestFlag)flags blockRange:(NSRange)r
                                    completionHandler:(void (^)(NSArray<NSData *> *, NSError *))done {
  [self _apxRead:r done:done];
}
- (void)readMultipleBlocksWithConfiguration:(NFCISO15693ReadMultipleBlocksConfiguration *)c completionHandler:(void (^)(NSData *, NSError *))done {
  [self _apxRead:c.range done:^(NSArray<NSData *> *blocks, NSError *e) {
    NSMutableData *d = [NSMutableData data];
    for (NSData *b in blocks) [d appendData:b];
    done(d, e);
  }];
}
- (void)writeMultipleBlocksWithRequestFlags:(NFCISO15693RequestFlag)flags blockRange:(NSRange)r dataBlocks:(NSArray<NSData *> *)b
                          completionHandler:(void (^)(NSError *))done {
  [self _apxWrite:r blocks:b done:done];
}
- (void)extendedWriteMultipleBlocksWithRequestFlags:(NFCISO15693RequestFlag)flags blockRange:(NSRange)r dataBlocks:(NSArray<NSData *> *)b
                                  completionHandler:(void (^)(NSError *))done {
  [self _apxWrite:r blocks:b done:done];
}
// A command is its code and what follows it.
static NSData *command(NSInteger code, NSData *parameters) {
  uint8_t c = (uint8_t)code;
  NSMutableData *d = [NSMutableData dataWithBytes:&c length:1];
  if (parameters) [d appendData:parameters];
  return d;
}
- (void)customCommandWithRequestFlag:(NFCISO15693RequestFlag)flags customCommandCode:(NSInteger)code customRequestParameters:(NSData *)parameters
                   completionHandler:(void (^)(NSData *, NSError *))done {
  [self _apxSend:command(code, parameters) done:done];
}
- (void)sendCustomCommandWithConfiguration:(NFCISO15693CustomCommandConfiguration *)c completionHandler:(void (^)(NSData *, NSError *))done {
  [self _apxSend:command((NSInteger)c.customCommandCode, c.requestParameters) done:done];
}
- (void)sendRequestWithFlag:(NSInteger)flags commandCode:(NSInteger)code data:(NSData *)data
          completionHandler:(void (^)(NFCISO15693ResponseFlag, NSData *, NSError *))done {
  [self _apxSend:command(code, data) done:^(NSData *answer, NSError *e) { done(e ? NFCISO15693ResponseFlagError : 0, answer, e); }];
}
- (void)selectWithRequestFlags:(NFCISO15693RequestFlag)flags completionHandler:(void (^)(NSError *))done { [self _apxDo:done]; }
- (void)stayQuietWithCompletionHandler:(void (^)(NSError *))done { [self _apxDo:done]; }
- (void)resetToReadyWithRequestFlags:(NFCISO15693RequestFlag)flags completionHandler:(void (^)(NSError *))done { [self _apxDo:done]; }
// What the tag of the control command has no part of.
- (void)lockBlockWithRequestFlags:(NFCISO15693RequestFlag)f blockNumber:(uint8_t)n completionHandler:(void (^)(NSError *))done { REFUSE(); }
- (void)extendedLockBlockWithRequestFlags:(NFCISO15693RequestFlag)f blockNumber:(NSInteger)n completionHandler:(void (^)(NSError *))done { REFUSE(); }
- (void)getMultipleBlockSecurityStatusWithRequestFlag:(NFCISO15693RequestFlag)f blockRange:(NSRange)r
                                    completionHandler:(void (^)(NSArray<NSNumber *> *, NSError *))done { REFUSE(@[], ); }
- (void)extendedGetMultipleBlockSecurityStatusWithRequestFlag:(NFCISO15693RequestFlag)f blockRange:(NSRange)r
                                            completionHandler:(void (^)(NSArray<NSNumber *> *, NSError *))done { REFUSE(@[], ); }
- (void)writeAFIWithRequestFlag:(NFCISO15693RequestFlag)f afi:(uint8_t)afi completionHandler:(void (^)(NSError *))done { REFUSE(); }
- (void)lockAFIWithRequestFlag:(NFCISO15693RequestFlag)f completionHandler:(void (^)(NSError *))done { REFUSE(); }
- (void)writeDSFIDWithRequestFlag:(NFCISO15693RequestFlag)f dsfid:(uint8_t)dsfid completionHandler:(void (^)(NSError *))done { REFUSE(); }
- (void)lockDFSIDWithRequestFlag:(NFCISO15693RequestFlag)f completionHandler:(void (^)(NSError *))done { REFUSE(); }
- (void)lockDSFIDWithRequestFlag:(NFCISO15693RequestFlag)f completionHandler:(void (^)(NSError *))done { REFUSE(); }
- (void)challengeWithRequestFlags:(NFCISO15693RequestFlag)f cryptoSuiteIdentifier:(NSInteger)suite message:(NSData *)m
                completionHandler:(void (^)(NSError *))done { REFUSE(); }
- (void)authenticateWithRequestFlags:(NFCISO15693RequestFlag)f cryptoSuiteIdentifier:(NSInteger)suite message:(NSData *)m
                   completionHandler:(void (^)(NFCISO15693ResponseFlag, NSData *, NSError *))done { REFUSE(NFCISO15693ResponseFlagError, [NSData data], ); }
- (void)keyUpdateWithRequestFlags:(NFCISO15693RequestFlag)f keyIdentifier:(NSInteger)key message:(NSData *)m
                completionHandler:(void (^)(NFCISO15693ResponseFlag, NSData *, NSError *))done { REFUSE(NFCISO15693ResponseFlagError, [NSData data], ); }
- (void)readBufferWithRequestFlags:(NFCISO15693RequestFlag)f completionHandler:(void (^)(NFCISO15693ResponseFlag, NSData *, NSError *))done {
  REFUSE(NFCISO15693ResponseFlagError, [NSData data], );
}
@end

// ---- FeliCa ----
@interface ApxNFCFeliCa : ApxNFCTag <NFCFeliCaTag>
@end
@implementation ApxNFCFeliCa
- (NSData *)currentSystemCode { return ApxNFCBytes(_about[@"systemCode"]) ?: [NSData data]; }
- (NSData *)currentIDm { return self.identifier; }
- (void)sendFeliCaCommandPacket:(NSData *)packet completionHandler:(void (^)(NSData *, NSError *))done { [self _apxSend:packet done:done]; }
- (void)pollingWithSystemCode:(NSData *)code requestCode:(NFCFeliCaPollingRequestCode)request timeSlot:(NFCFeliCaPollingTimeSlot)slot
            completionHandler:(void (^)(NSData *, NSData *, NSError *))done {
  [self _apxDo:^(NSError *e) {
    NSData *none = [NSData data];
    done(e ? none : ApxNFCBytes(self->_about[@"pmm"]) ?: none, !e && request == NFCFeliCaPollingRequestCodeSystemCode ? self.currentSystemCode : none, e);
  }];
}
- (void)requestSystemCodeWithCompletionHandler:(void (^)(NSArray<NSData *> *, NSError *))done {
  [self _apxDo:^(NSError *e) { done(e ? @[] : @[ self.currentSystemCode ], e); }];
}
- (void)requestResponseWithCompletionHandler:(void (^)(NSInteger, NSError *))done { [self _apxDo:^(NSError *e) { done(0, e); }]; }
- (void)resetModeWithCompletionHandler:(void (^)(NSInteger, NSInteger, NSError *))done { [self _apxDo:^(NSError *e) { done(e ? -1 : 0, e ? -1 : 0, e); }]; }
// These would need the tag's files: sendFeliCaCommandPacket is answered from the control command.
- (void)requestServiceWithNodeCodeList:(NSArray<NSData *> *)nodes completionHandler:(void (^)(NSArray<NSData *> *, NSError *))done { REFUSE(@[], ); }
- (void)requestServiceV2WithNodeCodeList:(NSArray<NSData *> *)nodes
                       completionHandler:(void (^)(NSInteger, NSInteger, NFCFeliCaEncryptionId, NSArray<NSData *> *, NSArray<NSData *> *, NSError *))done {
  REFUSE(-1, -1, NFCFeliCaEncryptionIdAES, @[], @[], );
}
- (void)requestSpecificationVersionWithCompletionHandler:(void (^)(NSInteger, NSInteger, NSData *, NSData *, NSError *))done {
  REFUSE(-1, -1, [NSData data], [NSData data], );
}
- (void)readWithoutEncryptionWithServiceCodeList:(NSArray<NSData *> *)services blockList:(NSArray<NSData *> *)blocks
                               completionHandler:(void (^)(NSInteger, NSInteger, NSArray<NSData *> *, NSError *))done { REFUSE(-1, -1, @[], ); }
- (void)writeWithoutEncryptionWithServiceCodeList:(NSArray<NSData *> *)services blockList:(NSArray<NSData *> *)blocks blockData:(NSArray<NSData *> *)data
                                completionHandler:(void (^)(NSInteger, NSInteger, NSError *))done { REFUSE(-1, -1, ); }
@end

@implementation ApxNFCTag (Kinds)
+ (ApxNFCTag *)tagAbout:(NSMutableDictionary *)about session:(NFCReaderSession *)session {
  NSUInteger kind = [@[ @"iso15693", @"iso7816", @"felica", @"mifare" ] indexOfObject:about[@"type"] ?: @"mifare"];
  Class kinds[] = {[ApxNFC15693 class], [ApxNFC7816 class], [ApxNFCFeliCa class], [ApxNFCMiFare class]};
  if (kind == NSNotFound) return nil;
  ApxNFCTag *t = [kinds[kind] new];
  t->_about = about;
  t->_type = (NFCTagType)kind;
  t->_session = session;
  return t;
}
@end
