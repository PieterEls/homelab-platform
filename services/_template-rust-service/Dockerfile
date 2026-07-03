# Multi-stage build: compile with the full Rust toolchain, ship only the
# binary in a minimal, non-root runtime image.
FROM rust:1.92-slim AS builder
WORKDIR /app
RUN apt-get update && apt-get install -y --no-install-recommends \
    pkg-config build-essential \
    && rm -rf /var/lib/apt/lists/*
COPY Cargo.toml Cargo.lock* ./
COPY src ./src
RUN cargo build --release

FROM debian:bookworm-slim
RUN apt-get update && apt-get install -y --no-install-recommends \
    curl ca-certificates jq \
    && rm -rf /var/lib/apt/lists/* \
    && useradd --system --uid 10001 --no-create-home --shell /usr/sbin/nologin app \
    && mkdir -p /data && chown app:app /data
WORKDIR /app
COPY --from=builder /app/target/release/service-template /app/service-template
COPY vault-bootstrap.sh /app/vault-bootstrap.sh
RUN chmod +x /app/vault-bootstrap.sh
USER app
ENV DATABASE_PATH=/data/app.db
EXPOSE 8080
ENTRYPOINT ["/app/vault-bootstrap.sh"]
