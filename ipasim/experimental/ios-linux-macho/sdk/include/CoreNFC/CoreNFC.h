#ifndef APX_CORENFC_H
#define APX_CORENFC_H
#import <Foundation/Foundation.h>
// NFCTypeNameFormat is the TNF field of an NDEF record; the flags of ISO 15693 and the time slots of FeliCa polling are
// those of their specifications.
NS_ASSUME_NONNULL_BEGIN
@class NFCNDEFReaderSession, NFCTagReaderSession, NFCPaymentTagReaderSession, NFCVASReaderSession,
    NFCVASCommandConfiguration, NFCVASResponse, NFCReaderSession, NFCISO7816APDU, NFCTagCommandConfiguration,
    NFCNDEFMessage, NFCNDEFPayload, NFCISO15693CustomCommandConfiguration, NFCISO15693ReadMultipleBlocksConfiguration,
    NFCISO15693ReaderSession, NFCTagReaderSessionConfiguration;
@protocol NFCNDEFReaderSessionDelegate, NFCTagReaderSessionDelegate, NFCVASReaderSessionDelegate, NFCReaderSession,
    NFCISO7816Tag, NFCISO15693Tag, NFCFeliCaTag, NFCMiFareTag, NFCNDEFTag, NFCReaderSessionDelegate, NFCTag;
FOUNDATION_EXPORT NSErrorDomain const NFCErrorDomain;
typedef NS_OPTIONS(NSInteger, NFCPollingOption) {
  NFCPollingISO14443 = 1 << 0,
  NFCPollingISO15693 = 1 << 1,
  NFCPollingISO18092 = 1 << 2,
  NFCPollingPACE = 1 << 3,
} NS_SWIFT_NAME(NFCTagReaderSession.PollingOption);
typedef NS_ENUM(NSUInteger, NFCMiFareFamily) {
  NFCMiFareUnknown,
  NFCMiFareUltralight,
  NFCMiFarePlus,
  NFCMiFareDESFire NS_SWIFT_NAME(desfire),
};
typedef NS_ENUM(NSUInteger, NFCNDEFStatus) {
  NFCNDEFStatusNotSupported,
  NFCNDEFStatusReadOnly,
  NFCNDEFStatusReadWrite,
};
typedef NS_ENUM(uint8_t, NFCTypeNameFormat) {
  NFCTypeNameFormatEmpty = 0x00,
  NFCTypeNameFormatNFCWellKnown = 0x01,
  NFCTypeNameFormatMedia = 0x02,
  NFCTypeNameFormatAbsoluteURI = 0x03,
  NFCTypeNameFormatNFCExternal = 0x04,
  NFCTypeNameFormatUnknown = 0x05,
  NFCTypeNameFormatUnchanged = 0x06,
};
typedef NS_ERROR_ENUM(NFCErrorDomain, NFCReaderError) {
  NFCReaderSessionInvalidationErrorFirstNDEFTagRead NS_SWIFT_NAME(readerSessionInvalidationErrorFirstNDEFTagRead),
  NFCReaderSessionInvalidationErrorSessionTerminatedUnexpectedly
      NS_SWIFT_NAME(readerSessionInvalidationErrorSessionTerminatedUnexpectedly),
  NFCReaderSessionInvalidationErrorSessionTimeout NS_SWIFT_NAME(readerSessionInvalidationErrorSessionTimeout),
  NFCReaderSessionInvalidationErrorSystemIsBusy NS_SWIFT_NAME(readerSessionInvalidationErrorSystemIsBusy),
  NFCReaderSessionInvalidationErrorUserCanceled NS_SWIFT_NAME(readerSessionInvalidationErrorUserCanceled),
  NFCNdefReaderSessionErrorTagNotWritable,
  NFCNdefReaderSessionErrorTagSizeTooSmall,
  NFCNdefReaderSessionErrorTagUpdateFailure,
  NFCNdefReaderSessionErrorZeroLengthMessage,
  NFCReaderTransceiveErrorRetryExceeded NS_SWIFT_NAME(readerTransceiveErrorRetryExceeded),
  NFCReaderTransceiveErrorTagConnectionLost NS_SWIFT_NAME(readerTransceiveErrorTagConnectionLost),
  NFCReaderTransceiveErrorTagNotConnected NS_SWIFT_NAME(readerTransceiveErrorTagNotConnected),
  NFCReaderTransceiveErrorTagResponseError NS_SWIFT_NAME(readerTransceiveErrorTagResponseError),
  NFCReaderTransceiveErrorSessionInvalidated NS_SWIFT_NAME(readerTransceiveErrorSessionInvalidated),
  NFCReaderTransceiveErrorPacketTooLong NS_SWIFT_NAME(readerTransceiveErrorPacketTooLong),
  NFCTagCommandConfigurationErrorInvalidParameters,
  NFCReaderErrorUnsupportedFeature NS_SWIFT_NAME(readerErrorUnsupportedFeature),
  NFCReaderErrorInvalidParameter NS_SWIFT_NAME(readerErrorInvalidParameter),
  NFCReaderErrorInvalidParameterLength NS_SWIFT_NAME(readerErrorInvalidParameterLength),
  NFCReaderErrorParameterOutOfBound NS_SWIFT_NAME(readerErrorParameterOutOfBound),
  NFCReaderErrorRadioDisabled NS_SWIFT_NAME(readerErrorRadioDisabled),
  NFCReaderErrorSecurityViolation NS_SWIFT_NAME(readerErrorSecurityViolation),
  NFCPaymentTagReaderSessionErrorLocationAuthorizationDenied,
  NFCPaymentTagReaderSessionErrorLocationServiceRestricted,
  NFCPaymentTagReaderSessionErrorOnDeviceLocationUnavailable,
  NFCReaderErrorAccessNotAccepted NS_SWIFT_NAME(readerErrorAccessNotAccepted),
  NFCReaderErrorIneligible NS_SWIFT_NAME(readerErrorIneligible),
};
typedef NS_ENUM(NSInteger, NFCFeliCaEncryptionId) {
  NFCFeliCaEncryptionIdAES NS_SWIFT_NAME(AES),
  NFCFeliCaEncryptionIdAES_DES NS_SWIFT_NAME(AES_DES),
  EncryptionIdAES NS_SWIFT_NAME(aes) = NFCFeliCaEncryptionIdAES,
  EncryptionIdAES_DES NS_SWIFT_NAME(aes_des) = NFCFeliCaEncryptionIdAES_DES,
};
typedef NS_ENUM(NSInteger, NFCFeliCaPollingRequestCode) {
  NFCFeliCaPollingRequestCodeNoRequest = 0,
  NFCFeliCaPollingRequestCodeSystemCode = 1,
  NFCFeliCaPollingRequestCodeCommunicationPerformance = 2,
  PollingRequestCodeNoRequest NS_SWIFT_NAME(PollingRequestCodeNoRequest) = NFCFeliCaPollingRequestCodeNoRequest,
  PollingRequestCodeSystemCode NS_SWIFT_NAME(PollingRequestCodeSystemCode) = NFCFeliCaPollingRequestCodeSystemCode,
  PollingRequestCodeCommunicationPerformance NS_SWIFT_NAME(PollingRequestCodeCommunicationPerformance)
      = NFCFeliCaPollingRequestCodeCommunicationPerformance,
};
typedef NS_ENUM(NSInteger, NFCFeliCaPollingTimeSlot) {
  NFCFeliCaPollingTimeSlotMax1 = 0,
  NFCFeliCaPollingTimeSlotMax2 = 1,
  NFCFeliCaPollingTimeSlotMax4 = 3,
  NFCFeliCaPollingTimeSlotMax8 = 7,
  NFCFeliCaPollingTimeSlotMax16 = 15,
  PollingTimeSlotMax1 NS_SWIFT_NAME(PollingTimeSlotMax1) = NFCFeliCaPollingTimeSlotMax1,
  PollingTimeSlotMax2 NS_SWIFT_NAME(PollingTimeSlotMax2) = NFCFeliCaPollingTimeSlotMax2,
  PollingTimeSlotMax4 NS_SWIFT_NAME(PollingTimeSlotMax4) = NFCFeliCaPollingTimeSlotMax4,
  PollingTimeSlotMax8 NS_SWIFT_NAME(PollingTimeSlotMax8) = NFCFeliCaPollingTimeSlotMax8,
  PollingTimeSlotMax16 NS_SWIFT_NAME(PollingTimeSlotMax16) = NFCFeliCaPollingTimeSlotMax16,
};
typedef NS_OPTIONS(uint8_t, NFCISO15693RequestFlag) {
  NFCISO15693RequestFlagDualSubCarriers = 1 << 0,
  NFCISO15693RequestFlagHighDataRate = 1 << 1,
  NFCISO15693RequestFlagProtocolExtension = 1 << 3,
  NFCISO15693RequestFlagSelect = 1 << 4,
  NFCISO15693RequestFlagAddress = 1 << 5,
  NFCISO15693RequestFlagOption = 1 << 6,
  NFCISO15693RequestFlagCommandSpecificBit8 = 1 << 7,
  RequestFlagDualSubCarriers NS_SWIFT_NAME(RequestFlagDualSubCarriers) = NFCISO15693RequestFlagDualSubCarriers,
  RequestFlagHighDataRate NS_SWIFT_NAME(RequestFlagHighDataRate) = NFCISO15693RequestFlagHighDataRate,
  RequestFlagProtocolExtension NS_SWIFT_NAME(RequestFlagProtocolExtension) = NFCISO15693RequestFlagProtocolExtension,
  RequestFlagSelect NS_SWIFT_NAME(RequestFlagSelect) = NFCISO15693RequestFlagSelect,
  RequestFlagAddress NS_SWIFT_NAME(RequestFlagAddress) = NFCISO15693RequestFlagAddress,
  RequestFlagOption NS_SWIFT_NAME(RequestFlagOption) = NFCISO15693RequestFlagOption,
};
typedef NS_OPTIONS(uint8_t, NFCISO15693ResponseFlag) {
  NFCISO15693ResponseFlagError = 1 << 0,
  NFCISO15693ResponseFlagResponseBufferValid = 1 << 1,
  NFCISO15693ResponseFlagFinalResponse = 1 << 2,
  NFCISO15693ResponseFlagProtocolExtension = 1 << 3,
  NFCISO15693ResponseFlagBlockSecurityStatusBit5 = 1 << 4,
  NFCISO15693ResponseFlagBlockSecurityStatusBit6 = 1 << 5,
  NFCISO15693ResponseFlagWaitTimeExtension = 1 << 6,
};
typedef NS_ENUM(NSInteger, NFCVASErrorCode) {
  NFCVASErrorCodeDataNotActivated = 0,
  NFCVASErrorCodeDataNotFound = 1,
  NFCVASErrorCodeIncorrectData = 2,
  NFCVASErrorCodeSuccess = 3,
  NFCVASErrorCodeUnsupportedApplicationVersion = 4,
  NFCVASErrorCodeUserIntervention = 5,
  NFCVASErrorCodeWrongLCField = 6,
  NFCVASErrorCodeWrongParameters = 7,
  VASErrorCodeDataNotActivated NS_SWIFT_NAME(VASErrorCodeDataNotActivated) = NFCVASErrorCodeDataNotActivated,
  VASErrorCodeDataNotFound NS_SWIFT_NAME(VASErrorCodeDataNotFound) = NFCVASErrorCodeDataNotFound,
  VASErrorCodeIncorrectData NS_SWIFT_NAME(VASErrorCodeIncorrectData) = NFCVASErrorCodeIncorrectData,
  VASErrorCodeSuccess NS_SWIFT_NAME(VASErrorCodeSuccess) = NFCVASErrorCodeSuccess,
  VASErrorCodeUnsupportedApplicationVersion NS_SWIFT_NAME(VASErrorCodeUnsupportedApplicationVersion)
      = NFCVASErrorCodeUnsupportedApplicationVersion,
  VASErrorCodeUserIntervention NS_SWIFT_NAME(VASErrorCodeUserIntervention) = NFCVASErrorCodeUserIntervention,
  VASErrorCodeWrongLCField NS_SWIFT_NAME(VASErrorCodeWrongLCField) = NFCVASErrorCodeWrongLCField,
  VASErrorCodeWrongParameters NS_SWIFT_NAME(VASErrorCodeWrongParameters) = NFCVASErrorCodeWrongParameters,
} NS_SWIFT_NAME(NFCVASResponse.ErrorCode);
typedef NS_ENUM(NSInteger, NFCVASMode) {
  NFCVASModeNormal = 0,
  NFCVASModeURLOnly = 1,
  VASModeNormal NS_SWIFT_NAME(VASModeNormal) = NFCVASModeNormal,
  VASModeURLOnly NS_SWIFT_NAME(VASModeURLOnly) = NFCVASModeURLOnly,
} NS_SWIFT_NAME(NFCVASCommandConfiguration.Mode);
typedef NS_ENUM(NSUInteger, NFCTagType) {
  NFCTagTypeISO15693 NS_SWIFT_NAME(NFCTagTypeISO15693),
  NFCTagTypeISO7816Compatible NS_SWIFT_NAME(NFCTagTypeISO7816Compatible),
  NFCTagTypeFeliCa NS_SWIFT_NAME(NFCTagTypeFeliCa),
  NFCTagTypeMiFare NS_SWIFT_NAME(NFCTagTypeMiFare),
};
typedef NFCVASMode VASMode;
typedef NFCVASErrorCode VASErrorCode;
typedef NFCISO15693RequestFlag RequestFlag;
typedef NFCFeliCaPollingRequestCode PollingRequestCode;
typedef NFCFeliCaPollingTimeSlot PollingTimeSlot;
typedef NFCFeliCaEncryptionId EncryptionId;
FOUNDATION_EXPORT NSString *const NFCISO15693TagResponseErrorKey;
FOUNDATION_EXPORT NSString *const NFCTagResponseUnexpectedLengthErrorKey;
@protocol NFCNDEFReaderSessionDelegate <NSObject>
@optional
- (void)readerSessionDidBecomeActive:(NFCNDEFReaderSession *)session;
@required
- (void)readerSession:(NFCNDEFReaderSession *)session didDetectNDEFs:(NSArray<NFCNDEFMessage *> *)messages;
@optional
- (void)readerSession:(NFCNDEFReaderSession *)session didDetectTags:(NSArray<__kindof id<NFCNDEFTag>> *)tags
    NS_SWIFT_NAME(readerSession(_:didDetect:));
@required
- (void)readerSession:(NFCNDEFReaderSession *)session didInvalidateWithError:(NSError *)error;
@end
@protocol NFCTagReaderSessionDelegate <NSObject>
- (void)tagReaderSessionDidBecomeActive:(NFCTagReaderSession *)session;
- (void)tagReaderSession:(NFCTagReaderSession *)session didDetectTags:(NSArray<__kindof id<NFCTag>> *)tags;
- (void)tagReaderSession:(NFCTagReaderSession *)session didInvalidateWithError:(NSError *)error;
@end
@protocol NFCVASReaderSessionDelegate <NSObject>
@optional
- (void)readerSessionDidBecomeActive:(NFCVASReaderSession *)session;
@required
- (void)readerSession:(NFCVASReaderSession *)session didReceiveVASResponses:(NSArray<NFCVASResponse *> *)responses
    NS_SWIFT_NAME(readerSession(_:didReceive:));
- (void)readerSession:(NFCVASReaderSession *)session didInvalidateWithError:(NSError *)error;
@end
@protocol NFCReaderSession <NSObject>
@property (nonatomic, readonly, getter=isReady) BOOL ready;
- (void)beginSession NS_SWIFT_NAME(begin());
- (void)invalidateSession NS_SWIFT_NAME(invalidate());
- (void)invalidateSessionWithErrorMessage:(NSString *)errorMessage NS_SWIFT_NAME(invalidate(errorMessage:));
@property (nonatomic, copy) NSString *alertMessage;
@end
@protocol NFCNDEFTag <NSObject, NSSecureCoding, NSCopying>
@property (nonatomic, readonly, getter=isAvailable) BOOL available;
- (void)queryNDEFStatusWithCompletionHandler:(void (^)(NFCNDEFStatus status, NSUInteger capacity, NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(queryNDEFStatus(completionHandler:));
- (void)readNDEFWithCompletionHandler:(void (^)(NFCNDEFMessage *_Nullable, NSError *_Nullable))completionHandler
    NS_SWIFT_NAME(readNDEF(completionHandler:));
- (void)writeNDEF:(NFCNDEFMessage *)ndefMessage completionHandler:(void (^)(NSError *_Nullable))completionHandler;
- (void)writeLockWithCompletionHandler:(void (^)(NSError *_Nullable))completionHandler
    NS_SWIFT_NAME(writeLock(completionHandler:));
@end
@protocol NFCTag <NSObject, NSSecureCoding, NSCopying>
@property (nonatomic, readonly, getter=isAvailable) BOOL available;
@property (nonatomic, weak, readonly, nullable) id<NFCReaderSession> session;
@property (nonatomic, readonly) NFCTagType type;
- (nullable id<NFCISO15693Tag>)asNFCISO15693Tag;
- (nullable id<NFCISO7816Tag>)asNFCISO7816Tag;
- (nullable id<NFCFeliCaTag>)asNFCFeliCaTag;
- (nullable id<NFCMiFareTag>)asNFCMiFareTag;
@end
@protocol NFCISO7816Tag <NFCTag, NFCNDEFTag>
@property (nonatomic, readonly) NSString *initialSelectedAID;
@property (nonatomic, copy, readonly) NSData *identifier;
@property (nonatomic, copy, readonly, nullable) NSData *historicalBytes;
@property (nonatomic, copy, readonly, nullable) NSData *applicationData;
@property (nonatomic, readonly) BOOL proprietaryApplicationDataCoding;
- (void)sendCommandAPDU:(NFCISO7816APDU *)apdu
    completionHandler:(void (^)(NSData *responseData, uint8_t sw1, uint8_t sw2, NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(sendCommand(apdu:completionHandler:));
@property (nonatomic, readonly) BOOL supportsPACE;
@end
@protocol NFCISO15693Tag <NFCTag, NFCNDEFTag>
@property (nonatomic, readonly) NSUInteger icManufacturerCode;
@property (nonatomic, copy, readonly) NSData *icSerialNumber;
@property (nonatomic, copy, readonly) NSData *identifier;
- (void)getSystemInfoWithRequestFlag:(NFCISO15693RequestFlag)flags
    completionHandler:(void (^)(NSInteger dsfid, NSInteger afi, NSInteger blockSize, NSInteger blockCount, NSInteger icReference, NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(getSystemInfo(requestFlags:completionHandler:));
- (void)readSingleBlockWithRequestFlags:(NFCISO15693RequestFlag)flags blockNumber:(uint8_t)blockNumber
    completionHandler:(void (^)(NSData *data, NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(readSingleBlock(requestFlags:blockNumber:completionHandler:));
- (void)writeSingleBlockWithRequestFlags:(NFCISO15693RequestFlag)flags blockNumber:(uint8_t)blockNumber
    dataBlock:(NSData *)dataBlock completionHandler:(void (^)(NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(writeSingleBlock(requestFlags:blockNumber:dataBlock:completionHandler:));
- (void)lockBlockWithRequestFlags:(NFCISO15693RequestFlag)flags blockNumber:(uint8_t)blockNumber
    completionHandler:(void (^)(NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(lockBlock(requestFlags:blockNumber:completionHandler:));
- (void)readMultipleBlocksWithRequestFlags:(NFCISO15693RequestFlag)flags blockRange:(NSRange)blockRange
    completionHandler:(void (^)(NSArray<NSData *> *dataBlocks, NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(readMultipleBlocks(requestFlags:blockRange:completionHandler:));
- (void)writeMultipleBlocksWithRequestFlags:(NFCISO15693RequestFlag)flags blockRange:(NSRange)blockRange
    dataBlocks:(NSArray<NSData *> *)dataBlocks completionHandler:(void (^)(NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(writeMultipleBlocks(requestFlags:blockRange:dataBlocks:completionHandler:));
- (void)getMultipleBlockSecurityStatusWithRequestFlag:(NFCISO15693RequestFlag)flags blockRange:(NSRange)blockRange
    completionHandler:(void (^)(NSArray<NSNumber *> *securityStatus, NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(getMultipleBlockSecurityStatus(requestFlags:blockRange:completionHandler:));
- (void)writeAFIWithRequestFlag:(NFCISO15693RequestFlag)flags afi:(uint8_t)afi
    completionHandler:(void (^)(NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(writeAFI(requestFlags:afi:completionHandler:));
- (void)lockAFIWithRequestFlag:(NFCISO15693RequestFlag)flags
    completionHandler:(void (^)(NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(lockAFI(requestFlags:completionHandler:));
- (void)writeDSFIDWithRequestFlag:(NFCISO15693RequestFlag)flags dsfid:(uint8_t)dsfid
    completionHandler:(void (^)(NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(writeDSFID(requestFlags:dsfid:completionHandler:));
- (void)lockDFSIDWithRequestFlag:(NFCISO15693RequestFlag)flags
    completionHandler:(void (^)(NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(lockDFSID(requestFlags:completionHandler:));
- (void)resetToReadyWithRequestFlags:(NFCISO15693RequestFlag)flags
    completionHandler:(void (^)(NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(resetToReady(requestFlags:completionHandler:));
- (void)selectWithRequestFlags:(NFCISO15693RequestFlag)flags
    completionHandler:(void (^)(NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(select(requestFlags:completionHandler:));
- (void)stayQuietWithCompletionHandler:(void (^)(NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(stayQuiet(completionHandler:));
- (void)customCommandWithRequestFlag:(NFCISO15693RequestFlag)flags customCommandCode:(NSInteger)customCommandCode
    customRequestParameters:(NSData *)customRequestParameters
    completionHandler:(void (^)(NSData *customResponseParameters, NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(customCommand(requestFlags:customCommandCode:customRequestParameters:completionHandler:));
- (void)extendedReadSingleBlockWithRequestFlags:(NFCISO15693RequestFlag)flags blockNumber:(NSInteger)blockNumber
    completionHandler:(void (^)(NSData *data, NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(extendedReadSingleBlock(requestFlags:blockNumber:completionHandler:));
- (void)extendedWriteSingleBlockWithRequestFlags:(NFCISO15693RequestFlag)flags blockNumber:(NSInteger)blockNumber
    dataBlock:(NSData *)dataBlock completionHandler:(void (^)(NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(extendedWriteSingleBlock(requestFlags:blockNumber:dataBlock:completionHandler:));
- (void)extendedLockBlockWithRequestFlags:(NFCISO15693RequestFlag)flags blockNumber:(NSInteger)blockNumber
    completionHandler:(void (^)(NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(extendedLockBlock(requestFlags:blockNumber:completionHandler:));
- (void)extendedReadMultipleBlocksWithRequestFlags:(NFCISO15693RequestFlag)flags blockRange:(NSRange)blockRange
    completionHandler:(void (^)(NSArray<NSData *> *dataBlocks, NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(extendedReadMultipleBlocks(requestFlags:blockRange:completionHandler:));
- (void)lockDSFIDWithRequestFlag:(NFCISO15693RequestFlag)flags
    completionHandler:(void (^)(NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(lockDSFID(requestFlags:completionHandler:));
- (void)readMultipleBlocksWithConfiguration:(NFCISO15693ReadMultipleBlocksConfiguration *)readConfiguration
    completionHandler:(void (^)(NSData *data, NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(readMultipleBlock(readConfiguration:completionHandler:));
- (void)sendCustomCommandWithConfiguration:(NFCISO15693CustomCommandConfiguration *)commandConfiguration
    completionHandler:(void (^)(NSData *customResponseParameters, NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(sendCustomCommand(commandConfiguration:completionHandler:));
- (void)authenticateWithRequestFlags:(NFCISO15693RequestFlag)flags
    cryptoSuiteIdentifier:(NSInteger)cryptoSuiteIdentifier message:(NSData *)message
    completionHandler:(void (^)(NFCISO15693ResponseFlag responseFlag, NSData *response, NSError *_Nullable error))completionHandler;
- (void)challengeWithRequestFlags:(NFCISO15693RequestFlag)flags cryptoSuiteIdentifier:(NSInteger)cryptoSuiteIdentifier
    message:(NSData *)message completionHandler:(void (^)(NSError *_Nullable error))completionHandler;
- (void)extendedFastReadMultipleBlocksWithRequestFlag:(NFCISO15693RequestFlag)flags blockRange:(NSRange)blockRange
    completionHandler:(void (^)(NSArray<NSData *> *dataBlocks, NSError *_Nullable error))completionHandler;
- (void)extendedGetMultipleBlockSecurityStatusWithRequestFlag:(NFCISO15693RequestFlag)flags
    blockRange:(NSRange)blockRange
    completionHandler:(void (^)(NSArray<NSNumber *> *securityStatus, NSError *_Nullable error))completionHandler;
- (void)extendedWriteMultipleBlocksWithRequestFlags:(NFCISO15693RequestFlag)flags blockRange:(NSRange)blockRange
    dataBlocks:(NSArray<NSData *> *)dataBlocks
    completionHandler:(void (^)(NSError *_Nullable error))completionHandler;
- (void)fastReadMultipleBlocksWithRequestFlag:(NFCISO15693RequestFlag)flags blockRange:(NSRange)blockRange
    completionHandler:(void (^)(NSArray<NSData *> *dataBlocks, NSError *_Nullable error))completionHandler;
- (void)getSystemInfoAndUIDWithRequestFlag:(NFCISO15693RequestFlag)flags
    completionHandler:(void (^)(NSData *uid, NSInteger dsfid, NSInteger afi, NSInteger blockSize, NSInteger blockCount, NSInteger icReference, NSError *_Nullable error))completionHandler;
- (void)keyUpdateWithRequestFlags:(NFCISO15693RequestFlag)flags keyIdentifier:(NSInteger)keyIdentifier
    message:(NSData *)message
    completionHandler:(void (^)(NFCISO15693ResponseFlag responseFlag, NSData *response, NSError *_Nullable error))completionHandler;
- (void)readBufferWithRequestFlags:(NFCISO15693RequestFlag)flags
    completionHandler:(void (^)(NFCISO15693ResponseFlag responseFlag, NSData *data, NSError *_Nullable error))completionHandler;
- (void)sendRequestWithFlag:(NSInteger)flags commandCode:(NSInteger)commandCode data:(NSData *)data
    completionHandler:(void (^)(NFCISO15693ResponseFlag responseFlag, NSData *data, NSError *_Nullable error))completionHandler;
@end
@protocol NFCFeliCaTag <NFCTag, NFCNDEFTag>
@property (nonatomic, readonly) NSData *currentSystemCode;
@property (nonatomic, readonly) NSData *currentIDm;
- (void)pollingWithSystemCode:(NSData *)systemCode requestCode:(NFCFeliCaPollingRequestCode)requestCode
    timeSlot:(NFCFeliCaPollingTimeSlot)timeSlot
    completionHandler:(void (^)(NSData *pmm, NSData *requestData, NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(polling(systemCode:requestCode:timeSlot:completionHandler:));
- (void)requestServiceWithNodeCodeList:(NSArray<NSData *> *)nodeCodeList
    completionHandler:(void (^)(NSArray<NSData *> *nodeKeyVersionList, NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(requestService(nodeCodeList:completionHandler:));
- (void)requestServiceV2WithNodeCodeList:(NSArray<NSData *> *)nodeCodeList
    completionHandler:(void (^)(NSInteger statusFlag1, NSInteger statusFlag2, NFCFeliCaEncryptionId encryptionIdentifier, NSArray<NSData *> *nodeKeyVersionListAES, NSArray<NSData *> *nodeKeyVersionListDES, NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(requestServiceV2(nodeCodeList:completionHandler:));
- (void)requestResponseWithCompletionHandler:(void (^)(NSInteger mode, NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(requestResponse(completionHandler:));
- (void)requestSpecificationVersionWithCompletionHandler:(void (^)(NSInteger statusFlag1, NSInteger statusFlag2, NSData *basicVersion, NSData *optionVersion, NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(requestSpecificationVersion(completionHandler:));
- (void)requestSystemCodeWithCompletionHandler:(void (^)(NSArray<NSData *> *systemCodeList, NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(requestSystemCode(completionHandler:));
- (void)resetModeWithCompletionHandler:(void (^)(NSInteger statusFlag1, NSInteger statusFlag2, NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(resetMode(completionHandler:));
- (void)readWithoutEncryptionWithServiceCodeList:(NSArray<NSData *> *)serviceCodeList
    blockList:(NSArray<NSData *> *)blockList
    completionHandler:(void (^)(NSInteger statusFlag1, NSInteger statusFlag2, NSArray<NSData *> *blockData, NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(readWithoutEncryption(serviceCodeList:blockList:completionHandler:));
- (void)writeWithoutEncryptionWithServiceCodeList:(NSArray<NSData *> *)serviceCodeList
    blockList:(NSArray<NSData *> *)blockList blockData:(NSArray<NSData *> *)blockData
    completionHandler:(void (^)(NSInteger statusFlag1, NSInteger statusFlag2, NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(writeWithoutEncryption(serviceCodeList:blockList:blockData:completionHandler:));
- (void)sendFeliCaCommandPacket:(NSData *)commandPacket
    completionHandler:(void (^)(NSData *responsePacket, NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(sendFeliCaCommand(commandPacket:completionHandler:));
@end
@protocol NFCMiFareTag <NFCTag, NFCNDEFTag>
@property (nonatomic, readonly) NFCMiFareFamily mifareFamily;
@property (nonatomic, copy, readonly) NSData *identifier;
@property (nonatomic, copy, readonly, nullable) NSData *historicalBytes;
- (void)sendMiFareCommand:(NSData *)command
    completionHandler:(void (^)(NSData *response, NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(sendMiFareCommand(commandPacket:completionHandler:));
- (void)sendMiFareISO7816Command:(NFCISO7816APDU *)apdu
    completionHandler:(void (^)(NSData *responseData, uint8_t sw1, uint8_t sw2, NSError *_Nullable error))completionHandler;
@end
@protocol NFCReaderSessionDelegate <NSObject>
- (void)readerSession:(NFCReaderSession *)session didDetectTags:(NSArray<__kindof id<NFCTag>> *)tags;
- (void)readerSession:(NFCReaderSession *)session didInvalidateWithError:(NSError *)error;
- (void)readerSessionDidBecomeActive:(NFCReaderSession *)session;
@end
@interface NFCReaderSession : NSObject <NFCReaderSession>
@property (nonatomic, weak, readonly, nullable) id delegate;
@property (nonatomic, readonly) dispatch_queue_t sessionQueue;
@property (class, nonatomic, readonly) BOOL readingAvailable;
@end
@interface NFCNDEFReaderSession : NFCReaderSession
- (instancetype)initWithDelegate:(id<NFCNDEFReaderSessionDelegate>)delegate
                           queue:(nullable dispatch_queue_t)queue invalidateAfterFirstRead:(BOOL)invalidateAfterFirstRead;
- (void)connectToTag:(id<NFCNDEFTag>)tag completionHandler:(void (^)(NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(connect(to:completionHandler:));
- (void)restartPolling;
@end
@interface NFCTagReaderSession : NFCReaderSession
- (void)restartPolling;
- (instancetype)initWithConfiguration:(NFCTagReaderSessionConfiguration *)configuration
    delegate:(id<NFCTagReaderSessionDelegate>)delegate queue:(dispatch_queue_t)queue;
- (void)restartPollingWithConfiguration:(NFCTagReaderSessionConfiguration *)configuration
    NS_SWIFT_NAME(restartPolling(with:));
- (nullable instancetype)initWithPollingOption:(NFCPollingOption)pollingOption
    delegate:(id<NFCTagReaderSessionDelegate>)delegate queue:(dispatch_queue_t)queue;
- (void)connectToTag:(id<NFCTag>)tag completionHandler:(void (^)(NSError *_Nullable error))completionHandler;
@property (nonatomic, readonly, nullable) id<NFCTag> connectedTag;
@end
@interface NFCPaymentTagReaderSession : NFCTagReaderSession
- (instancetype)initWithDelegate:(id<NFCTagReaderSessionDelegate>)delegate queue:(dispatch_queue_t)queue;
@end
@interface NFCVASReaderSession : NFCReaderSession
- (instancetype)initWithVASCommandConfigurations:(NSArray<NFCVASCommandConfiguration *> *)commandConfigurations
    delegate:(id<NFCVASReaderSessionDelegate>)delegate queue:(nullable dispatch_queue_t)queue;
@end
@interface NFCVASCommandConfiguration : NSObject <NSCopying>
- (instancetype)initWithVASMode:(NFCVASMode)mode passTypeIdentifier:(NSString *)passTypeIdentifier
    url:(nullable NSURL *)url;
@property (nonatomic) NFCVASMode mode;
@property (nonatomic) NSString *passTypeIdentifier;
@property (nonatomic, nullable) NSURL *url;
@end
@interface NFCVASResponse : NSObject <NSCopying>
@property (nonatomic, readonly) NFCVASErrorCode status;
@property (nonatomic, readonly) NSData *vasData;
@property (nonatomic, readonly) NSData *mobileToken;
@end
@interface NFCISO7816APDU : NSObject <NSCopying>
- (instancetype)initWithInstructionClass:(uint8_t)instructionClass instructionCode:(uint8_t)instructionCode
    p1Parameter:(uint8_t)p1Parameter p2Parameter:(uint8_t)p2Parameter data:(NSData *)data
    expectedResponseLength:(NSInteger)expectedResponseLength;
- (nullable instancetype)initWithData:(NSData *)data;
@property (nonatomic, readonly) uint8_t instructionClass;
@property (nonatomic, readonly) uint8_t instructionCode;
@property (nonatomic, readonly) uint8_t p1Parameter;
@property (nonatomic, readonly) uint8_t p2Parameter;
@property (nonatomic, copy, readonly, nullable) NSData *data;
@property (nonatomic, readonly) NSInteger expectedResponseLength;
@end
@interface NFCTagCommandConfiguration : NSObject <NSCopying>
@property (nonatomic) NSUInteger maximumRetries;
@property (nonatomic) NSTimeInterval retryInterval;
@end
@interface NFCNDEFMessage : NSObject <NSSecureCoding>
- (instancetype)initWithNDEFRecords:(NSArray<NFCNDEFPayload *> *)records NS_SWIFT_NAME(init(records:));
+ (nullable instancetype)ndefMessageWithData:(NSData *)data NS_SWIFT_NAME(init(data:));
@property (nonatomic, copy) NSArray<NFCNDEFPayload *> *records;
@property (nonatomic, readonly) NSUInteger length;
@end
@interface NFCNDEFPayload : NSObject <NSSecureCoding>
+ (nullable instancetype)wellKnownTypeURIPayloadWithURL:(NSURL *)url NS_SWIFT_NAME(wellKnownTypeURIPayload(url:));
+ (nullable instancetype)wellKnownTypeURIPayloadWithString:(NSString *)uri
    NS_SWIFT_NAME(wellKnownTypeURIPayload(string:));
+ (nullable instancetype)wellKnownTypeTextPayloadWithString:(NSString *)text locale:(NSLocale *)locale
    NS_SWIFT_NAME(wellKnownTypeTextPayload(string:locale:));
- (instancetype)initWithFormat:(NFCTypeNameFormat)format type:(NSData *)type identifier:(NSData *)identifier
    payload:(NSData *)payload;
- (instancetype)initWithFormat:(NFCTypeNameFormat)format type:(NSData *)type identifier:(NSData *)identifier
    payload:(NSData *)payload chunkSize:(size_t)chunkSize;
+ (instancetype)wellKnowTypeTextPayloadWithString:(NSString *)text locale:(NSLocale *)locale
    NS_SWIFT_NAME(wellKnowTypeTextPayload(string:locale:));
@property (nonatomic, copy) NSData *identifier;
@property (nonatomic, copy) NSData *payload;
@property (nonatomic, copy) NSData *type;
@property (nonatomic) NFCTypeNameFormat typeNameFormat;
- (nullable NSURL *)wellKnownTypeURIPayload;
- (nullable NSString *)wellKnownTypeTextPayloadWithLocale:(NSLocale *_Nullable *_Nullable)locale;
@end
@interface NFCISO15693CustomCommandConfiguration : NFCTagCommandConfiguration <NSCopying>
- (instancetype)initWithManufacturerCode:(NSUInteger)manufacturerCode customCommandCode:(NSUInteger)customCommandCode
    requestParameters:(nullable NSData *)requestParameters;
- (instancetype)initWithManufacturerCode:(NSUInteger)manufacturerCode customCommandCode:(NSUInteger)customCommandCode
    requestParameters:(nullable NSData *)requestParameters maximumRetries:(NSUInteger)maximumRetries
    retryInterval:(NSTimeInterval)retryInterval;
@property (nonatomic) NSUInteger customCommandCode;
@property (nonatomic) NSUInteger manufacturerCode;
@property (nonatomic, copy) NSData *requestParameters;
@end
@interface NFCISO15693ReadMultipleBlocksConfiguration : NFCTagCommandConfiguration <NSCopying>
- (instancetype)initWithRange:(NSRange)range chunkSize:(NSUInteger)chunkSize;
- (instancetype)initWithRange:(NSRange)range chunkSize:(NSUInteger)chunkSize maximumRetries:(NSUInteger)maximumRetries
    retryInterval:(NSTimeInterval)retryInterval;
@property (nonatomic) NSUInteger chunkSize;
@property (nonatomic) NSRange range;
@end
@interface NFCISO15693ReaderSession : NFCReaderSession
- (instancetype)initWithDelegate:(id<NFCReaderSessionDelegate>)delegate queue:(dispatch_queue_t)queue;
- (void)restartPolling;
@end
@interface NFCTagReaderSessionConfiguration : NSObject
@property (nonatomic) NSArray<NSString *> *felicaSystemCodes;
@property (nonatomic) NSArray<NSString *> *iso7816SelectIdentifiers;
@property (nonatomic) NFCPollingOption polling;
- (instancetype)initWithPollingOption:(NFCPollingOption)option
    iso7816SelectIdentifiers:(NSArray<NSString *> *)iso7816SelectIdentifiers
    felicaSystemCodes:(NSArray<NSString *> *)felicaSystemCodes;
@end
NS_ASSUME_NONNULL_END
#endif
