#ifndef APX_SECKEY_H
#define APX_SECKEY_H
#include <Security/SecBase.h>
CF_ASSUME_NONNULL_BEGIN
CF_IMPLICIT_BRIDGING_ENABLED
// Keys of RSA and of the curves P-256, P-384 and P-521: made here, given by the app or taken from a certificate.
typedef uint32_t SecPadding;
enum {
  kSecPaddingNone = 0,
  kSecPaddingPKCS1 = 1,
  kSecPaddingOAEP = 2,
  kSecPaddingPKCS1SHA1 = 0x8002,
  kSecPaddingPKCS1SHA224 = 0x8003,
  kSecPaddingPKCS1SHA256 = 0x8004,
  kSecPaddingPKCS1SHA384 = 0x8005,
  kSecPaddingPKCS1SHA512 = 0x8006,
};
typedef CFIndex SecKeyOperationType;
enum {
  kSecKeyOperationTypeSign = 0,
  kSecKeyOperationTypeVerify = 1,
  kSecKeyOperationTypeEncrypt = 2,
  kSecKeyOperationTypeDecrypt = 3,
  kSecKeyOperationTypeKeyExchange = 4,
};
typedef CFStringRef SecKeyAlgorithm CF_TYPED_ENUM;
CF_EXTERN_C_BEGIN
extern const SecKeyAlgorithm kSecKeyAlgorithmRSASignatureRaw, kSecKeyAlgorithmRSASignatureDigestPKCS1v15Raw,
    kSecKeyAlgorithmRSASignatureDigestPKCS1v15SHA1, kSecKeyAlgorithmRSASignatureDigestPKCS1v15SHA224,
    kSecKeyAlgorithmRSASignatureDigestPKCS1v15SHA256, kSecKeyAlgorithmRSASignatureDigestPKCS1v15SHA384,
    kSecKeyAlgorithmRSASignatureDigestPKCS1v15SHA512, kSecKeyAlgorithmRSASignatureMessagePKCS1v15SHA1,
    kSecKeyAlgorithmRSASignatureMessagePKCS1v15SHA224, kSecKeyAlgorithmRSASignatureMessagePKCS1v15SHA256,
    kSecKeyAlgorithmRSASignatureMessagePKCS1v15SHA384, kSecKeyAlgorithmRSASignatureMessagePKCS1v15SHA512, kSecKeyAlgorithmRSASignatureDigestPSSSHA1,
    kSecKeyAlgorithmRSASignatureDigestPSSSHA224, kSecKeyAlgorithmRSASignatureDigestPSSSHA256, kSecKeyAlgorithmRSASignatureDigestPSSSHA384,
    kSecKeyAlgorithmRSASignatureDigestPSSSHA512, kSecKeyAlgorithmRSASignatureMessagePSSSHA1, kSecKeyAlgorithmRSASignatureMessagePSSSHA224,
    kSecKeyAlgorithmRSASignatureMessagePSSSHA256, kSecKeyAlgorithmRSASignatureMessagePSSSHA384, kSecKeyAlgorithmRSASignatureMessagePSSSHA512,
    kSecKeyAlgorithmRSAEncryptionRaw, kSecKeyAlgorithmRSAEncryptionPKCS1, kSecKeyAlgorithmRSAEncryptionOAEPSHA1,
    kSecKeyAlgorithmRSAEncryptionOAEPSHA224, kSecKeyAlgorithmRSAEncryptionOAEPSHA256, kSecKeyAlgorithmRSAEncryptionOAEPSHA384,
    kSecKeyAlgorithmRSAEncryptionOAEPSHA512, kSecKeyAlgorithmRSAEncryptionOAEPSHA1AESGCM, kSecKeyAlgorithmRSAEncryptionOAEPSHA224AESGCM,
    kSecKeyAlgorithmRSAEncryptionOAEPSHA256AESGCM, kSecKeyAlgorithmRSAEncryptionOAEPSHA384AESGCM, kSecKeyAlgorithmRSAEncryptionOAEPSHA512AESGCM,
    kSecKeyAlgorithmECDSASignatureRFC4754, kSecKeyAlgorithmECDSASignatureDigestX962, kSecKeyAlgorithmECDSASignatureDigestX962SHA1,
    kSecKeyAlgorithmECDSASignatureDigestX962SHA224, kSecKeyAlgorithmECDSASignatureDigestX962SHA256, kSecKeyAlgorithmECDSASignatureDigestX962SHA384,
    kSecKeyAlgorithmECDSASignatureDigestX962SHA512, kSecKeyAlgorithmECDSASignatureMessageX962SHA1, kSecKeyAlgorithmECDSASignatureMessageX962SHA224,
    kSecKeyAlgorithmECDSASignatureMessageX962SHA256, kSecKeyAlgorithmECDSASignatureMessageX962SHA384,
    kSecKeyAlgorithmECDSASignatureMessageX962SHA512, kSecKeyAlgorithmECDSASignatureDigestRFC4754, kSecKeyAlgorithmECDSASignatureDigestRFC4754SHA1,
    kSecKeyAlgorithmECDSASignatureDigestRFC4754SHA224, kSecKeyAlgorithmECDSASignatureDigestRFC4754SHA256,
    kSecKeyAlgorithmECDSASignatureDigestRFC4754SHA384, kSecKeyAlgorithmECDSASignatureDigestRFC4754SHA512,
    kSecKeyAlgorithmECDSASignatureMessageRFC4754SHA1, kSecKeyAlgorithmECDSASignatureMessageRFC4754SHA224,
    kSecKeyAlgorithmECDSASignatureMessageRFC4754SHA256, kSecKeyAlgorithmECDSASignatureMessageRFC4754SHA384,
    kSecKeyAlgorithmECDSASignatureMessageRFC4754SHA512, kSecKeyAlgorithmECIESEncryptionStandardX963SHA1AESGCM,
    kSecKeyAlgorithmECIESEncryptionStandardX963SHA224AESGCM, kSecKeyAlgorithmECIESEncryptionStandardX963SHA256AESGCM,
    kSecKeyAlgorithmECIESEncryptionStandardX963SHA384AESGCM, kSecKeyAlgorithmECIESEncryptionStandardX963SHA512AESGCM,
    kSecKeyAlgorithmECIESEncryptionStandardVariableIVX963SHA224AESGCM, kSecKeyAlgorithmECIESEncryptionStandardVariableIVX963SHA256AESGCM,
    kSecKeyAlgorithmECIESEncryptionStandardVariableIVX963SHA384AESGCM, kSecKeyAlgorithmECIESEncryptionStandardVariableIVX963SHA512AESGCM,
    kSecKeyAlgorithmECIESEncryptionCofactorX963SHA1AESGCM, kSecKeyAlgorithmECIESEncryptionCofactorX963SHA224AESGCM,
    kSecKeyAlgorithmECIESEncryptionCofactorX963SHA256AESGCM, kSecKeyAlgorithmECIESEncryptionCofactorX963SHA384AESGCM,
    kSecKeyAlgorithmECIESEncryptionCofactorX963SHA512AESGCM, kSecKeyAlgorithmECIESEncryptionCofactorVariableIVX963SHA224AESGCM,
    kSecKeyAlgorithmECIESEncryptionCofactorVariableIVX963SHA256AESGCM, kSecKeyAlgorithmECIESEncryptionCofactorVariableIVX963SHA384AESGCM,
    kSecKeyAlgorithmECIESEncryptionCofactorVariableIVX963SHA512AESGCM, kSecKeyAlgorithmECDHKeyExchangeStandard,
    kSecKeyAlgorithmECDHKeyExchangeStandardX963SHA1, kSecKeyAlgorithmECDHKeyExchangeStandardX963SHA224,
    kSecKeyAlgorithmECDHKeyExchangeStandardX963SHA256, kSecKeyAlgorithmECDHKeyExchangeStandardX963SHA384,
    kSecKeyAlgorithmECDHKeyExchangeStandardX963SHA512, kSecKeyAlgorithmECDHKeyExchangeCofactor, kSecKeyAlgorithmECDHKeyExchangeCofactorX963SHA1,
    kSecKeyAlgorithmECDHKeyExchangeCofactorX963SHA224, kSecKeyAlgorithmECDHKeyExchangeCofactorX963SHA256,
    kSecKeyAlgorithmECDHKeyExchangeCofactorX963SHA384, kSecKeyAlgorithmECDHKeyExchangeCofactorX963SHA512;
typedef CFStringRef SecKeyKeyExchangeParameter CF_TYPED_ENUM;
extern const SecKeyKeyExchangeParameter kSecKeyKeyExchangeParameterRequestedSize, kSecKeyKeyExchangeParameterSharedInfo;
extern const CFStringRef kSecPrivateKeyAttrs, kSecPublicKeyAttrs;
CFTypeID SecKeyGetTypeID(void);
SecKeyRef _Nullable SecKeyCreateWithData(CFDataRef keyData, CFDictionaryRef attributes, CFErrorRef *error);
CFDataRef _Nullable SecKeyCopyExternalRepresentation(SecKeyRef key, CFErrorRef *error);
CFDictionaryRef _Nullable SecKeyCopyAttributes(SecKeyRef key);
size_t SecKeyGetBlockSize(SecKeyRef key);
SecKeyRef _Nullable SecKeyCopyPublicKey(SecKeyRef key);
SecKeyRef _Nullable SecKeyCreateRandomKey(CFDictionaryRef parameters, CFErrorRef *error);
OSStatus SecKeyGeneratePair(CFDictionaryRef parameters, SecKeyRef _Nullable *_Nullable CF_RETURNS_RETAINED publicKey, SecKeyRef _Nullable *_Nullable CF_RETURNS_RETAINED privateKey);
CFDataRef _Nullable SecKeyCreateSignature(SecKeyRef key, SecKeyAlgorithm algorithm, CFDataRef dataToSign, CFErrorRef *error);
Boolean SecKeyVerifySignature(SecKeyRef key, SecKeyAlgorithm algorithm, CFDataRef signedData, CFDataRef signature,
                              CFErrorRef *error);
CFDataRef _Nullable SecKeyCreateEncryptedData(SecKeyRef key, SecKeyAlgorithm algorithm, CFDataRef plaintext, CFErrorRef *error);
CFDataRef _Nullable SecKeyCreateDecryptedData(SecKeyRef key, SecKeyAlgorithm algorithm, CFDataRef ciphertext, CFErrorRef *error);
CFDataRef _Nullable SecKeyCopyKeyExchangeResult(SecKeyRef privateKey, SecKeyAlgorithm algorithm, SecKeyRef publicKey, CFDictionaryRef parameters, CFErrorRef *error);
OSStatus SecKeyRawSign(SecKeyRef key, SecPadding padding, const uint8_t *dataToSign, size_t dataToSignLen, uint8_t *sig, size_t *sigLen);
OSStatus SecKeyRawVerify(SecKeyRef key, SecPadding padding, const uint8_t *signedData, size_t signedDataLen, const uint8_t *sig, size_t sigLen);
OSStatus SecKeyEncrypt(SecKeyRef key, SecPadding padding, const uint8_t *plainText, size_t plainTextLen, uint8_t *cipherText, size_t *cipherTextLen);
OSStatus SecKeyDecrypt(SecKeyRef key, SecPadding padding, const uint8_t *cipherText, size_t cipherTextLen, uint8_t *plainText, size_t *plainTextLen);
Boolean SecKeyIsAlgorithmSupported(SecKeyRef key, SecKeyOperationType operation, SecKeyAlgorithm algorithm);
CF_EXTERN_C_END
CF_IMPLICIT_BRIDGING_DISABLED
CF_ASSUME_NONNULL_END
#endif
