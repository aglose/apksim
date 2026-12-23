// The name and model of the coding agent's session that launched this instance, as the agent itself records them.
#import <Foundation/Foundation.h>

// Blocking file reads: not on the main thread. Keys "session" (else "automatic", a title
// the agent made up itself) and "model", each only when known.
NSDictionary<NSString *, NSString *> *agentSession(NSString *agent, NSString *session, NSString *home);

// One line of bounded length for a menu: control characters become spaces. Nil when nothing is left.
NSString *agentText(id value);
