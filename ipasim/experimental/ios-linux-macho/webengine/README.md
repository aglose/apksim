# The web engine: a program of its own for the plugin `web`

Full web pages by an **unmodified WPE WebKit** (Debian's binary packages), in a process of its own that the runner starts, talks to over one socket, and
takes pictures from in shared memory. Written only from WPE's public API documentation and installed headers; nothing of WebKit's source was read.
With the plugin, `WKWebView`, `UIWebView`, `SFSafariViewController` and `ASWebAuthenticationSession` are pages of it ("In the runner" below); without it a web view shows the text of
a page and names the plugin as a gap. Here are the program, the runner's side of the socket (`client.c`), the plugin and their tests.

| File | |
|---|---|
| `protocol.h` | what both sides say: the table of messages, the check that every message passes on both sides |
| `launch.c` | `bin/apksim-web-engine`: static; builds the sandbox, starts the engine with its own C library, ends and cleans up everything |
| `helper.c`, `requests.c` | views, pictures, input, scripts, cookies; every request handed to the runner |
| `extension.c`, `frames.js` | in the page's process: which frame speaks or navigates, JavaScript's values, what can be read on the page |
| `paths.c` | sends WebKit's compiled-in paths to the plugin's folder; no file of the engine is changed |
| `client.h`, `client.c` | for the runner: start, check, receive, pictures, and how it ended |
| `packages.py`, `packages.lock`, `bundle.py`, `build.sh` | the pinned packages, the plugin's folder, the compiler |

## Try it

    docker buildx build --platform linux/arm64 --output type=local,dest=plugins --target plugin-web -f experimental/ios-linux-macho/Dockerfile .
    cd experimental/ios-linux-macho/webengine
    export APKSIM_WEB_PLUGIN=$PWD/../../../plugins/web
    python3 tests/engine.py app://localhost/ page.png      # a page of tests/site, drawn
    python3 tests/protocol.py                              # what works, against the real engine

The other tests need compiled programs: a peer that lies on either end (`hostile.py`), the walls from the inside (`sandbox.py`), libFuzzer over the message check
(`fuzz.c`). `protocol.py first` compiles `order.c` itself (`$CLANG`, or `clang-18`).
`docker buildx build --target web-tests -f experimental/ios-linux-macho/Dockerfile .` runs them all, as CI does.

## In the runner

`runtime/webengine.c` starts and hears the program on a thread of its own and lends its pictures to the frameworks without a copy. `frameworks/System/WebKit/`: `WebEngine.m` (a program for each
data store, cookies, what sites keep), `WebRequests.m` (the network), `WebPage.m` (one view). `apps/CheckWeb` checks it against a site of its own:

    ./run-dev.sh --exec env APKSIM_WEB_PLUGIN=$PWD/../../plugins/web python3 tests/run.py CheckWeb

- **When it runs**: from the first load, script or question about cookies until three seconds after the last view of `defaultDataStore`; that of a store in memory until the store goes, as its
  contents would be lost. If it ends by itself, each view hears `webViewWebContentProcessDidTerminate`, and the next load starts another one.
- **The network is `NSURLSession`'s**: App Transport Security (`NSAllowsArbitraryLoadsInWebContent` too), `--no-network`, the proxy, the tap and `--ios-ca-cert` apply. A certificate that the system
  does not trust is refused unless this view's navigation delegate takes it; what one view takes, another view does not share.
- **App schemes** go to the handlers of the view that asked. **Files**: only what is in the app's bundle or data, whatever folder `allowingReadAccessToURL:` names, and of that only this folder.
- **Frames**: one that is `ASSUMED` is told as not the main frame, with an empty origin.
- **Safari's pages** have a store of their own in memory: the app's web views do not see their cookies, and they do not outlive the app.
- **Viewport, safe area, `mediaType`, hybrid apps**: pages without `<meta name="viewport">` lay out at 980 points scaled to fit; `safeAreaInsets` feed `env(safe-area-inset-*)` and `--safe-area-inset-*`; `WKWebView.mediaType` switches `@media` rules and `window.matchMedia`; transparent `WKWebView` backgrounds, `allowsBackForwardNavigationGestures`, case-insensitive custom URL schemes, and `allowFileAccessFromFileURLs` (still bounded by `READS`) support Capacitor and Cordova apps.

## Why the plugin has its own C library

WPE 2.54 is not in Ubuntu 24.04. Debian's packages of it need glibc 2.44, and the runner's image has 2.39. As it is a process of its own, that does not matter:
the folder holds everything from the loader (`engine/lib/ld-linux-*`) up, and `bin/apksim-web-engine` is static. Of the system it uses the fonts, the time zones
and the kernel. `helper=` is the script `bin/start`, because on an x86_64 machine the runner is emulated and the engine should not be: the plugin built there
holds an x86_64 engine for an arm64 runner. `helper-arch=` in the descriptor says which one it is; the wrong one is told as such at its start.

About 460 MB on disk, 174 MB to fetch: LLVM 147, WebKit 123, Mesa 50, ICU 32, Z3 27. LLVM and Mesa cannot be left out: WPE ends without an EGL display.

## The network is the runner's

The engine has no connection of its own. Its network process knows one address, a proxy in the helper, and is kept from others. Each request, `https` too, becomes
a `REQUEST` to the runner, which answers with `RESPOND`, `DATA`, `END` or `FAIL`. So `--no-network`, the tap, a proxy, `--ios-ca-cert`, App Transport
Security, trust challenges and HTTP logins (401) are the runner's to apply, once, as for `URLSession`. TLS between the engine and the helper is there only so that the page sees
`https`; its certificate is made at each start, and WebKit is told to accept any. **The runner must check the real one**: the engine does not.

## The sandbox

Needs no privileges and works in a plain container, as root or not, with a read-only root and no capabilities. `tests/sandbox.py` tries each line from the inside.

| | helper and network process | the page's process |
|---|---|---|
| What the owner, mode or times of a file are | nothing changed, their own files included | the same |
| Files (Landlock) | the plugin, fonts, a few of `/etc`, `/proc`, `/sys` read; its temporary and storage folder written | the same without the storage |
| Starting programs | only the plugin's | only the plugin's |
| TCP | only the helper's own proxy | none |
| UDP, raw, packet sockets, `io_uring`, `ptrace`, namespaces, mounts, keys | refused (seccomp) | refused |
| Signals, memory, environment, abstract sockets of others | refused | refused |
| The runner's environment, open files and terminal | not passed on; standard error goes through a pipe and is printed without control characters | the same |
| Shared memory of others (`/dev/shm`) | refused | refused |

What does **not** hold:
- The files of Unix sockets that the user may open can be reached by the helper and the network process (Landlock has no rule for that), not by the page's process.
  D-Bus is one of them: the engine is told of none (`launch.c`, as a connection could stop the network process for good at its start), which is a setting and no wall.
- `/proc` can be read, so command lines of other processes of the same machine or container can. Give no secrets to programs as arguments.
- Whether a file outside is there, and its size and times, can be asked (`stat`); not its contents.
- A network namespace of its own is only made where the kernel allows it to a user (on many hosts, not in a container, and not where
  AppArmor takes its rights away). Without one, the helper's proxy can be reached by other programs of the same user on the machine, and then the runner's network
  too; other users are refused.
- Landlock needs Linux 5.13, its TCP rule 6.7, its signal rule 6.12. On an older kernel, or without it, less is held: `READY` says exactly what (`sandbox`), and the runner
  should show it. Under emulation of an arm64 *engine* the walls depend on the emulator.
- WebKit's own sandbox is off, because it needs namespaces. The page's processes are one user's, and share one kernel with the runner.
- The page's process can lie about the page: about frames, messages and what is on it. It cannot name a message handler that the view does not have.
- A page or a body that the app loads or sends may have 256 MB, also from a stream: what is over 8 MB goes to the helper in pieces (`APXWEB_PART`) and stays with the
  runner, the oldest dropped beyond 256 MB, so going back to such a page may fail. A body that a page makes may have 48 MB.
- A page that says more than 64 MB faster than the runner takes it loses its process, with a `GAP`; the other views go on.

## Frames

A message names its frame: id, address, main or not, and the origin. They are of the document whose handler it is, taken when the handler was made: a page that keeps
the function while its frame goes to another site still speaks as itself.

For a navigation, WPE does not say the frames, so the extension looks at the page's events, and a page can make events that lead nowhere. So **`ASSUMED` is the rule**: on
a page with several frames, source and target are what it looks like, and right for every page that does not lie. Sure (no flag) are only: a page with one frame, a load of the
runner's own, and the user's own tap on a link for the main frame or a new window, which the engine tells from a click by a script. A new frame that is not there yet, or is
in a closed shadow tree, has no `TARGET`: unknown is said, not guessed.

Which answer is for the main frame, the engine does say, though late. So **no page comes into the main frame that was not asked with `TARGET_MAIN`**: if it turns out only
then, that question comes first, and the one about the answer after it.

`REQUEST` says whose view it is, as far as the extension can (it marks each request, and the helper takes the mark out again). A `file:` page reads only what is in the folder of
`READS`, held in the page's process: a page that has taken that over reads all of `--read`, and never more.

## Windows

For a link with a target the runner is asked twice, as an iPhone's delegates are: `WINDOW`, whether it may go there, and `OPEN`, for a view. `window.open` asks only the second. The runner
opens the view with the number of its opener and names it in `DECIDE`; until then the page's script waits, and all other views go on.

## Titles come on their own

WPE tells a page's title apart from its load: in about a third of the loads `FINISHED` is there first, and the title 1 to 4 ms later, in `STATE` and in the list of pages alike.
Apps read `title` in `didFinish`, so the runner asks the page (`EVAL` of `document.title`) before it calls that.

## Not there

Each is told as a `GAP` where the engine lets us notice: WebSocket, file choosers, permissions (refused), downloads, full
screen, context menus. Not noticed: video and sound (no codecs), service workers are there although an iPhone hides them,
scroll bars inside a page (hidden: the engine's own fade in and out on
their own), a scheme's request that is given up *before* the runner has answered gives no `REQUEST_STOP`, a form's own "fill in this field" bubble does not show.

## Security updates

`packages.lock` names every package by version, SHA-256 and the day of Debian's unstable that it is from; `lock` takes them only from a list with Debian's signature. Debian's stable releases leave WPE's security holes open.
`packages.py newer` says whether a newer stable WPE exists (status 10) and whether Debian has it. To take it: `packages.py lock DAY`, build the plugin, run the tests.
`plugins/web/update.yml` does this monthly as a pull request. **It is not switched on**: it is not in `.github/workflows/`, and who answers for the updates is not decided.

## Licences

WPE WebKit is LGPL 2.1 and BSD. `LICENSES/` in the plugin has the copyright file of each package, the full licences that they name, and `SOURCES.txt` with the address of
each package's source. All libraries are separate files that can be replaced. The programs here are Apache 2.0; `bin/apksim-web-engine` contains parts of glibc (LGPL 2.1).
