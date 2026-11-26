# Changelog

All notable changes to picoruby-asterism-zenoh. From 0.4.0 it carries the
same version number as the CRuby binding (asterism-zenoh), and the same
Ruby API for what both have.

## Unreleased

- TLS links no longer drop the connection when a message comes in
  fragments (one larger than a batch, 2048 bytes, such as a query or a put
  of 2 KB or more from the router). zenoh-pico's client read asks for 0
  bytes after a batch has filled its buffer exactly, which every fragment
  but the last does; the TLS stream (POSIX and ESP-IDF) passed that to
  `mbedtls_ssl_read()`, whose 0 it took for a closed connection, and shut
  the socket down. A read with no room now reads as "nothing yet". The
  next send then failed (`NET - Sending information through the socket
  failed`) and the session reconnected; the message itself was never
  answered. TCP links were not affected (their 0 is not taken as closed).
  The ESP-IDF stream has the same change, not yet checked on a board.
- `rake test_tls`: queries, replies and puts of 1,950 to 16,000 bytes
  between two clients through a zenohd with mutual TLS (docker), on a host
  build with TLS links over the Mbed TLS pinned in `host_test/MBEDTLS_PIN`.

## 0.4.2

The Ruby API of asterism-zenoh 0.4.2 (CRuby) for what both have, with the
asterism gem 0.14.0 (wire protocol 2) on top. Additions only: every 0.4.1
call works as before.

- Encodings, declared publishers and received timestamps:
  `Session#put(..., encoding:)` (the name zenoh prints, `"image/jpeg"`; nil
  sends none), `Session#publisher(key, encoding:)` (`Publisher#put(payload,
  attachment:, encoding:)`, `#close`, `#closed?`; the session undeclares
  the ones left open when it closes). `Subscriber#each_sample` and
  `Get#each_result` give `Sample` / `Reply` objects (key, payload,
  attachment, kind, encoding, timestamp) from the same queue as
  `each_pending` / `each_reply`, which keep their shape. A value without an
  encoding reads as `"zenoh/bytes"`. `Timestamp` (`ntp64`, `id`,
  `to_time`, comparable). Not on the boards, unlike CRuby: error replies in
  `each_result`, priority and congestion members, keywords on `Sample.new`.
- The encoding names come from the gem's own table in flash, not
  zenoh-pico's (which pulled 212 bytes into internal RAM on ESP32).
- Messages up to 16 KB in fragments: `Z_FRAG_MAX_SIZE` 16384 (zenoh-pico's
  default 4096 dropped a reply of 4 KB or more, such as an application's
  `@profile` with many declarations). No static RAM: the reassembly buffer
  is allocated when the first fragment comes (from PSRAM on ESP-IDF) and
  freed after; a build may still set its own `-DZ_FRAG_MAX_SIZE`.
- `rake test_cruby`: a zenoh-c router and a CRuby client against the mruby
  client (encodings, attachments, publishers, timestamps, a 12,000-byte
  reply that arrives and a 20,000-byte one that is dropped).
- TLS links on POSIX hosts, when the host build turns them on
  (`Z_FEATURE_LINK_TLS=1` for this gem and the include paths of an Mbed TLS
  3.x with TLS 1.3): the stream `ports/posix/zp_tls_posix.c`, the ESP-IDF
  stream's behaviour over BSD sockets, with the router's alert named in the
  log. The gem's TLS link and its `tls_stream.h` are now used on every
  platform; zenoh-pico's own TLS link and stream are never compiled. Off by
  default: a POSIX build without the define is unchanged.
- A key namespace on a session (`Session.open(..., namespace: "room/01")`,
  or `config: {"namespace" => ...}`), the same wire shape as zenoh-c's
  `namespace`: `<ns>/` in front of every key sent, taken off every key
  received; keys and queries outside it are dropped and counted.
  `Session#namespace`. A platform default through the weak hook
  `picoruby_zenoh_default_namespace()` (include/picoruby_zenoh_link.h);
  `namespace: ""` for none. Not a security boundary (the router's ACL is).
- TLS links on ESP-IDF (`tls/<host>:<port>`, mutual TLS): the gem's own
  link (`src/zp_tls_link.c`) and stream over the platform's Mbed TLS
  (`ports/esp32/zp_tls_esp32.c`), with the TCP link's time limits and a
  failure that ends the read instead of looking like "nothing yet".
  `Session.open(locator, config: {...})` takes the TLS settings (the zenoh
  names of the CRuby binding, base64 certificates). `Asterism::Zenoh::TLS`.
  zenoh-pico's own TLS files are not compiled on ESP-IDF.

## 0.4.1

- zenoh-pico's reconnection on by default (`Z_FEATURE_AUTO_RECONNECT=1` in
  include/zenoh_generic_config.h): a client session whose router goes away
  is opened again and its declarations are sent again; a closed socket is
  handed to zenoh-pico's failure path at once. `Session#reconnecting?`,
  `AUTO_RECONNECT`; a put while reconnecting is dropped. `rake
  test_reconnect` (docker).
- The handshake read (`_z_tcp_read_exact`) ends on a failed socket (a reset)
  as on a closed one. On ESP-IDF, lwIP reports the reset on every later
  recv, and the read waited again for good: a reconnection that reached a
  port proxy which accepts and then resets while the router restarts (Docker
  Desktop) hung inside `poll` and never came back.

## 0.4.0

The first step of the API review toward 1.0 (the asterism gem's
docs/api_review.md). Additions and deprecations only.

Added

- `mrblib/`: Ruby on top of the C binding. `mrblib/common.rb` is the same
  file as asterism-zenoh's `lib/asterism/zenoh/common.rb`.
- `timeout:` (seconds) and `timeout_ms:` on `get` and `liveliness_get`;
  `params:` and `payload:` on `get`; `depth:` on `subscribe`, `queryable`
  and `liveliness_watch`. Giving a time limit twice raises `ArgumentError`.
- `depth:` on `get` and `liveliness_get` (1..1024): the replies kept
  until taken. Before, a get's queue held 16 and could not be changed, so
  the replies to a wildcard past the 16th were dropped. The default stays
  16 on the boards (the queue is allocated in full, in PSRAM on ESP-IDF);
  the CRuby binding's is 1024.
- `DEFAULT_DEPTH`, `DEFAULT_GET_DEPTH`, `DEFAULT_WATCH_DEPTH` (all 16) and
  `MAX_DEPTH` (1024).
- `Asterism.warn_once(obj, message)`: warns once per object.
- `Session#connection_count`.
- One error tree: `Asterism::Error` > `Asterism::Zenoh::Error` >
  `Asterism::Zenoh::ClosedError` (the session is closed or its connection
  was lost); `Error#code` is zenoh-pico's result code when there was one.
- `Session.open { |s| }`; a clear `ArgumentError` for the CRuby-only
  keywords (`config:` and the rest) instead of mruby's keyword error.
- `VERSION`, `BACKEND` (`:zenoh_pico`), `BACKEND_VERSION`,
  `PEER_SUPPORTED`, `DEFAULT_TIMEOUT`.
- Each query carries its queryable's key (for the one-argument
  `Query#reply`, below).
- `Asterism.deprecated` / `Asterism.deprecations` (also
  `ASTERISM_DEPRECATIONS`).

Deprecated (each warns once per VM; removed or changed in 1.0)

- The time limit as a positional argument of `get` / `liveliness_get`; a
  Float there warns with its own message (it is milliseconds, truncated).
- `Session#peers`: use `connection_count`.
- `Query#reply(payload)` when the query's key differs from the queryable's
  own key and that key has no wildcard.

## 0.2.0

- Out of fmruby-core as a repository of its own: sessions (client, peer,
  listening), put / subscribe, get / queryable with attachments, target and
  consolidation, liveliness tokens, watches and get, a host test on CI.
  (The version of the API it has; it was not versioned separately then.)
