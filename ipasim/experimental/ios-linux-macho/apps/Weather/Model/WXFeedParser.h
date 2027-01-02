#import <Foundation/Foundation.h>
#import "WXForecast.h"

// Reads the service's two kinds of documents: <forecast> and <cities>.
@interface WXFeedParser : NSObject <NSXMLParserDelegate>
{
    NSMutableString *_text;      // of the element being read; nil when nobody wants it
    NSMutableDictionary *_city;  // attributes and child elements of the <city> being read
    NSMutableArray *_cities;
    WXForecast *_forecast;
}
@property (nonatomic, readonly) WXForecast *forecast;
@property (nonatomic, readonly) NSArray *cities;

- (BOOL)parseData:(NSData *)data error:(NSError **)error;
@end
