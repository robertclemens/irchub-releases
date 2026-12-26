# Build image for the static (musl) release binaries — used by tools/mkreleases.py,
# which builds it on first use as ircbuild-musl:static (build context: tools/).
# Static OpenSSL from Alpine; libcurl built here from a pinned, signed source
# tarball (third_party/), so the C daemons carry no shared-library needs.
#
# Why libcurl from source and not Alpine's curl-static:
#  * Alpine ships brotli/nghttp2/libpsl/zstd static libs as LTO-only objects,
#    so every static link went through gcc's lto-wrapper and warned "Extra
#    option to '-Xassembler': --noexecstack, dropping all '-Xassembler' and
#    '-Wa' options".  A plain libcurl.a with none of those deps links clean.
#  * Minimal surface: the daemons only fetch HTTPS (HTTP/1.1 forced, CA file
#    picked at runtime, proxy from the environment), so everything else —
#    other protocols, HTTP/2/3, compression, IDN, PSL, cookies, auth schemes
#    other than Basic (proxy credentials) — is compiled out.
#  * Patch tracking is ours now: `testnet.sh deps` checks the pin below
#    against curl.se (newest release + curl's own vuln.json), and
#    `testnet.sh update` fetches the newest tarball, verifies its signature,
#    bumps the pin and rebuilds the image.  OpenSSL and musl stay Alpine's
#    and are still checked against the Alpine secdb.
FROM alpine:latest

# The ONE place the libcurl version is pinned (testnet.sh update rewrites
# these two lines).  third_party/curl-<version>.tar.xz(.asc) is the upstream
# release, signed by Daniel Stenberg (27ED EAF2 2F3A BCEB 50DB 9A12 5CC9 08FD
# B71E 12C2); the sha256 is checked again here before anything is unpacked.
ARG CURL_VERSION=8.24.0
ARG CURL_SHA256=fc2186817a3966cc99567da5d7284bcd5ed0538d654a634f666ebeeeebe4b174

# cmake + perl: irchub's pinned libssh; xz: the tarballs.
RUN apk add --no-cache build-base bash pkgconf linux-headers cmake xz perl \
      openssl-dev openssl-libs-static

# Every option that matters is pinned, the default-on ones and the default-off
# ones alike, so a later curl that flips a default never builds a feature in.
# --enable-option-checking=fatal: an option this curl does not know (renamed
# or dropped upstream) stops the build instead of being silently ignored.
# Kept on: HTTP (HTTPS via OpenSSL), proxies (CONNECT, https_proxy from the
# environment) with Basic auth for proxy credentials, IPv6, the threaded
# resolver (timeouts cover DNS), verbose error strings (curl_easy_strerror).
COPY third_party/curl-${CURL_VERSION}.tar.xz /src/
RUN set -e; cd /src \
 && echo "${CURL_SHA256}  curl-${CURL_VERSION}.tar.xz" | sha256sum -c - \
 && tar -xoJf curl-${CURL_VERSION}.tar.xz && cd curl-${CURL_VERSION} \
 && ./configure --enable-option-checking=fatal \
      --prefix=/usr/local --disable-shared --enable-static --with-pic \
      CFLAGS="-O2 -ffunction-sections -fdata-sections" \
      --disable-debug --enable-optimize --disable-warnings --disable-werror \
      --disable-init-mem-debug --disable-docs --disable-manual --disable-libcurl-option \
      --with-openssl --without-gnutls --without-mbedtls --without-wolfssl --without-rustls \
      --enable-openssl-auto-load-config \
      --with-ca-bundle=/etc/ssl/certs/ca-certificates.crt --without-ca-path \
      --without-ca-fallback --without-ca-embed --disable-ca-native \
      --disable-ca-search --disable-ca-search-safe \
      --enable-http --enable-proxy --enable-ipv6 --enable-verbose \
      --enable-threaded-resolver --disable-ares --enable-socketpair \
      --disable-ftp --disable-file --disable-ipfs --disable-ldap --disable-ldaps \
      --disable-rtsp --disable-dict --disable-telnet --disable-tftp --disable-pop3 \
      --disable-imap --disable-smtp --disable-gopher --disable-mqtt --disable-websockets \
      --without-zlib --without-brotli --without-zstd \
      --without-nghttp2 --without-nghttp3 --without-ngtcp2 --without-quiche \
      --disable-proxy-http3 --without-libuv \
      --without-libpsl --without-libidn2 --without-libssh --without-libssh2 \
      --without-libgsasl --without-gssapi --disable-gssapi-apple \
      --enable-http-auth --enable-basic-auth --disable-bearer-auth --disable-digest-auth \
      --disable-kerberos-auth --disable-negotiate-auth --disable-aws --disable-httpsig \
      --disable-sha512-256 \
      --disable-cookies --disable-mime --disable-form-api --disable-netrc \
      --disable-alt-svc --disable-hsts --disable-doh --disable-httpsrr --disable-ech \
      --disable-ssls-export --disable-unix-sockets --disable-bindlocal \
      --disable-dateparse --disable-dnsshuffle --disable-get-easy-options \
      --disable-headers-api --disable-progress-meter \
 && make -j"$(nproc)" -C lib && make -C lib install && make -C include install \
 && install -D -m 644 libcurl.pc /usr/local/lib/pkgconfig/libcurl.pc \
 && mkdir -p /usr/local/share && echo "${CURL_VERSION}" > /usr/local/share/irc-curl-version \
 && cd / && rm -rf /src
