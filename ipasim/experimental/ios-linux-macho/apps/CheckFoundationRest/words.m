#import "Check.h"
#import <NaturalLanguage/NaturalLanguage.h>
void words(void) {
  NSLinguisticTagger *t = [[NSLinguisticTagger alloc] initWithTagSchemes:@[NSLinguisticTagSchemeLexicalClass, NSLinguisticTagSchemeNameType, NSLinguisticTagSchemeLemma] options:0];
  t.string = @"The quick fox didn't jump over Anna Smith in New York. It was happily running.";
  NSMutableArray *got = [NSMutableArray array];
  NSRange all = NSMakeRange(0, t.string.length);
  [t enumerateTagsInRange:all unit:NSLinguisticTaggerUnitWord scheme:NSLinguisticTagSchemeLexicalClass options:NSLinguisticTaggerOmitWhitespace | NSLinguisticTaggerOmitPunctuation
               usingBlock:^(NSLinguisticTag tag, NSRange r, BOOL *stop) { [got addObject:[NSString stringWithFormat:@"%@/%@", [t.string substringWithRange:r], tag]]; }];
  SAME([got componentsJoinedByString:@" "], @"The/Determiner quick/Adjective fox/Noun did/Verb n't/Adverb jump/Verb over/Preposition Anna/Noun Smith/Noun in/Preposition New/Noun York/Noun "
                                             "It/Pronoun was/Verb happily/Adverb running/Verb");
  [got removeAllObjects];
  [t enumerateTagsInRange:all unit:NSLinguisticTaggerUnitWord scheme:NSLinguisticTagSchemeNameType
                  options:NSLinguisticTaggerOmitWhitespace | NSLinguisticTaggerOmitPunctuation | NSLinguisticTaggerJoinNames
               usingBlock:^(NSLinguisticTag tag, NSRange r, BOOL *stop) { if (![tag isEqual:NSLinguisticTagOtherWord]) [got addObject:[NSString stringWithFormat:@"%@/%@", [t.string substringWithRange:r], tag]]; }];
  SAME([got componentsJoinedByString:@", "], @"Anna Smith/PersonalName, New York/PlaceName");
  SAME([NSLinguisticTagger dominantLanguageForString:@"Der Hund ist nicht in dem Haus"], @"de");
  NSRange r;
  SAME([t tagAtIndex:0 unit:NSLinguisticTaggerUnitWord scheme:NSLinguisticTagSchemeLemma tokenRange:&r], nil);
  CHECK(r.length == 3 && [t tokenRangeAtIndex:60 unit:NSLinguisticTaggerUnitSentence].location == 55);
  NSOrthography *o = [NSOrthography defaultOrthographyForLanguage:@"ru"];
  SAME(o.dominantScript, @"Cyrl");
  SAME(o.dominantLanguage, @"ru");
}
void language(void) {
  NLTokenizer *k = [[NLTokenizer alloc] initWithUnit:NLTokenUnitWord];
  k.string = @"Two cats, 15 dogs.";
  NSMutableArray *got = [NSMutableArray array];
  [k enumerateTokensInRange:NSMakeRange(0, k.string.length) usingBlock:^(NSRange r, NLTokenizerAttributes f, BOOL *stop) { [got addObject:[NSString stringWithFormat:@"%@%s", [k.string substringWithRange:r], f & NLTokenizerAttributeNumeric ? "#" : ""]]; }];
  SAME([got componentsJoinedByString:@" "], @"Two cats 15# dogs");
  CHECK(NSEqualRanges([k tokenRangeAtIndex:5], NSMakeRange(4, 4)));
  k = [[NLTokenizer alloc] initWithUnit:NLTokenUnitSentence];
  k.string = @"It rains. We stay.";
  CHECK([k tokensForRange:NSMakeRange(0, k.string.length)].count == 2);

  SAME([NLLanguageRecognizer dominantLanguageForString:@"Je ne suis pas dans la maison avec les enfants"], NLLanguageFrench);
  SAME([NLLanguageRecognizer dominantLanguageForString:@"これは日本語です"], NLLanguageJapanese);
  NLLanguageRecognizer *l = [NLLanguageRecognizer new];
  l.languageConstraints = @[NLLanguageEnglish, NLLanguageGerman];
  [l processString:@"This is the house that we have seen and it was not small"];
  SAME(l.dominantLanguage, NLLanguageEnglish);
  NSDictionary *all = [l languageHypothesesWithMaximum:3];
  CHECK(all.count <= 2 && [all[NLLanguageEnglish] doubleValue] > .5 && [all[NLLanguageEnglish] doubleValue] <= 1);
  [l reset];
  SAME(l.dominantLanguage, nil);

  NLTagger *t = [[NLTagger alloc] initWithTagSchemes:@[NLTagSchemeLexicalClass, NLTagSchemeNameType]];
  t.string = @"Maria Jones lives in Paris with the Snark.";
  NSRange r;
  SAME([t tagAtIndex:12 unit:NLTokenUnitWord scheme:NLTagSchemeLexicalClass tokenRange:&r], NLTagVerb);
  CHECK(NSEqualRanges(r, NSMakeRange(12, 5)));
  NSError *e;
  NLGazetteer *names = [[NLGazetteer alloc] initWithDictionary:@{@"Creature" : @[@"snark", @"Boojum"]} language:NLLanguageEnglish error:&e];
  SAME([names labelForString:@"Snark"], @"Creature");
  [t setGazetteers:@[names] forTagScheme:NLTagSchemeNameType];
  [got removeAllObjects];
  [t enumerateTagsInRange:NSMakeRange(0, t.string.length) unit:NLTokenUnitWord scheme:NLTagSchemeNameType options:NLTaggerOmitWhitespace | NLTaggerOmitPunctuation | NLTaggerJoinNames
               usingBlock:^(NLTag tag, NSRange x, BOOL *stop) { if (![tag isEqual:NLTagOtherWord]) [got addObject:[NSString stringWithFormat:@"%@/%@", [t.string substringWithRange:x], tag]]; }];
  SAME([got componentsJoinedByString:@", "], @"Maria Jones/PersonalName, Paris/PlaceName, Snark/Creature");

  NSURL *file = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"vectors"]];
  CHECK([NLEmbedding writeEmbeddingForDictionary:@{@"cat" : @[@1, @0], @"dog" : @[@.9, @.1], @"car" : @[@0, @1]} language:nil revision:1 toURL:file error:&e]);
  NLEmbedding *v = [NLEmbedding embeddingWithContentsOfURL:file error:&e];
  CHECK(v.dimension == 2 && v.vocabularySize == 3);
  SAME([v neighborsForString:@"cat" maximumCount:1 distanceType:NLDistanceTypeCosine], @[@"dog"]);
  CHECK([v distanceBetweenString:@"cat" andString:@"car" distanceType:NLDistanceTypeCosine] > [v distanceBetweenString:@"cat" andString:@"dog" distanceType:NLDistanceTypeCosine]);
  [@"nonsense" writeToURL:file atomically:YES encoding:4 error:nil];
  CHECK(![NLEmbedding embeddingWithContentsOfURL:file error:&e] && e);
  for (NSString *kind in @[@"gazetteer", @"embedding"]) {  // a language that is a number
    NSDictionary *odd = @{@"kind" : kind, @"language" : @5, @"entries" : @{@"a" : @[@1]}};
    [[NSPropertyListSerialization dataWithPropertyList:odd format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL] writeToURL:file atomically:YES];
    e = nil;
    id read = [kind isEqual:@"embedding"] ? (id)[NLEmbedding embeddingWithContentsOfURL:file error:&e] : [NLGazetteer gazetteerWithContentsOfURL:file error:&e];
    CHECK(!read && e);
  }
}
