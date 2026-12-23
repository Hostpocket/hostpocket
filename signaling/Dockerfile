# Build stage
FROM rust:1.94-slim AS build
WORKDIR /src
COPY Cargo.toml Cargo.lock ./
COPY core ./core
COPY signaling ./signaling
# Workspace member: cargo needs it present even though it isn't built.
COPY loopback-test ./loopback-test
RUN cargo build --release -p tether-signaling

# Runtime stage
FROM debian:bookworm-slim
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates && rm -rf /var/lib/apt/lists/*
COPY --from=build /src/target/release/tether-signaling /usr/local/bin/tether-signaling
ENV PORT=8787
EXPOSE 8787
CMD ["tether-signaling"]
