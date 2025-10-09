# Rust API blueprint

a solid, “industry-grade” Rust API blueprint you can start from. It uses a clean, layered (hexagonal) architecture, strong typings, tracing/metrics, DB migrations, JWT auth, rate-limits, and production-friendly ops.

High-level stack:
    Runtime/web: axum (+ tower middlewares) or actix-web (pick one; I’ll show axum).
    Async runtime: tokio
    Config: config + serde (env/file layered)
    Logging/Tracing: tracing, tracing-subscriber, opentelemetry (OTLP)
    DB: sqlx (Postgres) + sqlx::migrate (or refinery/liquidator), connection pool
    Cache/Queues: redis (optional), deadpool-redis
    Auth: JWT (HMAC/RS256 via jsonwebtoken), optional OIDC (openidconnect)
    Validation: validator
    Testing: integration tests with testcontainers (or dockertest)
    Docs: OpenAPI via utoipa + utoipa-swagger-ui
    Security: tower-governor (rate limit), CORS, timeouts, request size limit
    Observability: /health & /ready, structured logs, request IDs, metrics
    Build/Ship: Cargo workspace, multi-stage Dockerfile, just/make, GitHub Actions

Workspace layout:
myapp/
├─ Cargo.toml                          # workspace members + common deps
├─ rust-toolchain.toml                 # pin toolchain
├─ justfile                            # or Makefile: dev tasks
├─ docker/
│  ├─ Dockerfile                       # multi-stage, distroless/alpine
│  └─ docker-compose.dev.yml           # pg/redis/otel-collector
├─ migrations/                         # sqlx migrations (*.sql)
│  ├─ 2025-10-01-001_init.sql
│  └─ ...
├─ config/
│  ├─ default.yaml
│  ├─ development.yaml
│  └─ production.yaml
├─ crates/
│  ├─ domain/                          # pure business logic
│  │  ├─ src/
│  │  │  ├─ mod.rs
│  │  │  ├─ user.rs                    # entities/value objects
│  │  │  └─ errors.rs
│  │  └─ Cargo.toml
│  ├─ infrastructure/                  # adapters: db, cache, email, oidc
│  │  ├─ src/
│  │  │  ├─ db/
│  │  │  │  ├─ mod.rs
│  │  │  │  ├─ pool.rs
│  │  │  │  └─ user_repo_sqlx.rs       # repo impl
│  │  │  ├─ cache/
│  │  │  ├─ telemetry/
│  │  │  └─ auth/
│  │  └─ Cargo.toml
│  ├─ application/                     # use-cases/services (ports)
│  │  ├─ src/
│  │  │  ├─ mod.rs
│  │  │  ├─ ports.rs                   # traits (repos, mailer, etc.)
│  │  │  └─ user_service.rs
│  │  └─ Cargo.toml
│  └─ http/                            # axum app (controllers, dto, middleware)
│     ├─ src/
│     │  ├─ main.rs
│     │  ├─ api/
│     │  │  ├─ mod.rs
│     │  │  ├─ users.rs                # handlers
│     │  │  └─ health.rs
│     │  ├─ dto/
│     │  │  ├─ user.rs
│     │  ├─ middleware/
│     │  │  ├─ auth.rs
│     │  │  ├─ trace.rs
│     │  │  └─ limits.rs
│     │  ├─ config.rs
│     │  ├─ routes.rs
│     │  ├─ error.rs                   # ApiError -> JSON problem
│     │  └─ telemetry.rs
│     └─ Cargo.toml
└─ tests/
   ├─ integration_users.rs             # testcontainers spin up pg/redis
   └─ smoke_health.rs

Security & robustness checklist:
    Auth: JWT middleware (RS256 for multi-service), rotate keys, short-lived access + refresh.
    Idempotency: For POST that mutate state, accept Idempotency-Key header; store hash+response for replay.
    Input hygiene: validator, max payload, timeouts, CORS allow-list, strict Content-Type.
    Pagination: cursor or limit/offset with sane caps (e.g., max 100).
    Observability: request IDs, structured logs (JSON), trace IDs propagated (traceparent), OTLP exporter.
    Health: /health (process) & /ready (db ping).
    Errors: single JSON schema (code, message), never leak internals.
    DB: migrations in CI, read/write timeouts, connection max lifetime, retry transient errors.
    Secrets: from env/secret store, never in repo.
    CI: fmt, clippy, tests, sqlx prepare for offline builds.

Variations:
    Actix-Web: swap axum + tower for actix-web, actix-cors, actix-governor. Structure remains the same.
    ORM: prefer sqlx for compile-time checked SQL; if you want an ORM, use SeaORM.
    OIDC: use openidconnect to validate RS256 tokens from your IdP (Keycloak/Auth0).
    Background jobs: simple tokio::spawn + durable outbox table; or apalis for job queues.

Add/confirm deps (workspace-level):

```toml
# Cargo.toml (workspace.dependencies)
tower-governor = "0.4"                    # rate limiting
headers = "0.4"
axum-extra = { version = "0.9", features = ["cookie"] }

# RBAC & auth
jsonwebtoken = "9"
argon2 = "0.5"
totp-rs = { version = "5", features = ["otpauth"] }  # TOTP 2FA
rand = "0.8"
base32 = "0.5"

# Telemetry & distributed logs
tracing = "0.1"
tracing-subscriber = { version = "0.3", features = ["env-filter", "json"] }
opentelemetry = "0.24"
opentelemetry-otlp = "0.17"
tracing-opentelemetry = "0.26"

# Persistence
sqlx = { version = "0.7", features = ["runtime-tokio", "postgres", "uuid", "time", "migrate", "json"] }

# Utilities
user-agent-parser = "0.7"
sha2 = "0.10"
```

Database schema (migrations):

```sql
-- roles & permissions
CREATE TABLE roles (
  id uuid PRIMARY KEY,
  name text UNIQUE NOT NULL,           -- e.g., admin, editor, viewer
  description text
);

CREATE TABLE permissions (
  id uuid PRIMARY KEY,
  name text UNIQUE NOT NULL,           -- e.g., "user:read", "user:create", "billing:refund"
  description text
);

CREATE TABLE role_permissions (
  role_id uuid REFERENCES roles(id) ON DELETE CASCADE,
  permission_id uuid REFERENCES permissions(id) ON DELETE CASCADE,
  PRIMARY KEY (role_id, permission_id)
);

CREATE TABLE user_roles (
  user_id uuid REFERENCES users(id) ON DELETE CASCADE,
  role_id uuid REFERENCES roles(id) ON DELETE CASCADE,
  PRIMARY KEY (user_id, role_id)
);

-- API activity / audit logs
CREATE TABLE api_events (
  id bigserial PRIMARY KEY,
  at timestamptz NOT NULL DEFAULT now(),
  request_id uuid NOT NULL,                -- from request-id middleware
  user_id uuid,                            -- nullable (public endpoints)
  actor_ip inet,
  method text NOT NULL,
  path text NOT NULL,
  status int NOT NULL,
  latency_ms int NOT NULL,
  user_agent text,
  device_id uuid,                          -- from device tracking
  payload jsonb,                           -- redacted snapshot (see policy)
  result   jsonb                           -- redacted snapshot (see policy)
);

-- Idempotency support (optional but recommended)
CREATE TABLE idempotency (
  id text PRIMARY KEY,                     -- Idempotency-Key
  created_at timestamptz NOT NULL DEFAULT now(),
  method text NOT NULL,
  path text NOT NULL,
  user_id uuid,
  response_status int,
  response_body bytea
);

-- 2FA (TOTP) & recovery codes
CREATE TABLE user_totp (
  user_id uuid PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  secret_base32 text NOT NULL,             -- store as base32, encrypt at rest if possible
  enabled boolean NOT NULL DEFAULT false,
  verified_at timestamptz
);

CREATE TABLE user_recovery_codes (
  user_id uuid REFERENCES users(id) ON DELETE CASCADE,
  code_hash text NOT NULL,                 -- hash with Argon2
  used boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT now()
);

-- Device tracking
CREATE TABLE user_devices (
  id uuid PRIMARY KEY,
  user_id uuid REFERENCES users(id) ON DELETE CASCADE,
  first_seen timestamptz NOT NULL DEFAULT now(),
  last_seen timestamptz NOT NULL DEFAULT now(),
  ip inet,
  ua text,
  ua_fingerprint text,                     -- hash(ua + platform + accept headers)
  is_trusted boolean NOT NULL DEFAULT false,
  location jsonb                           -- optional (geoip)
);

-- Sessions / refresh tokens tied to devices
CREATE TABLE sessions (
  id uuid PRIMARY KEY,
  user_id uuid REFERENCES users(id) ON DELETE CASCADE,
  device_id uuid REFERENCES user_devices(id) ON DELETE CASCADE,
  refresh_token_hash text NOT NULL,        -- Argon2
  created_at timestamptz NOT NULL DEFAULT now(),
  expires_at timestamptz NOT NULL,
  revoked boolean NOT NULL DEFAULT false
);
```
Rate limiting (global + per-route): Keep your existing tower-governor setup and add path-based configs where needed.

```rust
// routes.rs
use tower_governor::{GovernorLayer, governor::GovernorConfigBuilder};

pub fn build_router(state: AppState, cfg: &AppConfig) -> anyhow::Result<Router> {
    let global_rl = GovernorConfigBuilder::default()
        .per_second(10)
        .burst_size(40)
        .finish().unwrap();

    let auth_rl = GovernorConfigBuilder::default()
        .per_second(3).burst_size(10)
        .finish().unwrap();

    let auth_api = Router::new()
        .route("/auth/login", post(login))
        .route("/auth/totp/enable", post(enable_totp))
        .route("/auth/totp/verify", post(verify_totp))
        .route("/auth/logout", post(logout))
        .layer(GovernorLayer::new(&auth_rl));

    let api_v1 = Router::new()
        .merge(auth_api)
        .route("/users", post(create_user).get(list_users))
        .route("/users/:id", get(get_user).delete(delete_user))
        .layer(auth_layer(cfg)) // JWT/OIDC
        ;

    Ok(Router::new()
        .nest("/api/v1", api_v1)
        .with_state(state)
        .layer(common_http_layers(cfg)?)       // CORS/trace/timeout/request-id
        .layer(GovernorLayer::new(&global_rl)))// global limiter
}
```

RBAC middleware & enforcement: Model: assign users → roles; roles → permissions; handlers declare required permissions.

```rust
// application/ports.rs
#[async_trait::async_trait]
pub trait RbacRepo {
    async fn user_permissions(&self, user_id: Uuid) -> anyhow::Result<Vec<String>>;
}

// http/middleware/rbac.rs
use axum::{http::StatusCode, middleware::Next, response::Response};
use axum::extract::State;
use std::sync::Arc;

#[derive(Clone)]
pub struct RequirePerm(pub &'static str);

pub async fn rbac_guard(
    State(app): State<AppState>,
    claims: AuthClaims,           // parsed from JWT in auth layer
    perm: RequirePerm,
    req: axum::http::Request<axum::body::Body>,
    next: Next,
) -> Result<Response, (StatusCode, String)> {
    let perms = app.repos.rbac.user_permissions(claims.sub).await
        .map_err(|_| (StatusCode::INTERNAL_SERVER_ERROR, "rbac".into()))?;

    if perms.iter().any(|p| p == perm.0) {
        Ok(next.run(req).await)
    } else {
        Err((StatusCode::FORBIDDEN, "forbidden".into()))
    }
}
```

For complex policies (ABAC/row-level), graduate to a policy engine (e.g., Oso / Casbin). Start with RBAC tables above; it’s fast and simple.

Distributed logging (structured + traces):
Initialize tracing to OTLP (OpenTelemetry) -> your collector (OTel Collector, Tempo, New Relic, Datadog, etc.).
Keep JSON logs to stdout for ELK/Fluent Bit trails.

```rust
// http/telemetry.rs
use opentelemetry::{global, sdk::{trace, Resource}, KeyValue};
use opentelemetry_otlp::WithExportConfig;
use tracing_subscriber::{EnvFilter, fmt, layer::SubscriberExt, util::SubscriberInitExt};
use tracing_opentelemetry::OpenTelemetryLayer;

pub fn init_telemetry(cfg: &Telemetry) -> anyhow::Result<()> {
    let tracer = opentelemetry_otlp::new_pipeline()
        .tracing()
        .with_trace_config(trace::config().with_resource(Resource::new(vec![
            KeyValue::new("service.name", "myapp-api"),
            KeyValue::new("service.version", env!("CARGO_PKG_VERSION")),
        ])))
        .with_exporter(opentelemetry_otlp::new_exporter().tonic().with_endpoint(&cfg.otlp_endpoint))
        .install_batch(opentelemetry::runtime::Tokio)?;

    let otel = OpenTelemetryLayer::new(tracer);

    let fmt_layer = fmt::layer().json().with_current_span(true);
    let filter = EnvFilter::try_from_default_env()
        .unwrap_or_else(|_| "info,tower_http=info,myapp=debug".into());

    tracing_subscriber::registry()
        .with(filter)
        .with(fmt_layer)
        .with(otel)
        .init();

    Ok(())
}
```

Every request will have a request_id + trace_id. Ensure your TraceLayer adds them to logs and response headers.

API activity logs (audit trail): Emit a redacted audit row per request. Use a Layer that measures latency, captures user/device, and inserts asynchronously to DB (via an internal channel to avoid request latency).

```rust
// http/middleware/audit.rs
use axum::{body::to_bytes, http::Request, response::Response};
use tower_http::trace::{MakeSpan, OnResponse};
use std::time::Instant;

#[derive(Clone)]
pub struct AuditSender(pub tokio::sync::mpsc::Sender<ApiEvent>);

#[derive(serde::Serialize)]
pub struct ApiEvent {
  pub request_id: uuid::Uuid,
  pub user_id: Option<uuid::Uuid>,
  pub device_id: Option<uuid::Uuid>,
  pub ip: Option<std::net::IpAddr>,
  pub method: String,
  pub path: String,
  pub status: u16,
  pub latency_ms: i32,
  pub user_agent: Option<String>,
  pub payload: serde_json::Value,
  pub result: serde_json::Value,
}

pub async fn audit_layer<B>(
    State(app): State<AppState>,
    mut req: Request<B>,
    next: axum::middleware::Next<B>,
) -> Response {
    let started = Instant::now();
    let (parts, body) = req.into_parts();

    // Optional: clone/redact request JSON body (size-limited)
    let payload = serde_json::json!({"redacted": true});

    let req_id = parts.extensions.get::<RequestId>().map(|x| x.0).unwrap_or_default();
    let user_id = parts.extensions.get::<AuthClaims>().map(|c| c.sub);
    let device_id = parts.extensions.get::<DeviceCtx>().and_then(|d| d.device_id);
    let ip = parts.extensions.get::<ClientIp>().map(|c| c.0);

    let req_method = parts.method.to_string();
    let req_path = parts.uri.path().to_string();
    let ua = parts.headers.get(axum::http::header::USER_AGENT)
        .and_then(|v| v.to_str().ok()).map(|s| s.to_owned());

    let req = Request::from_parts(parts, body);
    let resp = next.run(req).await;
    let status = resp.status().as_u16();
    let elapsed = started.elapsed().as_millis() as i32;

    // Optional: capture trimmed/hashed response
    let result = serde_json::json!({"status": status});

    let _ = app.audit_tx.send(ApiEvent {
        request_id: req_id,
        user_id,
        device_id,
        ip,
        method: req_method,
        path: req_path,
        status,
        latency_ms: elapsed,
        user_agent: ua,
        payload,
        result,
    }).await;

    resp
}

Background writer:

// infrastructure/telemetry/audit_writer.rs
pub async fn run_audit_writer(mut rx: mpsc::Receiver<ApiEvent>, db: PgPool) {
    while let Some(ev) = rx.recv().await {
        let _ = sqlx::query!(
            r#"INSERT INTO api_events
               (request_id, user_id, device_id, actor_ip, method, path, status, latency_ms, user_agent, payload, result)
               VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11)"#,
            ev.request_id,
            ev.user_id,
            ev.device_id,
            ev.ip.map(|ip| ip.to_string()),   // or cast to INET with Pg
            ev.method,
            ev.path,
            ev.status as i32,
            ev.latency_ms,
            ev.user_agent,
            serde_json::to_value(&ev.payload).unwrap(),
            serde_json::to_value(&ev.result).unwrap()
        ).execute(&db).await;
    }
}
```

Redaction policy: never log secrets, passwords, tokens, full PII. Log hashed identifiers when necessary. Keep an allowlist of fields to store.
Two-factor authentication (TOTP)
Enable flow (POST /auth/totp/enable):
Generate secret + OTPAuth URL + QR for the client.
Store secret (base32) for user (disabled).
Client verifies with a 6-digit code → if valid, set enabled=true.

```rust
// application/auth/totp.rs
use totp_rs::{Algorithm, TOTP};
use rand::RngCore;

pub fn generate_totp_secret() -> (String, String) {
    let mut bytes = [0u8; 32];
    rand::thread_rng().fill_bytes(&mut bytes);
    let secret = base32::encode(base32::Alphabet::RFC4648 { padding: false }, &bytes);
    let totp = TOTP::new(Algorithm::SHA1, 6, 1, 30, secret.clone(), None, "MyApp".into()).unwrap();
    let url = totp.get_url("user@example.com"); // client can render as QR
    (secret, url)
}

pub fn verify_totp(secret_base32: &str, code: &str) -> bool {
    let totp = TOTP::new(Algorithm::SHA1, 6, 1, 30, secret_base32.to_string(), None, "MyApp".into()).unwrap();
    totp.check_current(code).unwrap_or(false)
}
```

Login flow (with device tracking below):
Step 1: Validate username/password.
If user_totp.enabled → require otp_code (or a trusted device cookie).
If OTP correct, issue tokens & set device cookie (see next section).
Recovery codes: generate ~10 one-time codes (store hashed), allow using one when OTP unavailable.
Device tracking & “trusted device”
Goal: Bind sessions to a device and mark a device as “trusted” (skip OTP for N days).
Server steps on successful login:
Extract fingerprint: IP + hashed UA + (optionally) client-provided device_id.
Upsert user_devices row (first_seen / last_seen).
Create sessions row bound to (user_id, device_id); issue refresh token (store hash).
Set a signed, HttpOnly cookie device_id (UUID), long TTL.
If 2FA enabled and device not trusted → demand OTP once and then set is_trusted=true (or a signed “trusted until” cookie + DB flag).

```rust
// http/middleware/device.rs
use sha2::{Digest, Sha256};
use axum_extra::extract::cookie::{Cookie, CookieJar};

#[derive(Clone)]
pub struct DeviceCtx { pub device_id: Option<Uuid> }

pub async fn device_layer<B>(
    State(app): State<AppState>,
    jar: CookieJar,
    mut req: Request<B>,
    next: axum::middleware::Next<B>,
) -> Response {
    let mut device_id = jar.get("device_id").and_then(|c| Uuid::parse_str(c.value()).ok());

    // Create device if missing
    if device_id.is_none() {
        device_id = Some(Uuid::new_v4());
        // mark in response cookie later
    }

    // fingerprint UA
    let ua = req.headers().get(axum::http::header::USER_AGENT).and_then(|h| h.to_str().ok()).unwrap_or("");
    let fp = {
        let mut hasher = Sha256::new();
        hasher.update(ua.as_bytes());
        format!("{:x}", hasher.finalize())
    };

    req.extensions_mut().insert(DeviceCtx { device_id });
    req.extensions_mut().insert(ua.to_string());

    let resp = next.run(req).await;

    // set cookie if we created one
    let mut resp = resp;
    if let Some(id) = device_id {
        let cookie = Cookie::build(("device_id", id.to_string()))
            .http_only(true).same_site(axum_extra::extract::cookie::SameSite::Lax)
            .path("/").max_age(time::Duration::days(180))
            .build();
        let jar = jar.add(cookie);
        resp.extensions_mut().insert(jar);
    }
    resp
}

Marking trusted: after OTP success, set user_devices.is_trusted = true. On each request, if 2FA enabled and !is_trusted, endpoints requiring elevation should reject (or force re-challenge).

Security glue (auth layer + idempotency):
JWT auth layer: parse Authorization: Bearer, attach AuthClaims to extensions (contains sub, roles, session_id, device_id).
Idempotency: accept Idempotency-Key on mutating POST/PUT; store key + response on first success, replay on duplicates.

// http/middleware/idempotency.rs
// ... read header, look up key in table, short-circuit or store on success
```

Operational policies (what “industry-grade” means here)
Rate limits:
Global and per-route limits.
Optionally per-user Redis-backed sliding window (more fair than token bucket).
RBAC:
Central permission constants, enforced via middleware + in service layer for “defense in depth”.
Admin surface to manage roles/permissions with audit entries.
Distributed logs:
JSON logs to stdout (ingested by Fluent Bit/Filebeat) and traces/spans to OTLP.
Request IDs in logs + responses.
API activity logs:
Async insert, capped payload (<= 8KB), field-level redaction.
Retention policy + partitioning (e.g., monthly partitions).

2FA:
TOTP with drift tolerance (±1 step).
Recovery codes (one-time), device trust revocation UI.
Device tracking:
Show user a “Your devices” page, allow revoke → invalidate sessions for that device.
Rolling last_seen, IP/UA changes emit security event.

Config example:

```yaml
security:
  jwt_alg: "RS256"
  jwks_url: ""               # or local keys
  totp_required_roles: ["admin"]  # enforce 2FA for these roles
  trusted_device_ttl_days: 90

audit:
  enabled: true
  max_payload_bytes: 8192
  redact_fields: ["password", "token", "secret", "authorization"]

rate_limit:
  global_rps: 10
  global_burst: 40
  auth_rps: 3
  auth_burst: 10

telemetry:
  json_logs: true
  otlp_endpoint: "http://otel-collector:4317"
```
