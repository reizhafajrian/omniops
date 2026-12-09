# OmniOps container image.
#
# The `omni` binary embeds the React UI (rust-embed), so the frontend is built
# first and copied into the Rust build stage. The runtime image ships the Docker
# CLI + compose plugin; the host daemon is reached via a mounted
# /var/run/docker.sock (see docker-compose.yml).

# ── 1. Frontend ────────────────────────────────────────────────────────────────
FROM node:20-bookworm-slim AS frontend
WORKDIR /src/frontend
COPY frontend/package.json frontend/package-lock.json ./
RUN npm ci
COPY frontend/ ./
RUN npm run build

# ── 2. Backend ─────────────────────────────────────────────────────────────────
FROM rust:1-bookworm AS backend
RUN apt-get update \
    && apt-get install -y --no-install-recommends pkg-config libssl-dev \
    && rm -rf /var/lib/apt/lists/*
WORKDIR /src
COPY backend/ backend/
COPY --from=frontend /src/frontend/dist frontend/dist
# sqlx query! macros are checked against the committed .sqlx cache, not a live DB.
ENV SQLX_OFFLINE=true
RUN cd backend && cargo build --release --bin omni

# ── 3. Runtime ─────────────────────────────────────────────────────────────────
FROM debian:bookworm-slim
RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates curl gnupg libssl3 \
    && install -m 0755 -d /etc/apt/keyrings \
    && curl -fsSL https://download.docker.com/linux/debian/gpg -o /etc/apt/keyrings/docker.asc \
    && echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/debian bookworm stable" \
        > /etc/apt/sources.list.d/docker.list \
    && apt-get update \
    && apt-get install -y --no-install-recommends docker-ce-cli docker-compose-plugin \
    && rm -rf /var/lib/apt/lists/*

COPY --from=backend /src/backend/target/release/omni /usr/local/bin/omni

# OmniOps resolves `workspaces/` and the SQLite file relative to its working
# directory. Mount this directory at the SAME path on the host so relative bind
# mounts in deployed compose files (e.g. ./data:/data) resolve correctly on the
# host daemon.
WORKDIR /opt/omniops
ENV DATABASE_URL=sqlite:/opt/omniops/omniops.db \
    BIND_ADDRESS=0.0.0.0:8080 \
    RUST_LOG=info

EXPOSE 8080
CMD ["omni", "serve"]
