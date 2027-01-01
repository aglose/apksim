#ifndef APX_NSXMLPARSER_H
#define APX_NSXMLPARSER_H
#include <Foundation/NSError.h>
#include <Foundation/NSStream.h>
@class NSData, NSDictionary<KeyType, ObjectType>, NSString, NSURL;
@protocol NSXMLParserDelegate;
NS_ASSUME_NONNULL_BEGIN
typedef NS_ENUM(NSUInteger, NSXMLParserExternalEntityResolvingPolicy) {
  NSXMLParserResolveExternalEntitiesNever = 0,
  NSXMLParserResolveExternalEntitiesNoNetwork,
  NSXMLParserResolveExternalEntitiesSameOriginOnly,
  NSXMLParserResolveExternalEntitiesAlways
};
@interface NSXMLParser : NSObject
- (nullable instancetype)initWithContentsOfURL:(NSURL *)url;
- (instancetype)initWithData:(NSData *)data;
- (instancetype)initWithStream:(NSInputStream *)stream;
@property(nullable, assign) id<NSXMLParserDelegate> delegate;
@property BOOL shouldProcessNamespaces;
@property BOOL shouldReportNamespacePrefixes;
@property NSXMLParserExternalEntityResolvingPolicy externalEntityResolvingPolicy;
@property(nullable, copy) NSSet<NSURL *> *allowedExternalEntityURLs;
- (BOOL)parse;
- (void)abortParsing;
@property(nullable, readonly, copy) NSError *parserError;
@property BOOL shouldResolveExternalEntities;
@end
@interface NSXMLParser (NSXMLParserLocatorAdditions)
@property(nullable, readonly, copy) NSString *publicID;
@property(nullable, readonly, copy) NSString *systemID;
@property(readonly) NSInteger lineNumber;
@property(readonly) NSInteger columnNumber;
@end
@protocol NSXMLParserDelegate <NSObject>
@optional
- (void)parserDidStartDocument:(NSXMLParser *)parser;
- (void)parserDidEndDocument:(NSXMLParser *)parser;
- (void)parser:(NSXMLParser *)parser
    didStartElement:(NSString *)elementName
       namespaceURI:(nullable NSString *)namespaceURI
      qualifiedName:(nullable NSString *)qName
         attributes:(NSDictionary<NSString *, NSString *> *)attributeDict;
- (void)parser:(NSXMLParser *)parser
    didEndElement:(NSString *)elementName
     namespaceURI:(nullable NSString *)namespaceURI
    qualifiedName:(nullable NSString *)qName;
- (void)parser:(NSXMLParser *)parser didStartMappingPrefix:(NSString *)prefix toURI:(NSString *)namespaceURI;
- (void)parser:(NSXMLParser *)parser didEndMappingPrefix:(NSString *)prefix;
- (void)parser:(NSXMLParser *)parser foundCharacters:(NSString *)string;
- (void)parser:(NSXMLParser *)parser foundIgnorableWhitespace:(NSString *)whitespaceString;
- (void)parser:(NSXMLParser *)parser foundProcessingInstructionWithTarget:(NSString *)target data:(nullable NSString *)data;
- (void)parser:(NSXMLParser *)parser foundComment:(NSString *)comment;
- (void)parser:(NSXMLParser *)parser foundCDATA:(NSData *)CDATABlock;
- (nullable NSData *)parser:(NSXMLParser *)parser
    resolveExternalEntityName:(NSString *)name
                     systemID:(nullable NSString *)systemID;
- (void)parser:(NSXMLParser *)parser
    foundInternalEntityDeclarationWithName:(NSString *)name
                                     value:(nullable NSString *)value;
- (void)parser:(NSXMLParser *)parser parseErrorOccurred:(NSError *)parseError;
- (void)parser:(NSXMLParser *)parser validationErrorOccurred:(NSError *)validationError;
@end
FOUNDATION_EXPORT NSErrorDomain const NSXMLParserErrorDomain;
typedef NS_ENUM(NSInteger, NSXMLParserError) {
  NSXMLParserInternalError = 1,
  NSXMLParserOutOfMemoryError = 2,
  NSXMLParserDocumentStartError = 3,
  NSXMLParserEmptyDocumentError = 4,
  NSXMLParserPrematureDocumentEndError = 5,
  NSXMLParserInvalidHexCharacterRefError = 6,
  NSXMLParserInvalidDecimalCharacterRefError = 7,
  NSXMLParserInvalidCharacterRefError = 8,
  NSXMLParserInvalidCharacterError = 9,
  NSXMLParserUndeclaredEntityError = 26,
  NSXMLParserUnknownEncodingError = 31,
  NSXMLParserLessThanSymbolInAttributeError = 38,
  NSXMLParserAttributeNotStartedError = 39,
  NSXMLParserAttributeNotFinishedError = 40,
  NSXMLParserAttributeHasNoValueError = 41,
  NSXMLParserAttributeRedefinedError = 42,
  NSXMLParserCommentNotFinishedError = 45,
  NSXMLParserProcessingInstructionNotFinishedError = 47,
  NSXMLParserDOCTYPEDeclNotFinishedError = 61,
  NSXMLParserMisplacedCDATAEndStringError = 62,
  NSXMLParserCDATANotFinishedError = 63,
  NSXMLParserSpaceRequiredError = 65,
  NSXMLParserNAMERequiredError = 68,
  NSXMLParserGTRequiredError = 73,
  NSXMLParserTagNameMismatchError = 76,
  NSXMLParserNotWellBalancedError = 85,
  NSXMLParserExtraContentError = 86,
  NSXMLParserEntityLoopError = 89,
  NSXMLParserUnfinishedTagError = 77,
  NSXMLParserDelegateAbortedParseError = 512,
};
NS_ASSUME_NONNULL_END
#endif
