# robertclemens/irchub-releases

Signed release channel for **irchub**. Consumed by the irchub self-updater and by
network upgrades started from a hub's SSH console (`upgrade start`).

## Trust model — Ed25519 (NOT GPG)

Releases are authenticated with a raw **Ed25519** detached signature verified via
OpenSSL, fail-closed. There is deliberately **no GPG/PGP `KEYS.asc`** — the pinned
public key lives in `KEYS.ed25519` and matches `irchub/hub.h` `HUB_UPDATE_PUBKEY_B64`
(the same key signs both `irchub-releases` and `irchub-releases`).

* `releases.txt`  — the manifest (plain text, exact bytes are what gets signed)
* `releases.sig`  — base64 of the raw 64-byte Ed25519 signature over `releases.txt`
* `KEYS.ed25519`  — base64 of the 32-byte raw Ed25519 **public** key (verification only)

The **private** key never lives here. Robert signs locally (`tools/sign.py`, see
`SIGNING.md`) and commits the resulting `releases.sig` files.

## Release workflow

```
# 1. In the source trees: bump the version where the daemon reads it —
#      ~/irchub/hub.h            #define HUB_VERSION "X.Y"
#      ~/irchub.rs/src/consts.rs HUB_VERSION ... None => "X.Y"   (+ Cargo.toml version)
#    commit and push both to origin main.

# 2. Build every artifact into this repo (both variants, same version):
tools/mkreleases.py                  # everything: c + rs, static + gnu + src
tools/mkreleases.py rs static        # only the named variant(s) / kind(s)
tools/mkreleases.py --min-from 2.0    # this release may only be installed over >= 2.0
#   Mandatory steps (relcommon.MIN_FROM_FLOORS, now 2.5.0: the PBKDF2 600k
#   rewrite of .cnf/.pass) are applied on top: every release after 2.5.0 gets
#   min_from >= v2.5.0 in meta.tsv and the manifests, --min-from or not.

# 3. Regenerate every manifest (per-variant + top level) and meta.tsv:
tools/mkmanifest.py

# 4. Sign them all with the release key (refuses any other key):
tools/sign.py ~/.keys/irchub-release-ed25519.pem
tools/sign.py --verify               # re-check at any time, no key needed

# 5. Commit and push this repo.
git add -A && git commit -m "irchub vX.Y" && git push
```

### Past releases

```
tools/mkreleases.py --version all          # fill every gap of every version in meta.tsv
tools/mkreleases.py --version 2.4.3 static # one version, one kind
tools/mkreleases.py rs --version 2.3.0 --commit 737142c   # no tag: name the commit
```

`--version` builds the release from the source repo's `v<version>` tag (else the
commit recorded in `meta.tsv`'s `commit` column, else `--commit`), checks the tree
there reports that version, and builds **only artifacts that are missing** —
existing ones are left alone. A version that can't be built (no tag, an old tree
without the static target, a failed smoke test) is reported and the rest go on.
Tag every release commit (`git tag -a vX.Y.Z -m vX.Y.Z`) so this keeps working.
Then run `mkmanifest.py` and `sign.py` as usual.

`mkreleases.py` builds the **committed** tree (`git HEAD`) and refuses a tree with
uncommitted changes (`--allow-dirty` exists for throwaway test builds — never
publish those). It refuses to overwrite an existing artifact with different
contents (`--force` only if it was never published): a published artifact's hash
is already in a signed manifest. Both variants must report the same version.

### What gets built

| artifact | built by | runs on |
|---|---|---|
| `…-x86_64-linux-static.tar.gz` (`static`) | C: Alpine container, static musl + Alpine's static OpenSSL + a minimal static libcurl built from the pinned, signed tarball in `tools/third_party/` (`tools/musl.Dockerfile` → `ircbuild-musl:static`, built on first use and rebuilt when the curl pin moves). Rust: this host, `x86_64-unknown-linux-musl` target | any x86_64 Linux — Ubuntu 24.04 / 26.04 LTS (the target servers), older distros, Alpine. Manifest libc = `any` |
| `…-x86_64-linux-gnu.tar.gz` (`gnu`) | this host, dynamic, distro OpenSSL/libcurl | glibc hosts at least as new as the build host |
| `…-src.tar.gz` (`src`) | `git archive` of the committed tree | a host with the build deps in `meta.tsv` |

Updaters take the first matching binary row, and the static row is listed first,
so nodes install the static build unless it is missing. Trade-off: a static
binary carries its own OpenSSL/libcurl, so a security fix in those libraries
means cutting a new release rather than an `apt upgrade`.

libcurl is built from source, not taken from Alpine's `curl-static`: Alpine's
brotli/nghttp2/libpsl/zstd static libraries are LTO-only objects, which made
every static link warn (`lto-wrapper: … dropping all '-Xassembler' and '-Wa'
options`), and the daemons only need HTTPS over OpenSSL (HTTP/1.1, a CA file
picked at runtime, a proxy from the environment).  `tools/musl.Dockerfile`
pins `CURL_VERSION`/`CURL_SHA256` in one place, checks the sha256 again, and
builds libcurl with every option that matters set explicitly (unknown options
fail the build).  The tarball is upstream's, signed by Daniel Stenberg
(`27ED EAF2 2F3A BCEB 50DB 9A12 5CC9 08FD B71E 12C2`); `testnet.sh deps`
checks the pin against curl.se and curl's own CVE list, and `testnet.sh update`
fetches, verifies and pins a newer one in both releases repos' `tools/`.

Every binary is smoke-tested before it is packed: started in an empty directory
it must print its "No config file found" first-run hint — on this host and, when
the image exists, in `ircbuild-rocky8:gcc8`. **Rocky 8 is the old-machine test
environment, not the target platform.**

Every binary also passes a hardening gate before it is packed, with no
override: PIE (static-pie for the static artifacts), full RELRO (`GNU_RELRO` +
`BIND_NOW`), a non-executable stack, and for a glibc C build the stack
protector and FORTIFY.  The Rust builds go through `cargo auditable`, so each
binary carries its crate list (`.dep-v0`) and `cargo audit bin <binary>`
checks a shipped artifact against RustSec.  `meta.tsv`'s `static_libs` also
names the source-built libcurl (`curl=<version>-src`) and the vendored libssh
the hub links (its `LIBSSH_VERSION`).

One-time setup on the build host: Docker (rootless is fine), a Rust toolchain
with `rustup target add x86_64-unknown-linux-musl` and `cargo install --locked
cargo-auditable`, `readelf` (binutils) for the hardening gate, and
`python3-cryptography` for `sign.py`.

## Layout

```
robertclemens/irchub-releases/
├── README.md
├── SIGNING.md
├── KEYS.ed25519
├── releases.txt            # top level: which versions x variants exist
├── releases.sig
├── tools/
│   ├── mkreleases.py       # build artifacts into the tree below
│   ├── mkmanifest.py       # regenerate every releases.txt from what is on disk
│   ├── sign.py             # sign / verify every releases.txt
│   ├── relcommon.py        # shared by the three (source paths, version sources)
│   ├── musl.Dockerfile     # static C build image (pins CURL_VERSION/CURL_SHA256)
│   └── third_party/        # curl-X.Y.Z.tar.xz + .asc (upstream, signed)
└── irchub/
    ├── c/                  # C variant
    │   ├── releases.txt    # generated — do not edit
    │   ├── releases.sig
    │   ├── meta.tsv        # version, date, src_deps, min_from, static_libs (one row per version;
    │   │               #   static_libs = libs the static build linked in, never in the manifest)
    │   ├── sources/        # irchub-c-vX.Y.Z-src.tar.gz
    │   └── binaries/       # irchub-c-vX.Y.Z-x86_64-linux-{static,gnu}.tar.gz
    └── rs/                 # Rust variant (wire/config compatible with C)
        └── (same)
```

Each binary tarball holds `irchub/irchub`; the updater unpacks it with
`--strip-components=1`. The artifact filename must start with `irchub-` — the
daemon refuses any other product's artifact before downloading it.

The `tools/` directory is byte-identical in `ircbot-releases`; the product is
taken from the repo directory name.

## Manifest columns

See the comment header in any `releases.txt`. The first five are the legacy
`version date url sha256 deps` format (still parsed by older daemons);
`kind arch libc min_from` were appended for binary/variant selection and stepped
upgrades and are ignored by older parsers. Column 10, `cpu`, lists the CPU
features an artifact needs (`/proc/cpuinfo` names; `-` = none; `arch:feature`
applies only on that arch), taken from `CPU_NEEDS` in `tools/relcommon.py`: the
Rust builds need graviola's set, the C builds nothing. A daemon that cannot meet
it answers "unable" at PREPARE instead of crashing mid-upgrade. Column 11, `size`, is the bytes the archive and its unpacked contents take on disk, which a node checks against its free space at PREPARE; a row without it gets a fixed allowance. Column 12, `libc_min`, is a gnu build's minimum glibc (`mkmanifest.py` reads the highest `GLIBC_x.y` its binary needs straight from the artifact; `-` on every other row). From 2.5.4 a node tries the build for its own libc first (gnu), then the static build, then source, and installs the first that downloads, verifies and passes its `-selftest` on that host; `libc_min` lets it skip a gnu row on a host whose glibc is known to be older without downloading it. Column 13, `needs`, lists the libraries a gnu build loads and the highest symbol version it needs from each, per version-name prefix (`libssl.so.3@OPENSSL_3.0.0,libc.so.6@GLIBC_2.34`; `mkmanifest.py` reads `DT_NEEDED` and the version references from the binary; `-` on static and source rows, or past 511 bytes); a 2.5.4+ node skips the row, again before any download, when one of those libraries is missing or does not define one of the versions. A static row (`libc any`) is taken by Linux hosts only. `mkmanifest.py` keeps rows whose URL
points outside this repo (e.g. a GitHub tag archive) and drops placeholder rows
without a real SHA-256. Any `releases.sig` whose manifest changed is deleted, so
an unsigned manifest is never left beside a stale signature.
