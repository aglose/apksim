// Assertions of the CheckNet app: one line per failure, and a count at the end of each group.
#import <Foundation/Foundation.h>

extern int gChecks, gFailures;
extern const char *gGroup;
void Report(const char *file, int line, NSString *what, NSString *detail);
void Same(const char *file, int line, NSString *what, id got, id want);
int Rounds(int all);  // of damaged input: a tenth, or all of them with CHECKNET_FUZZ set
NSString *Raises(void (^block)(void));  // the exception's name, or nil

#define OK(cond) do { gChecks++; if (!(cond)) Report(__FILE__, __LINE__, @#cond, nil); } while (0)
#define EQ(got, ...) Same(__FILE__, __LINE__, @#got, (got), (__VA_ARGS__))
#define EQI(got, want) Same(__FILE__, __LINE__, @#got, @((long long)(got)), @((long long)(want)))
#define EQD(got, want) Same(__FILE__, __LINE__, @#got, @((double)(got)), @((double)(want)))

void CheckURL(void);
void CheckJSON(void);
void CheckPlist(void);
void CheckArchive(void);
void CheckCollections(void);
void CheckRegex(void);
void CheckPredicate(void);
void CheckXML(void);
void CheckStreams(void);
void CheckSockets(void);
void CheckCFNetwork(void);
void CheckBonjour(void);
void CheckHTTP(void);
void CheckSocketStreams(void);
void CheckState(void);
void CheckDelegates(void);
void CheckProtocol(void);
void CheckTLS(void);
void CheckTrust(void);
void CheckRedirects(void);
void CheckCookies(void);
void CheckRefused(void);
void CheckOwnTrust(void);
void CheckOwnTrustByName(void);
void CheckOldTrust(void);
void CheckConnection(void);
void CheckSlots(void);
void CheckOffline(void);
void CheckProxy(void);
