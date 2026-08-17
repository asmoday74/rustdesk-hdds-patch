# Сборка официального rustdesk-server + патч KeyExchange.
# Контекст сборки (-t ... .) должен содержать ИСХОДНИКИ rustdesk-server
# с уже накатанным патчем hbbs-keyexchange.patch (см. README.md).
#
# Итог: статические hbbs/hbbr (musl), drop-in замена rustdesk/rustdesk-server.

# ---- этап сборки ----
# Нужен Rust >= 1.85: часть зависимостей в Cargo.lock требует edition2024.
FROM rust:alpine AS builder
# build-base — для libsodium (sodiumoxide); openssl-dev+pkgconfig — для openssl-sys
# (тянется при --all-features, как в официальном CI); openssl-libs-static —
# статические libssl.a/libcrypto.a для статической musl-линковки.
# git — для CARGO_NET_GIT_FETCH_WITH_CLI.
RUN apk add --no-cache build-base openssl-dev openssl-libs-static pkgconfig git
# libgit2 у cargo даёт SSL-обрывы на нестабильном канале -> тянуть git через CLI
ENV CARGO_NET_GIT_FETCH_WITH_CLI=true
WORKDIR /src
COPY . /src
# На alpine host-таргет уже x86_64-unknown-linux-musl -> статическая линковка.
# --all-features как в официальном CI.
RUN cargo build --release --all-features

# ---- итоговый образ ----
FROM scratch
ENV PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
COPY --from=builder /src/target/release/hbbs /usr/bin/hbbs
COPY --from=builder /src/target/release/hbbr /usr/bin/hbbr
WORKDIR /root
