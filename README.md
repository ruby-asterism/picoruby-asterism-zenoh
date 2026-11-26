# picoruby-asterism-zenoh

A thin Ruby layer over [zenoh-pico](https://github.com/eclipse-zenoh/zenoh-pico):
open a session (client of a Zenoh router, or peer), `put` values and
`subscribe` to keys, ask and answer queries (`get` / `queryable`), and announce
and watch liveliness. The Ruby name is `Asterism::Zenoh`
(no top-level constant is defined).

```ruby
s = Asterism::Zenoh::Session.open("tcp/192.0.2.10:7447")   # client mode
sub = s.subscribe("demo/in")
loop do
  s.poll                                  # run zenoh-pico's pending work
  s.put("demo/out", "hello")
  sub.each_pending { |key, payload| puts "#{key}: #{payload}" }
  sleep_ms 50
end
```

Query and reply, liveliness (all polled the same way):

```ruby
qa = s.queryable("demo/node/a/**")          # answer queries
tok = s.liveliness("demo/alive/a")          # "a is alive" while held
w = s.liveliness_watch("demo/alive/**")     # who appears / goes away
g = s.get("demo/node/b/info", timeout: 2.0) # ask; returns at once
loop do
  s.poll
  qa.each_pending { |q| q.reply(q.key, "fine") }   # finished after the block
  w.each_pending { |key, alive| puts "#{key} #{alive ? 'up' : 'down'}" }
  g.each_reply { |key, payload, attachment| puts "#{key}: #{payload}" }
  break if g.done?
  sleep_ms 50
end
```

## API

| Call | Returns | Notes |
|---|---|---|
| `Asterism::Zenoh::Session.open(locator)` | `Session` | Client mode, connects to the router at `locator` (`tcp/host:port`). Raises `Asterism::Zenoh::Error` when the router cannot be reached. Blocks while connecting (a few seconds at most). |
| `Asterism::Zenoh::Session.open(locator, mode: :peer)` | `Session` | Peer mode without a router: connects to the peer at `locator`. |
| `Asterism::Zenoh::Session.open(nil, mode: :peer, listen: "tcp/0.0.0.0:7447")` | `Session` | Peer mode, listening for peers (a `locator` may be given too). New peers are accepted by `poll` (checked about once a second). |
| `Asterism::Zenoh::Session.open("tls/host:port", config: {...})` | `Session` | Client mode over TLS (ESP-IDF builds, and POSIX builds that turn TLS on; `Asterism::Zenoh::TLS`). `config:` takes the TLS settings only, under their zenoh names: `transport/link/tls/root_ca_certificate_base64`, `connect_certificate_base64`, `connect_private_key_base64` (base64 of the PEM), `enable_mtls`, `verify_name_on_connect` -- the Hash `Asterism::Credentials#zenoh_config` makes from a console's `.tar`. See "TLS" below. |
| `Asterism::Zenoh::Session.open(...) { \|s\| }` | the block's value | Closes the session after the block (also on an exception). The CRuby binding's other keywords (`config_file:`, `scouting:`, `timestamping:`, `connect_timeout:`) and other `config:` keys raise `ArgumentError` here. |
| `session.zid` | String | This session's Zenoh ID in hex (what other nodes see as its ID; rmw_zenoh puts it in its liveliness keys). |
| `session.connection_count` | Integer | Connected peers (peer mode), or 1 for the router of a client session; 0 once closed. (`peers` is its deprecated name.) |
| `session.put(key, payload, attachment: nil, encoding: nil)` | `nil` | `payload` is a String (bytes, sent as is); `attachment:` a String sent as the sample's attachment (Zenoh's per-sample metadata, which ROS 2's rmw_zenoh requires), or nil for none. `encoding:` the name zenoh prints (`"image/jpeg"`, `"text/plain;charset=utf-8"`): one of Zenoh's numbered encodings goes as its number (a byte or two), any other name as a string; nil (the default) sends none. `ArgumentError` on a bad key, `Asterism::Zenoh::ClosedError` when the session is closed or the connection is found lost (see below), `Asterism::Zenoh::Error` when the put fails. Waits at most `SEND_TIMEOUT_MS` for room to send. |
| `session.publisher(key, encoding: nil)` | `Publisher` | A declared publisher: zenoh declares `key` once and sends it as a number afterwards, and a put no subscriber matches is not sent. `encoding:` the publisher's own (as for `put`). Undeclared by `close`, garbage collection, or the session closing. |
| `pub.put(payload, attachment: nil, encoding: nil)` | `nil` | As `session.put`; `encoding:` nil sends the publisher's own. `Asterism::Zenoh::Error` once closed. |
| `pub.close` / `pub.closed?` | | |
| `session.subscribe(key, depth: 16)` | `Subscriber` | `key` may be a key expression (`demo/**`). Up to `depth` received values are kept until read. |
| `session.poll(steps = 8)` | `true` / `false` | Reads the socket and runs keep-alive / lease work, at most `steps` times. Does not wait for data. `false` once the session has closed (closed by the app, or the connection was lost: see below). |
| `session.closed?` | `true` / `false` | Also notices a lost connection. |
| `session.close` | `nil` | Closes the subscribers, publishers, queryables and tokens too. Idempotent. Optional (see below). |
| `sub.each_pending { \|key, payload, attachment\| }` | Integer | Takes out the values received so far (oldest first). `attachment` is a String, or nil when the sample had none (or an empty one). Without a block, returns them as `[[key, payload, attachment], ...]`. |
| `sub.each_sample { \|sample\| }` | Integer | The same queue as `each_pending`, as `Asterism::Zenoh::Sample` (`key`, `payload`, `attachment`, `kind` `:put` / `:delete`, `encoding`, `timestamp`; `put?`, `delete?`, `text`, `to_h`). `encoding` is the name zenoh prints, `"zenoh/bytes"` when the sender gave none (as on CRuby). `timestamp` is an `Asterism::Zenoh::Timestamp` when the sender or a router stamped the sample (a router does by default; two peers do not), else nil. Without a block, an Array. CRuby's other members (`priority`, ...) are not here. |
| `sub.pending` / `sub.received` / `sub.dropped` | Integer | Waiting values / total received / dropped because the ring was full (the oldest goes). |
| `sub.close` / `sub.closed?` | | Pending values can still be taken after close. |
| `session.get(key, timeout: 2.0, params: nil, payload: nil, attachment: nil, target: :all, consolidation: :none, depth: 16)` | `Get` | Sends a query and returns at once. `depth:` (1..1024) is how many replies are kept until taken (see Queue depths). `timeout:` is seconds; `timeout_ms:` (1..600000) is the same in milliseconds. `attachment:` is a String sent with the query, or nil. `target:` `:all` (every matching queryable, the default), `:all_complete` (only queryables declared `complete: true`; what ROS 2's rmw_zenoh clients send) or `:best_matching`. `consolidation:` `:none` (every reply is kept, the default; zenoh's own default is `:auto`), `:latest`, `:monotonic` or `:auto`. |
| `get.each_reply { \|key, payload, attachment\| }` | Integer | Replies received so far (oldest first); `attachment` is a String, or nil when the reply had none. Without a block, an Array of `[key, payload, attachment]`. Error replies are not yielded, only counted. |
| `get.each_result { \|reply\| }` | Integer | The same queue as `each_reply`, as `Asterism::Zenoh::Reply` (the members of a `Sample`, `ok?` always true: error replies are only counted here, unlike CRuby's `each_result`). |
| `get.done?` | `true` / `false` | True once every replier has finished, the time limit has passed, or the session closed. The limit is checked once a second by `poll`, so `done?` turns true up to about 1 s after it. |
| `get.pending` / `received` / `dropped` / `errors` | Integer | Up to `depth` replies (16 by default) are kept; more drop the oldest, counted in `dropped`. |
| `session.queryable(key, depth: 16, complete: false)` | `Queryable` | Answers queries matching `key`. Up to `depth` unanswered queries are kept; more finish the oldest unanswered (the requester gets nothing from it) and count it as dropped. `complete: true` declares that it answers for every key matching `key`; only such queryables receive queries sent with `target: :all_complete`. |
| `queryable.each_pending { \|q\| }` | Integer | Takes out the waiting queries. Each is finished when the block returns (also when it raises). Without a block: an Array of `Query`, each open until `q.finish` or garbage collection. |
| `queryable.pending` / `received` / `dropped` / `close` / `closed?` | | |
| `q.key` / `q.params` / `q.payload` | String | The query's key expression (may contain wildcards), its parameters (`a=1;b=2`) and payload (`""` when none). |
| `q.attachment` | String / nil | The query's attachment, nil when it had none (or an empty one). |
| `q.reply(key, payload, attachment: nil)` / `q.reply(payload, attachment: nil)` | `nil` | `key` defaults to the query's key and must match it (see Deprecations for the one-argument form). `attachment:` is a String sent with the reply, or nil. May be called several times. `Asterism::Zenoh::Error` once finished. |
| `q.finish` / `q.finished?` | | Sends the final reply: the requester's `done?` turns true when every queryable has finished. |
| `session.liveliness(key)` | `LivelinessToken` | Announces `key` as alive until `token.close`, garbage collection, or the session closing. |
| `session.liveliness_watch(key, depth: 16)` | `LivelinessWatch` | `each_pending { \|key, alive\| }` (alive is `true` when a token appeared, `false` when it went away); the tokens alive when the watch starts come first. Tokens of the same session are not reported (zenoh-pico does not report its own). Also `pending` / `received` / `dropped` / `close` / `closed?`. |
| `session.liveliness_get(key, timeout: 2.0, depth: 16)` | `Get` | The tokens alive now, as replies (empty payload). Or `timeout_ms:`. `depth:` as for `get`. |
| `Asterism::Zenoh::Timestamp` | | `ntp64` (Integer: seconds since 1970 in the upper 32 bits, the fraction in the lower 32), `id` (the clock's Zenoh ID, hex), `to_time`, Comparable. |
| `Asterism::Zenoh::PICO_VERSION` / `BACKEND_VERSION` | String | zenoh-pico version compiled in. |
| `Asterism::Zenoh::BACKEND` / `VERSION` | `:zenoh_pico` / String | `:zenoh_c` on CRuby; the gem's version (the same as asterism-zenoh's). |
| `Asterism::Error` > `Asterism::Zenoh::Error` > `Asterism::Zenoh::ClosedError` | | `ClosedError`: the session is closed or its connection was lost. `Error#code`: zenoh-pico's result code when there was one. |
| `Asterism.deprecations = :warn / :raise / :silent` | | How deprecated calls are reported (below). |
| `Asterism::Zenoh::PEER` (`PEER_SUPPORTED`) / `Asterism::Zenoh::MAX_PEERS` | true / false, Integer | Whether peer mode is built in; how many peers a listening session accepts (3, see Peer mode). |
| `Asterism::Zenoh::CONNECT_TIMEOUT_MS` / `Asterism::Zenoh::SEND_TIMEOUT_MS` | Integer | The link's time limits (3000 each by default; build-time defines `PICORUBY_ZENOH_CONNECT_TIMEOUT_MS` / `PICORUBY_ZENOH_SEND_TIMEOUT_MS`). |

The positional depth (`subscribe(key, 16)`) still works and stays in 1.0.

## Deprecations (0.4.0) and what 1.0 changes

0.4.0 only adds; every 0.3.0 / 0.2.0 call still works. The old forms warn
once per name per VM (`warn`, or `puts` when the VM has no `warn`).
`Asterism.deprecations = :raise` (or `ASTERISM_DEPRECATIONS=raise`) raises
`Asterism::DeprecationError` instead; `:silent` turns them off. The Ruby
code behind this (`mrblib/common.rb`) is the same file as the CRuby
binding's `lib/asterism/zenoh/common.rb`.

| Deprecated | Use | 1.0 |
|---|---|---|
| `get(key, timeout_ms, params, payload)` | `get(key, timeout: 2.0, params:, payload:)` or `timeout_ms:` | removed |
| a Float there (`get(key, 2.0)` waits 2 ms) | `timeout: 2.0` | removed; warns with its own message now |
| `liveliness_get(key, timeout_ms)` | `liveliness_get(key, timeout: 1.0)` | removed |
| `session.peers` | `session.connection_count` | removed |
| `q.reply(payload)` on a query whose key differs from the queryable's own plain key | `q.reply(key, payload)` | answers on the queryable's own key when it has no wildcard |

## Peer mode

Two machines can talk without a router: one listens, the other connects.
Everything above works the same between them (put / subscribe, get /
queryable, liveliness). Limits of zenoh-pico's peer mode: one listening
socket per session, and a peer does not forward between the peers connected
to it (no routing; peers that must see each other connect to each other).

A listening session accepts at most **3** peers (`Asterism::Zenoh::MAX_PEERS`).
A further peer is accepted by TCP and then dropped by zenoh-pico, so it
cannot open its session (it gets `Asterism::Zenoh::Error`, or keeps retrying
if it is a zenohd). zenoh-pico's own default is 10; the gem lowers it because
every connected peer takes internal RAM on ESP-IDF (lwIP sockets and buffers,
1.5-3 KB each, more while traffic flows). Use a router for larger groups.
The limit is zenoh-pico's `Z_LISTEN_MAX_CONNECTION_NB`, which `mrbgem.rake`
sets in the `config.h` it generates; the build-time environment variable
`PICORUBY_ZENOH_MAX_PEERS` (1..10) changes it.

A session that only connects is closed, like a client, when its peer goes
away (closed the connection, failed, or went silent past the lease). A
listening session stays open while peers come and go.

## When the router is lost

The session is closed by the gem, and stays closed, when its TCP connection
can no longer carry it:

- the router closed the connection (it stopped, or its host dropped it), or
  the socket failed: noticed by the next `poll`, `put` or `closed?`;
- the router went silent past the lease (10 s) while the TCP connection
  stayed up: zenoh-pico drops the transport, noticed by the next `poll`,
  `put` or `closed?`;
- a send could not finish within `SEND_TIMEOUT_MS` (the router or the
  network stopped taking data and the send buffer is full): that `put`
  raises after the time limit. A half-sent message would corrupt the stream,
  so the connection is shut down rather than retried.

A client session (built with `Z_FEATURE_AUTO_RECONNECT`, the default of
`include/zenoh_generic_config.h`) is not closed by any of these: zenoh-pico
opens the connection again by itself (one try a second, from `poll`) and
declares again everything that was declared on the session (subscribers,
queryables, liveliness tokens and watches), so the Ruby objects stay valid.
Meanwhile `reconnecting?` is `true` and `poll` returns `true`; `put` drops
the value (nobody to send it to), `get` and `liveliness_get` reach nobody
(they end at their time limit), and a new declaration raises
`Asterism::Zenoh::Error`. A liveliness watch sees every token go away when
the link is lost and come back after the reconnection. Measured against
zenohd 1.10.1 restarted with `docker restart` (`rake test_reconnect`): the
session was back about 1 s after the router. `AUTO_RECONNECT` says whether
the build has it; the cost is a copy of each declaration from zenoh-pico's
allocator (PSRAM on ESP-IDF) and about 2.5 KB of code (an ESP32-P4
build: +2552 bytes of flash, the same static internal RAM).

A peer session, and a client session built with
`-DZ_FEATURE_AUTO_RECONNECT=0`, is closed instead: from then on `poll`
returns `false`, `closed?` is `true` and `put` raises
`Asterism::Zenoh::ClosedError` (an `Asterism::Zenoh::Error`). Values already
received can still be taken from the subscribers. To go on, the application
opens a new session (`Asterism::Zenoh::Session.open` again).

## Namespace

`Session.open(locator, namespace: "room/01")` (or `config: {"namespace" =>
"room/01"}`, zenoh-c's name for it) gives the session a key namespace, as
zenoh-c's `namespace` setting does (zenoh-pico has none): every key the
session sends gets `room/01/` in front (put, subscribe, liveliness_watch,
queryable, get, liveliness, liveliness_get, and `Query#reply` with a key),
and every key it receives loses it (samples, liveliness entries, replies,
`Query#key`). The application keeps writing `asterism/...`; on the wire and
at the router it is `room/01/asterism/...`, the same shape a zenoh-c session
with the same namespace gives, so the two see each other's keys alike.

- A received key that is not under the namespace (only the namespace
  itself can match, e.g. a subscriber of `**` sees a put on `room/01`) is
  dropped and counted in that object's `dropped`. A query whose key is not
  under it (`**` from a session without a namespace) is finished at once
  and counted in the queryable's `dropped`.
- A namespace is 1-63 bytes of a key expression without wildcards: no `*`
  `$` `?` `#`, no empty chunk (no leading, trailing or doubled `/`), no chunk
  starting with `@`. Anything else raises `ArgumentError`.
- `namespace: nil` (not given) takes the platform's default:
  `picoruby_zenoh_default_namespace()` (include/picoruby_zenoh_link.h),
  which the gem defines weakly as none; a platform defines its own (the
  Family mruby browser build: the room of the page's link). `namespace: ""`
  is none, whatever the default. `Session#namespace` tells which.
- **It is not a security boundary.** A session without a namespace (or one
  that writes the prefix itself) reaches the keys inside it. What keeps a
  namespace apart is the router's ACL on the prefixed keys
  (`room/01/**`, and `room/01/**/@adv/**` for advanced pub/sub).
- A session with a namespace does not see the router's admin space
  (`@/**` becomes `room/01/@/**`).

## TLS

On ESP-IDF the gem builds TLS links (`tls/<host>:<port>`, a client of a
router, with mutual TLS when `enable_mtls` is given) on the platform's Mbed
TLS. zenoh-pico's own TLS link and stream are not compiled there: its stream
blocks without a time limit (a polled session would hang in `poll`) and its
header needs the Mbed TLS headers in the core. In their place:

- `include/zenoh-pico/link/transport/tls_stream.h`: the TLS stream as the
  core sees it, with the Mbed TLS state hidden (found before zenoh-pico's
  own header; other platforms get zenoh-pico's through `#include_next`).
- `src/zp_tls_link.c`: the link, with the handshake read of the TCP link
  (one socket timeout before the first byte, then a time limit; a failed
  connection ends it).
- `ports/esp32/zp_tls_esp32.c`: the stream on ESP-IDF (`ports/posix/zp_tls_posix.c`
  on a POSIX host, below). The socket I/O under Mbed TLS
  never blocks; the TLS handshake (`PICORUBY_ZENOH_TLS_HANDSHAKE_TIMEOUT_MS`,
  10 s), the handshake read and a send wait on `select` up to their limits;
  the polled read never waits. Every Mbed TLS error other than "want
  read / want write" closes the read and shuts the socket down, so the
  session takes zenoh-pico's failure path (and reconnects) instead of
  retrying it. Certificates and the key come as base64 only; a TLS listener
  is refused. The handshake is logged once per connection with its duration
  and the lowest internal RAM seen between its steps.

The router may ask for TLS 1.3 (zenohd 1.10.1 does, with mutual TLS): the
ESP-IDF project needs `CONFIG_MBEDTLS_SSL_PROTO_TLS1_3` and must call
`psa_crypto_init()` once (the gem calls it before each handshake as well).
Where Mbed TLS allocates is the project's choice
(`CONFIG_MBEDTLS_*_MEM_ALLOC`); the gem's own context comes from its PSRAM
allocator.

On POSIX hosts TLS is off (`Asterism::Zenoh::TLS` is false) unless the host
build turns it on. It then needs an Mbed TLS 3.x with TLS 1.3 (and PSA, which
TLS 1.3 runs on) linked into the program, and gives this gem three things in
its build configuration:

```ruby
conf.gem core: 'picoruby-asterism-zenoh' do |spec|
  spec.cc.defines << 'Z_FEATURE_LINK_TLS=1'
  spec.cc.defines << %q(MBEDTLS_CONFIG_FILE='"/path/to/mbedtls_config.h"') # if not the default
  spec.cc.include_paths << '/path/to/mbedtls/include'
end
```

The stream is then `ports/posix/zp_tls_posix.c` (the gem's posix port): the
ESP-IDF stream's behaviour over BSD sockets, with CTR_DRBG as its random
generator, EINTR as a retry, and the router's alert named in the log when it
refuses the client's certificate. Without the define the file compiles to
nothing and no Mbed TLS header is read.

## Design

- **Single-threaded, polled.** zenoh-pico is built with
  `Z_FEATURE_MULTI_THREAD=0`; nothing runs behind the interpreter. Call
  `poll` regularly (every few hundred ms at least: the router drops a client
  it has not heard from for the lease time, 10 s).
- **The receive callback does not touch the VM.** It copies key and payload
  (and attachment, encoding and timestamp, when there are) into a bounded
  ring; `each_pending` / `each_sample` make the Ruby values. The default
  encoding takes no room.
- **Memory**: the gem's own structures use the mruby allocator (`mrb_malloc`),
  zenoh-pico and the received values use zenoh-pico's allocator (`z_malloc`).
  The gem does not depend on any host-specific allocator so that it builds
  with plain PicoRuby / mruby. On ESP-IDF, `z_malloc` takes external RAM
  (PSRAM) only (`ports/esp32/zp_system_esp32.c`).
- **Queue depths**: a router answers a wildcard get or liveliness get, and
  a new liveliness watch, with everything at once, so a queue holds at
  most `depth` of the burst and drops the oldest of the rest (`dropped`).
  The defaults stay at 16 here (`DEFAULT_DEPTH`, `DEFAULT_GET_DEPTH`,
  `DEFAULT_WATCH_DEPTH`; the largest is `MAX_DEPTH`, 1024): a get's queue is
  allocated in full when the get is sent (`depth` entries of 20 bytes on a
  32-bit board, from `z_malloc`, so PSRAM on ESP-IDF), and a watch's from
  the mruby allocator (the VM's pool), whether or not anything comes. Pass
  `depth:` when a wildcard can match more; the CRuby binding defaults to
  1024 for these three.
- **Cleanup**: `close` is optional. Garbage-collecting (or closing the VM
  with) a `Session` or `Subscriber` closes the zenoh-pico side, in either
  order.
- **Queries are kept, not answered in the callback.** The queryable's
  callback clones the query (`z_query_clone`) into a ring; the final reply
  goes out when the last reference is dropped (after `each_pending`'s block,
  or `q.finish`). A `Get` is owned jointly by its Ruby object and zenoh-pico,
  so a `Get` collected before its replies arrive is safe.
- **Build options**: `include/zenoh_generic_config.h` (client or unicast
  peer, TCP, and TLS on ESP-IDF; no serial / UDP / scouting; put,
  subscribe, query, queryable, liveliness).
- **Peer mode is polled too.** zenoh-pico accepts peers from its cooperative
  runtime (a non-blocking accept retried every second) and waits on the peer
  sockets with `select`. The gem compiles zenoh-pico's
  `transport/unicast/read.c` with `Z_CONFIG_SOCKET_TIMEOUT=0` so that wait is
  a readiness check (otherwise every `poll` step would wait 100 ms), and on
  POSIX replaces `system/unix/network.c` with `src/zp_network_posix.c`
  (retries `select` on `EINTR`, which would otherwise stop the read task).
- **TCP links**: zenoh-pico's own are replaced by `src/zp_tcp_posix.c` and
  `ports/esp32/zp_tcp_esp32.c` (non-blocking read for polling, connect and
  send time limits, bounded handshake read, quiet non-blocking accept;
  retries on `EINTR`).

## Building

`mrbgem.rake` compiles the zenoh-pico sources found in `$ZENOH_PICO_DIR`, or
else in `vendor/zenoh-pico/` inside the gem (`src/` and `include/` of a
release). The release the gem is written against is pinned in
`ZENOH_PICO_PIN` (zenoh-pico 1.10.1): `rake zenoh:fetch` clones it into
`vendor/zenoh-pico/`. The gem reaches into a few zenoh-pico internals (the
session's transport, the TCP link), so use the pinned release. In Family
mruby, `rake zenoh:setup` fetches the release this file pins and `rake setup`
puts it in place.

Platforms (`ZENOH_PICO_PLATFORM` overrides the choice):

- **POSIX** (default; `ZENOH_LINUX`, `ZENOH_MACOS`, `ZENOH_BSD`): everything
  is compiled by the mruby build.
- **ESP-IDF** (`ZENOH_ESPIDF`, chosen when the build name starts with
  `esp32`): the mruby build compiles the gem and the zenoh-pico core with the
  platform types of `include/zenoh_espidf_platform.h` (no ESP-IDF headers
  needed). The ESP-IDF component must compile, like other gems' `ports/esp32`:
  - `ports/esp32/zp_system_esp32.c` (zenoh-pico's `src/system/espidf/system.c`
    with a PSRAM allocator)
  - `ports/esp32/zp_tcp_esp32.c`
  - `vendor/zenoh-pico/src/system/socket/esp32.c`

  with the defines `ZENOH_GENERIC ZENOH_ESPIDF ZENOH_C_STANDARD=11
  ZENOH_COMPILER_GCC ZENOH_LOG_ERROR`, `-std=gnu11`, and the include paths
  `include/`, `<gem build dir>/zp_include` (the generated `config.h`),
  `vendor/zenoh-pico/include` and `vendor/zenoh-pico/src`, plus lwIP.

## Checking on a PC

`rake` (or `rake test`) builds mruby for the host with this gem (the POSIX
platform) and runs `host_test/test_zenoh.rb` against `host_test/listener.rb`:
two mruby processes over a local TCP peer link (no router needed), covering
put / subscribe with attachments, the bounded ring, get / queryable,
liveliness watches, encodings and declared publishers (`each_sample`,
`each_result`), the argument checks, and a connecting session closing when
its peer goes away. It needs git, a C compiler and CRuby with rake.

`rake test_cruby` checks the same against zenoh-c, through a zenoh-c router
(the router's timestamps reach `Sample#timestamp`): CRuby with a built
asterism-zenoh checkout (`../asterism-zenoh`, or `ASTERISM_ZENOH_DIR`).

`rake test_tls` builds the host mruby again with TLS links on
(`tmp/mruby_build_tls`, over the Mbed TLS pinned in `host_test/MBEDTLS_PIN`,
cloned into `vendor/mbedtls` and built with CMake; `MBEDTLS_DIR` for another
checkout), starts a zenohd of ZENOH_PICO_PIN's release with mutual TLS in
docker (a throwaway CA and certificates from CRuby's openssl) and sends
queries, replies and puts of 1,950 to 16,000 bytes between two mruby clients
through it: what is larger than a batch comes in fragments, and the
receiver's link must stay up. It needs docker and cmake as well.

```
rake                  # zenoh:fetch, mruby:fetch, build, test
rake zenoh:fetch      # clone the zenoh-pico pinned in ZENOH_PICO_PIN into vendor/zenoh-pico
rake mruby:fetch      # clone the mruby pinned in host_test/MRUBY_PIN into vendor/mruby
rake build            # build it (tmp/mruby_build/host/bin/mruby)
rake test_cruby       # against zenoh-c (asterism-zenoh)
rake test_tls         # fragments over a zenohd with mutual TLS (docker, cmake)
ZENOH_PICO_DIR=... MRUBY_DIR=... rake test   # use other checkouts
```

Known: `liveliness_get` between two zenoh-pico peers gets no reply and its
`Get` never turns `done?` (through a router it answers). The test leaves it
out.

The ESP-IDF files (`ports/esp32/`) need ESP-IDF and are not compiled here.

## License

The gem's own code is under the MIT License (LICENSE).

Four files are derived from [zenoh-pico](https://github.com/eclipse-zenoh/zenoh-pico)
and are under the **Apache License, Version 2.0** instead (LICENSE-APACHE;
zenoh-pico's notices are in NOTICE). Each keeps zenoh-pico's copyright
notice at its top and says what was changed:

- `src/zp_tcp_posix.c` (from `src/link/transport/tcp/tcp_posix.c`)
- `src/zp_network_posix.c` (from `src/system/unix/network.c`)
- `ports/esp32/zp_tcp_esp32.c` (from `src/link/transport/tcp/tcp_esp32.c`)
- `include/zenoh_espidf_platform.h` (from `include/zenoh-pico/system/platform/espidf.h`)

zenoh-pico is offered under EPL-2.0 OR Apache-2.0. This gem takes the
Apache-2.0 side, for the files above and for zenoh-pico itself when it is
compiled into a build. Apache-2.0 is also the side that can be combined with
GPL-3.0 programs (Family mruby's firmware is one).

Two files are this gem's own code and are under MIT, although they touch
zenoh-pico closely: `ports/esp32/zp_system_esp32.c` only `#include`s
zenoh-pico's ESP-IDF system file (not copied here) and replaces its
allocator, and `include/zenoh_generic_config.h` only gives values to the
configuration names zenoh-pico reads.

### Not in this repository

- **zenoh-pico** (EPL-2.0 OR Apache-2.0): fetched at build time from the
  commit pinned in `ZENOH_PICO_PIN` (`rake zenoh:fetch`, into `vendor/`,
  which git ignores) and compiled into the gem. A build or a firmware that
  contains it must carry zenoh-pico's LICENSE and NOTICE.md (both are in
  the fetched checkout) along with this repository's LICENSE, LICENSE-APACHE
  and NOTICE.
- **mruby**, used only by the host test (`rake test`): fetched from the
  commit pinned in `host_test/MRUBY_PIN` into `vendor/`. It is not part of
  the gem.
- **Mbed TLS** (Apache-2.0), used only by `rake test_tls`: fetched from the
  commit pinned in `host_test/MBEDTLS_PIN` into `vendor/`. Not part of the
  gem either.
