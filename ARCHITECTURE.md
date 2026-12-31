# Veil Architecture

`veil` is a clean-room, pure-Blood (`0.0.28+`) network stack built on [`octet`](https://github.com/SilentBless/octet) (`v0.3.0`) and [`signet`](https://github.com/SilentBless/signet) (`v0.1.0`). Zero C FFI, zero OpenSSL/AWS-LC/ngtcp2 bindings.

## Design Principles

1. **Strict SANS-IO Core (`caps: []`):** Every protocol package (`pkg/pki`, `pkg/tls`, `pkg/quic`, `pkg/http`, `pkg/browser`) declares `caps: []`. Protocol state machines take byte slices and timestamps in, and emit byte slices, events, and timer deadlines out.
2. **Declarative Wire Framing (`octet v0.3.0`):** Positional binary wire envelopes—TLS 1.3 outer records, 24-bit `HandshakeEnvelope` (`@octet.Choice(be, tag_bytes: 1, length_bytes: 3)`), `ClientHelloWire`, `ServerHelloWire`, TLS extensions, RFC 9849 `ECHConfigList`, RFC 6962 `SignedCertificateTimestampList`, QUIC headers/frames/transport parameters (`octet.Varint62`), HTTP/2 9-byte frames & settings, HTTP/3 frames & settings, and SOCKS5/5h proxy messages—are declared via `@derive(octet.Layout, octet.Embedded, octet.Fill, octet.Choice)` with zero-copy `octet.Slice<T>` and `octet.Seq<T>` views. ASN.1 DER structures (X.509v3 and RFC 6960 OCSP) use `signet.encoding.DerReader`.
3. **Decomposed Ownership (No God-Structs):**
   - `pkg/pki`: `cert/{model,parse,issue,stapling}`, `name`, `verify`, `compress`, `oid`, `error`.
   - `pkg/tls`: `wire/{messages,extensions}`, `ech/{config,protect}`, `fingerprint/{spec,ja}`, `engine/{state,client,server}`, `record`, `schedule`, `transcript`, `ticket`, `connection` (`ClientConnection`/`ServerConnection`), `cipher`, `error`.
   - `pkg/quic`: `tp/params`, `conn/{spaces,watch,connection}`, `recovery/{ack,congestion,loss}`, `packet`, `frame`, `stream`, `crypto`, `cid`, `varint`, `error`.
   - `pkg/http`: `h1/codec`, `h2/{spec,frame,connection}` (`Http2Connection`), `h3/{spec,frame,connection}` (`Http3Connection`), `hpack/{tables,codec}`, `qpack/{tables,codec}`, `multipart`, `body`, `url`, `types`, `varint`, `error`.
   - `pkg/browser`: `profile/{headers,profile,json}`, `cookies/jar`, `navigation`, `intent`.
   - `pkg/veil`: `client`, `session`, `store`, `pool` (`ConnectionPool`), `transport/{exchange,http1,tls,http3}`, `proxy`, `driver`, `request`, `response`, `version`, `error`.
   - `apps/profile-inception`: `capture`, `server`, `main`.
4. **Structured Concurrency (`std.tasks` + `std.sync`):** `veil.Client`, `veil.ConnectionPool`, and `veil.CookieStore` synchronize shared mutable state via `std.sync.Shared<std.sync.Mutex<T>>`, so a single `Client` and `CookieStore` borrow safely across concurrent `scope { fork { ... } }` and `all { ... }` tasks while reusing pooled HTTP/1.1, HTTP/2, and HTTP/3 connections, 1-RTT TLS PSK tickets, and ECH `retry_configs`.

## Repository Layout

```text
veil/
├── pkg/
│   ├── pki/        (veil.pki)     Chrome Root Program X.509v3, OCSP/SCT stapling, Zlib/Brotli/Zstd RFC 8879
│   ├── tls/        (veil.tls)     TLS 1.3 (RFC 8446), HPKE ECH (RFC 9849), ALPS, X25519MLKEM768, JA3/JA4
│   ├── quic/       (veil.quic)    QUIC v1 (RFC 9000–9002), RFC 9368 version_info, seeded GREASE TP
│   ├── http/       (veil.http)    HTTP/1.1, HTTP/2 + HPACK + Akamai H2, HTTP/3 + QPACK 64 KiB + seeded GREASE
│   ├── browser/    (veil.browser) Per-browser header order, Sec-Fetch-*, Referrer-Policy, Accept-CH, CookieJar JSON
│   └── veil/       (veil)         Shareable Client, live Session tab, CookieStore, Proxy (CONNECT + SOCKS5/5h), ConnectionPool
├── apps/
│   └── profile-inception/         Dual-stack TLS 1.3/H2 + QUIC/H3 live browser fingerprint capture server & CLI
└── tests/
    ├── pki/
    ├── tls/
    ├── quic/
    ├── http/
    ├── browser/
    ├── veil/
    ├── profile-inception/
    └── attacks/                   30-vector adversarial test suite across PKI, TLS/ECH, QUIC, HTTP, and Browser
```
