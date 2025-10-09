# myapp_axum (Dev Demo)

This is a dev-ready Axum-based API with:
- JWT RS256 support
- Postgres + Redis
- TOTP endpoints
- Sliding-window rate limiter
- OpenAPI (utoipa + Swagger UI)

## Quickstart
1. Copy .env.example -> .env
2. Start DB & Redis:
   docker compose -f docker/docker-compose.dev.yml up -d
3. Run migrations:
   cargo install sqlx-cli --no-default-features --features postgres || true
   sqlx migrate run
4. Run:
   cargo run
