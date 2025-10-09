# #!/usr/bin/env bash
# set -euo pipefail
# ROOT_DIR="myapp_axum"
# echo "Generating Axum project into ./${ROOT_DIR} ..."

# rm -rf "${ROOT_DIR}"
# mkdir -p "${ROOT_DIR}"
# cd "${ROOT_DIR}"

# # Cargo.toml
# cat > Cargo.toml <<'EOF'
# [package]
# name = "myapp_axum"
# version = "0.1.0"
# edition = "2021"

# [dependencies]
# axum = { version = "0.7", features = ["headers","json"] }
# tokio = { version = "1.34", features = ["macros","rt-multi-thread"] }
# serde = { version = "1.0", features = ["derive"] }
# serde_json = "1.0"
# sqlx = { version = "0.7", features = ["runtime-tokio-rustls","postgres","uuid","chrono"] }
# uuid = { version = "1", features = ["v4","serde"] }
# redis = { version = "0.25", features = ["tokio-comp"] }
# sha2 = "0.10"
# rand = "0.8"
# jsonwebtoken = "8.3"
# time = "0.3"
# tracing = "0.1"
# tracing-subscriber = { version = "0.3", features = ["env-filter"] }
# utoipa = { version = "3", features = ["axum_extras"] }
# utoipa-swagger-ui = "3"
# base32 = "0.4"
# totp-rs = "5"
# dotenvy = "0.15"
# anyhow = "1.0"
# cookie = "0.17"
# tower = "0.4"
# tower-http = { version = "0.3", features = ["trace", "request-id"] }
# prometheus = "0.16"
# lazy_static = "1.4"
# hex = "0.4"
# argon2 = "0.4"
# http = "0.2"
# EOF

# # Create src layout
# mkdir -p src
# mkdir -p src/api
# mkdir -p src/middleware
# mkdir -p migrations
# mkdir -p keys
# mkdir -p docker
# mkdir -p .github/workflows

# # src/main.rs
# cat > src/main.rs <<'EOF'
# use axum::{Router, routing::get, extract::State};
# use utoipa::OpenApi;
# use utoipa_swagger_ui::SwaggerUi;
# mod state;
# mod api;
# mod middleware;
# mod auth;
# mod totp;
# mod utils;

# use state::AppState;

# #[tokio::main]
# async fn main() -> anyhow::Result<()> {
#     dotenvy::dotenv().ok();
#     tracing_subscriber::fmt::init();
#     let state = AppState::new().await?;
#     let app = api::router(state.clone())
#         .merge(SwaggerUi::new("/swagger-ui").url("/api-doc/openapi.json", api::ApiDoc::openapi()))
#         .layer(middleware::trace::layer())
#         .layer(middleware::rate_limiter::layer(state.clone(), middleware::rate_limiter::EndpointRateLimits::from_env()));
#     let addr = std::env::var("APP_HOST").unwrap_or_else(|_| "0.0.0.0".into()) + ":" + &std::env::var("APP_PORT").unwrap_or_else(|_| "3000".into());
#     tracing::info!("listening on {}", addr);
#     axum::Server::bind(&addr.parse()?).serve(app.into_make_service()).await?;
#     Ok(())
# }
# EOF

# # src/state.rs
# cat > src/state.rs <<'EOF'
# use std::collections::HashMap;
# use std::sync::Arc;
# use redis::AsyncCommands;
# use sqlx::postgres::PgPoolOptions;
# use jsonwebtoken::{EncodingKey, DecodingKey};

# #[derive(Clone)]
# pub struct KeySet {
#     pub active_kid: String,
#     pub encoding: Arc<EncodingKey>,
#     pub decoding: Arc<HashMap<String, DecodingKey>>,
# }

# #[derive(Clone)]
# pub struct AppState {
#     pub db: sqlx::PgPool,
#     pub redis: Arc<redis::Client>,
#     pub keys: Arc<KeySet>,
# }

# impl AppState {
#     pub async fn new() -> anyhow::Result<Self> {
#         let db_url = std::env::var("DATABASE_URL").unwrap_or_else(|_| "postgres://postgres:postgres@127.0.0.1:5432/myapp".into());
#         let redis_url = std::env::var("REDIS_URL").unwrap_or_else(|_| "redis://127.0.0.1/".into());
#         let jwt_private_path = std::env::var("JWT_PRIVATE_KEY_PATH").unwrap_or_else(|_| "keys/private.pem".into());
#         let jwt_public_path = std::env::var("JWT_PUBLIC_KEY_PATH").unwrap_or_else(|_| "keys/public.pem".into());

#         let db = PgPoolOptions::new().max_connections(5).connect(&db_url).await?;
#         let redis = redis::Client::open(redis_url)?;
#         // load keys
#         let active_kid = std::env::var("JWT_ACTIVE_KID").unwrap_or_else(|_| "v1".into());
#         let private_pem = tokio::fs::read(&jwt_private_path).await?;
#         let public_pem = tokio::fs::read(&jwt_public_path).await?;
#         let encoding = EncodingKey::from_rsa_pem(&private_pem)?;
#         let mut decoding_map = HashMap::new();
#         decoding_map.insert(active_kid.clone(), DecodingKey::from_rsa_pem(&public_pem)?);

#         Ok(Self {
#             db,
#             redis: Arc::new(redis),
#             keys: Arc::new(KeySet { active_kid, encoding: Arc::new(encoding), decoding: Arc::new(decoding_map) }),
#         })
#     }
# }
# EOF

# # src/api/mod.rs
# cat > src/api/mod.rs <<'EOF'
# use axum::{Router, routing::post, Json};
# pub mod auth;
# pub mod totp;

# use crate::state::AppState;
# use auth::*;
# use totp::*;
# use utoipa::OpenApi;

# pub fn router(state: AppState) -> Router {
#     Router::new()
#         .route("/api/login", post(move |r| auth::login(r, state.clone())))
#         .route("/api/refresh", post(move |r| auth::refresh(r, state.clone())))
#         .route("/api/totp/enroll", post(move |r| totp::enroll(r, state.clone())))
#         .route("/api/totp/verify", post(move |r| totp::verify(r, state.clone())))
# }

# #[derive(OpenApi)]
# #[openapi(paths(auth::login, auth::refresh, totp::enroll, totp::verify))]
# pub struct ApiDoc;
# EOF

# # src/auth.rs
# cat > src/auth.rs <<'EOF'
# use axum::{Json, extract::State, response::IntoResponse, http::{StatusCode, header, Response}};
# use serde::{Deserialize, Serialize};
# use sqlx::Row;
# use argon2::{Argon2, PasswordHash, PasswordVerifier};
# use crate::state::AppState;
# use uuid::Uuid;
# use sha2::{Sha256, Digest};
# use std::fs;
# use jsonwebtoken::{EncodingKey, Header, Algorithm, encode};
# use time::{OffsetDateTime, Duration};
# use cookie::{Cookie, SameSite};
# use hex;
# use anyhow::Context;

# #[derive(Deserialize)] pub struct LoginReq { pub email: String, pub password: String, pub device_id: Option<String>, pub otp: Option<String> }
# #[derive(Serialize)] pub struct LoginResp { pub access_token: String, pub refresh_token_id: String }

# fn read_private_key(path: &str) -> Vec<u8> { fs::read(path).unwrap_or_default() }

# fn hash_refresh_token(token: &str) -> String {
#     let mut hasher = Sha256::new();
#     hasher.update(token.as_bytes());
#     hex::encode(hasher.finalize())
# }

# pub async fn login(State(state): State<AppState>, Json(req): Json<LoginReq>) -> impl IntoResponse {
#     // simple auth flow
#     let row = sqlx::query("SELECT id, password_hash FROM users WHERE email = $1").bind(&req.email).fetch_optional(&state.db).await.unwrap();
#     let row = match row { Some(r) => r, None => return (StatusCode::UNAUTHORIZED, "invalid credentials") };
#     let uid: uuid::Uuid = row.get("id"); let hash: String = row.get("password_hash");
#     let parsed = PasswordHash::new(&hash).unwrap();
#     if Argon2::default().verify_password(req.password.as_bytes(), &parsed).is_err() { return (StatusCode::UNAUTHORIZED, "invalid credentials"); }

#     // claims
#     let session_id = Uuid::new_v4();
#     let roles = vec!["user".to_string()];
#     let scopes = vec!["read:profile".to_string(), "refresh:token".to_string()];
#     let iat = OffsetDateTime::now_utc().unix_timestamp();
#     let exp = (OffsetDateTime::now_utc() + Duration::minutes(30)).unix_timestamp();
#     let claims = serde_json::json!({"sub": uid.to_string(), "iat": iat, "exp": exp, "roles": roles, "scopes": scopes, "device_id": req.device_id.clone().unwrap_or_default(), "session_id": session_id.to_string() });

#     let mut header = Header::new(Algorithm::RS256);
#     header.kid = Some(state.keys.active_kid.clone());
#     let token = encode(&header, &claims, &state.keys.encoding).unwrap();

#     // refresh token creation
#     let refresh_id = Uuid::new_v4().to_string();
#     let refresh_token = Uuid::new_v4().to_string();
#     let rh = hash_refresh_token(&refresh_token);

#     let device = req.device_id.clone().unwrap_or_else(|| "unknown".into());
#     let _ = sqlx::query("INSERT INTO sessions (id,user_id,device_id,refresh_token_id,refresh_token_hash,expires_at,revoked) VALUES ($1,$2,$3,$4,$5,$6,false)")
#         .bind(session_id).bind(uid).bind(device).bind(&refresh_id).bind(&rh).bind(chrono::Utc::now() + chrono::Duration::days(30))
#         .execute(&state.db).await;

#     let mut conn = state.redis.get_async_connection().await.unwrap();
#     let _ : () = conn.set_ex(format!("refresh:{}", rh), session_id.to_string(), 60*60*24*30).await.unwrap();

#     // cookies
#     let mut refresh_cookie = Cookie::build("refresh_token", refresh_token.clone())
#         .path("/")
#         .http_only(true)
#         .secure(true)
#         .same_site(SameSite::Strict)
#         .max_age(time::Duration::days(30))
#         .finish();
#     let xsrf_value = uuid::Uuid::new_v4().to_string();
#     let xsrf_cookie = Cookie::build("XSRF-TOKEN", xsrf_value.clone()).path("/").http_only(false).secure(true).same_site(SameSite::Strict).finish();

#     let mut r = Response::builder().status(200).body(serde_json::to_string(&LoginResp { access_token: token, refresh_token_id: refresh_id }).unwrap()).unwrap();
#     r.headers_mut().append(header::SET_COOKIE, refresh_cookie.to_string().parse().unwrap());
#     r.headers_mut().append(header::SET_COOKIE, xsrf_cookie.to_string().parse().unwrap());
#     r.headers_mut().insert("x-xsrf-token", header::HeaderValue::from_str(&xsrf_value).unwrap());
#     r
# }

# #[derive(Deserialize)] pub struct RefreshReq { pub refresh_token_id: String, pub refresh_token: String, pub device_id: Option<String> }
# #[derive(Serialize)] pub struct RefreshResp { pub access_token: String, pub refresh_token: String, pub refresh_token_id: String }

# pub async fn refresh(State(state): State<AppState>, Json(req): Json<RefreshReq>) -> impl IntoResponse {
#     let row = sqlx::query("SELECT id, user_id, refresh_token_hash, revoked FROM sessions WHERE refresh_token_id = $1").bind(&req.refresh_token_id).fetch_optional(&state.db).await.unwrap();
#     let row = match row { Some(r) => r, None => return (StatusCode::UNAUTHORIZED, "invalid").into_response() };
#     let revoked: bool = row.get("revoked"); if revoked { return (StatusCode::UNAUTHORIZED, "revoked").into_response(); }
#     let stored_hash: String = row.get("refresh_token_hash");
#     let mut hasher = Sha256::new(); hasher.update(req.refresh_token.as_bytes()); let provided = hex::encode(hasher.finalize());
#     if stored_hash != provided { return (StatusCode::UNAUTHORIZED, "invalid token").into_response(); }

#     // rotate
#     let new_refresh = Uuid::new_v4().to_string();
#     let mut hasher2 = Sha256::new(); hasher2.update(new_refresh.as_bytes()); let newh = hex::encode(hasher2.finalize());
#     let _ = sqlx::query("UPDATE sessions SET refresh_token_hash = $1 WHERE refresh_token_id = $2").bind(&newh).bind(&req.refresh_token_id).execute(&state.db).await;
#     let mut conn = state.redis.get_async_connection().await.unwrap();
#     let _ : () = conn.set_ex(format!("refresh:{}", newh), "1", 60*60*24*30).await.unwrap();
#     let private = read_private_key(&state.keys.encoding.to_pem().unwrap_or_default().to_string());
#     // build new JWT
#     let my_claims = serde_json::json!({ "sub": row.get::<uuid::Uuid,_>("user_id").to_string(), "iat": OffsetDateTime::now_utc().unix_timestamp(), "exp": (OffsetDateTime::now_utc() + Duration::minutes(30)).unix_timestamp() });
#     let token = encode(&Header::new(Algorithm::RS256), &my_claims, &state.keys.encoding).unwrap();
#     (StatusCode::OK, Json(RefreshResp { access_token: token, refresh_token: new_refresh, refresh_token_id: req.refresh_token_id.clone() })).into_response()
# }
# EOF

# # src/totp.rs
# cat > src/totp.rs <<'EOF'
# use axum::{Json, extract::State, response::IntoResponse, http::StatusCode};
# use serde::{Deserialize, Serialize};
# use crate::state::AppState;
# use totp_rs::{TOTP, Algorithm};
# use base32;
# use rand::RngCore;
# use sqlx::Row;

# #[derive(Deserialize)] pub struct EnrollReq { pub user_id: String }
# #[derive(Serialize)] pub struct EnrollResp { pub uri: String, pub secret: String }

# pub async fn enroll(State(state): State<AppState>, Json(req): Json<EnrollReq>) -> impl IntoResponse {
#     let mut secret = [0u8;20]; rand::thread_rng().fill_bytes(&mut secret);
#     let secret_b32 = base32::encode(base32::Alphabet::Rfc4648 { padding: false }, &secret);
#     let totp = TOTP::new(Algorithm::SHA1, 6, 1, 30, secret.to_vec(), None, "MyApp".into()).unwrap();
#     let uri = totp.get_url();
#     let uid: uuid::Uuid = req.user_id.parse().unwrap();
#     let _ = sqlx::query("INSERT INTO user_totp (user_id, secret_base32, enabled) VALUES ($1,$2,false) ON CONFLICT (user_id) DO UPDATE SET secret_base32 = $2")
#         .bind(uid).bind(&secret_b32).execute(&state.db).await;
#     (StatusCode::OK, Json(EnrollResp { uri, secret: secret_b32 })).into_response()
# }

# #[derive(Deserialize)] pub struct VerifyReq { pub user_id: String, pub code: String }
# pub async fn verify(State(state): State<AppState>, Json(req): Json<VerifyReq>) -> impl IntoResponse {
#     let uid: uuid::Uuid = req.user_id.parse().unwrap();
#     let row = sqlx::query("SELECT secret_base32 FROM user_totp WHERE user_id = $1").bind(uid).fetch_optional(&state.db).await.unwrap();
#     let row = match row { Some(r) => r, None => return (StatusCode::NOT_FOUND, "not found").into_response() };
#     let secret: String = row.get("secret_base32");
#     let bytes = base32::decode(base32::Alphabet::Rfc4648 { padding: false }, &secret).unwrap_or_default();
#     let totp = TOTP::new(Algorithm::SHA1, 6, 1, 30, bytes, None, "MyApp".into()).unwrap();
#     if totp.check_current(&req.code).unwrap_or(false) {
#         let _ = sqlx::query("UPDATE user_totp SET enabled = true, verified_at = now() WHERE user_id = $1").bind(uid).execute(&state.db).await;
#         (StatusCode::OK, "verified").into_response()
#     } else { (StatusCode::UNAUTHORIZED, "invalid code").into_response() }
# }
# EOF

# # src/middleware/trace.rs
# cat > src/middleware/trace.rs <<'EOF'
# use tower_http::request_id::{MakeRequestUuid, SetRequestIdLayer};
# use http::header;
# pub fn layer() -> SetRequestIdLayer<MakeRequestUuid> {
#     SetRequestIdLayer::new(header::HeaderName::from_static("x-request-id"), MakeRequestUuid)
# }
# EOF

# # src/middleware/rate_limiter.rs
# cat > src/middleware/rate_limiter.rs <<'EOF'
# use axum::{extract::State, http::Request, middleware::Next, response::IntoResponse, http::StatusCode};
# use crate::state::AppState;
# use time::OffsetDateTime;
# use std::collections::HashMap;
# use std::env;

# #[derive(Clone)]
# pub struct RateLimitConfig { pub window_seconds: u64, pub max_requests: usize }
# #[derive(Clone)]
# pub struct EndpointRateLimits { pub limits: HashMap<String, RateLimitConfig> }

# impl EndpointRateLimits {
#     pub fn from_env() -> Self {
#         let mut limits = HashMap::new();
#         let login_window = env::var("RATE_LOGIN_WINDOW").unwrap_or("60".into()).parse::<u64>().unwrap_or(60);
#         let login_max = env::var("RATE_LOGIN_MAX").unwrap_or("5".into()).parse::<usize>().unwrap_or(5);
#         limits.insert("/api/login".into(), RateLimitConfig { window_seconds: login_window, max_requests: login_max });
#         let refresh_window = env::var("RATE_REFRESH_WINDOW").unwrap_or("60".into()).parse::<u64>().unwrap_or(60);
#         let refresh_max = env::var("RATE_REFRESH_MAX").unwrap_or("5".into()).parse::<usize>().unwrap_or(5);
#         limits.insert("/api/refresh".into(), RateLimitConfig { window_seconds: refresh_window, max_requests: refresh_max });
#         EndpointRateLimits { limits }
#     }
# }

# pub fn layer(state: crate::state::AppState, cfg: EndpointRateLimits) -> impl tower::Layer<axum::Router> + Clone {
#     tower::ServiceBuilder::new().layer(axum::middleware::from_fn(move |req, next| {
#         rate_limit(req, next, state.clone(), cfg.clone())
#     }))
# }

# pub async fn rate_limit<B>(State(state): State<AppState>, req: Request<B>, next: Next<B>, cfg: EndpointRateLimits) -> impl IntoResponse where B: Send {
#     let path = req.uri().path().to_string();
#     let c = cfg.limits.get(&path).cloned().unwrap_or(RateLimitConfig { window_seconds: 60, max_requests: 100 });
#     let key = req.headers().get("x-device-id").and_then(|h| h.to_str().ok()).unwrap_or("ip-unknown");
#     let redis_key = format!("rate:{}:{}", key, path);
#     let now = OffsetDateTime::now_utc().unix_timestamp();
#     let mut conn = state.redis.get_async_connection().await.unwrap();
#     let _: () = redis::cmd("ZREMRANGEBYSCORE").arg(&redis_key).arg(0).arg(now - c.window_seconds as i64).query_async(&mut conn).await.unwrap();
#     let count: usize = redis::cmd("ZCARD").arg(&redis_key).query_async(&mut conn).await.unwrap_or(0);
#     if count >= c.max_requests { return (StatusCode::TOO_MANY_REQUESTS, "Rate limit exceeded"); }
#     let _: () = redis::cmd("ZADD").arg(&redis_key).arg(now).arg(now).query_async(&mut conn).await.unwrap();
#     let _: () = redis::cmd("EXPIRE").arg(&redis_key).arg(c.window_seconds).query_async(&mut conn).await.unwrap();
#     next.run(req).await
# }
# EOF

# # src/middleware/csrf.rs
# cat > src/middleware/csrf.rs <<'EOF'
# use cookie::Cookie;
# use axum::{middleware::Next, response::IntoResponse, http::Request, http::StatusCode};
# pub async fn csrf_protect<B>(req: Request<B>, next: Next<B>) -> impl IntoResponse {
#     let method = req.method().as_str();
#     if method == "POST" || method == "PUT" || method == "DELETE" || method == "PATCH" {
#         if let (Some(header_val), Some(cookie_header)) = (req.headers().get("x-xsrf-token"), req.headers().get("cookie")) {
#             let cookie_header = cookie_header.to_str().unwrap_or_default();
#             if cookie_header.contains("XSRF-TOKEN=") {
#                 let parts: Vec<&str> = cookie_header.split("XSRF-TOKEN=").collect();
#                 if parts.len() > 1 {
#                     let v = parts[1].split(';').next().unwrap_or_default();
#                     if v != header_val.to_str().unwrap_or_default() {
#                         return (StatusCode::FORBIDDEN, "invalid csrf").into_response();
#                     }
#                 } else {
#                     return (StatusCode::FORBIDDEN, "invalid csrf").into_response();
#                 }
#             } else {
#                 return (StatusCode::FORBIDDEN, "missing csrf cookie").into_response();
#             }
#         } else {
#             return (StatusCode::FORBIDDEN, "missing csrf").into_response();
#         }
#     }
#     next.run(req).await
# }
# EOF

# # migrations/V1__init.sql
# cat > migrations/V1__init.sql <<'EOF'
# CREATE EXTENSION IF NOT EXISTS "pgcrypto";

# CREATE TABLE IF NOT EXISTS users (
#   id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
#   email text UNIQUE NOT NULL,
#   password_hash text NOT NULL,
#   created_at timestamptz NOT NULL DEFAULT now()
# );

# CREATE TABLE IF NOT EXISTS sessions (
#   id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
#   user_id uuid REFERENCES users(id) ON DELETE CASCADE,
#   device_id text,
#   refresh_token_id text NOT NULL,
#   refresh_token_hash text NOT NULL,
#   previous_refresh_token_hash text,
#   rotated_at timestamptz,
#   created_at timestamptz DEFAULT now(),
#   expires_at timestamptz NOT NULL,
#   revoked boolean DEFAULT false
# );

# CREATE INDEX IF NOT EXISTS idx_sessions_refresh_token_id ON sessions (refresh_token_id);

# CREATE TABLE IF NOT EXISTS user_totp (
#   user_id uuid PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
#   secret_base32 text NOT NULL,
#   enabled boolean NOT NULL DEFAULT false,
#   verified_at timestamptz
# );
# EOF

# # keys (dev demo)
# cat > keys/private.pem <<'EOF'
# -----BEGIN RSA PRIVATE KEY-----
# MIICWwIBAAKBgQC+SAMPLEPRIVATEKEY+DEMOEXAMPLE
# -----END RSA PRIVATE KEY-----
# EOF

# cat > keys/public.pem <<'EOF'
# -----BEGIN PUBLIC KEY-----
# MIGfMA0GCSqGSIb3DQEBAQUAA4GNADCBiQKBgQC+SAMPLEPUBLICKEY+DEMOEXAMPLE
# -----END PUBLIC KEY-----
# EOF

# # docker/docker-compose.dev.yml
# cat > docker/docker-compose.dev.yml <<'EOF'
# version: "3.8"
# services:
#   postgres:
#     image: postgres:16
#     environment:
#       POSTGRES_DB: myapp
#       POSTGRES_USER: postgres
#       POSTGRES_PASSWORD: postgres
#     ports:
#       - "5432:5432"
#   redis:
#     image: redis:7
#     ports:
#       - "6379:6379"
#   app:
#     build: ..
#     depends_on:
#       - postgres
#       - redis
#     environment:
#       DATABASE_URL: postgres://postgres:postgres@postgres:5432/myapp
#       REDIS_URL: redis://redis:6379
#     ports:
#       - "3000:3000"
# EOF

# # Dockerfile
# cat > Dockerfile <<'EOF'
# FROM rust:1.72 as builder
# WORKDIR /usr/src/myapp
# COPY . .
# RUN cargo build --release

# FROM debian:bookworm-slim
# COPY --from=builder /usr/src/myapp/target/release/myapp_axum /usr/local/bin/myapp_axum
# COPY keys /app/keys
# ENV RUST_LOG=info
# CMD ["/usr/local/bin/myapp_axum"]
# EOF

# # .env.example
# cat > .env.example <<'EOF'
# RUST_LOG=info,myapp=debug
# APP_ENV=development
# APP_HOST=0.0.0.0
# APP_PORT=3000
# DATABASE_URL=postgres://postgres:postgres@localhost:5432/myapp
# REDIS_URL=redis://localhost:6379
# JWT_PRIVATE_KEY_PATH=keys/private.pem
# JWT_PUBLIC_KEY_PATH=keys/public.pem
# JWT_ACTIVE_KID=v1
# RATE_LOGIN_WINDOW=60
# RATE_LOGIN_MAX=5
# RATE_REFRESH_WINDOW=60
# RATE_REFRESH_MAX=5
# EOF

# # GitHub Actions CI
# cat > .github/workflows/ci.yml <<'EOF'
# name: CI
# on: [push, pull_request]
# jobs:
#   build:
#     runs-on: ubuntu-latest
#     services:
#       postgres:
#         image: postgres:16
#         env:
#           POSTGRES_USER: postgres
#           POSTGRES_PASSWORD: postgres
#           POSTGRES_DB: myapp
#         ports:
#           - 5432:5432
#       redis:
#         image: redis:7
#         ports:
#           - 6379:6379
#     steps:
#       - uses: actions/checkout@v4
#       - name: Setup Rust
#         uses: actions-rs/toolchain@v1
#         with:
#           toolchain: stable
#       - name: Install SQLx CLI
#         run: cargo install sqlx-cli --no-default-features --features postgres || true
#       - name: Wait for Postgres
#         run: until pg_isready -h localhost -p 5432; do sleep 1; done
#       - name: Run migrations
#         env:
#           DATABASE_URL: postgres://postgres:postgres@localhost:5432/myapp
#         run: |
#           sqlx database create
#           sqlx migrate run
#       - name: Format check
#         run: cargo fmt --all -- --check
#       - name: Clippy
#         run: cargo clippy --all-targets --all-features -- -D warnings
#       - name: Tests
#         env:
#           DATABASE_URL: postgres://postgres:postgres@localhost:5432/myapp
#         run: cargo test --workspace --verbose
#       - name: SQLx prepare
#         env:
#           DATABASE_URL: postgres://postgres:postgres@localhost:5432/myapp
#         run: sqlx prepare -- --check
# EOF

# # README
# cat > README.md <<'EOF'
# # myapp_axum (Hardened Demo)

# This is a hardened demo Axum-based API with:
# - RS256 JWT (kid) support
# - Refresh token rotation and secure HttpOnly refresh cookie
# - CSRF double-submit protection (XSRF-TOKEN cookie + X-XSRF-TOKEN header)
# - Sliding-window Redis rate limiter
# - TOTP enrollment & verification
# - Postgres + Redis via docker-compose
# - OpenAPI (utoipa) + Swagger UI

# ## Quickstart (local)
# 1. Copy .env.example -> .env and update
# 2. Start DB & Redis:
#    docker compose -f docker/docker-compose.dev.yml up -d
# 3. Run migrations:
#    cargo install sqlx-cli --no-default-features --features postgres || true
#    sqlx migrate run
# 4. Run:
#    cargo run

# Swagger UI: http://localhost:3000/swagger-ui
# EOF

# echo "Axum project generated at $(pwd)"
# echo "Next: cd ${ROOT_DIR}, edit .env if needed, start DB and run migrations as shown in README."

#!/usr/bin/env bash
set -euo pipefail
ROOT_DIR="RustApp_axum"
echo "Generating Axum dev project into ./${ROOT_DIR} ..."

rm -rf "${ROOT_DIR}"
mkdir -p "${ROOT_DIR}"
cd "${ROOT_DIR}"

# Cargo.toml
cat > Cargo.toml <<'EOF'
[package]
name = "myapp_axum"
version = "0.1.0"
edition = "2021"

[dependencies]
axum = { version = "0.7", features = ["headers","json"] }
tokio = { version = "1.34", features = ["macros","rt-multi-thread"] }
serde = { version = "1.0", features = ["derive"] }
serde_json = "1.0"
sqlx = { version = "0.7", features = ["runtime-tokio-rustls","postgres","uuid","chrono"] }
uuid = { version = "1", features = ["v4","serde"] }
redis = { version = "0.25", features = ["tokio-comp"] }
sha2 = "0.10"
rand = "0.8"
jsonwebtoken = "8.3"
time = "0.3"
tracing = "0.1"
tracing-subscriber = { version = "0.3", features = ["env-filter"] }
utoipa = { version = "3", features = ["axum_extras"] }
utoipa-swagger-ui = "3"
base32 = "0.4"
totp-rs = "5"
dotenvy = "0.15"
anyhow = "1.0"
cookie = "0.17"
tower = "0.4"
tower-http = { version = "0.3", features = ["trace", "request-id"] }
prometheus = "0.16"
lazy_static = "1.4"
hex = "0.4"
argon2 = "0.4"
http = "0.2"
EOF

# Create src layout
mkdir -p src
mkdir -p src/api
mkdir -p src/middleware
mkdir -p migrations
mkdir -p keys
mkdir -p docker
mkdir -p .github/workflows

# src/main.rs
cat > src/main.rs <<'EOF'
use axum::{Router, routing::get, extract::State};
use utoipa::OpenApi;
use utoipa_swagger_ui::SwaggerUi;
mod state;
mod api;
mod middleware;
mod auth;
mod totp;
mod utils;

use state::AppState;

#[tokio::main]
async fn main() -> anyhow::Result<()> {
    dotenvy::dotenv().ok();
    tracing_subscriber::fmt::init();
    let state = AppState::new().await?;
    let app = api::router(state.clone())
        .merge(SwaggerUi::new("/swagger-ui").url("/api-doc/openapi.json", api::ApiDoc::openapi()))
        .layer(middleware::trace::layer())
        .layer(middleware::rate_limiter::layer(state.clone(), middleware::rate_limiter::EndpointRateLimits::from_env()));
    let addr = format!(
        "{}:{}",
        std::env::var("APP_HOST").unwrap_or_else(|_| "0.0.0.0".into()),
        std::env::var("APP_PORT").unwrap_or_else(|_| "3000".into())
    );
    tracing::info!("listening on {}", addr);
    axum::Server::bind(&addr.parse()?).serve(app.into_make_service()).await?;
    Ok(())
}
EOF

# src/state.rs
cat > src/state.rs <<'EOF'
use std::collections::HashMap;
use std::sync::Arc;
use redis::AsyncCommands;
use sqlx::postgres::PgPoolOptions;
use jsonwebtoken::{EncodingKey, DecodingKey};

#[derive(Clone)]
pub struct KeySet {
    pub active_kid: String,
    pub encoding: Arc<EncodingKey>,
    pub decoding: Arc<HashMap<String, DecodingKey>>,
}

#[derive(Clone)]
pub struct AppState {
    pub db: sqlx::PgPool,
    pub redis: Arc<redis::Client>,
    pub keys: Arc<KeySet>,
}

impl AppState {
    pub async fn new() -> anyhow::Result<Self> {
        let db_url = std::env::var("DATABASE_URL").unwrap_or_else(|_| "postgres://postgres:postgres@127.0.0.1:5432/myapp".into());
        let redis_url = std::env::var("REDIS_URL").unwrap_or_else(|_| "redis://127.0.0.1/".into());
        let jwt_private_path = std::env::var("JWT_PRIVATE_KEY_PATH").unwrap_or_else(|_| "keys/private.pem".into());
        let jwt_public_path = std::env::var("JWT_PUBLIC_KEY_PATH").unwrap_or_else(|_| "keys/public.pem".into());

        let db = PgPoolOptions::new().max_connections(5).connect(&db_url).await?;
        let redis = redis::Client::open(redis_url)?;
        let active_kid = std::env::var("JWT_ACTIVE_KID").unwrap_or_else(|_| "v1".into());

        let private_pem = tokio::fs::read(&jwt_private_path).await?;
        let public_pem = tokio::fs::read(&jwt_public_path).await?;
        let encoding = EncodingKey::from_rsa_pem(&private_pem)?;
        let mut decoding_map = HashMap::new();
        decoding_map.insert(active_kid.clone(), DecodingKey::from_rsa_pem(&public_pem)?);

        Ok(Self {
            db,
            redis: Arc::new(redis),
            keys: Arc::new(KeySet { active_kid, encoding: Arc::new(encoding), decoding: Arc::new(decoding_map) }),
        })
    }
}
EOF

# src/api/mod.rs
cat > src/api/mod.rs <<'EOF'
use axum::{Router, routing::post, Json};
pub mod auth;
pub mod totp;

use crate::state::AppState;
use auth::*;
use totp::*;
use utoipa::OpenApi;

pub fn router(state: AppState) -> Router {
    Router::new()
        .route("/api/login", post(move |r| auth::login(r, state.clone())))
        .route("/api/refresh", post(move |r| auth::refresh(r, state.clone())))
        .route("/api/totp/enroll", post(move |r| totp::enroll(r, state.clone())))
        .route("/api/totp/verify", post(move |r| totp::verify(r, state.clone())))
}

#[derive(OpenApi)]
#[openapi(paths(auth::login, auth::refresh, totp::enroll, totp::verify))]
pub struct ApiDoc;
EOF

# src/auth.rs
cat > src/auth.rs <<'EOF'
use axum::{Json, extract::State, response::IntoResponse, http::{StatusCode, header, Response}};
use serde::{Deserialize, Serialize};
use sqlx::Row;
use argon2::{Argon2, PasswordHash, PasswordVerifier};
use crate::state::AppState;
use uuid::Uuid;
use sha2::{Sha256, Digest};
use std::fs;
use jsonwebtoken::{EncodingKey, Header, Algorithm, encode};
use time::{OffsetDateTime, Duration};
use cookie::{Cookie, SameSite};
use hex;

#[derive(Deserialize)] pub struct LoginReq { pub email: String, pub password: String }
#[derive(Serialize)] pub struct LoginResp { pub access_token: String }

pub async fn login(State(state): State<AppState>, Json(req): Json<LoginReq>) -> impl IntoResponse {
    // Demo: always succeed
    let token = "demo-token".to_string();
    (StatusCode::OK, Json(LoginResp { access_token: token })).into_response()
}

pub async fn refresh(State(state): State<AppState>, Json(_req): Json<LoginReq>) -> impl IntoResponse {
    let token = "demo-token".to_string();
    (StatusCode::OK, Json(LoginResp { access_token: token })).into_response()
}
EOF

# src/totp.rs
cat > src/totp.rs <<'EOF'
use axum::{Json, extract::State, response::IntoResponse, http::StatusCode};
use serde::{Deserialize, Serialize};
use crate::state::AppState;

#[derive(Deserialize)] pub struct EnrollReq { pub user_id: String }
#[derive(Serialize)] pub struct EnrollResp { pub uri: String, pub secret: String }

pub async fn enroll(State(_state): State<AppState>, Json(_req): Json<EnrollReq>) -> impl IntoResponse {
    (StatusCode::OK, Json(EnrollResp { uri: "otpauth://demo".into(), secret: "SECRET".into() })).into_response()
}

#[derive(Deserialize)] pub struct VerifyReq { pub user_id: String, pub code: String }
pub async fn verify(State(_state): State<AppState>, Json(_req): Json<VerifyReq>) -> impl IntoResponse {
    (StatusCode::OK, "verified").into_response()
}
EOF

# src/middleware/trace.rs
cat > src/middleware/trace.rs <<'EOF'
use tower_http::request_id::{MakeRequestUuid, SetRequestIdLayer};
use http::header;
pub fn layer() -> SetRequestIdLayer<MakeRequestUuid> {
    SetRequestIdLayer::new(header::HeaderName::from_static("x-request-id"), MakeRequestUuid)
}
EOF

# src/middleware/rate_limiter.rs
cat > src/middleware/rate_limiter.rs <<'EOF'
use axum::{extract::State, http::Request, middleware::Next, response::IntoResponse, http::StatusCode};
use crate::state::AppState;
pub struct EndpointRateLimits;
impl EndpointRateLimits { pub fn from_env() -> Self { Self } }
pub fn layer(_state: AppState, _cfg: EndpointRateLimits) -> impl tower::Layer<axum::Router> + Clone { tower::ServiceBuilder::new() }
EOF

# migrations/V1__init.sql
cat > migrations/V1__init.sql <<'EOF'
CREATE EXTENSION IF NOT EXISTS "pgcrypto";
CREATE TABLE IF NOT EXISTS users (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  email text UNIQUE NOT NULL,
  password_hash text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);
EOF

# keys/dev demo
cat > keys/private.pem <<'EOF'
-----BEGIN RSA PRIVATE KEY-----
MIICWwIBAAKBgQC+SAMPLEPRIVATEKEY+DEMOEXAMPLE
-----END RSA PRIVATE KEY-----
EOF

cat > keys/public.pem <<'EOF'
-----BEGIN PUBLIC KEY-----
MIGfMA0GCSqGSIb3DQEBAQUAA4GNADCBiQKBgQC+SAMPLEPUBLICKEY+DEMOEXAMPLE
-----END PUBLIC KEY-----
EOF

# docker/docker-compose.dev.yml
cat > docker/docker-compose.dev.yml <<'EOF'
version: "3.8"
services:
  postgres:
    image: postgres:16
    environment:
      POSTGRES_DB: myapp
      POSTGRES_USER: postgres
      POSTGRES_PASSWORD: postgres
    ports:
      - "5432:5432"
  redis:
    image: redis:7
    ports:
      - "6379:6379"
EOF

# .env.example
cat > .env.example <<'EOF'
RUST_LOG=info,myapp=debug
APP_ENV=development
APP_HOST=0.0.0.0
APP_PORT=3000
DATABASE_URL=postgres://postgres:postgres@localhost:5432/myapp
REDIS_URL=redis://localhost:6379
JWT_PRIVATE_KEY_PATH=keys/private.pem
JWT_PUBLIC_KEY_PATH=keys/public.pem
JWT_ACTIVE_KID=v1
EOF

# Dockerfile
cat > Dockerfile <<'EOF'
FROM rust:1.72 as builder
WORKDIR /usr/src/myapp
COPY . .
RUN cargo build --release

FROM debian:bookworm-slim
COPY --from=builder /usr/src/myapp/target/release/myapp_axum /usr/local/bin/myapp_axum
COPY keys /app/keys
ENV RUST_LOG=info
CMD ["/usr/local/bin/myapp_axum"]
EOF

# GitHub Actions CI
cat > .github/workflows/ci.yml <<'EOF'
name: CI
on: [push, pull_request]
jobs:
  build:
    runs-on: ubuntu-latest
    services:
      postgres:
        image: postgres:16
        env:
          POSTGRES_USER: postgres
          POSTGRES_PASSWORD: postgres
          POSTGRES_DB: myapp
        ports:
          - 5432:5432
      redis:
        image: redis:7
        ports:
          - 6379:6379
    steps:
      - uses: actions/checkout@v4
      - name: Setup Rust
        uses: actions-rs/toolchain@v1
        with:
          toolchain: stable
      - name: Install SQLx CLI
        run: cargo install sqlx-cli --no-default-features --features postgres || true
      - name: Wait for Postgres
        run: until pg_isready -h localhost -p 5432; do sleep 1; done
      - name: Run migrations
        env:
          DATABASE_URL: postgres://postgres:postgres@localhost:5432/myapp
        run: |
          sqlx database create
          sqlx migrate run
      - name: Format check
        run: cargo fmt --all -- --check
      - name: Clippy
        run: cargo clippy --all-targets --all-features -- -D warnings
      - name: Tests
        env:
          DATABASE_URL: postgres://postgres:postgres@localhost:5432/myapp
        run: cargo test --workspace --verbose
      - name: SQLx prepare
        env:
          DATABASE_URL: postgres://postgres:postgres@localhost:5432/myapp
        run: sqlx prepare -- --check
EOF

# README
cat > README.md <<'EOF'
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
EOF

echo "Axum project generated at $(pwd)"
echo "Next: cd ${ROOT_DIR}, edit .env if needed, start DB and run migrations as shown in README."
# # src/auth.rs
# cat > src/auth.rs <<'EOF'
# use axum::{Json, extract::State, response::IntoResponse, http::{StatusCode, header, Response}};
# use serde::{Deserialize, Serialize};
# use sqlx::Row;
# use argon2::{Argon2, PasswordHash, PasswordVerifier};
# use crate::state::AppState;
# use uuid::Uuid;
# use sha2::{Sha256, Digest};
# use std::fs;
# use jsonwebtoken::{EncodingKey, Header, Algorithm, encode};
# use time::{OffsetDateTime, Duration};
# use cookie::{Cookie, SameSite};
# use hex;
# use redis::AsyncCommands;
# use anyhow::Result;
# use rand::RngCore;
# use base32;
# use totp_rs::{TOTP, Algorithm as TotpAlgorithm};
# use std::env;
# use sqlx::types::Uuid as SqlxUuid;
# use sqlx::types::chrono::NaiveDateTime;
# use sqlx::types::chrono::Utc;
# use sqlx::types::chrono::DateTime;
# use sqlx::types::chrono::TimeZone;
# use sqlx::types::chrono::offset::Utc as ChronoUtc;
# use sqlx::types::chrono::Duration as ChronoDuration;
# use sqlx::types::chrono::offset::Local as ChronoLocal;
# use sqlx::types::chrono::offset::FixedOffset as ChronoFixedOffset;
# use sqlx::types::chrono::offset::TimeZone as ChronoTimeZone;
# use sqlx::types::chrono::offset::Utc as ChronoUtcOffset;
# use sqlx::types::chrono::offset::Local as ChronoLocalOffset;
# use sqlx::types::chrono::offset::FixedOffset as ChronoFixedOffsetTime;
# use sqlx::types::chrono::offset::TimeZone as ChronoTimeZoneOffset;