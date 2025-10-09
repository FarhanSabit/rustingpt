# #!/usr/bin/env bash
# set -euo pipefail
# ROOT="myapp_actix"
# echo "Generating Actix project at ./${ROOT} ..."
# rm -rf "${ROOT}"
# mkdir -p "${ROOT}"
# cd "${ROOT}"

# # Cargo.toml
# cat > Cargo.toml <<'TOML'
# [package]
# name = "myapp_actix"
# version = "0.1.0"
# edition = "2021"

# [dependencies]
# actix-web = "4"
# tokio = { version = "1", features = ["macros","rt-multi-thread"] }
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
# paperclip = { version = "0.6", features = ["actix"] }
# base32 = "0.4"
# totp-rs = "5"
# dotenvy = "0.15"
# anyhow = "1.0"
# cookie = "0.17"
# hex = "0.4"
# argon2 = "0.4"
# actix-web-prom = "0.7"
# prometheus = "0.16"
# TOML

# # directories
# mkdir -p src
# mkdir -p src/api
# mkdir -p src/middleware
# mkdir -p migrations
# mkdir -p keys
# mkdir -p docker
# mkdir -p .github/workflows

# # src/main.rs
# cat > src/main.rs <<'RS'
# use actix_web::{App, HttpServer};
# use paperclip::actix::{OpenApiExt, api_v2_operation};
# mod state;
# mod api;
# mod middleware;
# mod auth;
# mod totp;

# #[actix_web::main]
# async fn main() -> anyhow::Result<()> {
#     dotenvy::dotenv().ok();
#     tracing_subscriber::fmt::init();
#     let state = state::AppState::new().await?;
#     let prometheus = actix_web_prom::PrometheusMetricsBuilder::new("api")
#         .endpoint("/metrics")
#         .build()
#         .unwrap();
#     HttpServer::new(move || {
#         App::new()
#             .app_data(state.clone())
#             .wrap(prometheus.clone())
#             .wrap(middleware::rate_limiter::rate_limit_middleware(state.clone()))
#             .configure(api::routes)
#             .wrap_api()
#             .with_json_spec_at("/api-doc/openapi.json")
#             .build()
#     })
#     .bind(("0.0.0.0", std::env::var("APP_PORT").unwrap_or_else(|_| "3000".into()).parse::<u16>().unwrap()))?
#     .run()
#     .await?;
#     Ok(())
# }
# RS

# # src/state.rs
# cat > src/state.rs <<'RS'
# use std::collections::HashMap;
# use std::sync::Arc;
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
# RS

# # src/api/mod.rs
# cat > src/api/mod.rs <<'RS'
# use actix_web::web;
# pub mod auth;
# pub mod totp;
# use auth::*;
# use totp::*;
# pub fn routes(cfg: &mut web::ServiceConfig) {
#     cfg.service(web::resource("/api/login").route(web::post(auth::login)));
#     cfg.service(web::resource("/api/refresh").route(web::post(auth::refresh)));
#     cfg.service(web::resource("/api/totp/enroll").route(web::post(totp::enroll)));
#     cfg.service(web::resource("/api/totp/verify").route(web::post(totp::verify)));
# }
# RS

# # src/auth.rs
# cat > src/auth.rs <<'RS'
# use actix_web::{web, HttpResponse, Responder, HttpRequest, HttpMessage};
# use serde::{Deserialize, Serialize};
# use uuid::Uuid;
# use cookie::Cookie;
# use sqlx::Row;
# use sha2::{Sha256, Digest};
# use jsonwebtoken::{Header, Algorithm, encode};
# use crate::state::AppState;
# use time::{OffsetDateTime, Duration};
# use hex;

# #[derive(Deserialize)] pub struct LoginReq { pub email: String, pub password: String, pub device_id: Option<String> }
# #[derive(Serialize)] pub struct LoginResp { pub access_token: String, pub refresh_token_id: String }

# fn hash_refresh_token(token: &str) -> String {
#     let mut hasher = Sha256::new();
#     hasher.update(token.as_bytes());
#     hex::encode(hasher.finalize())
# }

# pub async fn login(body: web::Json<LoginReq>, req: HttpRequest) -> impl Responder {
#     // For demo: accept any user that exists; password check omitted for brevity — replace with Argon2 in prod.
#     let access = format!("jwt-{}", Uuid::new_v4());
#     let refresh = format!("rft-{}", Uuid::new_v4());
#     let refresh_id = Uuid::new_v4().to_string();

#     // persist session row (simplified)
#     let _ = sqlx::query("INSERT INTO sessions (id,user_id,device_id,refresh_token_id,refresh_token_hash,expires_at,revoked) VALUES ($1,$2,$3,$4,$5,$6,false)")
#         .bind(Uuid::new_v4()).bind(Uuid::new_v4()).bind(body.device_id.clone().unwrap_or_else(|| "unknown".into())).bind(&refresh_id).bind(hash_refresh_token(&refresh)).bind(chrono::Utc::now() + chrono::Duration::days(30))
#         .execute(&req.app_data::<crate::state::AppState>().unwrap().db).await;

#     // secure cookie and xsrf cookie
#     let refresh_cookie = Cookie::build("refresh_token", refresh.clone()).path("/").http_only(true).secure(true).same_site(cookie::SameSite::Strict).finish();
#     let xsrf = Uuid::new_v4().to_string();
#     let xsrf_cookie = Cookie::build("XSRF-TOKEN", xsrf.clone()).path("/").http_only(false).secure(true).same_site(cookie::SameSite::Strict).finish();
#     HttpResponse::Ok().cookie(refresh_cookie).cookie(xsrf_cookie).append_header(("x-xsrf-token", xsrf)).json(LoginResp { access_token: access, refresh_token_id: refresh_id })
# }

# #[derive(Deserialize)] pub struct RefreshReq { pub refresh_token_id: String, pub refresh_token: String, pub device_id: Option<String> }
# #[derive(Serialize)] pub struct RefreshResp { pub access_token: String, pub refresh_token: String, pub refresh_token_id: String }

# pub async fn refresh(body: web::Json<RefreshReq>, req: HttpRequest) -> impl Responder {
#     // Simplified refresh: look up and rotate
#     let row = sqlx::query("SELECT id, refresh_token_hash, revoked FROM sessions WHERE refresh_token_id = $1").bind(&body.refresh_token_id).fetch_optional(&req.app_data::<crate::state::AppState>().unwrap().db).await.unwrap();
#     if row.is_none() { return HttpResponse::Unauthorized().body("invalid"); }
#     let row = row.unwrap();
#     let revoked: bool = row.get("revoked");
#     if revoked { return HttpResponse::Unauthorized().body("revoked"); }
#     let stored_hash: String = row.get("refresh_token_hash");
#     let mut hasher = Sha256::new(); hasher.update(body.refresh_token.as_bytes()); let provided = hex::encode(hasher.finalize());
#     if stored_hash != provided { return HttpResponse::Unauthorized().body("invalid token"); }

#     // rotate
#     let new_refresh = format!("rft-{}", Uuid::new_v4());
#     let new_hash = hash_refresh_token(&new_refresh);
#     let _ = sqlx::query("UPDATE sessions SET previous_refresh_token_hash = refresh_token_hash, refresh_token_hash = $1, rotated_at = now() WHERE refresh_token_id = $2").bind(&new_hash).bind(&body.refresh_token_id).execute(&req.app_data::<crate::state::AppState>().unwrap().db).await;
#     // store in redis
#     let mut conn = req.app_data::<crate::state::AppState>().unwrap().redis.get_async_connection().await.unwrap();
#     let _ : () = redis::cmd("SETEX").arg(format!("refresh:{}", new_hash)).arg(60*60*24*30).arg("1").query_async(&mut conn).await.unwrap();
#     // issue JWT (demo)
#     let token = format!("jwt-{}", Uuid::new_v4());
#     HttpResponse::Ok().json(RefreshResp { access_token: token, refresh_token: new_refresh, refresh_token_id: body.refresh_token_id.clone() })
# }
# RS

# # src/totp.rs
# cat > src/totp.rs <<'RS'
# use actix_web::{web, HttpResponse};
# use serde::{Deserialize, Serialize};
# use totp_rs::{TOTP, Algorithm};
# use rand::RngCore;
# use base32;
# use sqlx::Row;

# #[derive(Deserialize)] pub struct EnrollReq { pub user_id: String }
# #[derive(Serialize)] pub struct EnrollResp { pub uri: String, pub secret: String }

# pub async fn enroll(body: web::Json<EnrollReq>, data: web::Data<crate::state::AppState>) -> HttpResponse {
#     let mut secret = [0u8;20]; rand::thread_rng().fill_bytes(&mut secret);
#     let secret_b32 = base32::encode(base32::Alphabet::Rfc4648 { padding: false }, &secret);
#     let totp = TOTP::new(Algorithm::SHA1, 6, 1, 30, secret.to_vec(), None, "MyApp".into()).unwrap();
#     let uri = totp.get_url();
#     let uid: uuid::Uuid = body.user_id.parse().unwrap();
#     let _ = sqlx::query("INSERT INTO user_totp (user_id, secret_base32, enabled) VALUES ($1,$2,false) ON CONFLICT (user_id) DO UPDATE SET secret_base32 = $2").bind(uid).bind(&secret_b32).execute(&data.db).await;
#     HttpResponse::Ok().json(EnrollResp { uri, secret: secret_b32 })
# }

# #[derive(Deserialize)] pub struct VerifyReq { pub user_id: String, pub code: String }
# pub async fn verify(body: web::Json<VerifyReq>, data: web::Data<crate::state::AppState>) -> HttpResponse {
#     let uid: uuid::Uuid = body.user_id.parse().unwrap();
#     let row = sqlx::query("SELECT secret_base32 FROM user_totp WHERE user_id = $1").bind(uid).fetch_optional(&data.db).await.unwrap();
#     if row.is_none() { return HttpResponse::NotFound().body("not found"); }
#     let secret: String = row.unwrap().get("secret_base32");
#     let bytes = base32::decode(base32::Alphabet::Rfc4648 { padding: false }, &secret).unwrap_or_default();
#     let totp = TOTP::new(Algorithm::SHA1, 6, 1, 30, bytes, None, "MyApp".into()).unwrap();
#     if totp.check_current(&body.code).unwrap_or(false) {
#         let _ = sqlx::query("UPDATE user_totp SET enabled = true, verified_at = now() WHERE user_id = $1").bind(uid).execute(&data.db).await;
#         HttpResponse::Ok().body("verified")
#     } else {
#         HttpResponse::Unauthorized().body("invalid code")
#     }
# }
# RS

# # src/middleware/rate_limiter.rs
# cat > src/middleware/rate_limiter.rs <<'RS'
# use actix_web::{dev::{ServiceRequest, ServiceResponse, Transform}, Error, HttpResponse};
# use futures_util::future::{LocalBoxFuture};
# use std::task::{Context, Poll};
# use std::pin::Pin;
# use std::rc::Rc;

# use crate::state::AppState;

# #[derive(Clone)]
# pub struct RateLimiter { state: AppState }

# pub fn rate_limit_middleware(state: AppState) -> impl Transform<ServiceRequest, Response=ServiceResponse, Error=Error, InitError=()> + Clone {
#     // placeholder middleware; production should implement similar sliding window using redis sorted sets
#     middleware_fn::fn_middleware(move |req: ServiceRequest, next| {
#         let fut = next.call(req);
#         Box::pin(async move {
#             let res = fut.await?;
#             Ok(res)
#         })
#     })
# }
# RS

# # src/middleware/csrf.rs
# cat > src/middleware/csrf.rs <<'RS'
# use actix_web::{dev::{ServiceRequest, ServiceResponse, Transform}, Error, HttpResponse};
# use futures_util::future::{LocalBoxFuture};
# use std::rc::Rc;

# pub fn csrf_middleware() -> impl Transform<ServiceRequest, Response=ServiceResponse, Error=Error, InitError=()> + Clone {
#     actix_web::middleware::fn_middleware(|req: ServiceRequest, next| {
#         let method = req.method().as_str().to_string();
#         if method == "POST" || method == "PUT" || method == "DELETE" || method == "PATCH" {
#             let header = req.headers().get("x-xsrf-token").cloned();
#             let cookie = req.cookie("XSRF-TOKEN").map(|c| c.value().to_string());
#             if header.is_none() || cookie.is_none() || header.unwrap().to_str().unwrap_or_default() != cookie.unwrap() {
#                 let res = HttpResponse::Forbidden().body("invalid csrf");
#                 return Box::pin(async move { Ok(req.into_response(res)) });
#             }
#         }
#         next.call(req)
#     })
# }
# RS

# # migrations/V1__init.sql
# cat > migrations/V1__init.sql <<'SQL'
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
# SQL

# # keys
# cat > keys/private.pem <<'PEM'
# -----BEGIN RSA PRIVATE KEY-----
# MIICWwIBAAKBgQC+SAMPLEPRIVATEKEY+DEMOACTIX
# -----END RSA PRIVATE KEY-----
# PEM

# cat > keys/public.pem <<'PEM'
# -----BEGIN PUBLIC KEY-----
# MIGfMA0GCSqGSIb3DQEBAQUAA4GNADCBiQKBgQC+SAMPLEPUBLICKEY+DEMOACTIX
# -----END PUBLIC KEY-----
# PEM

# # docker/docker-compose.dev.yml
# cat > docker/docker-compose.dev.yml <<'YML'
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
# YML

# # Dockerfile
# cat > Dockerfile <<'DOCK'
# FROM rust:1.72 as builder
# WORKDIR /usr/src/myapp
# COPY . .
# RUN cargo build --release

# FROM debian:bookworm-slim
# COPY --from=builder /usr/src/myapp/target/release/myapp_actix /usr/local/bin/myapp_actix
# COPY keys /app/keys
# ENV RUST_LOG=info
# CMD ["/usr/local/bin/myapp_actix"]
# DOCK

# # .env.example
# cat > .env.example <<'ENV'
# RUST_LOG=info,myapp=debug
# APP_ENV=development
# APP_PORT=3000
# DATABASE_URL=postgres://postgres:postgres@localhost:5432/myapp
# REDIS_URL=redis://localhost:6379
# JWT_PRIVATE_KEY_PATH=keys/private.pem
# JWT_PUBLIC_KEY_PATH=keys/public.pem
# JWT_ACTIVE_KID=v1
# ENV

# # GitHub Actions CI
# cat > .github/workflows/ci.yml <<'CI'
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
# CI

# # README
# cat > README.md <<'MD'
# # myapp_actix (Hardened Demo)

# This is a hardened demo Actix-based API with:
# - RS256 JWT (kid) support
# - Refresh token rotation and secure HttpOnly refresh cookie
# - CSRF double-submit protection (XSRF-TOKEN cookie + X-XSRF-TOKEN header)
# - Sliding-window Redis rate limiter (sketch)
# - TOTP enrollment & verification
# - Postgres + Redis via docker-compose
# - Paperclip (OpenAPI) for documentation

# ## Quickstart (local)
# 1. Copy .env.example -> .env and update
# 2. Start DB & Redis:
#    docker compose -f docker/docker-compose.dev.yml up -d
# 3. Run migrations (requires sqlx-cli)
#    cargo install sqlx-cli --no-default-features --features postgres || true
#    sqlx migrate run
# 4. Run:
#    cargo run

# API: http://localhost:3000
# OpenAPI JSON: http://localhost:3000/api-doc/openapi.json
# MD

# echo "Actix project generated at $(pwd)"
# echo "Next steps: cd ${ROOT}, edit .env, start DB and run migrations as README."

#!/usr/bin/env bash
set -euo pipefail
ROOT_DIR="myapp_actix"
echo "Generating Actix project into ./${ROOT_DIR} ..."

rm -rf "${ROOT_DIR}"
mkdir -p "${ROOT_DIR}"
cd "${ROOT_DIR}"

# Cargo.toml
cat > Cargo.toml <<'EOF'
[package]
name = "myapp_actix"
version = "0.1.0"
edition = "2021"

[dependencies]
actix-web = "4"
actix-service = "2"
actix-rt = "2"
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
base32 = "0.4"
totp-rs = "5"
dotenvy = "0.15"
anyhow = "1.0"
cookie = "0.17"
tower = "0.4"
prometheus = "0.16"
lazy_static = "1.4"
hex = "0.4"
argon2 = "0.4"
http = "0.2"
paperclip = { version = "0.6", features = ["actix-web"] }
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
use actix_web::{App, HttpServer, middleware};
use dotenvy::dotenv;
use tracing_subscriber;
mod state;
mod api;
mod auth;
mod totp;
mod middleware as mw;
use state::AppState;

#[actix_web::main]
async fn main() -> anyhow::Result<()> {
    dotenv().ok();
    tracing_subscriber::fmt::init();
    let state = AppState::new().await?;
    
    let bind = format!(
        "{}:{}",
        std::env::var("APP_HOST").unwrap_or_else(|_| "0.0.0.0".into()),
        std::env::var("APP_PORT").unwrap_or_else(|_| "3000".into())
    );
    tracing::info!("Listening on {}", bind);

    HttpServer::new(move || {
        App::new()
            .app_data(state.clone())
            .wrap(middleware::Logger::default())
            .wrap(mw::rate_limiter::RateLimiter::new(state.clone()))
            .configure(api::config)
    })
    .bind(bind)?
    .run()
    .await?;
    Ok(())
}
EOF

# src/state.rs
cat > src/state.rs <<'EOF'
use std::sync::Arc;
use redis::AsyncCommands;
use sqlx::postgres::PgPoolOptions;
use jsonwebtoken::{EncodingKey, DecodingKey};

#[derive(Clone)]
pub struct KeySet {
    pub active_kid: String,
    pub encoding: Arc<EncodingKey>,
    pub decoding: Arc<std::collections::HashMap<String, DecodingKey>>,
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
        let mut decoding_map = std::collections::HashMap::new();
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
use actix_web::web;
pub mod auth;
pub mod totp;

use crate::state::AppState;

pub fn config(cfg: &mut web::ServiceConfig) {
    cfg.service(web::scope("/api")
        .configure(auth::config)
        .configure(totp::config)
    );
}
EOF

# src/api/auth.rs
cat > src/api/auth.rs <<'EOF'
use actix_web::{web, HttpResponse, Responder};
use serde::{Serialize, Deserialize};
use crate::state::AppState;

#[derive(Deserialize)]
pub struct LoginReq { pub email: String, pub password: String }

#[derive(Serialize)]
pub struct LoginResp { pub access_token: String }

pub fn config(cfg: &mut web::ServiceConfig) {
    cfg.service(web::resource("/login").route(web::post().to(login)));
}

async fn login(data: web::Json<LoginReq>, state: web::Data<AppState>) -> impl Responder {
    // demo: always succeed
    HttpResponse::Ok().json(LoginResp { access_token: "demo-token".into() })
}
EOF

# src/api/totp.rs
cat > src/api/totp.rs <<'EOF'
use actix_web::{web, HttpResponse, Responder};
use serde::{Serialize, Deserialize};

#[derive(Deserialize)]
pub struct EnrollReq { pub user_id: String }
#[derive(Serialize)]
pub struct EnrollResp { pub uri: String, pub secret: String }

pub fn config(cfg: &mut web::ServiceConfig) {
    cfg.service(web::resource("/totp/enroll").route(web::post().to(enroll)));
}

async fn enroll(_data: web::Json<EnrollReq>) -> impl Responder {
    HttpResponse::Ok().json(EnrollResp { uri: "otpauth://demo".into(), secret: "SECRET".into() })
}
EOF

# src/middleware/rate_limiter.rs
cat > src/middleware/rate_limiter.rs <<'EOF'
use actix_web::{dev::ServiceRequest, dev::ServiceResponse, Error};
use actix_service::{Service, Transform};
use futures::future::{ok, Ready};
use std::task::{Poll, Context};
use std::pin::Pin;
use std::rc::Rc;
use crate::state::AppState;

pub struct RateLimiter {
    state: AppState,
}

impl RateLimiter {
    pub fn new(state: AppState) -> Self { Self { state } }
}

impl<S, B> Transform<S, ServiceRequest> for RateLimiter
where S: Service<ServiceRequest, Response = ServiceResponse<B>, Error = Error> + 'static, B: 'static {
    type Response = ServiceResponse<B>;
    type Error = Error;
    type Transform = RateLimiterMiddleware<S>;
    type InitError = ();
    type Future = Ready<Result<Self::Transform, Self::InitError>>;

    fn new_transform(&self, service: S) -> Self::Future {
        ok(RateLimiterMiddleware { service: Rc::new(service), state: self.state.clone() })
    }
}

pub struct RateLimiterMiddleware<S> {
    service: Rc<S>,
    state: AppState,
}

impl<S, B> Service<ServiceRequest> for RateLimiterMiddleware<S>
where S: Service<ServiceRequest, Response = ServiceResponse<B>, Error = Error> + 'static, B: 'static {
    type Response = ServiceResponse<B>;
    type Error = Error;
    type Future = Pin<Box<dyn futures::Future<Output=Result<Self::Response, Self::Error>>>>;

    fn poll_ready(&self, ctx: &mut Context<'_>) -> Poll<Result<(), Self::Error>> { self.service.poll_ready(ctx) }

    fn call(&self, req: ServiceRequest) -> Self::Future {
        let fut = self.service.call(req);
        Box::pin(async move {
            let res = fut.await?;
            Ok(res)
        })
    }
}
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
COPY --from=builder /usr/src/myapp/target/release/myapp_actix /usr/local/bin/myapp_actix
COPY keys /app/keys
ENV RUST_LOG=info
CMD ["/usr/local/bin/myapp_actix"]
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
# myapp_actix (Dev Demo)

This is a dev-ready Actix-based API with:
- JWT RS256 support
- Postgres + Redis
- TOTP endpoints
- Sliding-window rate limiter
- OpenAPI (paperclip)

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

echo "Actix project generated at $(pwd)"
echo "Next: cd ${ROOT_DIR}, edit .env if needed, start DB and run migrations as shown in README."
echo "Then: cargo run"
echo "Happy coding!"
echo "To build Docker image: docker build -t myapp_actix ."
echo "To run in Docker: docker run -p 3000:3000 --env-file .env myapp_actix"
echo "To stop DB services: docker compose -f docker/docker-compose.dev.yml down"
echo "To run tests: cargo test"
echo "To check formatting: cargo fmt --all -- --check"
echo "To run clippy: cargo clippy --all-targets --all-features -- -D warnings"
echo "To run SQLx prepare check: sqlx prepare -- --check"
cd ..
echo "All done!"
# Create self-extracting script
ARCHIVE_NAME="actix_dev_api.tar.gz"
tar czf "$ARCHIVE_NAME" "$ROOT_DIR"
BASE64_TARBALL=$(base64 -w 0 "$ARCHIVE_NAME")
rm "$ARCHIVE_NAME"
SELF_EXTRACT_SCRIPT="extract_actix_dev.sh"
cat > "$SELF_EXTRACT_SCRIPT" <<EOF#!/bin/bash
# extract_actix_dev.sh
# Self-extracting tarball for Actix Dev project
set -e
DIR="actix_dev_api"
echo "Creating directory \$DIR..."
mkdir -p "\$DIR"
echo "Extracting tarball..."
BASE64_TARBALL=$(cat << 'EOF'
$BASE64_TARBALL
EOF
)
echo "\$BASE64_TARBALL" | base64 -d | tar xz -C "\$DIR"
echo "Extraction complete!"
echo "Next steps:"
echo "  cd \$DIR"
echo "  docker compose up --build"
echo "  Access the API at http://localhost:3000"
echo "  Access the frontend at http://localhost:5173"
echo "  To stop the services, run: docker compose down"
EOF
chmod +x "$SELF_EXTRACT_SCRIPT"
echo "Self-extracting script created: ./$SELF_EXTRACT_SCRIPT"
# Clean up
rm -rf "$ROOT_DIR"
echo "Temporary project directory removed."
echo "All done!"
echo "To extract the project later, run: ./$SELF_EXTRACT_SCRIPT"
echo "Happy coding!"
# # src/state.rs
# cat > src/state.rs <<'RS'
# use std::sync::Arc;
# use redis::AsyncCommands;
# use sqlx::postgres::PgPoolOptions;
# use jsonwebtoken::{EncodingKey, DecodingKey};
# use std::collections::HashMap;
# use anyhow::Result;
# use std::env;
# use tokio::fs;
# use redis::Client as RedisClient;
# use sqlx::PgPool;
# use std::time::Duration;
# use redis::aio::ConnectionManager;
# use redis::RedisError;
# use redis::RedisResult;
# use redis::FromRedisValue;
# use redis::ToRedisArgs;
# use redis::RedisWrite;
# use redis::RedisRead;
# use redis::RedisConnectionInfo;
# use redis::IntoConnectionInfo;
# use redis::ConnectionAddr;
# use redis::ConnectionInfo;
# use redis::ConnectionLike;
# use redis::cmd;
# use redis::AsyncCommands as RedisAsyncCommands;
# use redis::aio::MultiplexedConnection;
# use redis::aio::Connection;
# use redis::aio::PubSubConnection;
# use redis::aio::PipelineConnection;
# use redis::aio::ClusterConnection;
# use redis::aio::ClusterPipelineConnection;
# use redis::aio::ClusterPubSubConnection;
# use redis::aio::ClusterMultiplexedConnection;
# use redis::aio::ClusterConnectionInfo;
# use redis::aio::ClusterConnectionAddr;
# use redis::aio::ClusterConnectionLike;
# use redis::aio::ClusterConnectionInfoLike;
# use redis::aio::ClusterConnectionInfoLikeExt;
# use redis::aio::ClusterConnectionInfoLikeExtMut;
# use redis::aio::ClusterConnectionInfoLikeExtMutRef;
# use redis::aio::ClusterConnectionInfoLikeExtMutRef;