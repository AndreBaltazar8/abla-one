# Abla One

Write an application's state, logic and presentation once in Abla, and present it on Android, the web, desktop and e-paper by choosing a backend at build time. The design is in [SPEC.md](SPEC.md).

```abla
import "abla-one/src/one_kit.ab"

class Counter(var count: int by State(0)) : OneApp {
    fun render(var ui: Ui): Node = column(style().padding(16).gap(8), [
        text("Count $count", style().text("title")),
        button(ui, "Add", "primary", ui.press { count += 1 }, style())
    ])
    fun receive(kind: string, value: string): void { return }
}
```

One needs [abla-ui](https://github.com/AndreBaltazar8/abla-ui) beside its checkout, so it can't be added as a package
yet: `ablac package update` stops with `error[E_PACKAGE_IMPORT_OUTSIDE]: …/abla-ui/src/revision.ab (an import out of its
package): a dependency's module imports only its own files, other packages by name and the standard library`.

## Status (M1)

| Part | State |
|---|---|
| Core: `State`, styles, themes, nodes, `Ui` | done |
| Kit: Button, IconButton, Badge, Chip, Avatar, ListRow, TopBar, TabBar, SearchField, TextField, SectionHeader, Card, EmptyState, Popover, MenuItem | done |
| `android` backend (Compose host in abla-mobile) | done |
| `web-document` server-side rendering | done |
| `test` backend | done |
| `$one` / `$theme` syntax, live web, web-canvas, desktop, epaper | M2–M4 |

## Layout

- `src/one.ab`: core. `src/one_kit.ab`: core plus kit and default theme.
- `src/backends/`: `android.ab` (run loop), `android_tree.ab` (encoding), `web_document.ab`, `test.ab`.
- `examples/gallery/`: one shared app (`gallery.ab`) with `android.ab` and `web.ab` entry files.
- `tools/`: `build-android.sh`, `vector2svg` (Android vector drawables to SVG icons for the web), `shoot.mjs` (screenshots).

`tools/vector2svg` builds on first use and needs sibling `ablac` and `abla-xml` checkouts; `tools/icons-ab` embeds SVGs into an Abla module and needs sibling `ablac`.

## Live web first paint

`OneLiveOptions.hostScript` is read when `oneLiveServer` is constructed. The
running server keeps those bytes, so a later build that replaces the source
tree cannot swap its browser protocol. Keep the binary and host script at the
same SDK revision before starting each node; restart to load a changed host.

The server lays a page out for the width in the `one_width` cookie of an earlier
page, or for a guess. A script in the head compares that width with the window
before the first paint. When they are equal the page shows at once, and presses
made before the socket answers are replayed on it. When they differ the layout
is a guess: the page stays hidden until the host applies a patch acknowledging
the current viewport width. Delayed handshakes, unrelated socket messages and
replies for an earlier width keep it held, and there is no timeout that reveals
guessed controls. Even an unchanged tree sends a viewport acknowledgement, which
sets `data-one-ready` in both cases.

A connection status and a reload link appear only when the wait is long: after
0.4 s over a held page, after 3 s as a small note under a shown one. Applications
can set `OneLiveOptions.connectionText` and `reloadText` (defaults: `Connecting…`
and `Reload`). Without JavaScript the hold attribute is never set, so the
server-rendered content remains readable and the connection state stays hidden.

Each page load without a resumable session starts one. `OneLiveOptions.maximumSessions`
(default 4096, 0 for no bound) caps how many the server keeps: past it, a new page
ends the session that has gone longest without a socket. A session with an open
socket is never ended for room, and a new page is always served. A session with
no page for 30 minutes ends as before.

A session id works like a password for its session, so the page keeps it out of
URLs, which proxies and access logs record. `/one/upload` and `/one/cookies`
carry it in an `X-One-Session` header. `/one/live` carries it as a WebSocket
subprotocol, `one-session.<id>`, beside `one-live`, which the server answers,
because a browser cannot set a header on a WebSocket. For one release the server
still reads the `?s=` query that earlier host scripts send. A recovery store's
`upload` reads the session with `oneLiveRequestSession(request)` rather than
from the query. A proxy in front of the server must pass `X-One-Session` and
`Sec-WebSocket-Protocol` through.

For multilingual applications, `OneLiveOptions.connectionTexts` optionally maps
language tags to `OneLiveConnectionText(connectionText, reloadText)`. The page
selects the current `<html lang>` case-insensitively: exact tag, base language,
then English. If English is absent, the original `connectionText` and `reloadText`
are the fallback. Text follows later document-language changes, including when
the host script cannot load. The map is escaped JSON in a data attribute and its
values become text nodes. Omitting it preserves the existing notice markup.

A full live stylesheet belongs to the current owner's atomic CSS table. Hello
and restored-owner patches carry `cssReset: true` and the complete `css` string,
including responsive rules. The host replaces `#one-css` before morphing the
matching tree; ordinary patches append only new rules. This prevents the IDs
allocated by one node from retaining declarations assigned by an earlier node.
Feed positions are measured before replacing the styles. Keep the host script
and server at the same SDK revision as described above.

## Tests

The provider and iOS checks of the current source use released ablac 0.2.97. Prepare
the locked development dependencies with `ablac package update --project .`
before a fresh checkout's host tests. Set `ABLAC` to an absolute compiler path
to use it for the host tests, including the thin configuration tool.

Optional mobile backends use the immutable
provider in `src/mobile_source.ab`; the development manifest seeds that same
dependency without importing its runtime into the web/core entry. When changing
its revision, update the manifest, provider and committed lock together.

```sh
make test          # unit, backend and integration tests (host)
make ui-web        # renders the gallery and checks it in headless Chromium
make ui-android    # builds the gallery APK and drives it on a running emulator
```

Backend tests can inject a logical monotonic clock with `oneLiveSetClock(clock)`
before creating sessions, advance that clock explicitly, then call
`oneLiveResetClock()` after the test. Timers, poll budgets and session expiry share
that source. Normal applications use the platform monotonic clock.

`make test-remote` checks typed `@server` calls over HTTP, contract locks and
client-only binaries. It includes a 400-route fixture whose generated source
must exceed 1 MiB, exercising split client codecs and server dispatch.
Remote generation keeps complete declarations in modules of at most 512 KiB
and dispatcher functions in smaller parts. A single oversized declaration or
more than 48 parts produces a named compile error even when no call is reachable;
no partial set of routes is accepted. The part cap leaves compiler module slots
for other transforms. Split the contract or data shape if that bound is reached.

## Who calls a route

An `@server` route runs only for a caller the server's authenticator knows, unless
it is marked `@public`; an unknown caller is answered 401 before the function runs.
Install the authenticator once (`oneServerAuthenticate { request -> ... }` returns a
`OnePrincipal` or null), and take `caller: OneCaller` as a route's first parameter
to see the request and the principal. The client contract leaves that parameter
out: the identity comes from the request's cookie or Authorization header, never
from the arguments (src/server/caller.ab, SPEC §16). On the live server, use
`oneLiveBrowserRequest` in `OneLivePrivateRequests` so an in-process call carries
the browser's cookie. A call from another site is refused (403) before any route runs:
`Sec-Fetch-Site: cross-site`, a foreign `Origin`, or a body that is neither
`application/json` nor sent with `X-One-Call: 1`. Set a session cookie HttpOnly,
Secure and SameSite=Lax or Strict. Behind a reverse proxy, keep the public `Host`
(nginx: `proxy_set_header Host $host;`): the `Origin` check compares against it, so
a proxy that rewrites `Host` to its upstream turns same-origin calls into 403s.

## Request decoding

Generated server dispatch validates every supplied argument before calling the
application: strings, booleans, representable integers, finite floating numbers, nullable values,
arrays, string-keyed maps and nested/generic/recursive classes. Wrong types and
explicit null for non-nullable fields return HTTP 400. Missing fields retain the
existing decoder defaults; nullable null and unknown class fields remain valid.
Arguments must be a JSON object. Explicit `Json` parameters remain arbitrary
JSON values whose contents the application validates. Errors identify the
argument, never its value.

An existing opaque JSON adapter can deliberately preserve its former field
coercion with `@server("legacy-json")`. This is a per-route migration policy;
request headers or body fields cannot select it. The root must still be an
object and invalid JSON remains refused. Keep new typed routes strict. This
annotation leaves route signatures and `server.lock` unchanged, so installed
clients can keep their established wire contract.

The checked client-reply decoding API is a separate migration; this server-side
change does not change the return type of `$remoteDecode`.

## Android toolchain

Build the gallery APK with `make gallery-android ABLAC="$(command -v ablac)"`.
The gallery and services examples use the repository manifest and lock, which
grant `trusted.native` to the pinned Abla Mobile backend. Their generated
Android files stay under their own `android/android-app/build` directories.
Abla 0.2.70 builds the application objects with the runtime included.

## License

Mozilla Public License 2.0. See [LICENSE](LICENSE).

## Native SDK roots

Native build entry points select dependency roots once and pass them to source
imports, host Gradle and CMake. Set `ABLA_COMPILER_SOURCE_ROOT` for the compiler
checkout/shell and `ABLA_COMPILER_ROOT` for a selected runtime archive; `ABLAC`
selects the compiler executable. The Android examples use `shell-android.nix`
and take their build tooling and native host from `ABLA_MOBILE_ROOT`, including
prepared SDK snapshots. Choose a Mobile SDK revision that matches `abla.lock`.
Desktop stages imports through `build/native-tree` and also accepts
`ABLA_GRAPHICS_ROOT` and `ABLA_XML_ROOT`. Direct Gradle calls must provide the
selected SDK roots.

`build/check-native-build-roots "$PWD" --self-test` rejects unselected sibling
paths in active native build files. With CMake installed, `--configure-test`
checks every mobile consumer against a synthetic SDK in a path containing spaces.
PaperMono is parked and explicitly excluded from this active-target check.

## Live dependency catch-up

`OneLiveServer.step(beforeSettle, timersReady)` accepts an optional per-session
timer gate. Return false from `timersReady(session)` while an external source
reconnects or catches up. Due timers keep their deadlines and fire once after
the gate opens; the `beforeSettle` pushes apply first. HTTP I/O, platform
completions, broadcasts, rendering and output continue while timers are gated.
Deferred timers are excluded from `nextTimeout` so an overdue timer cannot
spin the poll loop. `settle` and `nextTimeout` accept the same gate; defaults
allow every timer and preserve existing callers. Gates should inspect cached
state and never wait on network I/O.

The native guard, its filesystem fixtures and the source mirror are written in
Abla. Native entry points build the guard with the selected compiler; `make test`
also builds it before running the tests. No interpreter is needed for these checks.
