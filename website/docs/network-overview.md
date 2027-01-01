---
description: "Which HTTP clients apksim records and replays (OkHttp, Retrofit, Ktor, HttpURLConnection, Volley), how HAR replay matches requests, and how offline behaves."
title: "Network record, replay and conditions: overview"
---

# Network tools: an overview

```bash
apksim --network record api.har app.apk                  # use the app against its real backend; every exchange is saved
apksim --network replay api.har app.apk                  # the same answers, with nothing leaving the process
apksim --network replay api.har --instrument app-androidTest.apk app.apk   # hermetic test runs
apksim --network-profile 3g app.apk                      # or offline, lossy, latency:MS, bandwidth:KBPS
```

The recording is a standard HAR 1.2 file, so browser dev tools and proxies can read it, and it can be edited by hand.
`Authorization`, `Proxy-Authorization`, `Cookie` and `Set-Cookie` are redacted by default (`--network-redact` adds
names). A replayed request must match on method, URL and body (`--network-match` adds headers, `--network-ignore-query`
and `--network-ignore-header` for cache busters, `--network-loose` for query values made at run time). One that doesn't gets a 599, is logged with the closest recorded
entry, and in a test run fails the test.

It works on the app's own HTTP stack, through the JDK calls R8 never renames, so minified builds record too.
Recording only reads: the app's connections are its own, made as it makes them, with its own TLS (its trust manager
and pins decide) and the protocol its servers pick, so HTTP/2 and gRPC work while recorded and are in the recording,
as are WebSocket messages, requests that failed and why, and every connection with its TLS version and ALPN choice.
A request costs about 2 microseconds more while recorded. Only what has to stand in the way does: replay, network
conditions, a mapped host, an inspector rule for a host (gRPC and other HTTP/2-only clients keep HTTP/2 under a rule). The server's real certificate chain is replayed. To record against a local fixture server for an address compiled into the app, use
`--network-host api.example.com=127.0.0.1:8443` and, for its throwaway certificate, `--network-trust cert.pem`.

Offline is offline the whole way down. DNS fails, connections fail, open ones close, and `ConnectivityManager` loses
its network, so the app's network callbacks fire as on a device. `network offline`, `network 3g` and the others switch
conditions while the app runs (also from the Features > Network menu, `adb shell apksim network ...` or a test's shell
command).

The app starts online when your computer has a network interface with an IPv4 address that is called `en...` or `eth...`, or, on a Linux host or in a container, that has the IPv4 default route, by any name (`wlp2s0`, `br0`, `ppp0`). Without any of these, one called `wl...` or `tap...` will do. The app sees it as a connected Wi-Fi network. Whether the internet can be reached through it is not checked. A computer with IPv6 only is not supported: the app is told that there is no network.

If `curl` reaches a site and the app's HTTPS requests to it fail, your computer may trust a certificate authority that the app does not, such as a company proxy's: `curl` uses the system's certificates, and the app gets the JDK's. `logcat on` shows the app's error, `network failures` names the authority, and the `trustStore` option below adds it.

To watch the app's HTTPS traffic in a debugging proxy such as Charles or mitmproxy, point the JVM at the proxy and give it a trust store: `apksim --jvm -Dhttps.proxyHost=127.0.0.1 --jvm -Dhttps.proxyPort=8888 --jvm -Djavax.net.ssl.trustStore=/path/to/proxy-trust.p12 --jvm -Djavax.net.ssl.trustStorePassword=PASSWORD app.apk` (add the `http.proxy...` pair for plain HTTP). Only `--jvm` options are honoured, not `JAVA_TOOL_OPTIONS` or other environment settings. A trust store replaces the JDK's certificates, so make it a copy of the JDK's `lib/security/cacerts` with the proxy's certificate authority imported into it. A file under your home folder, even in `~/.config`, is readable by the launch, and so is a link to one, as long as every link on the way lies under the home folder (system links such as `/var` are fine) and in no folder the app can write; otherwise the file gets no such rule. A missing or refused trust store prints one line on stderr. Without a readable trust store the JDK quietly falls back to its own certificates, and every connection through the proxy fails with a certificate error.

When an app refuses a server because nobody it trusts signed the certificate (a debugging proxy, or a company's that opens HTTPS), `network failures` counts the request and gives the authority's name, and the log names each such authority once with the option that adds it: `--jvm -Djavax.net.ssl.trustStore` as above, or with `--engine art`, which does not take that one, `--network-trust FILE` with the authority's certificate. Requests made by native code are not counted.

In a sandbox or container with no network interface at all, such a proxy is the way out, and the app is shown a connected Wi-Fi network. With `--network replay`, which needs neither a network nor a proxy, the app is shown one whenever your computer has no network for it. With a proxy, a WebView's pages go through it as well, on any network.

What the network tools do with such a proxy depends on who makes the request:

- **A WebView's pages:** everything applies as without a proxy, by the host the page asks for: inspector rules, network conditions, offline and recording. Not supported: a SOCKS proxy (`socksProxyHost`), a proxy that asks for a password, and one that refuses `CONNECT` for port 80.
- **OkHttp, and what is built on it**, connects to the proxy itself. With a proxy at a loopback address (`127.0.0.1`, `localhost`), that connection stays up offline, is not slowed, and no rule answers it. HTTPS requests are still recorded; plain HTTP ones are not. **With `--network replay`, these requests still go through the proxy to the real server**, and are not reported as unmatched. So leave the proxy options off when you replay. With a proxy at any other address, offline, network conditions, recording and replay do apply, but a rule or `--network-host` for the host the app asks for does not: OkHttp connects to the proxy's name, not to that host.
- **`HttpURLConnection`:** new requests follow the host the app asks for, so offline, network conditions, rules and replay apply, and plain HTTP is recorded too. A request that apksim has to handle itself goes straight to the server, not through the proxy: plain HTTP while it is recorded, one under a network condition, one to a host that has a rule but that no rule answers, one to a mapped host (`--network-host`), and one that `--network-unmatched fetch:FILE` sends. Where the proxy is the only way out, those fail. HTTPS that is only recorded goes through the proxy.

`--engine art` refuses the proxy and trust store options above.

Recorded and replayed: OkHttp 3-5 and everything on it (Retrofit, Ktor's OkHttp engine, Coil), `HttpURLConnection`,
Ktor's Android engine and Volley, including requests through a proxy the app sets itself, with two exceptions: OkHttp with a proxy at a loopback address (as above), and `HttpURLConnection`'s plain HTTP, which is replayed but not recorded. Recorded but not replayed:
WebSockets (the upgrade and each message) and HTTP/2-only clients such as gRPC on OkHttp. Not recorded: Cronet's native stack and Ktor CIO, which bring their own TLS and sockets
(offline still applies to them), and NIO channels. Details and measurements: [the network tools guide](network.md).
