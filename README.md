<p align="center">
  <img src="docs/assets/veil.svg" alt="veil — Pure-Blood TLS 1.3, ECH, QUIC v1, HTTP/1.1–3, Chrome PKI, and stateful browser sessions" width="100%">
</p>

`veil` is a clean-room network stack and browser-grade HTTP client for [Blood](https://github.com/anomalyco/blood) (`0.0.28+`), built directly on [`octet`](https://github.com/SilentBless/octet) (`v0.3.0`) and [`signet`](https://github.com/SilentBless/signet) (`v0.1.0`). It contains **zero C files, zero OpenSSL/AWS-LC/ngtcp2 bindings, and zero runtime reflection**.

Every protocol core (`veil.pki`, `veil.tls`, `veil.quic`, `veil.http`, `veil.browser`) compiles with `caps: []` (pure SANS-IO over byte slices and monotonic timestamps). Non-blocking socket readiness (`kqueue` on macOS, `epoll` on Linux), connection pooling, proxies, and `std.tasks`-safe synchronization live in `pkg/veil`, while live browser profile capture lives in `apps/profile-inception`.

---

## Quick Start

### Shareable `Client` (Concurrent & Tasks-Ready)

`veil.Client` and `veil.CookieStore` are backed by `std.sync.Shared<std.sync.Mutex<...>>`. Borrow one `Client` across `std.tasks` fibers (`scope { fork { ... } }` and `all { ... }`) to share pooled HTTP/1.1, HTTP/2, and HTTP/3 connections, 1-RTT TLS session tickets, RFC 9849 ECH `retry_configs`, and cookies:

```blood
@derive(std.Json)
struct Release {
    tag_name: str
}

pub fn fetch_pair() -> (Release, Release) needs {
    std.tasks.Tasks, std.sys.Net, std.sys.Poll, std.sys.Dns, std.sys.Clock, std.sys.Random, std.sys.TlsRoots
} fails { veil.Error } {
    let client = veil.Client.builder()
        .profile(veil.browser.Profile.chrome157())
        .timeout_ms(10000)
        .build()?
    defer client.close()

    let (a, b) = all {
        client.get("https://api.example.com/repos/octet/latest")?.json<Release>()?,
        client.get("https://api.example.com/repos/signet/latest")?.json<Release>()?,
    }
    (a, b)
}
```

### Live Browser Tab (`Session`) & Persistent `CookieStore`

When you need realistic multi-step browser behavior (`Navigate -> Subresource -> Fetch/Form`) with automatic `Referer` (`Referrer-Policy`), `Origin`, `Sec-Fetch-{Site,Mode,Dest,User}`, `Accept-CH` high-entropy client hints, and automatic `Alt-Svc` upgrade from HTTP/2 to HTTP/3 over QUIC:

```blood
pub fn login_and_query() -> str needs {
    std.sys.Net, std.sys.Poll, std.sys.Dns, std.sys.Clock, std.sys.Random, std.sys.Fs, std.sys.TlsRoots
} fails { veil.Error } {
    let cookies = veil.CookieStore.new()
    cookies.set(veil.browser.CookieScope { domain: "app.example.com", path: "/" }, "locale", "en-US")?

    let client = veil.Client.builder()
        .profile(veil.browser.Profile.chrome157())
        .cookies(move cookies)
        .proxy_url("socks5h://127.0.0.1:9050")?
        .build()?
    defer client.close()

    let tab = client.tab()
    defer tab.close()

    // 1. User-activated navigation (Sec-Fetch-Mode: navigate, Sec-Fetch-User: ?1)
    let _ = tab.navigate("https://app.example.com/login")?

    // 2. Follow-up API request sends Referer, Cookie, Sec-Fetch-Site: same-origin, and Client Hints
    let body = tab.send(
        veil.Request.get("https://app.example.com/api/me")
            .query("include", "roles")
    )?.text()?

    // Persist cookies to JSON on disk for the next run
    let shared_cookies = tab.cookies()
    defer shared_cookies.close()
    shared_cookies.save_file("cookies.json")?
    body
}
```

---

## Built-in Browser Profiles (`wreq-util` Attribution)

`veil.browser.Profile` ships 9 up-to-date presets (3 per browser family) derived from [`0x676e67/wreq-util`](https://github.com/0x676e67/wreq-util) (`commit 841010733d62ca064b256518385d93e44e4f1ade`) and verified byte-for-byte against live macOS browser wire traffic:

| Family | Built-in Presets | Key Wire Details |
|---|---|---|
| **Chrome** | `Profile.chrome151()`, `Profile.chrome154()`, `Profile.chrome157()` (`Profile.chrome()`) | `0x0301` initial record, `X25519MLKEM768` (`0x11EC`), ML-DSA (`0x0904..0x0906`) + GREASE sigalgs (`154+`), sorted Chromium `trust_anchors` (`0xca34`, `154+`), `ALPS` (`0x44cd`), Brotli cert compression, BoringSSL ECH GREASE, permuted extensions, H2 `1:65536;2:0;4:6291456;6:262144\|15663105\|0\|m,a,s,p`, H3 seeded GREASE + `H3_DATAGRAM` |
| **Firefox** | `Profile.firefox154()`, `Profile.firefox155()`, `Profile.firefox162()` (`Profile.firefox()`) | 3 key shares (`X25519MLKEM768 + X25519 + P-256`), `delegated_credentials` (`0x0022`), `record_size_limit` (`0x4001`), `[zlib, br, zstd]` cert compression, NSS pre-3.127 (`154`) vs NSS 3.127 (`155+`) ECH GREASE, FFDHE removal (`162`), H2 `initial_stream_id = 3` + `m,p,a,s` + weight `41` + `te: trailers` |
| **Safari** | `Profile.safari26_4()`, `Profile.safari26()`, `Profile.safari27_3()` (`Profile.safari()`) | `X25519` (`26.4`) vs post-quantum `X25519MLKEM768` + `TLS_AES_256_GCM_SHA384` first (`26` / `27.3`), Zlib cert compression, H2 `2:0;3:100;4:2097152;9:1\|10420225\|0\|m,s,a,p` (`NO_RFC7540_PRIORITIES = 1`), WebKit header order + `zstd` (`27.3`) |

---

## Live Browser Fingerprint Capture (`apps/profile-inception`)

Instead of hand-editing static packet captures, `apps/profile-inception` runs a standalone dual-stack **TLS 1.3 + HTTP/2 (TCP)** and **QUIC v1 + HTTP/3 (UDP)** capture server on `veil`'s own engine, minting an ephemeral ECDSA P-256 (`0x0403`) `localhost` certificate in pure Blood:

```sh
blood run veil.inception.main -- --listen 127.0.0.1:8443 --name my-chrome --out profile.json
```

Connect from a real browser at `https://127.0.0.1:8443/`. The diagnostic page executes `navigate -> <script> subresource -> fetch()` and exports a complete `veil.browser.Profile` JSON capturing:

1. **TLS 1.3 / QUIC `ClientHello`:** cipher suites, GREASE, extension order, post-quantum `X25519MLKEM768` (`0x11EC`), RFC 8879 `compress_certificate` (`zlib`/`brotli`/`zstd`), `ALPS` (`0x44cd`), ECH (`0xfe0d`), raw **JA3**, and **JA4** (`t13d...` & `q13d...`).
2. **QUIC Transport Parameters, HTTP/2 & HTTP/3 Framing:** RFC 9368 `version_information`, `grease_quic_bit`, `min_ack_delay`, seeded GREASE transport parameters, H2 `SETTINGS` + `WINDOW_UPDATE` + `HEADERS` priority (**Akamai H2**), and H3 `SETTINGS` + 64 KiB QPACK capacity + unidirectional GREASE stream.
3. **Behavioral Header Diffs:** native header ordering and exact differences between `Navigate` and `Fetch` requests.

Load the captured profile directly into `Client` or `Session`:

```blood
let roots = veil.load_system_roots()?
let client = veil.Client.from_profile_json(captured_json, roots)?
```

---

## Workspace Layout

| Path | Package | `caps` | Responsibility |
|---|---|---|---|
| `pkg/pki` | `veil.pki` | `[]` | X.509v3 DER/PEM parser, Chrome Root Program verifier, OCSP (`0x0005`) & SCT (`0x0012`) stapling parsers, Zlib/Brotli/Zstd RFC 8879 certificate compression |
| `pkg/tls` | `veil.tls` | `[]` | Record-agnostic TLS 1.3 (`ClientEngine`/`ServerEngine`), full **RFC 9849 HPKE Encrypted Client Hello (ECH)** with `ech_outer_extensions` (`0xfd00`) & `retry_configs`, `ALPS`, `X25519MLKEM768`, PSK tickets, mTLS, `JA3`/`JA4` |
| `pkg/quic` | `veil.quic` | `[]` | RFC 9000–9002 QUIC v1, decomposed `SpaceBook`/`PathWatch`/`Connection`, RFC 9368 `version_information`, seeded GREASE transport params, 3x anti-amplification |
| `pkg/http` | `veil.http` | `[]` | Smuggling-proof HTTP/1.1, HTTP/2 + HPACK + `HEADERS` priority + Akamai H2, HTTP/3 + 64 KiB QPACK + seeded GREASE stream, `MultipartForm`, `gzip`/`deflate`/`br`/`zstd` bodies |
| `pkg/browser` | `veil.browser` | `[]` | 9 `wreq-util` `Profile` presets (`chrome151/154/157`, `firefox154/155/162`, `safari26_4/26/27_3`) + split `profile/json`, per-browser native header order, W3C `Sec-Fetch-*` / `Referrer-Policy` / `Accept-CH` / `Alt-Svc` state machine, RFC 6265bis `CookieJar` |
| `pkg/veil` | `veil` | `[.Net, .Clock, .Random, .Fs]` | Tasks-safe shareable `Client`, live `Session` tab, `CookieStore`, HTTP `CONNECT` + `SOCKS5`/`SOCKS5h` proxies, `ConnectionPool`, split `transport/{exchange,http1,tls,http3}` |
| `apps/profile-inception` | `veil.inception` | `[.Net, .Clock, .Random, .Fs, .Stdio, .Env]` | Standalone live browser fingerprint capture server & CLI |
| `tests/{module}` | `tests.*` | scoped | Per-module test suites (`pki`, `tls`, `quic`, `http`, `browser`, `veil`, `profile-inception`) + 30-vector `tests/attacks` security audit |

---

## Verification

```sh
make check
```

Runs `blood check`, `blood lint` (`0` findings), and `blood test --release` across every package and all 8 test suites in `tests/`. See [`ARCHITECTURE.md`](ARCHITECTURE.md) for boundary invariants and `octet v0.3.0` wire layout details.

## License

[MIT](LICENSE)
