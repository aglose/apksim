// Documents of the Clinical Document Architecture: XML (https://hl7.org/cda/stds/core/2.0.1-sd/) whose title and names are read when the sample is made.
#import "HK_Private.h"

static NSString *const kSpace = @"urn:hl7-org:v3";
@interface ApxHKDocumentReader : NSObject <NSXMLParserDelegate> {
@public
  NSMutableDictionary<NSString *, NSString *> *_texts;  // of the first that has any, by its path
  NSMutableSet<NSString *> *_parts;                     // the children of the root
  NSString *_date, *_problem;
}
@end
@implementation ApxHKDocumentReader {
  NSMutableArray<NSString *> *_path;
  NSUInteger _depth, _from;  // of the element whose text is read
  NSString *_key;
  NSMutableString *_text;
}
static NSString *const kTitle = @"title", *const kPatient = @"recordTarget/patientRole/patient/name", *const kAuthor = @"author/assignedAuthor/assignedPerson/name", *const kDevice = @"author/assignedAuthor/assignedAuthoringDevice/softwareName",
    *const kOffice = @"author/assignedAuthor/representedOrganization/name", *const kCustodian = @"custodian/assignedCustodian/representedCustodianOrganization/name";
- (void)parser:(NSXMLParser *)parser didStartElement:(NSString *)name namespaceURI:(NSString *)space qualifiedName:(NSString *)whole attributes:(NSDictionary *)attributes {
  BOOL known = [space isEqual:kSpace];
  if (!_depth++) {
    _texts = [NSMutableDictionary dictionary], _parts = [NSMutableSet set], _path = [NSMutableArray array];
    if (!known || ![name isEqual:@"ClinicalDocument"]) _problem = [NSString stringWithFormat:@"The document is a %@, not a ClinicalDocument of %@", name, kSpace], [parser abortParsing];
    return;
  }
  if (_depth == 2 && known) [_parts addObject:name];
  if (_key) return [_text appendString:@" "];  // between the parts of a name
  if (_depth > 6) return;                      // no name is that deep
  [_path addObject:known ? name : @"-"];
  NSString *path = [_path componentsJoinedByString:@"/"];
  if ([path isEqual:@"effectiveTime"]) _date = _date ?: attributes[@"value"];
  if (![@[ kTitle, kPatient, kAuthor, kDevice, kOffice, kCustodian ] containsObject:path] || _texts[path]) return;
  _key = path, _from = _depth, _text = [NSMutableString string];
}
- (void)parser:(NSXMLParser *)parser foundCharacters:(NSString *)s { [_text appendString:s]; }
- (void)parser:(NSXMLParser *)parser foundCDATA:(NSData *)d { [_text appendString:[[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] ?: @""]; }
- (void)parser:(NSXMLParser *)parser didEndElement:(NSString *)name namespaceURI:(NSString *)space qualifiedName:(NSString *)whole {
  if (_key && _depth == _from) {
    NSArray *words = [_text componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSString *plain = [[words filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"length > 0"]] componentsJoinedByString:@" "];
    if (plain.length) _texts[_key] = plain;
    _key = nil, _text = nil;
  }
  if (!_key && _depth > 1 && _depth <= 6) [_path removeLastObject];
  _depth--;
}
@end
// A time of the format, 2026[01[31[13[59[59[.9]]]]]][+0100]. Without a zone it is the user's.
static NSDate *dateOf(NSString *s) {
  NSRegularExpression *e = [NSRegularExpression regularExpressionWithPattern:@"^(\\d{4})(\\d\\d)?(\\d\\d)?(\\d\\d)?(\\d\\d)?(\\d\\d)?(?:\\.\\d+)?(?:([+-])(\\d\\d)(\\d\\d))?$" options:0 error:NULL];
  NSTextCheckingResult *r = s ? [e firstMatchInString:s options:0 range:NSMakeRange(0, s.length)] : nil;
  if (!r) return nil;
  NSInteger (^part)(int, NSInteger) = ^NSInteger(int i, NSInteger none) { return [r rangeAtIndex:i].length ? [s substringWithRange:[r rangeAtIndex:i]].integerValue : none; };
  NSDateComponents *c = [NSDateComponents new];
  c.year = part(1, 0), c.month = part(2, 1), c.day = part(3, 1), c.hour = part(4, 0), c.minute = part(5, 0), c.second = part(6, 0);
  if (c.month < 1 || c.month > 12 || c.day < 1 || c.day > 31 || c.hour > 23 || c.minute > 59 || c.second > 60) return nil;
  NSCalendar *calendar = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
  if ([r rangeAtIndex:7].length) calendar.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:(part(8, 0) * 60 + part(9, 0)) * ([s characterAtIndex:[r rangeAtIndex:7].location] == '-' ? -60 : 60)];
  return [calendar dateFromComponents:c];
}

@implementation HKCDADocument
- (instancetype)_initApx:(NSDictionary *)p {
  if (!(self = [super init])) return nil;
  NSString * (^text)(NSString *) = ^NSString *(NSString *k) { return [p[k] isKindOfClass:NSString.class] ? p[k] : @""; };
  _title = text(@"title"), _patientName = text(@"patient"), _authorName = text(@"author"), _custodianName = text(@"custodian");
  _documentData = [p[@"data"] isKindOfClass:NSData.class] ? [p[@"data"] copy] : nil;
  return self;
}
- (NSDictionary *)_apxPlist {
  NSMutableDictionary *p = [@{@"title" : _title, @"patient" : _patientName, @"author" : _authorName, @"custodian" : _custodianName} mutableCopy];
  p[@"data"] = _documentData;
  return p;
}
@end
@implementation HKDocumentSample
- (HKDocumentType *)documentType { return (HKDocumentType *)self.sampleType; }
@end
@implementation HKCDADocumentSample
@synthesize document = _document;
+ (instancetype)CDADocumentSampleWithData:(NSData *)data startDate:(NSDate *)start endDate:(NSDate *)end metadata:(NSDictionary *)metadata validationError:(NSError **)error {
  if ([start compare:end] == NSOrderedDescending) ApxHKRaise(@"startDate (%@) must not be after endDate (%@)", start, end);
  NSXMLParser *parser = [[NSXMLParser alloc] initWithData:data ?: [NSData data]];
  ApxHKDocumentReader *reader = [ApxHKDocumentReader new];
  parser.delegate = reader, parser.shouldProcessNamespaces = YES;
  NSString *problem = [parser parse] ? nil : reader->_problem ?: parser.parserError.localizedDescription ?: @"The document is no XML";
  // UNDOCUMENTED: how strict it is. What the format has exactly once or at least once must be there; without the date the fallback counts.
  for (NSString *part in @[ @"id", @"code", @"confidentialityCode", @"recordTarget", @"author", @"custodian", @"component" ])
    if (!problem && ![reader->_parts containsObject:part]) problem = [NSString stringWithFormat:@"The document has no %@", part];
  if (problem) {
    if (error) *error = [NSError errorWithDomain:HKErrorDomain code:HKErrorInvalidArgument userInfo:@{NSLocalizedDescriptionKey : @"The document is no valid CDA document", HKDetailedCDAValidationErrorKey : problem}];
    return nil;
  }
  NSDate *of = dateOf(reader->_date);
  HKCDADocumentSample *s = [[self alloc] _initApxType:[HKObjectType documentTypeForIdentifier:HKDocumentTypeIdentifierCDA] start:of ?: start end:of ?: end];
  NSDictionary<NSString *, NSString *> *texts = reader->_texts;
  // UNDOCUMENTED: a document that a program wrote has its name as the author, else the organization's.
  s->_document = [[HKCDADocument alloc] _initApx:@{@"title" : texts[kTitle] ?: @"", @"patient" : texts[kPatient] ?: @"", @"author" : texts[kAuthor] ?: texts[kDevice] ?: texts[kOffice] ?: @"", @"custodian" : texts[kCustodian] ?: @"", @"data" : data}];
  [s _apxSetDevice:nil metadata:metadata];
  return s;
}
- (void)_apxWrite:(NSMutableDictionary *)p {
  [super _apxWrite:p];
  p[@"document"] = [_document _apxPlist];
}
- (void)_apxRead:(NSDictionary *)p {
  [super _apxRead:p];
  _document = [p[@"document"] isKindOfClass:NSDictionary.class] ? [[HKCDADocument alloc] _initApx:p[@"document"]] : nil;
}
- (HKCDADocumentSample *)_apxSummary {  // without the XML
  NSMutableDictionary *p = [[self _apxPlist] mutableCopy], *d = [p[@"document"] mutableCopy];
  d[@"data"] = nil, p[@"document"] = d;
  return [HKCDADocumentSample _apxFromPlist:p];
}
@end

@implementation HKDocumentQuery {
  HKSampleQuery *_query;
}
- (instancetype)initWithDocumentType:(HKDocumentType *)type predicate:(NSPredicate *)predicate limit:(NSUInteger)limit sortDescriptors:(NSArray<NSSortDescriptor *> *)sort
                 includeDocumentData:(BOOL)include resultsHandler:(void (^)(HKDocumentQuery *, NSArray<__kindof HKDocumentSample *> *, BOOL, NSError *))handler {
  if (!type) ApxHKRaise(@"A query needs a sample type");
  if (!(self = [super _initApx:type predicate:predicate])) return nil;
  _limit = limit, _sortDescriptors = [sort copy], _includeDocumentData = include;
  __weak HKDocumentQuery *me = self;
  _query = [[HKSampleQuery alloc] initWithSampleType:type predicate:predicate limit:limit sortDescriptors:sort resultsHandler:^(HKSampleQuery *q, NSArray *found, NSError *error) {
    HKDocumentQuery *query = me;
    if (query) handler(query, include ? found : [found valueForKey:@"_apxSummary"], YES, error);  // all in one batch
  }];
  return self;
}
- (void)_apxStart { [_query _apxStart]; }
@end
