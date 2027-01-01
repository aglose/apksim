# Network: the tap, the engine, record, replay and conditions

Agent reference notes, moved out of AGENTS.md so they are read only when needed. A section another doc or a
code comment cites as `AGENTS.md "Name"` is in one of these files: AGENTS.md's index says which.

## Standalone ART radios

ART looks up Wi-Fi Aware, RTT, IMS and eUICC managers by feature in Contexts. WifiTest
checks permissions and an unavailable radio for the optional Wi-Fi managers. TelephonyTest
checks the empty SIM slot, disabled eUICC callback result, IMS permissions and North American
telephone and SIP number parsing. PendingIntent broadcast result codes reach each in-process
recipient independently. Remote recipients still receive the ordinary broadcast default.

The ART control command `network` reports the current state. `online`, `offline` and `airplane-off` change
airplane mode. `wifi` and `cellular` (`mobile` or `data`) accept `on`, `off` or `toggle`. Turning off both
radios stays offline even after `network online`. `wifi signal DBM` and `wifi signal level 0..4` change the
signal. A launch with `--no-network` sets a separate ceiling in Vm.networkAllowed. Neither radio commands
nor leaving airplane mode can lift it. `Connectivity.Profile` initializes the launch VM, the test discovery
VM and each new test guest before application code runs. `--network-profile offline` starts with airplane
mode on and remembers Wi-Fi for `network online`. `--no-network` blocks host traffic while preserving the
reported profile. Declared children inherit both flags. The order of the two flags does not matter.
An unsupported profile fails at parse time. `JobsTest` covers the two kinds of offline
launch and recovery, and `art-check.py` verifies the launch policy through the control socket.

`Connectivity` publishes the default transport, preferring Wi-Fi, and rechecks JobScheduler network
constraints. The DEX ConnectivityManager in `art/kit` compares each registration's old and new networks
and posts changes on its Handler. A subscription for cellular can see it beside the default Wi-Fi. Wi-Fi
signal changes publish a fresh capability snapshot. WifiManager, network broadcasts and Settings.Global
read the same radio state. Rebuild `art/res/dev/apksim/art/kit.dex` with `art/kit/build.sh` after editing the
kit. `network reconnect` or switching the default transport closes tracked guest TCP sockets and disconnects
tracked HTTP connections. This does not cover every native or channel-based connection, telephony state
or traffic capture. The next sections cover traffic conditions and HAR replay.

WifiTest checks the simulated open 5 GHz access point. ConnectivityManager redacts the network
identity even if the caller can get it through WifiManager. TelephonyTest switches profiles and
changes phone grants on a cached manager. DevicePolicyTest checks the password complexity and nearby
streaming permissions on an unmanaged device. A regular phone grant leaves privileged queries denied.

`JobsTest` checks mobile fallback, metering, Wi-Fi signal snapshots, socket closure, blocked jobs and the
launch ceiling. The java-core fixture checks callback dispatch. A separate guest callback probe exercised
signal changes, Wi-Fi to cellular fallback, airplane mode, reconnection and restoring Wi-Fi.

Telephony returns a fresh carrier configuration snapshot on each call, with unbranded
defaults, no active subscription and an empty MMS configuration. The keyed query without
permission returns an empty bundle. Unfiltered reads require READ_PHONE_STATE.

NetworkUsage counts guest Java TCP payloads and HTTP bodies, including HAR responses.
Each successful transfer counts one packet per 1460 bytes rounded up. A mark and reset
does not add the same bytes again. The counters are per VM and exclude native, UDP and
NIO traffic. TrafficProfileTest covers these estimates and guest isolation. TrafficStatsTest
in the test APK exercises a real loopback connection with host networking permitted.

## Standalone ART traffic conditions

The launcher and `network` control accept `3g`, `lossy`, `latency:MS` and `bandwidth:KBPS`.
A space also separates the parameter in a control command. `TrafficProfile` shares the default
engine's `Conditions` parser, rates, jitter and loss draws. A new profile closes existing direct
connections when shaping first starts. `network offline` saves the previous profile for
`network airplane-off`. `network online` clears it. Both options respect the launch network
ceiling and a VM replaying a HAR never enables host sockets.

`Traffic` counts an injected connect round trip against the guest's timeout. Writes and reads
are paced separately in short chunks, carrying fractional milliseconds between calls. The first
read after a write pays the response round trip. On a lossy connection a simulated refusal
times out and a simulated response reset raises a socket error. The controls apply to the
guest's Java sockets and HTTP(S) URL connections, including both HAR transports. The private
guest loopback paths enter before the delay hooks. This approximation does not shape UDP,
NIO channels, native sockets or arbitrary client transports. Socket streams count turns between
uploads and downloads rather than decoding a multiplexed protocol.

One `Traffic` shapes a request: `GuestNet`'s for a URL connection, `GuestSocket`'s for a socket,
`HarReplay`'s for a replayed one. `GuestHttp`, which sends the request when something records,
inspects, maps or fetches it, adds none. It had one of its own, so each of those waited and was
slowed down twice (issue 1748). `GuestNetworkParityTest.checkShapedOnce` counts the delays of each.

The kit clamps Wi-Fi and cellular link-rate snapshots to the selected bandwidth. Registrations
hear a capability change when rates change. In-process instrumentation shell commands run the
main looper's due callbacks before and after changing the network. Ordinary adb shell commands
still use their control connection. `TrafficProfileTest` uses an injected delay clock, an in-memory
HAR and a replay socket. It sends no external traffic. It checks pacing, connect timeouts, a
radio round trip and stable capability snapshots, and the no-network launch ceiling.

## Standalone ART URL connections

An app's `HttpURLConnection` is `JdkHttp`'s with nothing listening, `GuestHttp`'s with recording, the inspector,
`--network-host` or `--network-trust` on, and `HarReplay`'s in a replay. What the app sends, and what it gets, must
not depend on which (issue 1748), and is a phone's (issue 1789): read in `external/okhttp` of android-17.0.0_r1 (the
same in android-16.0.0_r1), `HttpURLConnectionImpl`, `HttpEngine.networkRequest` and `HttpEngine.followUpRequest`.
`GuestRequest` decides it for all three:

- **Redirects.** 300 to 303: a POST, PUT, DELETE or OPTIONS becomes a GET without the body, `Content-Type`,
  `Content-Length` and `Transfer-Encoding`. The app's other headers stay, its own `Cookie` too. `Authorization` stays
  unless the host or port is another. A 307 or 308 is followed for GET and HEAD only, and the app gets that of another
  method. So does it one to another protocol (HTTP to HTTPS too), or one that is no URL. After 20 redirects,
  "Too many follow-up requests: 21" is thrown once, and then the app gets that last redirect's answer. A streamed body
  does not matter, as no redirect is sent one.
- **Cookies.** The app's `CookieHandler`, the one there was when the connection was opened, is asked for each request,
  redirects included, and told of every answer: also of a redirect's, a rule's and a replayed one. The kept cookies
  are a `Cookie` header of their own after the app's. The recorded request has the cookies that were sent, redacted by
  default. The handler gets the headers in a map that finds a name in any case, as `getHeaderFields` gives the app.
- **Restricted headers.** `Origin`, `Access-Control-Request-*`, `Via` and so on are sent, and the app's own `Host`,
  after a redirect too. `art/jvm.options` has `sun.net.http.allowRestrictedHeaders` for `JdkHttp`: the JDK reads it
  once, when its class loads.
- **Null values.** `setRequestProperty` and `addRequestProperty` ignore one. `GuestHttp` used to send the word `null`.
- **A request that failed stays failed.** What the app asks the connection next throws the same, or is null, and nothing
  is sent again. `GuestHttp` used to send a POST once more for each question. In `JdkHttp` this goes for a failed
  `connect()` and `getOutputStream()` too (the JDK would try again), but not for the `ProtocolException` of an output
  stream that there is not, or no longer.
- **Disconnected before the answer.** In `JdkHttp` the request fails, and no other is sent. The JDK's connection forgets a
  `disconnect()` that comes while it connects, and connects once more after one, so `JdkHttp` looks for one itself
  before it connects, after that and after the answer.
- **Headers the connection adds.** These are still the JDK's: `Content-Type: application/x-www-form-urlencoded` when
  the app asked for the output stream (but not for a PUT), `Accept: */*` (JDK 17's longer one before JDK 19; 18, out
  of support, spells it a little differently and is not matched), `If-Modified-Since`, and `Cache-Control` and
  `Pragma` for `setUseCaches(false)`. Either `Accept` is left out of a match, so recordings without it, or from
  another JDK, still match.
- `Content-Length` is always the body's, and there is none when the app never asked for the output stream. An app's
  own, or a `Transfer-Encoding`, is ignored: it announced a body that never came.

`JdkHttp` has the JDK's own connection send each request, a new one for each redirect, so keep-alive, proxies, TLS
with the app's factory and verifier, timeouts and streamed bodies are still the JDK's. Sending everything
through `GuestHttp` was the other way. It has none of keep-alive, proxies and streamed uploads, and it
gives up after 30 s where a phone waits. `CookieHandler.getDefault` and `setDefault` keep the app's handler in its VM
(`GuestNet.install`). The JDK's connection would ask a default of the JVM's itself, and then it takes the `HttpOnly`
cookies out of every `Set-Cookie` that it shows the app.

JDK 24 rewrites an explicit `Host` even with restricted headers allowed. For direct requests with that header,
`JdkHttp` delegates the chain to `GuestHttp` with the same `GuestRequest`. Only the delegate follows redirects and
delivers cookies. The direct path retains zero timeouts, streams fixed-length and chunked uploads to the
connected socket, and keeps the final headers and status after disconnect. Small writes wait for a flush or for
8 KB, as in the JDK's sender and a phone's (`Okio.buffer` in `HttpEngine`): the socket has Nagle off, and each was a
packet. A byte more than the fixed length still fails at its write. `GuestNetworkParityTest` waits for the
first byte at the server before finishing each kind of upload. A loopback server kept quiet for 31.5 seconds
and then returned 204 with a zero read timeout. Proxies and the JDK's authenticator path still use the JDK sender.
Both that sender and the ordinary JDK path save TLS details before reading the status. An empty reply can release
the connection immediately. `GuestNetworkParityTest` checks the header across a redirect and empty HTTPS replies
with an app authenticator.

Measured on Linux x86_64 with JDK 24 against a server in the same process, warmed up, per request: a small GET
70-90 us before and 50-91 us after, a small POST 71-103 and 59-101, a GET with one redirect 500-620 and 91-168. The
JDK closes a socket that answered with a redirect, and `JdkHttp` reads the answer and keeps it: 1000 redirects opened
1000 sockets before, and none after. Uploads and a download of 300 MB run in a 100 MB heap.

`GuestNetworkParityTest.checkAsOnAPhone` has Android's rules, with nothing on, while recording, inspected and with a
rule. `checkCookiesAndRedirects` runs more requests in the same four ways, and compares what the server was sent and
what the cookie store kept. A recording made before issue 1748 was fixed lacks the form `Content-Type` and the cache
headers, so a replay that matches on headers needs it made again.

Not done, unlike a phone:
- Whether or not anything listens, a phone sends `Accept-Encoding: gzip` and unpacks the answer, sends no `Accept` and
  no cache headers of its own, gives a PUT a form's `Content-Type` too, takes `PATCH`, and sends a POST when
  `setDoOutput(true)` was called and the stream was never asked for.
- The default engine has the JDK's connection as it is, and so all of issue 1789 (issue 1819).

The JDK retries a buffered POST internally when the server closes without a status line.
ART sets `sun.net.http.retryPost=false` at startup. `GuestNetworkParityTest.checkPostOnce` counts
both an explicit POST and a GET turned into one by writing to it. Neither may send the order twice.

`GuestHttpCallbacks` keeps the app's `Authenticator` and `ResponseCache` in its VM. An unmapped
live request with an authenticator lets the JDK handle a challenge on that hop. Host mappings and
inspector answers keep their own transport. An explicit proxy bypasses the guest cache. A cache
hit needs no wire request. Closing a read early aborts the cache write. The JDK can handle a 401
internally, so the cookie handler does not see every intermediate challenge.

`GuestHttp` opens its socket at connect or first output and reuses it when sending the request.
It defers the connection for a possible mock, cache hit or JDK authentication. With recording or inspection on, streaming uploads
are still buffered. A server can close that socket before the request comes. So it is read for 1 ms first (`gone`), as
the JDK reads one that it kept, and a request without a body goes out on a new one if it ended. A POST fails, as with
nothing on, and so does an upload that the direct JDK 24 path has streamed already. On a phone all fail
(`StreamAllocation.recover` in `external/okhttp`, android-17.0.0_r1).
When a rule answers such an upload with a redirect, its connection is closed and the next address is asked on one of its own.
A disconnect closes the active live socket. The status and the headers of an answer that was there stay, whatever listens
and in a replay, and `connect()` does nothing then: `HttpURLConnectionImpl.disconnect` only cancels the engine, which has
them (android-17.0.0_r1). A disconnect cannot interrupt a separate
inspector forward or a shared replay fetch. When an app cancels before the status line, the
recording keeps the cancellation. Any other request that was sent and has no whole answer has an entry with the exception
in `_apksimError` too, and `network failures` counts it: the server hung up, a read timed out, or the body stopped
halfway. Such a part was recorded as a whole 200 before. When the app reads the body as it comes, the entry has what
came (`GuestHttp.TeeStream`). After a timeout the app can read on, so that entry is made once the app closes the stream
or disconnects. A `disconnect()` before the end of the body gives "closed by the app", during a read and between two. An app
that has all it wants need not read to the end: it takes the status only, or its parser leaves the last chunk. So between
reads `disconnect()` first takes the rest for the entry, for 100 ms (`TeeStream.drain`), and a body that is whole then has
no reason. With a JDK authenticator only what is here already is taken, and a body without a length that the app has not read
to its end counts as cut there, as the JDK does not tell its end. JDK 17 takes an early end there for the end, so `GuestHttp` counts a body of known length. A body whose stream the app closes by itself is recorded as far as it was read, without a
reason. `GuestNetworkParityTest.checkDisconnect` has them all. An upload that the direct JDK 24 path streams has one too when the
server hangs up before the rest is sent (`checkEarlyWire`). Not done: a request over a socket that a rule changes has no
such entry, nor has such an upload when the app gives it up after a failed write and never asks for the answer. The default engine also records a client close while waiting
for the mapped server, including a partial response when available. Replay skips these entries.

In `checkEarlyWire` the server replies as soon as it has the headers of each of the first two uploads, then reads
their two bytes before letting the client proceed. Waiting for EOF let the second upload's redirect reset the socket
with the reply unread. That ended the server before the third upload, the one it has to reset itself.

Each redirect gets its own inspector match and HAR entry. A request is one hit of its rule: `GuestInspector.match` counts,
and `find` only looks. For a followed response the live socket has a short read budget, also where the app set no timeout,
and a capture limit. With a JDK authenticator only already available
bytes are taken. A page can redirect to itself, or to a sign-in that leads back, until the cookie it set is there. When
the fetched redirects that are kept lead in such a circle, `HarReplay.follow` drops the one for the address that is
asked next, so that request gets the site's new answer. It is asked before every request, as an app can follow redirects by
itself, over a socket or with a new `HttpURLConnection` for each. Such a connection's first request counts as following only
when it is for the very address in the kept `Location`: any other is a repeat, answered from what is kept (`HarReplayTest`).
The default engine sees sockets only and keeps no circle at all (`Recording.addFetched`). OUT has every answer in its order
for a later replay.
Checked by `checkFetchedLoop` and `FetchCheck`.
A server that could not be reached while recording, and has no answer in the recording, fails `connect()` and a redirect
to it in the replay with the recorded failure, as it does for a socket (`checkConnectFailure`). Before, the app saw a
server there, and its request was a miss.
The final URL is visible through `getURL()`. After connection a single
request property comes from the app's captured headers, the last one of a name that was added twice. `GuestNetworkParityTest.checkRedirectHops`
uses synthetic cookies with redaction off for those headers and checks that replay of both hops
makes no live request. `checkDisconnect` stops a request waiting for headers.

## Standalone ART replay

`--network replay FILE` reads a local HAR once with the default engine's JSON parser. Each VM gets
a cursor of its own before the application starts. `HarFile` indexes complete responses by method,
normalized URL and the request body digest. Query order and default ports do not matter. Repeated
parameters do. The last response to an identical request repeats. A HAR with redacted typed input
can supply the fallback for that URL. Redacted response headers stay out and a body stored decoded
is served without the old gzip encoding or length.

`HarReplay.install` saves the simulated radios before turning off the VM's host socket flag. Changing
the profile changes the network reported to the app but keeps that flag off, including for translated
ARM64 code. `--no-network` still blocks host traffic. The platform URL handlers answer HTTP and
HTTPS from the cursor. Java socket clients get an in-memory HTTP/1 stream. `ReplayWire` reads an
ordinary or chunked request on the first read and replies with Connection close. `ReplayTls` only
layers over that stream. It presents the recorded host certificate chain to the client. The TLS
protocol and cipher values describe the simulated session. No server handshake occurs. The client
continues to check hostnames and pins. A socket client needs a certificate chain in the HAR for
HTTPS. Neither replay path contacts a real server or reads a secrets sidecar.

A miss gives HTTP 599. `network unmatched` reports it and `network unmatched clear` acknowledges it.
Instrumentation fails a test with an unacknowledged miss after running its teardown. `HarReplayTest`
checks body matching, response ordering, radio isolation, errors and chunked requests. In the sample's
`NetworkReplayTest`, run with `-e networkReplay true` and `--network replay` pointing at
`app/src/androidTest/network/greeting.har`. The five ordinary cases cover OkHttp, HttpsURLConnection,
a radio toggle, a cleared miss and a fresh test guest. With `-e unmatchedOnPurpose true`, the
deliberate miss must fail its test. The separate offline startup test also takes
`-e networkProfile offline --network-profile offline`.

This path does not implement recording, fetching on a miss, custom matching flags, response timing,
HTTP/2, WebSockets, pipelining or native socket replay. Native host libraries
cannot be combined with replay. Plugins are trusted host code and do not run behind these hooks.

## Network usage

`LazyBinderServices.onMiss("netstats")` supplies `NetworkStatsService` on first lookup (issue 847). The framework's
`NetworkStatsManager` opens a local AIDL session with empty summaries and histories. `TrafficCounters` counts bytes
and packets across `Net.inputStream`/`Net.outputStream` (split into total vs. mobile by `Radios` transport state,
reset between tests), and `ShadowSimTrafficStats` returns those counts for total, mobile, and own-UID queries instead
of `UNSUPPORTED` while keeping `getAndSetThreadStatsTag` shared with Robolectric's thread-local (`TrafficStatsTest`,
`SystemSourcesTest.networkStatsService`).

`ShadowSimCookieManager` (extending `android.webkit.RoboCookieManager`) implements RFC 6265 `Domain`, `Path`,
`Expires`, `Max-Age`, and `Secure` rules, defaults `acceptCookie()` to `true`, reports accurate booleans to
`removeAllCookies`/`removeSessionCookies` callbacks, and keeps cookies in `dataDir/apksim-cookies.tsv`
(`CookieManagerTest`). WebView's pages on a Mac have the same ones: webview.md, "Cookies".

## Network (record, replay, conditions)
docs/network.md is the spec. `--network record FILE` captures every HTTP(S) exchange into a HAR (bodies, headers,
timings, each host's certificate chain; Authorization, Proxy-Authorization, Cookie and Set-Cookie redacted, more with
`--network-redact`), `--network replay FILE` answers from it with nothing leaving the process (match on method, URL,
body hash, optionally headers; `--network-ignore-query/-header`; an unmatched request gets a 599 with the closest entry
in the log, and in a test run fails the test it happened in unless it ran `apksim network unmatched clear`),
`--network-profile` and the `network` command set conditions (offline, 3g, lossy, latency, bandwidth), and
`--network-host H=ADDR:PORT` points an address compiled into the app at a fixture server (`--network-trust CERT` for
its certificate). Any option turns it on; without one, the hooks cost one static read.
- **Observing and intervening are separate (redesigned 2026-11-15; docs/network.md "Two mechanisms").** Until then
  every capture (a recording, `--rec net`, the inspector) put all of the app's connections through `NetEngine`, a
  proxy that ended the app's TLS and spoke only HTTP/1.1: no ALPN, so gRPC never connected (issues 367, 387), a
  loopback socket the beam sandbox denied (317), HLS players stuttering, every connection closed when the channel
  came on. Now observing is the **tap** (`Tap`): the app's sockets are its own (direct connect, the TLS its factory
  makes, the server's ALPN choice, so HTTP/2 and gRPC), and only what passes through their streams is copied (one
  array copy and a queue node per read or write on the app's thread) for the `apksim-net-tap` thread to decode:
  `TapHttp1`, `TapHttp2` with `Hpack` (tables written out from the JDK's own implementation), `TapWebSocket`.
  A decoder that cannot read a connection, or a queue 48 MB behind, drops that connection's capture, never its
  bytes; nothing the tap does can fail or delay a request. Entries also record failures (`_apksimError`), streams
  still open at a save (`_apksimUnfinished`), trailers, WebSocket messages and every connection with its TLS and
  ALPN (`log._apksimConnections`). The engine is for what must stand in the way, per connection (`Net.route`):
  `MITM` (answered: replay; a host an inspector rule's pattern names, `Inspector.concerns`, every host when it names
  none; a mapped host while recording), `RELAY` (carried untouched and shaped: conditions, a mapped host; the app's
  TLS stays end to end and the tap reads it), else `DIRECT`. A rule added or removed closes the connections it
  changes the route of (`Net.rulesChanged`), as conditions do when they begin; `network reconnect` closes all.
  `rec on net` in a running app closes nothing: connections already open stay unread (HPACK needs a connection
  from its first block) and the answer says how many.
- The tap emits a WebSocket upgrade once, at the 101. Its entry shares `TapWebSocket.messages` with the decoder.
  After appending a complete message and trimming the list, `TapWebSocket.add` calls `Net.changed` in live mode.
  Otherwise a message after the previous save could stay in memory even on exit. `TapCheck websocket-save`
  reads the HAR after two automatic saves and the exit flush, with just that one request.
- `network failures` counts a failed connect per request, not per address (`NetFailures.attempt`/`connected`/`failed`,
  issue 740: on a host with no IPv6 route every dual-stack request listed its AAAA address while IPv4 worked). The
  socket layer sees one connect per address, so a failure is held until nothing can take it back: another address of
  the same host:port, its connect starting within 1 s of the failure (or already under way), that connects drops it,
  and one that fails too takes it over (one line, the last address). A read counts what is held unless such a connect
  is under way, and what a read reported stays (the count never goes down). Direct connects, the ones conditions
  fail and the ones through the engine are accounted alike. Two requests failing on different addresses of one host at
  once merge into one. The same address failing again, or a connect later than that, is a request of its own. Not done:
  inspector rows and recordings stay per connect, as they happened.
- **Certificate authorities** (`TlsTrust`, both engines; issue 1853). An app trusts the JDK's authorities. Behind a company's
  proxy each HTTPS request fails its handshake, and nothing but the app's own exception said so. `network failures` now has
  `HOST TLS handshake failed: the certificate's authority is not trusted: ISSUER`, and the log names each authority once with
  the option that adds it. How: the trust managers of a TLS context are wrapped when it is made (`SSLContext.init`, and the
  defaults of `SSLContext`, `SSLSocketFactory` and `HttpsURLConnection`: `MethodTranslator.NET_HOOKS`; ART:
  `GuestSecurity`, `GuestHttp`, `HarReplay`, `JdkHttp`, `WebTransport`), for the JDK's provider alone. A wrapper passes the question and the exception
  on, so nothing is trusted that was not. An `X509TrustManager` that is not told the socket stays one that is not, with
  `--network-trust` on ART too (`GuestNetwork.PlainFallback`): the JDK checks the server's name after it, and not after an `X509ExtendedTrustManager`. Only a refusal is looked at: it counts when
  the PKIX builder found no path (`CertPathBuilderException`) and no accepted authority has the name of an issuer on the way
  up from the server's certificate (any of them: a server may send a retired authority's signature of a trusted one as well). An
  expired certificate, another name, a pin and a rule of the app's own are none, and have no line. When the trust manager
  does not have the JDK's authorities (the app's own store), the line says "by the app's own trust manager" and the log
  nothing, as no option helps. One whose `getAcceptedIssuers` is empty does not tell, and is taken to ask the JDK's, as most do:
  a store of its own behind that is told as the JDK's, and not at all when the JDK has the authority. Of the certificate only the issuer's name is printed.
  A default the app sets (`SSLContext.setDefault`, `HttpsURLConnection.setDefaultSSLSocketFactory`) is the one it gets, with
  `--network-trust` too, also when it sets it by reflection (`JniNames.method` runs `Net.reflected`'s; on ART a reflective call
  meets the same hooks). On ART it makes the request also where apksim does (`GuestHttp`, a replay's fetch), and a page's TLS
  there has the JDK's authorities and the file's, as the default engine's pages do.
  On ART a request that was sent has an entry with its failure, which is no second one when the reason is a refusal that was
  counted (`GuestNetwork.refused`: the JDK tries a GET without an answer again, on a connection of its own).
  The engine's handshakes hold a refusal (`Net.heldRefusal`) until it is final: `--network-trust` may let the server in, a
  replay's fetch counts its request itself, and for an app on a real device (`DeviceProxy`) the device's own TLS decides. The option to name:
  `--jvm -Djavax.net.ssl.trustStore` on the default engine, where `--network-trust` is for what the engine carries;
  `--network-trust` on ART, which takes no such `--jvm` option. A TLS context costs about 3 ms more, once (the JDK's own takes
  100 ms); a handshake that works, one more call. Not seen: TLS in native code, a client that asks a trust
  manager itself instead of a TLS context (Ktor's CIO), a JVM given `-Djavax.net.ssl.keyStore` (its default context),
  on the default engine `SSLContext.init` by reflection. Not done there: a default that an app sets through a `MethodHandle`
  or from native code is not noticed, and the app gets the JDK's instead.
  Checked by `scripts/check-net-trust.sh` (`TrustCheck`: direct, inspector, recording, fetch, both options),
  `check-page-proxy.sh`, `GuestNetworkParityTest` and the test app's `UntrustedAuthorityTest` on both engines.
- A reply can arrive between `Tap.unfinished` and the recording's copy of completed entries. The first unfinished
  copy gives the exchange (`Tap.Ex`) a token shared with later copies and the final entry. Two requests decoded
  from one chunk can share even their start time. `Recording.appendPending` indexes the pending tokens and drops
  a copy only if this save or flight recording includes its final entry. With nothing pending it skips the scan.
  Both tap waits stay outside the recording lock. `HarSnapshotCheck` in `scripts/check-net-tap.sh` queues a reply
  in that gap for both exports, including identical requests, partial HTTP/2 bodies and a reset.
- Where it hooks (measured: the owner's R8 build has no `okhttp3/OkHttpClient$Builder`, R8 renamed OkHttp): the
  translator sends app calls to JDK APIs, which R8 never renames, to `dev.apksim.net.Net` (`MethodTranslator.NET_HOOKS`):
  `Socket.connect`, `Socket.getInputStream`/`getOutputStream` (the tap's seam: the stream is wrapped, never the
  socket, so Conscrypt's and gRPC's own calls on the socket's class are untouched),
  `SocketFactory`/`SSLSocketFactory.createSocket(host, port)`, `SSLSocketFactory.createSocket(socket,
  host, port, autoClose)`, `URL.openConnection`/`openStream` and `HttpsURLConnection.setSSLSocketFactory`. (A URL whose
  handler is the app's own, `URL.setURLStreamHandlerFactory`, keeps its connection as it is: one that Horologist makes for
  Firebase throws from `getSSLSocketFactory`, and its OkHttp's sockets go through the hooks anyway.) A connection
  routed to the engine goes to its loopback port instead (a first line says where it was going and `answer|relay`;
  the engine answers with the real connect's result). Answered, TLS on such a socket is a `FakeTlsSocket`: its
  handshake gets the server's certificates from the engine (the real chain, so hostname checks and pins pass) and the
  bytes stay plain text, so HTTP/1.1 is readable (a client offering h2 without http/1.1, as gRPC does, sends hello
  field `h2=LIST`: while a rule concerns its host the reply's `a=` is what the server agreed and `EngineH2` carries the
  connection, issue 703, as it does plain h2 that begins with the preface; else it is a tunnel, reply `TUNNEL`, real
  TLS over the relayed bytes, `Inspector.tunnel`, read by the tap and closed by `rulesChanged` once a rule concerns it).
  `EngineH2`: one reader and one writer thread a side, a thread or two a stream, all state under one lock; connection
  windows are given back on arrival, stream windows as the bytes go on; headers are written as plain literals with the
  dynamic table off; a mock or forward answer is made by the HTTP/1.1 code (`Conn.answerFor`) and translated; exchanges are
  `Tap.Ex`. An app's own TLS factory is asked to check the name there only if the app asked its
  socket to (hello field `id=HTTPS`): else, as end to end, the app checks the chain itself (gRPC may expect another name). The socket's `getApplicationProtocol()` is null until the handshake: it was "", which gRPC's Android
  negotiator, asking before it, took for an answer, so a rule broke every gRPC call over TLS. Not done: replay to
  such clients, gRPC trailers through a forward rule. Checked by `scripts/check-h2-tunnel.sh` and
  `media-protocols-check.py --rules`. For the missing-server case `H2RuleCheck` joins the accept thread after closing the
  listener. On Linux a pending accept could still take the next connection and serve `/plain` with 200 when the test
  expected 502. Repeating the in-memory TLS case on one CPU reproduced this 167 times in 300 runs, zero with the join.
  The engine logs `TLS handshake offers ALPN
  none|h2|...` with the TLS setters the app called, once per host, port, offer and set of setter calls (issue 395); it also takes Conscrypt's
  `setApplicationProtocols(String[])`, which OkHttp's Android adapters find by reflection. The JDK's
  HttpURLConnection is not app code: its socket factory is wrapped (`Net.TrackingFactory`) and hands the JDK a
  `TapSslSocket` (the real socket, every call passed on, streams copied); plain http, and anything the engine
  answers, gets the engine as an HTTP proxy.
  `NetResolver` (META-INF/services) answers every JVM lookup: offline fails it, replaying returns a 198.18/15
  placeholder. Natives: offline only (`bionic_net.c`, Mac). Loopback is never touched, except the ports `apksim beam config allow-loopback` opened (`Net.bypass`, issue 440: read like any host)
  (`-Dapksim.netCheckLoopback=true` lifts that for `scripts/check-net-tap.sh`, whose servers are on this machine).
- `--network-host` and `--network-trust` are also serve and beam launch options (issue 429): `--network-host` only to an
  address on `serve --network-host-allow ADDR[:PORT]` or the beam owner's `apksim beam config allow-host` (`HostAllow`,
  checked by `scripts/check-host-allow.sh`), and the certificate inline as `--network-trust inline:BASE64`
  (`Net.trustInline`; the launcher passes it through), never a host file.
- Code that runs for every app references only JDK types (no OkHttp), as for org.webrtc ("Video").
- Offline also drops the engine's open connections, flushes the JDK's lookup cache (`InetAddress.cache`, as Android
  flushes its resolver's) and takes ConnectivityManager's default network away (`NetConnectivity`). Robolectric finds
  the active network by its type (`getActiveNetwork` looks up netId TYPE_WIFI), so `HostNetworks` gives the default
  network that netId: before, apps got Robolectric's stand-in (no INTERNET or VALIDATED capability). Which of the
  host's interfaces that is: "Which of the host's interfaces" below.
  `setDefaultNetworkActive(true)` with an active network calls onAvailable itself, so NetConnectivity sets it first.
  The shadow's state is static, so NetConnectivity applies an offline launch profile before the Application exists
  (`SimTestEnvironment.setUpApplicationState`): `Application.onCreate` sees no network, in Host and in tests.
- What a device's system server has already sent or sends at once, which Robolectric never does (issue 96: an app's
  coroutine awaiting a sticky broadcast or a network callback waited for ever, no exception): `SystemBroadcasts` keeps
  the sticky WIFI_STATE_CHANGED, Wi-Fi NETWORK_STATE_CHANGED, CONNECTIVITY_ACTION (from ConnectivityManager, again on every
  `network offline|online|airplane-off` and HostNetworks install, which publishes nothing under `--network-profile offline`) and
  ACTION_BATTERY_CHANGED (full, not charging; BatteryManager reads it: storage-and-device.md "System state an app reads"), and
  RINGER_MODE_CHANGED (again when `setRingerMode` changes it),
  ACTION_SCO_AUDIO_STATE_UPDATED (disconnected) and USB_STATE (nothing connected) with an API 37 emulator's extras, set before Application.onCreate and the providers InstallState creates,
  in running instances and every test. `ShadowSimConnectivityManager` runs network callbacks as ConnectivityService
  does: a default callback is owed the active network, requestNetwork and registerBestMatchingNetworkCallback one
  network (the active one if it satisfies the request, else the first that does), registerNetworkCallback every
  network that satisfies it (`NetworkRequest.canBeSatisfiedBy`). What each is owed is decided as it registers and at
  every change (`rematch`: HostNetworks install, NetConnectivity, which no longer calls callbacks itself), as diffs
  against what it was told (onAvailable + onCapabilitiesChanged + onLinkPropertiesChanged + onBlockedStatusChanged,
  changed capabilities or links, onLost), queued per callback and run in order on its handler (a background ConnectivityThread without one, as on Android);
  a change made on that thread runs the queue at once (unless it is made from inside that callback: then the drain
  under way delivers it after the current announcement), so offline and online before a registration's post give
  available, lost, available. A default callback or a request hears onLost only when its network disconnected or
  nothing replaces it: a switch to another network is just onAvailable, as Android reassigns (a listen hears every
  loss; `NetConnectivity.switchDefaultToEthernetForTest` is SystemSourcesTest's hook for it). Only connected networks
  are offered. requestNetwork with a timeout that nothing satisfies by then hears onUnavailable on its handler (the
  uptime clock) and is released; the 100th outstanding request is refused (`SystemLimits`, instrumentation-tests.md); satisfied or unregistered first, the timeout is cancelled. The host's networks are
  installed before Application.onCreate in running instances too (InstallState), so a monitor registered there hears
  connected first (apksim://system-sources' "startup heard": it heard Wi-Fi down and its default network lost before
  that when Host installed them after onCreate). HostNetworks' networks carry a device Wi-Fi's capabilities (NOT_RESTRICTED, TRUSTED,
  NOT_METERED..., which a default NetworkRequest asks for). `SystemBroadcasts.ShadowSimAudioManager` sends
  VOLUME_CHANGED_ACTION (STREAM_MUTE_CHANGED_ACTION) when setStreamVolume or adjustStreamVolume changes a stream, and
  in running instances applies the change to the sound (docs/internals/media.md, `StreamGains`, issue 755).
  Robolectric prints every broadcast it sends to stderr, so a sticky nobody listens for yet is only kept.
- Which of the host's interfaces is the app's Wi-Fi (`HostNetworks.install`, issue 1837), of those that are up and have an IPv4 address,
  the first of:
  1. one named `en*` or `eth*`, or one of any name that an IPv4 default route in `/proc/net/route` leaves by (`defaultRoutes`: Wi-Fi's
     `wlp2s0`, a bridge or a bond with the address of its card, a container's). Those with such a route come first, in the file's
     order (lowest metric first), so a card whose cable leads nowhere (`enp9s0`) is not the active network;
  2. `wl*` without a default route;
  3. a point-to-point link with one (`ppp0`, `wwan0`, a WireGuard link in a container). Before, it was a VPN with no network under it.
     Of two it is the last: a full-tunnel VPN's route has a lower metric than the one of the link under it;
  4. `tap*` without one (a sandbox's user-mode network). It comes last, as a virtual machine host has taps for its guests: before
     `ppp0`, the modem's link would be a VPN over a guest's tap.

  The app sees that one as the active network, every other of 1, every other `wl*` if it is a `wl*` itself (a second adapter on a
  device's own access point; likewise `tap*`), and the other point-to-point links as VPNs over it. `docker0`, `virbr0` and the like have no default route and stay out. A Mac has no such file,
  so there it is the names alone. At first only `en*` and `eth*` counted: `getActiveNetwork()` was null on a Linux laptop, no callback
  came, and F-Droid said "You're offline" though its requests got through. Reading and sorting takes 0.6-0.75 ms of the 17 ms the install takes,
  once, when the app first asks for its networks. Checked: `SystemSourcesTest` and `NetworkDetailsTest` (22 tests) on `wlp2s0` beside
  such a card and a second Wi-Fi, on `ppp0` with a /32 under a VPN and beside a tap, and on `wlan1` and `tap0` without a route (`scripts/ci-tests.sh`); by names alone 15 of them fail
  on `br0` and 12 on `ppp0`. Not done: a modem's link beside an `en*` or `eth*` card that leads nowhere is taken for a VPN over that
  card (a real VPN looks the same); a host with IPv6 only, a default route in another table than `main`, networks that come and go
  after the launch (issue 1854). `--engine art` needs none of this, as below.
  F-Droid shows "You're offline" again when its fetch fails, so look at `logcat on` too: an app gets the JDK's certificate
  authorities, not those added to the host (a company proxy's), which `curl` has (website/docs/network-overview.md).
- A sandbox or container with no network interface but the loopback, whose JVM has a proxy (`--jvm -Dhttps.proxyHost=...`, `http.` or
  `socksProxyHost`), is online: `HostNetworks` shows a stand-in Wi-Fi there (`wlan0`, 10.0.2.16/24). Without it the app was
  told of no network, so WorkManager never ran work that needs one, and an app that picks a network for its requests
  sent none. Checked: `SystemSourcesTest` in a container with `--network none` (`scripts/ci-tests.sh`): 11 of its 18
  tests failed before. The same with `--network replay` (`Net.replaying`), where every request is answered
  from the recording: before, a hermetic run there had requests answered but no network, and failed the same 11 tests. As
  a replay needs nothing of the host, it has the stand-in also beside interfaces that do not count, such as a laptop's
  `docker0` with its Wi-Fi off, or a VPN's alone; a proxy has not, as it may be out of reach there.
  With neither an interface, a proxy nor a recording there is still no network. Not done: the app's own
  `NetworkInterface` and native `getifaddrs` calls, which still see only the loopback.
  `--engine art` needs none of this: its Wi-Fi is simulated whatever the host has, and it takes no proxy for its JVM.
  A WebView's pages go through that proxy too: `Net.connectThrough` asks it for the host with a CONNECT, by name, for
  https and (`http.proxyHost`) for http, not for this machine (its own addresses too) nor for `http.nonProxyHosts`. A tunnel
  the page has not spoken on yet goes by its port: 80 is http, any other https. Before, the page proxy looked
  the name up itself, which nothing in such a sandbox answers (`net::ERR_NAME_NOT_RESOLVED`). What the proxy refuses is
  `ERR_CONNECTION_REFUSED`. Rules, conditions, offline and recording go by the page's host, not by the proxy's, which may be
  on this machine; the engine is told the proxy too and looks no name up (`NetEngine.Conn.proxy`). Checked: `check-page-proxy.sh` (live, proxied) and, by hand, a sign-in page on Linux x64 in a sandbox
  with no interface. Not done: `socksProxyHost`, a proxy with a password, a proxy that takes no CONNECT for port 80. The app's
  own requests are as before. An HTTP client that connects to the proxy itself (OkHttp) makes, for one at a loopback address, a
  connection that rules, conditions, offline and replay leave alone: with `--network replay` it still reaches the real
  server, and nothing is listed as unmatched. For a proxy elsewhere all but the rules and `--network-host` of the host asked
  for apply: `Net.route` sees the proxy's name. At a loopback address its HTTPS is recorded (`Tap.layered`), its plain http is not.
  `HttpURLConnection` goes through `Net.open`, which looks at the host asked for: offline refuses a new request, rules, conditions
  and replay apply, and its plain http is recorded. What the engine sends for it (plain http while `Tap.on`, a slowed
  request, one to a host with a rule or a mapped one, a fetched one under replay) goes out directly, as `NetEngine.Conn.proxy` is set only for a page's tunnel, so in a
  sandbox whose only way out is the proxy it fails: a 502, or for a fetched one the 599 of an unmatched request, listed as such. HTTPS that is only recorded goes through the JVM's proxy.
- WifiManager as a connected API 31+ device's (`SimWifi`; issue 96's actual cause): getMaxSignalLevel() 4 and
  calculateSignalLevel(rssi) on RssiUtil's default thresholds (-88/-77/-66/-55), the static
  calculateSignalLevel(rssi, n) by the classic -100..-55 formula, getConnectionInfo at -50 dBm, 5180 MHz, 866 Mbps while
  the active network is Wi-Fi (SSID "AndroidWifi", BSSID and network id only with ACCESS_FINE_LOCATION, else redacted
  as a device does; offline: disconnected, rssi -127). Robolectric's stub IWifiManager made getMaxSignalLevel() 0, so code that
  buckets the level as `level / (max / 4)` threw ArithmeticException (issue 96), which an app's coroutine may never
  report. HostNetworks gives the Wi-Fi network's capabilities that (redacted) WifiInfo and signal strength. A tunnel network (VPN) also gets TRANSPORT_WIFI, NOT_METERED, that WifiInfo and signal when the host has a direct interface, as a device's VPN network reports the underlying transports (issue 347); VPN-only without one.
  `getScanResults` has that access point while connected, with ACCESS_FINE_LOCATION and location on, else nothing (it was
  null; `startScan` then broadcasts SCAN_RESULTS), `getDhcpInfo` the lease in the active network's LinkProperties (netmask 0,
  as devices say), blank without one. Capabilities: 2.4 and 5 GHz, WPA3, WEP, Enhanced Open, TLS 1.3 are there; Wi-Fi
  Direct, Easy Connect, Passpoint and Wi-Fi Display are not, as an app told so would go on to use them. What a test sets
  through `ShadowWifiManager` (results, lease, `setIs5GHzBandSupported`...) wins. `NetworkDetailsTest`.
- Every NetworkInfo is made by `NetInfos`: Robolectric's `ShadowNetworkInfo.newInstance` skips the constructor, so
  `getTypeName()`, `getSubtypeName()` and `getExtraInfo()` were null and `typeName.equals("WIFI")` threw. The first is
  made before Application.onCreate (the sticky broadcasts): three reflected field writes, no ConnectivityManager class.
- ART's kit ConnectivityManager advertises one simulated DNS server, the router. WifiManager
  reports it as dns1 in the DHCP lease. Cellular link properties have their own interface and
  no DHCP server. WifiTest checks snapshots and callback values. System lookups still follow
  the launch policy. The Net fixture in JavaCoreTest compares the total packet count with
  the guest UID because earlier fixture parts can already have used loopback. Other UIDs
  report zero.
- LinkProperties and bandwidth (`HostNetworks`): the Wi-Fi network has a default route, one DNS server and a DHCP server,
  route and DHCP server the router's address, taken as the subnet's first, not from the host's routing table, so it can be
  wrong. A /31 or /32 (a point-to-point link, a cloud machine) has no room for one: the router is the neighbour a /30 would
  have, with a host route to it, as AOSP gives a gateway outside the subnet (`StaticIpConfiguration.getRoutes`). The DNS server is the host's first in `/etc/resolv.conf` (IPv4 if it has one), as an app with a resolver of its own
  sends it packets and a guess need not answer (a Docker bridge's gateway does not); without one there is none. A beamed app
  gets the router's address, not the visitor's resolver, which is not a web site's to know: one with a resolver of its own may then get no answer, the system's lookups are unaffected. A
  tunnel (VPN) gets its on-link routes alone. The estimates are 30/12 Mbps on Wi-Fi and 30/15 on LTE, or what `network 3g`,
  `lossy` or `bandwidth KBPS` leaves when that is lower: `Net.onRateChange` publishes the networks again and callbacks
  hear onCapabilitiesChanged. Replay changes none of it (the estimates are the conditions', not the recording's);
  offline there is no network to ask. An estimate a test put in the capabilities itself is left alone.
- In test runs each test starts with the launch profile and no unmatched requests (`Instrument.RawListener`; a test
  failed for an unmatched request gets a failure bundle with `--bundles`, through `Bundles.listenerFailure`); a test
  changes conditions with `executeShellCommand("apksim network offline")`. Recording launches cold (its sandbox must
  allow writing the file and `FILE.apksim-tmp`, and only those, not the folder); replay and conditions launch warm.
- **Saving a recording** (`Recording.save`, 300 ms after an exchange): the file is byte for byte
  `Json.write(harRoot(...))` of all entries, but what the last save encoded is copied from the file it left, by the
  range each entry stands at there, so a save costs the encoding of what is new and a bulk copy
  (plain JVM, C1, five new exchanges of 50 KB: among 200, 96 ms before and 5 after; among 500, 222 and 10; among 2,000, 893 and 32, where the
  JVM's heap also grew by 526 MB for a moment and now by 2).
  A range is kept only for an entry that can no longer change: not one with WebSocket messages, which still come,
  nor an unfinished one, which is made anew for each save. Nothing else of an entry may change once `add` has it. The
  device, inode, size and both times are checked before and after the copy. Two same-size replacements within
  a filesystem clock tick can reuse even the original inode. Each range therefore keeps the CRC32C of the bytes
  encoded for it. The next save verifies each range while copying through a buffered stream and writes its own
  commas. The stable sort preserves the relative order of retained entries. A changed stamp, checksum mismatch,
  read failure or range out of order makes the save encode everything again. The file is opened for the copy
  alone, so no descriptor stays open, and read rather than mapped
  (`transferTo` maps on the Mac, where a file cut short meanwhile is a fault), and not through a `FileChannel`, which an
  interrupted thread closes: an app that crashes on one still has its last exchanges saved. The recording's lock is held for the list
  of entries and the parts around them, not for the encoding, so the tap's `add` does not wait for a save. In a folder
  the sandbox lets no app read (Documents, Desktop) the file cannot be copied from, and each save encodes all of it. A
  checksum catches accidental changes and does not authenticate a recording.
  `scripts/check-har-save.sh` (`HarSaveCheck`, CI quick checks) compares random runs with the whole encoding,
  including failed saves and changes between saves and during the copy. It also simulates a same-size replacement
  with matching metadata independently of the filesystem's timing. The original CI seed was `182674732706`.
- `--network-unmatched fetch:OUT` (with `--network replay IN`; docs/network.md "Fetching what a recording lacks"): a
  request IN lacks is sent to the real server by the engine (`NetEngine.fetch`: its own connection, the system's DNS via
  `NetResolver.systemLookup`, `--network-host` honoured, the app's TLS factory), answered with `X-Apksim-Replay: fetched`
  and kept in `Net.fetched` (OUT, saved as a recording is, `Recording.tapless`); a repeat is answered from it (one fetch
  per match key, `fetchLocks`); failures are unmatched as with `fail`. Launches cold unless OUT is under STATE.
  Servers that sign in with a cookie: a fetched answer's redacted headers' values (`Set-Cookie`) go to `OUT.secrets`
  (mode 600, written before OUT, never in the HAR; `Recording.saveSecrets`/`loadSecrets`, `Entry.secretResp`), and a
  replay of a recording with a `.secrets` file beside it sends them to the app (`writeRecorded`), so later fetches are
  signed in; `crawl.py`'s `NetFreeze` merges and copies it with `network.har`. A fetched 401/403 after a replayed answer
  whose redacted header had no value, or a 401 after one that had, is not kept (`NetEngine.lostCredential`: answered,
  logged once per host, counted in the status line, `log._apksimNotKept` and crawl.json's `network.not_kept`). Before,
  a replayed login left the app without its cookie and the server's 401 to every later fetch was frozen.
  `scripts/check-net-fetch.sh` (`FetchCheck`, CI quick checks).
- `network save` forces its own write under `Net.saveLock`. `Recording.save` returns the entry count from the snapshot
  it renamed into place. Reading the live count afterwards could include newer exchanges and miss unfinished ones.
  On a HAR write or rename failure, `Net.save` marks the reply failed and restores `dirty` for a retry. The optional
  fetch sidecar still has its own warning. `NetSaveCheck` in `scripts/check-net-fetch.sh` covers both file modes,
  failed writes and renames, retries and an entry added during encoding.
- A connect that fails before any request (a mapped host nothing listens on, a host the sandbox refuses) is an entry:
  `CONNECT host:port` with `_apksimError: "connect failed: EXCEPTION"` (`Net.connectFailed`, from the engine's
  `connectUpstream` and the tap's `finish`); replaying, a connect to a host and port with such entries and no answer
  fails with that exception again (`Recording.connectFailure`) instead of a 599 the app retries (docs/network.md
  "Failed connects"). `scripts/check-replay-match.sh` (`ReplayMatchCheck`, CI quick checks) checks it with the
  matching above.
- Not covered: Ktor CIO and other NIO `SocketChannel` clients, `new Socket(host, port)`, Cronet's native stack
  (docs/network.md says what it would need), replay of WebSockets and of HTTP/2-only clients such as gRPC (recorded,
  messages included; the replay engine speaks HTTP/1.1). Checks: `scripts/check-net-tap.sh` (`TapCheck`, CI's quick
  checks: the hooks driven as translated code drives them, HTTP/2 against the JDK's HPACK encoder, WebSocket,
  failures, routing, a stalled decoder never blocking a write), `scripts/network-check.sh APK OUT [IMAGE]` (CI runs
  it in the image from `ci-smoke.sh`) and `NetworkReplayTest`
  (`-e networkReplay true` with `--network replay testapks/composeapp/app/src/androidTest/network/greeting.har`).
  By hand, with a network: `--rec net`, `open apksim://network?url=https://SERVER/`, "Get" must show `200 h2`.

For a hosted recording only, `replayNetwork=handoff` calls `Net.leaveReplay` at the cutoff. It closes
replay connections, replaces the HAR with an in-memory recording, returns to live routing and clears
cached DNS placeholders. Capture stays off unless the recorder or inspector needs it. A session
restarted later keeps recorded networking only for `replayNetwork=recorded`.

**A debugging proxy (HTTPS).** `--jvm -Dhttps.proxyHost/-Dhttps.proxyPort` (and `http.`) send the JDK's connections
through Charles or mitmproxy. Only the `--jvm` form is honoured (not `JAVA_TOOL_OPTIONS` or other environment settings).
`--jvm -Djavax.net.ssl.trustStore=FILE` with `trustStorePassword` replaces the JDK's certificates, so FILE is a copy of
the JDK's `lib/security/cacerts` with the proxy's CA imported, not the CA alone. The ordinary macOS profile denies
`~/.config` and the other folders, and the JDK does not fail on an unreadable trust store: it logs "Inaccessible trust
store" (visible with `-Djavax.net.debug=ssl`) and uses its own cacerts, so every TLS connection fails. The launcher
therefore allows read of that one file (the last such option) and gives the JVM its real path. It walks the path one
component at a time, following each link to the file it leads to. The read rule is added only when the real file lies
under the home folder and outside the folders the profile lets the app write (STATE, a checkout's work/, the output
options), and no link on the way lies in such a folder or outside the home folder (system links such as `/var` sit in
`/` and are trusted), so a link an app planted there gets nothing. A file outside the home folder is readable already
and gets no rule. A refused or missing trust store, or one with a `"` or `\`, prints one line on stderr; `NONE` prints
nothing. Never a folder; not in a beamed app's profile. Not done: a folder that only an earlier run could write (another `--test-outputs`, another checkout's `work/`) is not known to this run, so a link planted there is not refused. `scripts/check-sandbox-writes.sh` checks it. A warm standby is
not used for such a launch (the option is not one a standby takes), so its profile is never stale. A WebView's pages use
the proxy as well.

## The page proxy
`net/PageProxy` is the way a WebView's pages reach the network (issue 916), started by the first one that needs it: webview.md "The network" has
what WebKit is told, and what of it goes round the proxy. WebKit loads pages in processes of its own, outside this JVM and its
sandbox, and can be told to use a proxy: on macOS it sends `CONNECT host:port` for every connection (plain http and WebSockets
too), and on Linux (`native/linux/webview_linux.c`, WebKitGTK 4.1) it connects via RFC 1928/1929 authenticated SOCKS5 (`Conn.socks`),
looking no name up itself in either case.

- **Upstream is the app's own way out:** `Net.connect`, `Net.createSocket`, `Net.inputStream`/`outputStream`, as the
  translator makes an app call them. So `Net.route` decides per connection, and the tap, record, replay, rules, conditions,
  offline and mapped hosts needed no code here. `DeviceProxy` was not used: it turns the inspector on for every host, and
  carries a server nobody could verify to the client.
- **A byte pipe.** The first byte after the 200 (or SOCKS5 reply) tells TLS from plain http. A page's TLS ends here: the server is reached
  first, offered the page's ALPN list and verified (the JDK's roots and `--network-trust`, `NetEngine.upstreamTls`), then the
  page is answered with a leaf and the protocol the server chose. h2 stays h2 while recording, on both macOS and Linux. If the server cannot be
  verified the page gets no certificate at all. Where a recording or a rule answers in place of a server that is not there,
  the page gets a leaf, as the app does.
- **The CA** (`DeviceCa.inMemory`) lives in memory for the run. Every leaf has the same key, `leafKey()`: the caller trusts a
  certificate for that key alone, so no trust setting of the Mac is touched. Leaves name no address to fetch anything from.
- **Relayed untouched:** on macOS (`!Conn.socks`), hosts for which the `untouched` function given to `start` says yes (WebKit accepts no certificate
  but the real one for HSTS-preloaded hosts, and only native code can ask it which those are), and a host whose page refused
  the leaf, from then on. A refusal is a TLS alert, or a page that hangs up in the handshake, comes back within 5 s and
  hangs up again (one page closed with all its connections is not, nor are two loads the app dropped, as each calls
  `forgetFailures()`). The second kind is a guess, which `closeConnections()` ends. On macOS a host with a name the JDK's TLS does not
  take, such as `my_app.example.com`, is relayed too: the JDK refuses a page's hello that names it and sends no such name to a
  server. The log says once that such a host is not recorded. Never with `noNetwork`, on a `MITM` route, or on a Linux SOCKS5
  connection (`Conn.socks`), where WebKitGTK sets `WEBKIT_TLS_ERRORS_POLICY_IGNORE` and relies on `PageProxy` to verify every
  upstream certificate: the page's load then fails with `Reason.TLS`.
- **Read, once somebody asks** (`ask(Asker)`, for `shouldInterceptRequest`) or when Linux has an armed `WebView.postUrl` /
  form-resubmission body (`hasPosts()`): from then on `net/PageReader` has each new connection, in place of the pipe (and open
  SOCKS5 pipes are retired via `SOCKS_OPEN` so keep-alive connections hand off to `PageReader`).
  It offers the page HTTP/1.1 only, reads one request after the other, and asks the `Asker` about each before the server hears of it. An answer
  goes to the page in chunks, without the headers that are the connection's business (`Content-Length`, `Transfer-Encoding`, `Content-Encoding`) and without `Set-Cookie`; null sends the request on, so the server is
  connected to only then. A kept server connection that turns out to be closed is tried anew for a request without a body that is not a POST. An answer of the server's that is
  cut short, in its headers too, is a reset for the page here too. 256 KB of headers at most.
  - The header `X-Apksim-View` says which view asks, is handed to the `Asker` and taken out before anything goes on.
    WKWebView omits it on CORS preflights. For a named store, `useProxy` prefixes the CONNECT username with the numeric store id
    and a dash. `PageProxy.admitted` still requires the full random username and password. `Conn.profile` identifies the store even
    on a reused connection. The view mark must belong to that store. Retry and redirect records include the store even when a mark is present. Default and SOCKS5 have id zero.
  - On Linux SOCKS5 connections, `X-Apksim-Post` carries `<proxy_password>:<form_id>` for `postUrl` and form resubmissions
    (since WebKitGTK's `webkit_web_view_load_request` sends GET): `PageReader` always strips the header, validates the
    128-bit proxy password and normalized origin, consumes the armed body once (`takePost`), and rewrites the request to `POST`;
    `webview_ext_linux.c` also strips `X-Apksim-Post` on redirects and non-document requests, and `Mac.reset()` clears armed posts.
  - Where a redirect of the server's leads is not asked about, as on a device, once per redirect; nor is the second try WebKit makes by itself of a request that failed, unless the page itself had given it up (`Memory`).
    `anew(profile, url)` clears that profile’s redirects to the address and its pending retries. Other profiles keep theirs.
  - A connection from before is read from the next request on it (`Conn.over`), with a server connection of its own. Each direction sets `pageLast` before writing, as a reply can arrive before the write returns.
    On an HTTP/2 one the page is told to begin nothing more (`Frames`: a GOAWAY for the
    highest number there is, between two frames of the server's), so it opens another, and what is on its way there ends in peace.
  - Not read, so not asked about: relayed hosts, https to a name the JDK's TLS does not take, and what a WebSocket says (`asks(host, tls)` tells; on Linux SOCKS5, `localhost` is also asked in `PageReader` because SOCKS5 proxies it directly instead of `PageHandled`, and `PageReader.answer` sends `Connection: close` for Linux `localhost` answers).
  - `noServer` (an app without the INTERNET permission) lets the app answer and connects to nothing.
- **Fetched here** (`PageFetch`): what WebKit hands over instead of connecting (webview.md "An app's own pages at localhost"). One request and one connection each, HTTP/1.1, gzip undone, by the same
  routes, recordings, rules and conditions, with its failures in the same place; `close` from any thread ends both. It may go to loopback (`localhost` at 127.0.0.1, then ::1) and to this Mac's own addresses, which are never recorded or
  shaped. An https server there needs a certificate the JDK trusts (`--network-trust`). The Mac's keychain is not asked.
  A server may refuse an upload before it has all the bytes. After a failed write, a reply already on the way still counts.
  A redirect keeps the fragment for WebKit. Only the address without it matters to the proxy's memory.
- **Where a page may go:** over HTTP CONNECT (`!Conn.socks`), loopback addresses and this Mac's own are refused (macOS WebKit goes to them without any proxy). A
  name that a lookup finds there is not: the app may use it too. Over Linux SOCKS5 (`Conn.socks`), WebKit routes loopback and `localhost` through the proxy too; under `--no-network`, plain HTTP to loopback is routed through `PageReader` (so `X-Apksim-*` headers are stripped and `postUrl` works) while TLS to loopback is blocked before connecting.
  `*.localhost` is 127.0.0.1 without a lookup, always. With `noNetwork` only that, mapped hosts and a replayed recording are
  let through, and for what is fetched here (`PageFetch`) a loopback address in digits without TLS, as WebKit goes there by itself: a
  page's icon, and on Linux an `<a download>`. Everything else is refused before any lookup. A recording still being filled (`--network-unmatched
  fetch:`) does not count, as the engine would look its hosts up.
- **Failures:** WebKit reports every failed CONNECT alike, so `failure(host, port, since)` keeps the reason (unknown host,
  refused, unreachable, timed out, reset, bad certificate, offline, blocked, leaf refused). WebKit tries again at once, two
  to four times: a target that failed fails again for 300 ms without a connect, so `network failures` counts one. Going
  online, `forgetFailures()` (for a new load) or another route for the host ends that. A reset or a failed TLS handshake is not
  remembered so, as it says nothing about the next connection, and nothing is while the host has a connection open.
- **The password** is random per run, asked for with a 407 and never logged: any local process can reach the port.
- **Ends:** a page may open a connection and keep it for later, so the server is watched while the page says nothing (a look
  every 200 ms), and its end reaches the page. An answer the server cut short is a reset for the page, not an end. A page's
  end of TLS ends the connection at once, a half-closed plain one goes after 10 s in which the server says nothing. Limits:
  10 s and 64 KB for the CONNECT, 15 s for each handshake, 60 s to reach the server (30 s an address, 10 s when there are more to try), 60 s for a write the server does not
  take. The accept thread looks for those that are over every 5 s, and only while there are connections.
- **Cost:** nothing until `start`; then a socket and a parked thread. The keys are made at the first `leafKey()` or https
  connection. A connection has two virtual threads.

Checked by `scripts/check-page-proxy.sh` with the JDK's client, and with WebKit by `webview-check.py` part `web` (a recording and its replay, offline, the reasons
of failures, `--no-network`, and `shouldInterceptRequest`, with `WebViewInterceptTest` in parts `tests`, `offline` and `closed`). Not done:
HTTP/2 while requests are read, reading a relayed host, https to a name with an underscore under `noNetwork`, replay or a rule, a server's chain for
`onReceivedSslError`, client certificates. If an app has put Conscrypt first
among the security providers, the JDK's TLS fails ("Could not generate XDH keypair"), here as in the engine; with Bouncy
Castle first it works.

## Code notes
- `net/`: the app's network observed (`Tap`, `TapHttp1`, `TapHttp2`, `Hpack`, `TapWebSocket`, `TapSslSocket`:
  the app's own connections read as they pass) and changed (`NetEngine`, `FakeTlsSocket`: replay, conditions,
  mapped hosts, inspector rules), `Net` deciding which per connection, `NetResolver`, `Recording`, and
  `NetConnectivity`: offline as ConnectivityManager shows it (see "Network").
- In the beam sandbox (`Net.inMemory`; `-Dapksim.netInMemory=true` elsewhere, for checks) loopback is denied, so the network
  engine, when a connection needs it (a rule, a condition, a mapped host, replay), is reached in memory: plain-factory
  sockets are then `RelaySocket`s and `connectEngine` joins them to the engine by pipes (`PipeSocket` is the engine's
  end; `TabRelay.Pipe` has a blocking mode). `HttpURLConnection` there goes out directly (its engine proxy would be on
  loopback), as does a socket the app made itself (`new Socket()`): the tap still reads them, but no rule or condition
  reaches them, one log line each (issue 317). Observing alone needs none of this there: the tap has no socket of its
  own. `network-check.sh` has an in-memory pass.
- `loopback.c`: under `--no-network` only (`DYLD_INSERT_LIBRARIES`, set through `/usr/bin/env` after
  `sandbox-exec`, since dyld drops DYLD_* variables for system binaries). The sandbox can allow only
  `localhost` (127.0.0.1 over IPv4, ::1 over IPv6), and the JDK reaches 127.0.0.1 on a dual-stack socket as
  ::ffff:127.0.0.1, which it refused; a TCP `connect()` to a mapped 127.x address swaps the socket for an IPv4
  one on the same descriptor (`dup2`, keeping a bound port), and an already swapped one connects in place.
  `dup2` drops the old socket's kqueue filters (a Selector registered before connect would hang), so it also
  interposes `kevent`/`close` to record each descriptor's filters and adds them to the new socket. Not UDP: the JDK
  later uses IPv6-level options on a DatagramChannel (disconnect fails on an IPv4 socket), so Java UDP to
  127.0.0.1 stays refused. The rest of 127/8 cannot be allowed (the profile language takes only `localhost`).

## Linux TUN VpnService

`LinuxVpn` (`runtime/src/main/java/dev/apksim/LinuxVpn.java`) shadows `android.net.VpnService` (extending
`ShadowVpnService`) and `android.net.VpnService$Builder` (only `establish()` and `verifyApp()`—which delegates to
`PackageManager.getApplicationInfo` because Robolectric has no `"package"` binder in `ServiceManager`—reading the real
framework Builder's `mConfig`, `mAddresses`, and `mRoutes` so framework checks such as rejecting host bits in `addRoute`
stay intact) on
Linux containers (`/.dockerenv` or `/run/.containerenv`) when `/dev/net/tun` is present (and neither
`apksim.beamSandbox` nor `-Dapksim.vpn=false` is set). A network namespace alone can share the host's
`/etc/resolv.conf`, so there is no override for running outside a container. `SimRunner.addLazyShadows` inlines the
presence check so `LinuxVpn` stays unloaded for apps that never touch `VpnService`, and `LinuxVpn.available` additionally checks `CAP_NET_ADMIN` in
`/proc/self/status` (`CapEff` bit 12) before modifying routes or opening TUN.

- **TUN and protect syscalls:** uses JDK 22 FFM (`open`, `ioctl(TUNSETIFF)`, `setsockopt(SOL_SOCKET, SO_MARK)`,
  `close`, `getuid`) with no extra `.so`. `establish()` wraps the kernel fd with `ParcelFileDescriptor.adoptFd(fd)` so `detachFd()` hands
  ownership cleanly to native VPN engines (e.g. Go/gomobile/WireGuard) and `getFileDescriptor()` works with blocking
  Java packet loops (`setBlocking(true)`). With Android's default `setBlocking(false)` (`O_NONBLOCK`), OpenJDK's
  `FileInputStream.read()` throws `IOException: Resource temporarily unavailable` (`EAGAIN`) when idle instead of
  returning `0` as Android's `IoBridge` does. `protect(Socket)` and `protect(DatagramSocket)` resolve descriptors across
  plain sockets, `SocketChannel`, `DatagramSocket` delegates (`DatagramSocketAdaptor` / `NetMulticastSocket`), and
  `DatagramChannel`. For layered TLS the JDK's `self` and Conscrypt's `socket` lead to the real socket. Calling
  `Socket.getImpl()` on the wrapper can allocate an unrelated fd. The launcher opens `sun.security.ssl` in Linux
  containers with TUN, and unknown TLS wrappers fail protection. Dynamic address changes follow `VpnService.check`
  (loopback and prefix checks). Only the Builder adds a wildcard check.
- **Conflict refusal and policy routing (`ip -batch -` via `iproute2`):** after tearing down any prior tunnel of
  its own, `openAndConfigureTun` inspects `/sys/class/net/*/tun_flags`, `ip -4/-6 rule show` (prefs `100`, `105`, `110`,
  `120`, `200`), and `ip -4/-6 route show table 200`; if any foreign tunnel, rule, or route already exists, it refuses
  without touching the namespace (do not combine with `--network host`). Otherwise it brings up `tun%d` with MTU and
  addresses, installs masked network routes in table `200` (`throw` for `excludeRoute`), and adds rules at prefs `100`
  (`fwmark 0x20000 lookup main` for protected sockets), optionally `105` (`uidrange <uid>-<uid> lookup main` when the
  app excludes its own package via `addDisallowedApplication` or an allowlist omitting itself), `110` (`127.0.0.0/8` /
  `::1/128` to `main`), `120` (`lookup main suppress_prefixlength 0` so container bridge subnets such as Docker's `eth0`
  and control ports stay reachable), and `200` (`lookup 200`). If the best-effort IPv6 batch fails partway, any partial
  IPv6 rules, table `200` routes, and IPv6 addresses on `tun%d` are rolled back. Only cleanup uses `-force` to
  continue past missing entries. The namespace's `rp_filter` settings stay untouched, including on rollback.
- **DNS and cleanup:** `HostNetworks.ensureInstalled()` runs before `/etc/resolv.conf` is updated with the Builder's DNS
  servers so `ConnectivityManager` / `NetworkCallback` observers keep the container's original upstream DNS.
  `VpnService.onDestroy()` (calling `super.onDestroy()` to keep `ShadowService` cleanup), `Standby.onHalt` (covering
  `quit`, warm client hangup and relaunch, which bypass JVM shutdown hooks), `SimTestEnvironment.resetState`
  between tests when `LinuxVpn` is loaded, and a JVM shutdown hook
  (`apksim-vpn-cleanup`, for `SIGTERM`) remove owned rules, flush table `200`, delete the TUN link, and restore
  `/etc/resolv.conf`.
- Checked by `scripts/check-linux-vpn.sh` (unit checks in `run-quick-checks.py`) and `scripts/vpn-live-check.sh`
  (run in `scripts/ci-smoke.sh` `device` lane with `--cap-add=NET_ADMIN --device /dev/net/tun` using
  `testapks/vpn-fixture/vpn-fixture.apk`: ToyVpn packet loop, relay socket mark checked with `ss` before the
  echo reply, foreign-conflict refusal, cleanup on `kill-restore`, `quit` and warm client disconnect, re-establishment,
  `addDisallowedApplication(ownPackage)` `uidrange` rule, and non-blocking `FileInputStream` behavior).
  Not done: per-app UID split tunneling for other packages, macOS `utun` support.
