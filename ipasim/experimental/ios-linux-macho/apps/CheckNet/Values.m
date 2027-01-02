#import "Check.h"
#include <stdlib.h>
#include <string.h>

#define U(s) [NSURL URLWithString:(s)]
static NSString *S(NSData *d) { return d ? [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] : nil; }
static NSData *D(NSString *s) { return [s dataUsingEncoding:NSUTF8StringEncoding]; }

void CheckURL(void) {
  NSURL *u = U(@"https://me:secret@Example.com:8443/a%20b/c.tar.gz;v=1?q=1&r=%26#frag");
  EQ(u.scheme, @"https");
  EQ(u.user, @"me");
  EQ(u.password, @"secret");
  EQ(u.host, @"Example.com");
  EQ(u.port, @8443);
  EQ(u.path, @"/a b/c.tar.gz;v=1");
  EQ(u.query, @"q=1&r=%26");
  EQ(u.fragment, @"frag");
  EQ(u.lastPathComponent, @"c.tar.gz;v=1");
  EQ(U(@"http://a/b/c.tar.gz").pathExtension, @"gz");
  EQ(u.absoluteString, @"https://me:secret@Example.com:8443/a%20b/c.tar.gz;v=1?q=1&r=%26#frag");
  EQ(U(@"http://a").path, @"");
  EQ(U(@"http://a/").path, @"/");
  EQ(U(@"http://a/b/").path, @"/b");
  OK(U(@"http://a/b/").hasDirectoryPath);
  OK(!U(@"http://a/b").hasDirectoryPath);
  EQ(U(@"http://a/b/").lastPathComponent, @"b");
  EQ(U(@"http://a/?").query, @"");
  EQ(U(@"http://a/").query, nil);
  EQ(U(@"mailto:a@b.c").path, nil);
  EQ(U(@"mailto:a@b.c").resourceSpecifier, @"a@b.c");
  OK([U(@"") isEqual:U(@"")]);  // Objective-C's is a URL, only Swift's initializer refuses it
  OK(U(@"foo bar") != nil);  // since iOS 17, encoded
  EQ(U(@"foo bar").absoluteString, @"foo%20bar");
  EQ(U(@"http://a/é").absoluteString, @"http://a/%C3%A9");
  EQ(U(@"http://a:b/"), nil);
  EQ([NSURL URLWithString:@"http://a/x y" encodingInvalidCharacters:NO], nil);
  EQ(U(@"http://[::1]:80/x").host, @"::1");
  EQ(U(@"http://a/b%2Fc/d").path, @"/b/c/d");
  EQ((U(@"http://a/b/d/").pathComponents), (@[@"/", @"b", @"d"]));

  // RFC 3986, 5.4
  NSURL *base = U(@"http://a/b/c/d;p?q");
  NSDictionary *resolved = @{
    @"g:h" : @"g:h", @"g" : @"http://a/b/c/g", @"./g" : @"http://a/b/c/g", @"g/" : @"http://a/b/c/g/", @"/g" : @"http://a/g",
    @"//g" : @"http://g", @"?y" : @"http://a/b/c/d;p?y", @"g?y" : @"http://a/b/c/g?y", @"#s" : @"http://a/b/c/d;p?q#s",
    @"g#s" : @"http://a/b/c/g#s", @"g?y#s" : @"http://a/b/c/g?y#s", @";x" : @"http://a/b/c/;x", @"g;x" : @"http://a/b/c/g;x",
    @"." : @"http://a/b/c/", @"./" : @"http://a/b/c/", @".." : @"http://a/b/", @"../" : @"http://a/b/", @"../g" : @"http://a/b/g",
    @"../.." : @"http://a/", @"../../g" : @"http://a/g", @"g." : @"http://a/b/c/g.", @"..g" : @"http://a/b/c/..g",
    @"./../g" : @"http://a/b/g", @"g/./h" : @"http://a/b/c/g/h", @"g/../h" : @"http://a/b/c/h",
  };
  for (NSString *k in resolved) {
    NSString *got = [NSURL URLWithString:k relativeToURL:base].absoluteString;
    if (![got isEqual:resolved[k]]) Report(__FILE__, __LINE__, k, [NSString stringWithFormat:@"got %@, want %@", got, resolved[k]]);
    gChecks++;
  }
  NSURL *rel = [NSURL URLWithString:@"x/y?z" relativeToURL:base];
  EQ(rel.relativeString, @"x/y?z");
  EQ(rel.relativePath, @"x/y");
  EQ(rel.path, @"/b/c/x/y");
  EQ(rel.baseURL, base);
  EQ(rel.description, @"x/y?z -- http://a/b/c/d;p?q");
  EQ(rel.host, @"a");

  EQ([U(@"http://a/b") URLByAppendingPathComponent:@"c d"].absoluteString, @"http://a/b/c%20d");
  EQ([U(@"http://a/b?q") URLByAppendingPathComponent:@"c"].absoluteString, @"http://a/b/c?q");
  EQ([U(@"http://a/b/") URLByAppendingPathComponent:@"/c/"].absoluteString, @"http://a/b/c/");
  EQ([U(@"http://a/b") URLByAppendingPathComponent:@"c" isDirectory:YES].absoluteString, @"http://a/b/c/");
  EQ([U(@"http://a/b") URLByAppendingPathComponent:@"50%"].absoluteString, @"http://a/b/50%25");
  EQ([U(@"http://a/b") URLByAppendingPathComponent:@"what?"].absoluteString, @"http://a/b/what%3F");
  EQ([U(@"http://a/b/c.x") URLByDeletingLastPathComponent].absoluteString, @"http://a/b/");
  EQ([U(@"http://a/b/c.x") URLByDeletingPathExtension].absoluteString, @"http://a/b/c");
  EQ([U(@"http://a/b/c") URLByAppendingPathExtension:@"txt"].absoluteString, @"http://a/b/c.txt");
  EQ(U(@"http://a/b/../c/./d").standardizedURL.absoluteString, @"http://a/c/d");
  OK([U(@"http://a/b") isEqual:U(@"http://a/b")]);
  OK(![U(@"http://a/b") isEqual:U(@"http://A/b")]);

  NSURL *f = [NSURL fileURLWithPath:@"/tmp/a b;c#d.txt"];
  EQ(f.absoluteString, @"file:///tmp/a%20b%3Bc%23d.txt");
  EQ(f.path, @"/tmp/a b;c#d.txt");
  OK(f.isFileURL);
  EQ([NSURL fileURLWithPath:@"/tmp" isDirectory:YES].absoluteString, @"file:///tmp/");
  EQ([NSURL fileURLWithPath:@"/tmp/"].path, @"/tmp");
  EQ([NSURL fileURLWithPath:@"/tmp"].absoluteString, @"file:///tmp/");  // it asks the disk
  OK(!U(@"http://a").isFileURL);
  EQ([NSURL fileURLWithPath:@"/tmp/é"].absoluteString, @"file:///tmp/%C3%A9");
  EQ(@(f.fileSystemRepresentation), @"/tmp/a b;c#d.txt");
  NSError *e = nil;
  OK(![U(@"file:///nope/x") checkResourceIsReachableAndReturnError:&e]);
  EQI(e.code, 260);
  NSNumber *dir = nil;
  OK([[NSURL fileURLWithPath:@"/tmp"] getResourceValue:&dir forKey:NSURLIsDirectoryKey error:NULL]);
  EQ(dir, @YES);

  NSURLComponents *c = [NSURLComponents componentsWithString:@"https://h/p?a=1&b&c=&d=x%20y%26"];
  EQI(c.queryItems.count, 4);
  EQ(c.queryItems[0].value, @"1");
  EQ(c.queryItems[1].value, nil);
  EQ(c.queryItems[2].value, @"");
  EQ(c.queryItems[3].value, @"x y&");
  c.queryItems = @[[NSURLQueryItem queryItemWithName:@"q" value:@"a+b&c=d e/é?"], [NSURLQueryItem queryItemWithName:@"n" value:nil]];
  EQ(c.string, @"https://h/p?q=a+b%26c%3Dd%20e/%C3%A9?&n");
  c.queryItems = nil;
  EQ(c.string, @"https://h/p");
  c.queryItems = @[];
  EQ(c.string, @"https://h/p?");
  c = [[NSURLComponents alloc] init];
  c.scheme = @"https";
  c.host = @"example.com";
  c.path = @"/a b";
  c.fragment = @"x y";
  EQ(c.URL.absoluteString, @"https://example.com/a%20b#x%20y");
  EQ(c.percentEncodedPath, @"/a%20b");
  c.port = @8080;
  c.user = @"u:x";
  c.password = @"p@";
  EQ(c.string, @"https://u%3Ax:p%40@example.com:8080/a%20b#x%20y");
  c.path = @"rel";
  EQ(c.URL, nil);  // an authority needs a path that starts with a slash
  EQ(Raises(^{ [NSURLComponents componentsWithString:@"a"].scheme = @"1x"; }), NSInvalidArgumentException);
  EQ(Raises(^{ [NSURLComponents componentsWithString:@"a"].percentEncodedQuery = @"a b"; }), NSInvalidArgumentException);
  c = [NSURLComponents componentsWithURL:rel resolvingAgainstBaseURL:YES];
  EQ(c.string, @"http://a/b/c/x/y?z");
  c = [NSURLComponents componentsWithString:@"http://user@h:1/p?q#f"];
  EQ([c.string substringWithRange:c.rangeOfHost], @"h");
  EQ([c.string substringWithRange:c.rangeOfQuery], @"q");
  EQI(c.rangeOfPassword.location, NSNotFound);

  NSString *all = @"a b/é?&=+%";
  EQ([all stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLQueryAllowedCharacterSet], @"a%20b/%C3%A9?&=+%25");
  EQ([all stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLPathAllowedCharacterSet], @"a%20b/%C3%A9%3F&=+%25");
  EQ([all stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLHostAllowedCharacterSet], @"a%20b%2F%C3%A9%3F&=+%25");
  EQ([all stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.alphanumericCharacterSet], @"a%20b%2F%C3%A9%3F%26%3D%2B%25");
  EQ(@"%41%c3%a9".stringByRemovingPercentEncoding, @"Aé");
  EQ(@"%ff".stringByRemovingPercentEncoding, nil);
  EQ(@"%4".stringByRemovingPercentEncoding, nil);
  EQ(U(@"http://bücher.example/").absoluteString, @"http://xn--bcher-kva.example/");
}

// ---- JSON ----
static id J(NSString *s) { return [NSJSONSerialization JSONObjectWithData:D(s) options:NSJSONReadingFragmentsAllowed error:NULL]; }
static NSString *W(id o, NSJSONWritingOptions options) { return S([NSJSONSerialization dataWithJSONObject:o options:options error:NULL]); }
void CheckJSON(void) {
  NSDictionary *d = J(@"{\"a\":[1,-2.5,1e3,true,false,null,\"x\\u00e9\\n\\ud83d\\ude00\"],\"b\":{\"c\":{}}}");
  EQ(d[@"a"][0], @1);
  EQ(d[@"a"][1], @-2.5);
  EQ(d[@"a"][2], @1000);
  EQ(d[@"a"][3], @YES);
  OK(d[@"a"][3] == (id)kCFBooleanTrue);
  OK(d[@"a"][5] == NSNull.null);
  EQ(d[@"a"][6], @"xé\n😀");
  EQ(d[@"b"], @{@"c" : @{}});
  EQ(J(@"18446744073709551615"), @18446744073709551615ULL);
  EQ(J(@"-9223372036854775808"), @(INT64_MIN));
  EQ([J(@"0.1") stringValue], @"0.1");
  EQD([J(@"1.7976931348623157e308") doubleValue], 1.7976931348623157e308);
  EQ(J(@"\"\""), @"");
  EQ(J(@" [ ] "), @[]);
  for (NSString *bad in @[@"", @"{", @"[1,]", @"{\"a\"}", @"{\"a\":1,}", @"[01]", @"[1.]", @"[+1]", @"[.5]", @"nul", @"[1 2]", @"\"\n\"", @"\"\\x\"",
                          @"\"\\ud800\"", @"[1]x", @"{a:1}", @"'a'", @"[1e]", @"[-]", @"[\"\\u12g4\"]"]) {
    NSError *e = nil;
    id got = [NSJSONSerialization JSONObjectWithData:D(bad) options:NSJSONReadingFragmentsAllowed error:&e];
    gChecks++;
    if (got || e.code != 3840 || ![e.domain isEqual:NSCocoaErrorDomain]) Report(__FILE__, __LINE__, bad, [NSString stringWithFormat:@"%@ %@", got, e]);
  }
  NSError *e = nil;
  OK(![NSJSONSerialization JSONObjectWithData:D(@"1") options:0 error:&e]);  // a fragment
  EQI(e.code, 3840);
  NSMutableDictionary *m = [NSJSONSerialization JSONObjectWithData:D(@"{\"a\":[]}") options:NSJSONReadingMutableContainers error:NULL];
  [m[@"a"] addObject:@1];
  EQ(m, (@{@"a" : @[@1]}));
  NSError *half = nil;
  NSString *lone = [NSString stringWithFormat:@"%C", (unichar)0xD800];
  EQ([NSJSONSerialization dataWithJSONObject:@{lone : @1} options:0 error:&half], nil);
  EQI(half.code, NSPropertyListWriteInvalidError);
  EQ([NSJSONSerialization JSONObjectWithData:[@"[\"é\"]" dataUsingEncoding:NSUTF16StringEncoding] options:0 error:NULL], @[@"é"]);
  EQ([NSJSONSerialization JSONObjectWithData:[@"[\"é\"]" dataUsingEncoding:NSUTF32LittleEndianStringEncoding] options:0 error:NULL], @[@"é"]);
  EQ([NSJSONSerialization JSONObjectWithData:D(@"{a:'b', /* c */ d:[0x10,+1,.5,],}") options:NSJSONReadingJSON5Allowed error:NULL],
     (@{@"a" : @"b", @"d" : @[@16, @1, @0.5]}));

  EQ(W(@[@1, @1.5, @YES, NSNull.null, @"a/b\"\\\n\t\x01é😀"], 0), @"[1,1.5,true,null,\"a\\/b\\\"\\\\\\n\\t\\u0001é😀\"]");
  EQ(W(@"a/b", NSJSONWritingFragmentsAllowed | NSJSONWritingWithoutEscapingSlashes), @"\"a/b\"");
  EQ(W(@{@"b" : @1, @"a" : @[], @"c" : @{}}, NSJSONWritingSortedKeys), @"{\"a\":[],\"b\":1,\"c\":{}}");
  EQ(W(@{@"b" : @[@1, @2], @"a" : @{@"x" : @"y"}}, NSJSONWritingSortedKeys | NSJSONWritingPrettyPrinted),
     @"{\n  \"a\" : {\n    \"x\" : \"y\"\n  },\n  \"b\" : [\n    1,\n    2\n  ]\n}");
  EQ(W(@[], NSJSONWritingPrettyPrinted), @"[\n\n]");
  EQ(W(@{}, NSJSONWritingPrettyPrinted), @"{\n\n}");
  EQ(W(@[@0.1, @1e100, @(1.0 / 3), @-0.0, @3.0, @(UINT64_MAX)], 0), @"[0.10000000000000001,1e+100,0.33333333333333331,-0,3,18446744073709551615]");
  OK([NSJSONSerialization isValidJSONObject:@{@"a" : @[@1]}]);
  OK(![NSJSONSerialization isValidJSONObject:@"a"]);
  OK(![NSJSONSerialization isValidJSONObject:@{@1 : @2}]);
  OK(![NSJSONSerialization isValidJSONObject:@[[NSDate date]]]);
  OK(![NSJSONSerialization isValidJSONObject:@[@(INFINITY)]]);
  EQ(Raises(^{ [NSJSONSerialization dataWithJSONObject:@"x" options:0 error:NULL]; }), NSInvalidArgumentException);
  EQ(Raises(^{ [NSJSONSerialization dataWithJSONObject:@[[NSObject new]] options:0 error:NULL]; }), NSInvalidArgumentException);
  NSMutableString *deep = [NSMutableString string];
  for (int i = 0; i < 100000; i++) [deep appendString:@"["];
  EQ(J(deep), nil);

  // Changed at random: an answer or an error, never a crash; an answer can be written again.
  NSData *seed = D(@"{\"k\":[1,-2.5e10,true,null,\"\\u00e9\\ud83d\\ude00 é\",{\"n\":{\"x\":[[]]}}],\"z\":\"\\\\\\\"\"}");
  srandom(1);
  for (int i = 0; i < Rounds(6000); i++) @autoreleasepool {
    NSMutableData *bytes = [seed mutableCopy];
    uint8_t *p = bytes.mutableBytes;
    for (int k = random() % 4; k >= 0; k--) p[random() % bytes.length] = random() % 3 ? "{}[]\",:\\u0e-."[random() % 13] : random();
    if (random() % 5 == 0) bytes.length = random() % bytes.length;
    NSError *err = nil;
    id got = [NSJSONSerialization JSONObjectWithData:bytes options:random() & 0x1f error:&err];
    if (!got && !err) Report(__FILE__, __LINE__, @"neither an object nor an error", bytes.description);
    if (got && [NSJSONSerialization isValidJSONObject:got]) [NSJSONSerialization dataWithJSONObject:got options:random() & 3 error:NULL];
  }
  gChecks++;
}

// ---- Property lists ----
static id P(NSData *d, NSPropertyListFormat *f) { return [NSPropertyListSerialization propertyListWithData:d options:0 format:f error:NULL]; }
void CheckPlist(void) {
  NSDate *date = [NSDate dateWithTimeIntervalSinceReferenceDate:86400];
  NSDictionary *d = @{@"s" : @"a<b>&\"é😀", @"i" : @-5, @"r" : @1.5, @"t" : @YES, @"f" : @NO, @"d" : D(@"\x01\x02zz"), @"date" : date,
                      @"a" : @[@1, @[], @{}], @"big" : @(INT64_MAX), @"u" : @(UINT64_MAX), @"empty" : @""};
  for (int format = 0; format < 2; format++) {
    NSPropertyListFormat f = format ? NSPropertyListBinaryFormat_v1_0 : NSPropertyListXMLFormat_v1_0, got = 0;
    NSError *e = nil;
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:d format:f options:0 error:&e];
    OK(data.length > 0);
    EQ(e, nil);
    EQ(P(data, &got), d);
    EQI(got, f);
  }
  NSData *xml = [NSPropertyListSerialization dataWithPropertyList:@{@"b" : @[@1, @YES], @"a" : @"x&", @"c" : date} format:NSPropertyListXMLFormat_v1_0
                                                          options:0 error:NULL];
  EQ(S(xml), @"<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" "
             @"\"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">\n<plist version=\"1.0\">\n<dict>\n\t<key>a</key>\n\t<string>x&amp;</string>\n"
             @"\t<key>b</key>\n\t<array>\n\t\t<integer>1</integer>\n\t\t<true/>\n\t</array>\n\t<key>c</key>\n\t<date>2001-01-02T00:00:00Z</date>\n"
             @"</dict>\n</plist>\n");
  // As plutil writes [1, "a"]: header, array, integer, string, offsets, trailer.
  static const uint8_t binary[] = {'b', 'p', 'l', 'i', 's', 't', '0', '0', 0xa2, 1, 2, 0x10, 1, 0x51, 'a', 8, 11, 13,
                                   0, 0, 0, 0, 0, 0, 1, 1, 0, 0, 0, 0, 0, 0, 0, 3, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 15};
  NSData *bin = [NSData dataWithBytes:binary length:sizeof binary];
  EQ(P(bin, NULL), (@[@1, @"a"]));
  EQ(([NSPropertyListSerialization dataWithPropertyList:@[@1, @"a"] format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL]), bin);
  EQ(P(D(@"{ a = 1; b = (x, \"y z\"); /* c */ c = <0102>; }"), NULL),
     (@{@"a" : @"1", @"b" : @[@"x", @"y z"], @"c" : [NSData dataWithBytes:"\x01\x02" length:2]}));
  EQ([@"\"Hello\" = \"Hallo\";\nBye = Ade;" propertyListFromStringsFileFormat], (@{@"Hello" : @"Hallo", @"Bye" : @"Ade"}));
  EQ([@"(1, 2)" propertyList], (@[@"1", @"2"]));
  NSArray *odd = P(D(@"<plist><array><integer>0x1F</integer><real>nan</real></array></plist>"), NULL);
  EQ(odd[0], @31);
  NSMutableDictionary *m = [NSPropertyListSerialization propertyListWithData:D(@"<plist><dict><key>a</key><array/></dict></plist>")
                                                                     options:NSPropertyListMutableContainers format:NULL error:NULL];
  [m[@"a"] addObject:@1];
  EQ(m, (@{@"a" : @[@1]}));
  for (NSString *bad in @[@"<plist><dict><key>a</key></dict></plist>", @"<plist><foo/></plist>", @"<plist><integer>x</integer></plist>", @"bplist00",
                          @"<plist><array>", @"{ a = ; }", @"<plist><date>today</date></plist>"]) {
    NSError *e = nil;
    id got = [NSPropertyListSerialization propertyListWithData:D(bad) options:0 format:NULL error:&e];
    gChecks++;
    if (got || e.code != 3840) Report(__FILE__, __LINE__, bad, [NSString stringWithFormat:@"%@ %@", got, e]);
  }
  // UTF-16 with a byte order mark: text that is not UTF-16 is an error, and not the empty dictionary of an empty file.
  EQ(P([@"{ a = 1; }" dataUsingEncoding:NSUTF16StringEncoding], NULL), @{@"a" : @"1"});
  static const struct { int length; uint8_t bytes[8]; } wrong[] = {
      {5, {0xff, 0xfe, '{', 0, '}'}}, {8, {0xff, 0xfe, '{', 0, 0, 0xd8, '}', 0}}, {6, {0xfe, 0xff, 0xdc, 0, 0, '{'}},
      {5, {0, '{', 0, '}', 0}}, {6, {0, '"', 0xdc, 0, 0, '"'}}};  // half a character, or half a pair
  for (size_t i = 0; i < sizeof wrong / sizeof *wrong; i++) {
    NSData *bad = [NSData dataWithBytes:wrong[i].bytes length:wrong[i].length];
    NSError *e = nil;
    id got = [NSPropertyListSerialization propertyListWithData:bad options:0 format:NULL error:&e];
    gChecks++;
    if (got || e.code != 3840)
      Report(__FILE__, __LINE__, bad.description, [NSString stringWithFormat:@"%@ %@", got, e]);
  }
  OK([NSPropertyListSerialization propertyList:d isValidForFormat:NSPropertyListBinaryFormat_v1_0]);
  OK(![NSPropertyListSerialization propertyList:@[NSNull.null] isValidForFormat:NSPropertyListXMLFormat_v1_0]);
  NSError *e = nil;
  EQ([NSPropertyListSerialization dataWithPropertyList:@[NSNull.null] format:NSPropertyListXMLFormat_v1_0 options:0 error:&e], nil);
  EQI(e.code, 3851);
  // A dictionary in a file
  NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:@"d.plist"];
  OK([d writeToFile:path atomically:YES]);
  EQ([NSDictionary dictionaryWithContentsOfFile:path], d);

  NSArray *seeds = @[[NSPropertyListSerialization dataWithPropertyList:d format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL],
                     [NSPropertyListSerialization dataWithPropertyList:d format:NSPropertyListXMLFormat_v1_0 options:0 error:NULL],
                     D(@"{ a = 1; b = (x, \"y\\U00e9 z\"); /* c */ c = <0102>; // x\n }")];
  srandom(2);
  for (int i = 0; i < Rounds(9000); i++) @autoreleasepool {
    NSMutableData *bytes = [seeds[i % 3] mutableCopy];
    uint8_t *p = bytes.mutableBytes;
    for (int k = random() % 4; k >= 0; k--) {
      size_t at = random() % bytes.length;
      if (i % 3 == 0 && random() % 2) at = bytes.length - 1 - random() % 40;  // the trailer and the offsets
      p[at] = random() % 2 ? "<>/&;{}()=\"\\ \0\xff\x0f\x14"[random() % 17] : random();
    }
    if (random() % 8 == 0) bytes.length = random() % bytes.length;
    NSError *err = nil;
    id got = [NSPropertyListSerialization propertyListWithData:bytes options:random() & 3 format:NULL error:&err];
    if (!got && !err) Report(__FILE__, __LINE__, @"neither an object nor an error", bytes.description);
    if (got) [NSPropertyListSerialization dataWithPropertyList:got format:NSPropertyListXMLFormat_v1_0 options:0 error:NULL];
  }
  gChecks++;
}
