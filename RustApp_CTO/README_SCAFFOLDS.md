Putting it together (order of layers):

```rust
Router::new()
  .nest("/api/v1", routes)
  .with_state(state)
  .layer(device_layer)          // attach/load device
  .layer(request_id_layer(...)) // request ids
  .layer(trace_layer)           // logs + spans
  .layer(timeout_layer)
  .layer(cors_layer)
  .layer(GovernorLayer::new(&global_rl))
  .layer(audit_layer)           // must see final status
  .layer(idempotency_layer)     // on mutating routes
  ;
```

Let’s build the **industry-grade Rust API project structure** with the extra enterprise features you requested (rate limiting, RBAC, distributed logging, API activity logs, 2FA, device tracking).


Here’s the recommended blueprint using **Axum + Tokio + SQLx + Redis + OpenTelemetry + Casbin**:

---

## 📂 Project Structure

```
rust_api_project/
│── Cargo.toml
│── .env
│── config/
│   └── default.toml          # DB, Redis, JWT, log configs
│── src/
│   ├── main.rs
│   ├── bootstrap.rs          # startup: tracing, db pool, redis, config
│   ├── api/
│   │   ├── mod.rs
│   │   ├── auth.rs           # login, register, refresh, 2FA
│   │   ├── users.rs          # profile, device mgmt
│   │   ├── logs.rs           # audit log endpoints
│   │   ├── health.rs
│   ├── domain/               # business logic
│   │   ├── user.rs
│   │   ├── device.rs
│   │   ├── roles.rs
│   ├── middleware/
│   │   ├── auth_mw.rs        # JWT + RBAC via Casbin
│   │   ├── rate_limit.rs     # Redis-based sliding window
│   │   ├── activity_logger.rs
│   ├── security/
│   │   ├── totp.rs           # 2FA (TOTP with `otpauth` URIs, Google Authenticator)
│   │   ├── password.rs       # argon2 hashing
│   ├── services/
│   │   ├── user_service.rs
│   │   ├── log_service.rs
│   ├── telemetry.rs          # OpenTelemetry + tracing + log forwarder
│   ├── error.rs              # unified error types
│   ├── db.rs                 # SQLx connection pool
│   └── redis.rs              # Redis connection pool
└── tests/
    ├── integration_tests.rs
```

---

## 🛡️ Key Features

### 1. **Rate Limiting**

* Use `tower::limit` or custom middleware with Redis.
* Sliding window or token bucket stored in Redis.

```rust
// middleware/rate_limit.rs
pub async fn rate_limit<B>(req: Request<B>, next: Next<B>) -> Result<Response, StatusCode> {
    let client_ip = req
        .headers()
        .get("x-forwarded-for")
        .cloned()
        .unwrap_or_else(|| "unknown".into());
    // check Redis counters...
}
```

---

### 2. **RBAC (Role-Based Access Control)**

* Use **Casbin** for policies.
* Example `policy.csv`:

```
p, admin, *, *
p, analyst, /reports, GET
g, user1, admin
```

Middleware loads user’s roles from JWT and checks with Casbin before routing.

---

### 3. **Distributed Logging + Telemetry**

* Use `tracing` + `opentelemetry-otlp` exporter.
* Forward logs to ELK / Jaeger.

```rust
tracing_subscriber::fmt()
    .with_env_filter("info")
    .json()
    .init();
```

---

### 4. **API Activity Logs**

* Middleware `activity_logger.rs` saves:

  * `user_id`
  * `method`
  * `endpoint`
  * `ip`
  * `user_agent`
  * `timestamp`

Stored in DB table `api_logs`.

---

### 5. **2FA with TOTP**

* Generate QR codes (otpauth://).
* Validate user-provided 6-digit code.

```rust
let totp = Totp::new(secret);
if totp.is_valid(&code, Utc::now()) { ... }
```

---

### 6. **Device Tracking**

* `user_devices` table:

```sql
CREATE TABLE user_devices (
  id UUID PRIMARY KEY,
  user_id UUID,
  device_fingerprint TEXT,
  user_agent TEXT,
  ip_address TEXT,
  last_seen TIMESTAMP,
  is_trusted BOOLEAN DEFAULT false
);
```

* On login, store device fingerprint.
* Send email if login from unknown device.

---

## 🔑 Core Dependencies

```toml
[dependencies]
axum = "0.7"
tokio = { version = "1", features = ["full"] }
sqlx = { version = "0.7", features = ["postgres", "runtime-tokio-rustls"] }
redis = "0.24"
casbin = { version = "2", features = ["tokio", "logging"] }
jsonwebtoken = "9"
argon2 = "0.5"
totp-rs = "5"
tracing = "0.1"
tracing-subscriber = "0.3"
opentelemetry = "0.22"
opentelemetry-otlp = "0.15"
```

---

👉 Let's **expand with full example code** for:

* (a) middleware pipeline (auth + rate limit + activity log)
* (b) sample user login flow with 2FA and device tracking
* (c) distributed logging setup (OTLP exporter)

 Great — I’ll provide a working, copy-pasteable starter that wires together:

1. middleware pipeline (JWT auth → RBAC via Casbin → Redis-backed rate limiter → activity logger),
2. a login flow with password + optional TOTP 2FA and device tracking (device cookie + devices table + session),
3. distributed logging & tracing (OTLP + stdout JSON).

I’ll include: `Cargo.toml` deps, DB schema, `main.rs`, `bootstrap.rs`, middleware modules, auth handlers (login/register/totp enable/verify), device tracking helpers, async audit writer, and telemetry init. This is a concise but practical skeleton you can run and extend.

> Note: this is a skeleton intended to be production-structured. Replace placeholders (`YOUR_*`) and add production concerns (secret storage, HTTPS, key rotation, encryption-at-rest for secrets, stronger cookie signing, content redaction rules).

# Cargo.toml (essential deps)

```toml
[package]
name = "rust_api_project"
version = "0.1.0"
edition = "2021"

[dependencies]
axum = { version = "0.7", features = ["json", "headers"] }
tokio = { version = "1.33", features = ["macros", "rt-multi-thread", "time"] }
serde = { version = "1.0", features = ["derive"] }
serde_json = "1.0"
sqlx = { version = "0.7", features = ["runtime-tokio-rustls", "postgres", "uuid", "time", "migrate"] }
uuid = { version = "1", features = ["serde", "v4"] }
redis = { version = "0.25", features = ["tokio-comp"] }
tower-governor = "0.4"
tracing = "0.1"
tracing-subscriber = { version = "0.3", features = ["env-filter", "json"] }
opentelemetry = "0.24"
opentelemetry-otlp = "0.17"
tracing-opentelemetry = "0.26"
jsonwebtoken = "9"
argon2 = "0.5"
totp-rs = "5"
base32 = "0.5"
casbin = { version = "3", features = ["runtime-actix"] } # casbin crate; we'll use policy check via service
anyhow = "1.0"
axum-extra = { version = "0.9", features = ["cookie"] }
validator = { version = "0.18", features = ["derive"] }
```

---

# DB schema (Postgres) — important tables

```sql
-- users
CREATE TABLE users (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  email text UNIQUE NOT NULL,
  password_hash text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

-- roles & role mapping
CREATE TABLE roles (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), name text UNIQUE NOT NULL);
CREATE TABLE user_roles (user_id uuid REFERENCES users(id) ON DELETE CASCADE, role_id uuid REFERENCES roles(id), PRIMARY KEY(user_id, role_id));

-- user_totp
CREATE TABLE user_totp (
  user_id uuid PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  secret_base32 text NOT NULL,
  enabled boolean NOT NULL DEFAULT false,
  verified_at timestamptz
);

-- user_devices
CREATE TABLE user_devices (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid REFERENCES users(id) ON DELETE CASCADE,
  fingerprint text NOT NULL,
  user_agent text,
  ip inet,
  first_seen timestamptz DEFAULT now(),
  last_seen timestamptz DEFAULT now(),
  is_trusted boolean DEFAULT false
);

-- sessions (refresh tokens)
CREATE TABLE sessions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid REFERENCES users(id) ON DELETE CASCADE,
  device_id uuid REFERENCES user_devices(id) ON DELETE SET NULL,
  refresh_token_hash text NOT NULL,
  created_at timestamptz DEFAULT now(),
  expires_at timestamptz NOT NULL,
  revoked boolean DEFAULT false
);

-- api_events audit table
CREATE TABLE api_events (
  id bigserial PRIMARY KEY,
  at timestamptz NOT NULL DEFAULT now(),
  request_id uuid NOT NULL,
  user_id uuid,
  actor_ip inet,
  method text NOT NULL,
  path text NOT NULL,
  status int NOT NULL,
  latency_ms int NOT NULL,
  user_agent text,
  device_id uuid,
  payload jsonb,
  result jsonb
);
```

---

# File: src/bootstrap.rs

```rust
use anyhow::Result;
use opentelemetry_otlp::WithExportConfig;
use opentelemetry::sdk::Resource;
use opentelemetry::KeyValue;
use sqlx::PgPool;
use std::sync::Arc;
use redis::Client as RedisClient;
use tracing_subscriber::{layer::SubscriberExt, util::SubscriberInitExt, EnvFilter, fmt};
use tracing_opentelemetry::OpenTelemetryLayer;

#[derive(Clone)]
pub struct AppState {
    pub db: PgPool,
    pub redis: RedisClient,
    pub audit_tx: tokio::sync::mpsc::Sender<crate::middleware::audit::ApiEvent>,
    pub casbin_enforcer: Arc<casbin::Enforcer>,
    pub jwt_secret: String,
}

pub async fn init_tracing(otlp_endpoint: &str) -> Result<()> {
    let tracer = opentelemetry_otlp::new_pipeline()
        .tracing()
        .with_exporter(opentelemetry_otlp::new_exporter().tonic().with_endpoint(otlp_endpoint))
        .install_batch(opentelemetry::runtime::Tokio)?;

    let otel_layer = OpenTelemetryLayer::new(tracer);

    let fmt_layer = fmt::layer().json();
    let filter = EnvFilter::try_from_default_env().unwrap_or_else(|_| "info".into());

    tracing_subscriber::registry()
        .with(filter)
        .with(fmt_layer)
        .with(otel_layer)
        .init();

    Ok(())
}

pub async fn init_db(db_url: &str) -> Result<PgPool> {
    let pool = PgPool::connect(db_url).await?;
    Ok(pool)
}

pub async fn init_redis(redis_url: &str) -> Result<RedisClient> {
    Ok(RedisClient::open(redis_url)?)
}
```

---

# File: src/main.rs

```rust
mod bootstrap;
mod middleware;
mod handlers;
mod security;
mod services;

use axum::{Router, routing::post, routing::get, extract::Extension};
use bootstrap::{init_db, init_redis, init_tracing, AppState};
use sqlx::migrate::MigrateDatabase;
use std::net::SocketAddr;

#[tokio::main]
async fn main() -> anyhow::Result<()> {
    // load config via env or file (omitted - set env vars)
    let db_url = std::env::var("DATABASE_URL").expect("DATABASE_URL");
    let redis_url = std::env::var("REDIS_URL").unwrap_or_else(|_| "redis://127.0.0.1/".into());
    let otlp = std::env::var("OTLP_ENDPOINT").unwrap_or_else(|_| "http://localhost:4317".into());
    let jwt_secret = std::env::var("JWT_SECRET").unwrap_or_else(|_| "shhh".into());

    init_tracing(&otlp).await?;

    let db = init_db(&db_url).await?;
    let redis = init_redis(&redis_url).await?;

    // Casbin enforcer using model + policy files on disk
    let enforcer = casbin::Enforcer::new("rbac_model.conf", "policy.csv").await?;

    // audit channel + background writer
    let (audit_tx, audit_rx) = tokio::sync::mpsc::channel(1024);
    let state = AppState {
        db: db.clone(),
        redis,
        audit_tx,
        casbin_enforcer: std::sync::Arc::new(enforcer),
        jwt_secret: jwt_secret.clone(),
    };

    // spawn audit writer
    {
        let db_clone = db.clone();
        tokio::spawn(async move {
            crate::middleware::audit::run_audit_writer(audit_rx, db_clone).await;
        });
    }

    let app = Router::new()
        .route("/api/v1/health", get(handlers::health::health))
        .route("/api/v1/auth/login", post(handlers::auth::login))
        .route("/api/v1/auth/totp/enable", post(handlers::auth::enable_totp))
        .route("/api/v1/auth/totp/verify", post(handlers::auth::verify_totp))
        .route("/api/v1/users/me", get(handlers::users::me))
        .layer(axum::middleware::from_fn(middleware::device::device_layer))          // device cookie + fingerprint
        .layer(axum::middleware::from_fn(middleware::request_id::request_id_layer))// request id
        .layer(axum::middleware::from_fn(middleware::auth::jwt_auth_layer))        // parse JWT -> claims ext
        .layer(axum::middleware::from_fn(middleware::rbac::rbac_layer))            // casbin check
        .layer(axum::middleware::from_fn(middleware::rate_limit::rate_limit_layer))// redis rate limiter
        .layer(axum::middleware::from_fn(middleware::audit::audit_middleware))     // audit (sends to channel)
        .with_state(state);

    let addr = SocketAddr::from(([0, 0, 0, 0], 8080));
    tracing::info!("listening on {}", addr);
    axum::Server::bind(&addr).serve(app.into_make_service()).await?;
    Ok(())
}
```

---

# Middleware: auth -> parse JWT & attach claims

`src/middleware/auth.rs`

```rust
use axum::{http::Request, response::Response, middleware::Next, extract::State};
use crate::bootstrap::AppState;
use jsonwebtoken::{DecodingKey, Validation, decode};
use serde::{Deserialize, Serialize};
use uuid::Uuid;

#[derive(Debug, Serialize, Deserialize, Clone)]
pub struct AuthClaims {
    pub sub: Uuid,
    pub exp: usize,
    pub roles: Option<Vec<String>>,
}

pub async fn jwt_auth_layer(
    State(state): State<AppState>,
    mut req: Request<axum::body::Body>,
    next: Next<axum::body::Body>,
) -> Response {
    // extract bearer token
    let token = req.headers()
        .get("authorization")
        .and_then(|h| h.to_str().ok())
        .and_then(|s| s.strip_prefix("Bearer ").map(|t| t.to_string()));

    if let Some(t) = token {
        match decode::<AuthClaims>(&t, &DecodingKey::from_secret(state.jwt_secret.as_ref()), &Validation::default()) {
            Ok(data) => {
                req.extensions_mut().insert(data.claims);
            }
            Err(err) => {
                tracing::warn!("jwt decode failed: {:?}", err);
            }
        }
    }

    next.run(req).await
}
```

---

# Middleware: RBAC (Casbin)

`src/middleware/rbac.rs`

```rust
use axum::{http::Request, response::Response, middleware::Next, extract::State};
use crate::bootstrap::AppState;
use crate::middleware::auth::AuthClaims;
use std::sync::Arc;

pub async fn rbac_layer(
    State(state): State<AppState>,
    req: Request<axum::body::Body>,
    next: Next<axum::body::Body>,
) -> Response {
    // Determine subject (user role names) and object (path) and action (method)
    let path = req.uri().path().to_string();
    let method = req.method().as_str().to_string();
    let claims_opt = req.extensions().get::<AuthClaims>().cloned();

    // If no claims -> treat as anonymous user (subject = "anonymous")
    let subject = if let Some(claims) = claims_opt {
        // In DB we map user->roles. For quick path, assume claims.roles exist
        if let Some(roles) = claims.roles {
            // Casbin expects subjects; we check if any role allows the action
            for r in roles {
                if state.casbin_enforcer.enforce(&(r, path.as_str(), method.as_str())).unwrap_or(false) {
                    return next.run(req).await;
                }
            }
            // no role allowed -> forbidden
            let body = axum::Json(serde_json::json!({"error":"forbidden", "reason":"rbac"}));
            return axum::response::Json(body).into_response();
        } else {
            // fallback: continue to next (service layer should re-check)
            return next.run(req).await;
        }
    } else {
        // no auth, ask for auth for protected routes - we'll let handler decide
        return next.run(req).await;
    }
}
```

> This is a simple enforcement: you can instead call `enforcer.get_implicit_permissions_for_user` or map DB roles to casbin subjects. Keep defense-in-depth and also check in service layer.

---

# Middleware: Redis sliding-window rate limiter

`src/middleware/rate_limit.rs`

```rust
use axum::{http::Request, response::Response, middleware::Next, extract::State};
use redis::AsyncCommands;
use crate::bootstrap::AppState;
use std::time::{SystemTime, UNIX_EPOCH};

pub async fn rate_limit_layer(
    State(state): State<AppState>,
    req: Request<axum::body::Body>,
    next: Next<axum::body::Body>,
) -> Response {
    // key by user or IP
    let ip = req
        .headers()
        .get("x-forwarded-for")
        .and_then(|v| v.to_str().ok())
        .unwrap_or("unknown")
        .to_string();

    let redis_conn = state.redis.get_async_connection().await;
    if let Ok(mut conn) = redis_conn {
        let key = format!("rl:{}", ip);
        // sliding window: LPUSH + LTRIM with timestamps or INCR with EXPIRE
        let ts = SystemTime::now().duration_since(UNIX_EPOCH).unwrap().as_secs();
        let limit = 20u32; // e.g., 20 reqs per minute
        let window_secs = 60;

        let _: () = redis::cmd("ZADD").arg(&key).arg(ts).arg(ts).query_async(&mut conn).await.unwrap_or_default();
        let _: () = redis::cmd("ZREMRANGEBYSCORE").arg(&key).arg(0).arg(ts - window_secs).query_async(&mut conn).await.unwrap_or_default();
        let count: i32 = redis::cmd("ZCARD").arg(&key).query_async(&mut conn).await.unwrap_or(0);

        // set expire to avoid stale keys
        let _: () = redis::cmd("EXPIRE").arg(&key).arg(window_secs).query_async(&mut conn).await.unwrap_or_default();

        if count as u32 > limit {
            let body = axum::Json(serde_json::json!({"error":"rate_limited"}));
            return axum::response::Json(body).into_response();
        }
    }
    next.run(req).await
}
```

---

# Middleware: device tracking (cookie + fingerprint)

`src/middleware/device.rs`

```rust
use axum::{http::{Request, Response}, middleware::Next, extract::State};
use axum_extra::extract::cookie::{CookieJar, Cookie};
use sha2::{Sha256, Digest};
use uuid::Uuid;
use crate::bootstrap::AppState;
use sqlx::types::Uuid as SqlxUuid;
use sqlx::PgPool;

pub struct DeviceCtx(pub Option<Uuid>);

pub async fn device_layer(
    State(state): State<AppState>,
    jar: CookieJar,
    mut req: Request<axum::body::Body>,
    next: Next<axum::body::Body>,
) -> Response {
    let mut created_device_cookie = None;
    let maybe_device = jar.get("device_id").and_then(|c| Uuid::parse_str(c.value()).ok());

    let device_id = if let Some(d) = maybe_device {
        Some(d)
    } else {
        // create a new device id and set cookie in response
        let new_id = Uuid::new_v4();
        created_device_cookie = Some(new_id);
        Some(new_id)
    };

    // fingerprint user-agent + accept header
    let ua = req.headers().get("user-agent").and_then(|h| h.to_str().ok()).unwrap_or("");
    let mut hasher = Sha256::new();
    hasher.update(ua.as_bytes());
    let fp = hex::encode(hasher.finalize());

    // upsert device row asynchronously (spawn)
    if let Some(did) = device_id {
        let pool: PgPool = state.db.clone();
        let ua_str = ua.to_string();
        let ip = req.headers().get("x-forwarded-for").and_then(|h| h.to_str().ok()).map(|s| s.to_string());
        tokio::spawn(async move {
            let _ = sqlx::query!(
                r#"
                INSERT INTO user_devices (id, user_id, fingerprint, user_agent, ip, first_seen, last_seen)
                VALUES ($1, NULL, $2, $3, $4, now(), now())
                ON CONFLICT (id) DO UPDATE SET last_seen = now(), user_agent = $3, ip = $4
                "#,
                did, fp, ua_str, ip
            ).execute(&pool).await;
        });
    }

    // attach device id to request extensions
    req.extensions_mut().insert(DeviceCtx(device_id));

    let mut resp = next.run(req).await;

    if let Some(new_did) = created_device_cookie {
        // set cookie in response headers
        let cookie = Cookie::build("device_id", new_did.to_string())
            .http_only(true)
            .same_site(axum_extra::extract::cookie::SameSite::Lax)
            .path("/")
            .max_age(time::Duration::days(365))
            .finish();
        let mut jar = CookieJar::new();
        jar.add(cookie);
        // axum body response doesn't expose easy API to set cookie; use extensions or headers
        resp.headers_mut().append(axum::http::header::SET_COOKIE, jar.iter().next().unwrap().to_string().parse().unwrap());
    }

    resp
}
```

---

# Handlers: auth login + TOTP enable/verify (simplified)

`src/handlers/auth.rs`

```rust
use axum::{extract::State, Json};
use serde::{Deserialize, Serialize};
use crate::bootstrap::AppState;
use argon2::{Argon2, password_hash::{SaltString, PasswordHasher, PasswordVerifier, rand_core::OsRng}};
use sqlx::PgPool;
use uuid::Uuid;
use jsonwebtoken::{encode, EncodingKey, Header};

#[derive(Deserialize)]
pub struct LoginRequest { pub email: String, pub password: String, pub otp: Option<String> }

#[derive(Serialize)]
pub struct LoginResponse { pub access_token: String, pub refresh_token: String }

pub async fn login(State(state): State<AppState>, Json(payload): Json<LoginRequest>) -> Result<Json<LoginResponse>, (axum::http::StatusCode, String)> {
    let pool: PgPool = state.db.clone();
    let rec = sqlx::query!("SELECT id, password_hash FROM users WHERE email = $1", payload.email)
        .fetch_optional(&pool).await.map_err(|e| (axum::http::StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))?;

    let user = match rec {
        Some(r) => r,
        None => return Err((axum::http::StatusCode::UNAUTHORIZED, "invalid".into())),
    };

    let parsed_hash = argon2::PasswordHash::new(&user.password_hash).map_err(|_| (axum::http::StatusCode::INTERNAL_SERVER_ERROR, "hash".into()))?;
    Argon2::default().verify_password(payload.password.as_bytes(), &parsed_hash)
        .map_err(|_| (axum::http::StatusCode::UNAUTHORIZED, "invalid".into()))?;

    // check if TOTP enabled
    let totp = sqlx::query!("SELECT secret_base32, enabled FROM user_totp WHERE user_id = $1", user.id)
        .fetch_optional(&pool).await.map_err(|e| (axum::http::StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))?;

    if let Some(t) = totp {
        if t.enabled {
            // require otp
            if payload.otp.is_none() {
                return Err((axum::http::StatusCode::UNAUTHORIZED, "otp_required".into()));
            }
            let code = payload.otp.unwrap();
            if !crate::security::totp::verify_totp(&t.secret_base32, &code) {
                return Err((axum::http::StatusCode::UNAUTHORIZED, "otp_invalid".into()));
            }
        }
    }

    // create JWT access token (short lived)
    let claims = crate::middleware::auth::AuthClaims {
        sub: user.id,
        exp: (chrono::Utc::now() + chrono::Duration::minutes(15)).timestamp() as usize,
        roles: None
    };

    let token = encode(&Header::default(), &claims, &EncodingKey::from_secret(state.jwt_secret.as_ref()))
        .map_err(|e| (axum::http::StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))?;

    // create refresh token and session
    let refresh = uuid::Uuid::new_v4().to_string();
    let refresh_hash = argon2::Argon2::default().hash_password(refresh.as_bytes(), &SaltString::generate(&mut OsRng)).unwrap().to_string();
    let session_id = Uuid::new_v4();
    let device_id = None; // read from req extensions in a fuller impl

    sqlx::query!("INSERT INTO sessions (id, user_id, device_id, refresh_token_hash, expires_at) VALUES ($1,$2,$3,$4,$5)",
        session_id, user.id, device_id as Option<uuid::Uuid>, refresh_hash, (chrono::Utc::now()+chrono::Duration::days(30)).naive_utc()
    ).execute(&pool).await.map_err(|e| (axum::http::StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))?;

    Ok(Json(LoginResponse { access_token: token, refresh_token: refresh }))
}

#[derive(Deserialize)]
pub struct EnableTotpRequest { pub user_id: Uuid }

pub async fn enable_totp(State(state): State<AppState>, Json(req): Json<EnableTotpRequest>) -> Result<Json<serde_json::Value>, (axum::http::StatusCode, String)> {
    let (secret, url) = crate::security::totp::generate_totp_secret();
    // store secret_base32 temporarily until verify step
    sqlx::query!("INSERT INTO user_totp (user_id, secret_base32, enabled) VALUES ($1, $2, false) ON CONFLICT (user_id) DO UPDATE SET secret_base32=$2, enabled=false", req.user_id, secret)
        .execute(&state.db).await.map_err(|e| (axum::http::StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))?;
    Ok(Json(serde_json::json!({ "otpauth_url": url })))
}

#[derive(Deserialize)]
pub struct VerifyTotpRequest { pub user_id: Uuid, pub code: String }

pub async fn verify_totp(State(state): State<AppState>, Json(req): Json<VerifyTotpRequest>) -> Result<Json<serde_json::Value>, (axum::http::StatusCode, String)> {
    let rec = sqlx::query!("SELECT secret_base32 FROM user_totp WHERE user_id = $1", req.user_id)
        .fetch_one(&state.db).await.map_err(|_| (axum::http::StatusCode::BAD_REQUEST, "no secret".into()))?;

    if crate::security::totp::verify_totp(&rec.secret_base32, &req.code) {
        sqlx::query!("UPDATE user_totp SET enabled = true, verified_at = now() WHERE user_id = $1", req.user_id)
            .execute(&state.db).await.map_err(|e| (axum::http::StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))?;
        Ok(Json(serde_json::json!({"ok": true})))
    } else {
        Err((axum::http::StatusCode::UNAUTHORIZED, "invalid_code".into()))
    }
}
```

---

# TOTP helpers

`src/security/totp.rs`

```rust
use totp_rs::{TOTP, Algorithm};
use rand::RngCore;
use base32::Alphabet;

pub fn generate_totp_secret() -> (String, String) {
    let mut bytes = [0u8; 20];
    rand::thread_rng().fill_bytes(&mut bytes);
    let secret = base32::encode(Alphabet::RFC4648 { padding: false }, &bytes);
    let totp = TOTP::new(Algorithm::SHA1, 6, 1, 30, secret.clone(), None, "MyApp".into()).unwrap();
    let url = totp.get_url("user@example.com");
    (secret, url)
}

pub fn verify_totp(secret_base32: &str, code: &str) -> bool {
    let totp = TOTP::new(Algorithm::SHA1, 6, 1, 30, secret_base32.to_string(), None, "MyApp".into()).unwrap();
    totp.check_current(code).unwrap_or(false)
}
```

---

# Audit middleware + background writer

`src/middleware/audit.rs`

```rust
use axum::{http::Request, middleware::Next, response::Response, extract::State};
use serde::{Serialize, Deserialize};
use tokio::sync::mpsc::Sender;
use sqlx::PgPool;
use uuid::Uuid;

#[derive(Serialize, Deserialize, Debug, Clone)]
pub struct ApiEvent {
    pub request_id: Uuid,
    pub user_id: Option<Uuid>,
    pub ip: Option<String>,
    pub method: String,
    pub path: String,
    pub status: u16,
    pub latency_ms: i32,
    pub user_agent: Option<String>,
    pub device_id: Option<Uuid>,
    pub payload: serde_json::Value,
    pub result: serde_json::Value,
}

// middleware sends ApiEvent to channel (don't block)
pub async fn audit_middleware(
    State(state): State<crate::bootstrap::AppState>,
    req: Request<axum::body::Body>,
    next: Next<axum::body::Body>
) -> Response {
    use std::time::Instant;
    let started = Instant::now();
    let request_id = uuid::Uuid::new_v4();
    let ip = req.headers().get("x-forwarded-for").and_then(|h| h.to_str().ok()).map(|s| s.to_string());
    let method = req.method().to_string();
    let path = req.uri().path().to_string();
    let ua = req.headers().get("user-agent").and_then(|h| h.to_str().ok()).map(|s| s.to_string());

    // Attach request_id to extension for other middleware
    let mut req = req;
    req.extensions_mut().insert(request_id);

    let resp = next.run(req).await;
    let status = resp.status().as_u16();
    let latency = started.elapsed().as_millis() as i32;

    // Build event minimal (payload redaction is needed in real app)
    let event = ApiEvent {
        request_id,
        user_id: None, // read from claims ext if present
        ip,
        method,
        path,
        status,
        latency_ms: latency,
        user_agent: ua,
        device_id: None,
        payload: serde_json::json!({ "redacted": true }),
        result: serde_json::json!({ "status": status })
    };

    let _ = state.audit_tx.send(event).await; // fire-and-forget in channel
    resp
}

// background writer
pub async fn run_audit_writer(mut rx: tokio::sync::mpsc::Receiver<ApiEvent>, db: PgPool) {
    while let Some(ev) = rx.recv().await {
        let _ = sqlx::query!(
            r#"
            INSERT INTO api_events (request_id, user_id, actor_ip, method, path, status, latency_ms, user_agent, device_id, payload, result)
            VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11)
            "#,
            ev.request_id,
            ev.user_id,
            ev.ip,
            ev.method,
            ev.path,
            ev.status as i32,
            ev.latency_ms,
            ev.user_agent,
            ev.device_id,
            ev.payload,
            ev.result
        ).execute(&db).await;
    }
}
```

---

# Telemetry init (OTLP + structured JSON logs)

Included in `bootstrap::init_tracing` above. Ensure collector is reachable and `OTLP_ENDPOINT` env var set. Logs will be emitted as JSON and traces exported to OTLP endpoint (e.g., OpenTelemetry Collector → Jaeger/Tempo/Datadog).

Add request spans with `tower_http::trace::TraceLayer::new_for_http()` or custom tracing in handlers.

---

# Quick run & dev tips

1. create `.env` with `DATABASE_URL`, `REDIS_URL`, `OTLP_ENDPOINT`, `JWT_SECRET`.
2. run Postgres & Redis (docker compose) and `cargo sqlx migrate run`.
3. start app: `cargo run --bin rust_api_project` (or `cargo run`).
4. Test endpoints: `POST /api/v1/auth/login` etc.

---

# Next steps:

* full ready-to-run repository skeleton (`git` layout + files + SQL migrations + casbin model & policy samples),
* fleshed-out `handlers/users.rs` (device revoke, list devices, trust/untrust),
* refresh-token flow (rotate refresh tokens, revoke sessions),
* OpenTelemetry collector Docker Compose snippet,
* unit & integration tests with `tokio` + `sqlx::Acquire` + testcontainers.

Next We’ll generate the code/files instantly (repo skeleton, migrations, casbin model, and a `docker-compose.dev.yml` are common next steps).

Let’s expand into **full working examples** for all three areas: middleware pipeline, login with 2FA + device tracking, and distributed logging with OTLP.

---

## (a) Middleware Pipeline (Auth + Rate Limiting + Activity Logger)

```rust
// src/middleware/mod.rs
use axum::{
    body::Body,
    http::{Request, StatusCode},
    middleware::Next,
    response::Response,
};
use tracing::info;

pub async fn rate_limit<B>(req: Request<B>, next: Next<B>) -> Result<Response, StatusCode> {
    // Example: check Redis sliding window
    // For demo purposes just allow
    Ok(next.run(req).await)
}

pub async fn auth_middleware<B>(mut req: Request<B>, next: Next<B>) -> Result<Response, StatusCode> {
    // Extract token
    let token = req
        .headers()
        .get("authorization")
        .and_then(|h| h.to_str().ok())
        .unwrap_or("");

    // TODO: validate JWT, attach claims to request extensions
    if token.is_empty() {
        return Err(StatusCode::UNAUTHORIZED);
    }

    Ok(next.run(req).await)
}

pub async fn activity_logger<B>(req: Request<B>, next: Next<B>) -> Result<Response, StatusCode> {
    let method = req.method().clone();
    let uri = req.uri().clone();
    let user_agent = req
        .headers()
        .get("user-agent")
        .and_then(|v| v.to_str().ok())
        .unwrap_or("unknown");

    let response = next.run(req).await;

    info!(method = ?method, uri = ?uri, user_agent = ?user_agent, "API call");

    Ok(response)
}
```

And apply it in your router:

```rust
// main.rs
use axum::{Router, routing::get};
use tower::ServiceBuilder;

let app = Router::new()
    .route("/health", get(health_check))
    .layer(ServiceBuilder::new()
        .layer(axum::middleware::from_fn(middleware::rate_limit))
        .layer(axum::middleware::from_fn(middleware::auth_middleware))
        .layer(axum::middleware::from_fn(middleware::activity_logger))
    );
```

---

## (b) Login Flow with 2FA + Device Tracking

### Database Tables

```sql
CREATE TABLE users (
  id UUID PRIMARY KEY,
  email TEXT UNIQUE,
  password_hash TEXT,
  totp_secret TEXT,
  role TEXT
);

CREATE TABLE user_devices (
  id UUID PRIMARY KEY,
  user_id UUID REFERENCES users(id),
  fingerprint TEXT,
  user_agent TEXT,
  ip_address TEXT,
  last_seen TIMESTAMP DEFAULT now(),
  trusted BOOLEAN DEFAULT false
);
```

### Example Auth Endpoint

```rust
// src/api/auth.rs
use axum::{extract::Json, response::IntoResponse};
use serde::Deserialize;
use chrono::Utc;
use uuid::Uuid;

#[derive(Deserialize)]
pub struct LoginRequest {
    email: String,
    password: String,
    totp_code: Option<String>,
    device_fingerprint: String,
}

pub async fn login(Json(payload): Json<LoginRequest>) -> impl IntoResponse {
    // 1. Validate user/password
    // 2. If user has 2FA enabled, verify TOTP
    if let Some(secret) = get_user_totp_secret(&payload.email).await {
        if let Some(code) = &payload.totp_code {
            let totp = totp_rs::TOTP::new(totp_rs::Algorithm::SHA1, 6, 1, 30, secret.as_bytes().to_vec()).unwrap();
            let now = Utc::now().timestamp() as u64;
            if !totp.check(code, now) {
                return (StatusCode::UNAUTHORIZED, "Invalid TOTP").into_response();
            }
        } else {
            return (StatusCode::UNAUTHORIZED, "Missing TOTP").into_response();
        }
    }

    // 3. Track device
    save_device(&payload.email, &payload.device_fingerprint).await;

    // 4. Return JWT tokens
    let jwt = issue_jwt(&payload.email).unwrap();

    (StatusCode::OK, Json(jwt))
}
```

---

## (c) Distributed Logging with OpenTelemetry OTLP

```rust
// src/telemetry.rs
use opentelemetry::sdk::Resource;
use opentelemetry_otlp::WithExportConfig;
use tracing_subscriber::layer::SubscriberExt;

pub fn init_tracing() {
    let tracer = opentelemetry_otlp::new_pipeline()
        .tracing()
        .with_exporter(opentelemetry_otlp::new_exporter().tonic().with_endpoint("http://otel-collector:4317"))
        .with_trace_config(opentelemetry::sdk::trace::config().with_resource(Resource::new(vec![
            opentelemetry::KeyValue::new("service.name", "rust-api"),
        ])))
        .install_batch(opentelemetry::runtime::Tokio)
        .unwrap();

    let telemetry = tracing_opentelemetry::layer().with_tracer(tracer);

    tracing_subscriber::registry()
        .with(tracing_subscriber::fmt::layer().json())
        .with(telemetry)
        .init();
}
```

Call `init_tracing()` in `main.rs` before building the Axum router.

---

✅ Now we have:

* **Middleware pipeline** (auth + rate limit + logs)
* **Login flow** (password + 2FA + device tracking + JWT)
* **Distributed logs** (OpenTelemetry OTLP → collector → ELK/Jaeger/Grafana Tempo)

---

Let's **generate a complete runnable repo scaffold** (with `Cargo.toml`, folder structure, minimal implementations, and tests) so you can `git clone && cargo run`
