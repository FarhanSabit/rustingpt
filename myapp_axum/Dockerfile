FROM rust:1.72 as builder
WORKDIR /usr/src/myapp
COPY . .
RUN cargo build --release

FROM debian:bookworm-slim
COPY --from=builder /usr/src/myapp/target/release/myapp_axum /usr/local/bin/myapp_axum
COPY keys /app/keys
ENV RUST_LOG=info
CMD ["/usr/local/bin/myapp_axum"]
