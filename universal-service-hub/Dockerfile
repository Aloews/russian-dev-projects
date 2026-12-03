FROM rust:1.88-bookworm AS builder
RUN apt-get update && apt-get install -y --no-install-recommends cmake perl && rm -rf /var/lib/apt/lists/*
WORKDIR /build
ENV CARGO_NET_RETRY=2 CARGO_HTTP_TIMEOUT=60 CARGO_PROFILE_RELEASE_OPT_LEVEL=1
COPY Cargo.toml ./
COPY src ./src
COPY rust-migrations ./rust-migrations
RUN cargo build --release

FROM debian:bookworm-slim AS runtime
WORKDIR /app
COPY --from=builder /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/ca-certificates.crt
COPY --from=builder /build/target/release/universal-service-hub /app/universal-service-hub
USER 65532:65532
ENV PORT=8000
HEALTHCHECK --interval=10s --timeout=5s --start-period=20s --retries=12 CMD ["/app/universal-service-hub", "--healthcheck"]
EXPOSE 8000
ENTRYPOINT ["/app/universal-service-hub"]
