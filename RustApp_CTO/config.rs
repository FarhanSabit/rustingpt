#[derive(serde::Deserialize, Clone)]
pub struct AppConfig { pub http: Http, pub db: Db, pub security: Security, pub telemetry: Telemetry }
impl AppConfig {
    pub fn from_env() -> anyhow::Result<Self> {
        let cfg = config::Config::builder()
            .add_source(config::File::with_name("config/default").required(false))
            .add_source(config::Environment::with_prefix("APP").separator("__"))
            .build()?;
        Ok(cfg.try_deserialize()?)
    }
}
#[derive(serde::Deserialize, Clone)]
pub struct Http { pub host: String, pub port: u16 }
#[derive(serde::Deserialize, Clone)]
pub struct Db { pub url: String }
#[derive(serde::Deserialize, Clone)]
pub struct Security { pub jwt_secret: String, pub oidc_issuer: Option<String>, pub oidc_audience: Option<String> }
#[derive(serde::Deserialize, Clone)]
pub struct Telemetry { pub jaeger_endpoint: Option<String>, pub service_name: String }
use opentelemetry::sdk::trace as sdktrace;
pub fn init_telemetry(cfg: &Telemetry) -> anyhow::Result<sdktrace::Tracer> {
    let tracer = if let Some(ep) = &cfg.jaeger_endpoint {
        opentelemetry_jaeger::new_pipeline()
            .with_service_name(cfg.service_name.as_str())
            .with_agent_endpoint(ep.as_str())
            .install_batch(opentelemetry::runtime::Tokio)?
    } else {
        opentelemetry::sdk::trace::TracerProvider::builder()
            .with_simple_exporter(opentelemetry::sdk::export::trace::stdout::new_pipeline().install_simple())
            .build()
            .versioned_tracer(
                cfg.service_name.as_str(),
                Some(env!("CARGO_PKG_VERSION")),
                None,
            )
    };
    let telemetry = tracing_opentelemetry::layer().with_tracer(tracer.clone());
    let subscriber = tracing_subscriber::registry()
        .with(tracing_subscriber::EnvFilter::from_default_env())
        .with(tracing_subscriber::fmt::layer())
        .with(telemetry);
    tracing::subscriber::set_global_default(subscriber)?;
    Ok(tracer)
}
use crates_http::config::Telemetry;
use opentelemetry::sdk::trace as sdktrace;
use tracing_opentelemetry;
use tracing_subscriber;
use axum::serve;
use axum::routing::get;
use axum::Router;
use std::net::SocketAddr;
use tokio::net::TcpListener;
use crates_http::routes::build_router;
use crates_infrastructure::db::pool::build_state;
use crates_http::config::AppConfig;
use tracing::info;
use sqlx::migrate;;
#[tokio::main]
async fn main() -> anyhow::Result<()> {
    dotenvy::dotenv().ok();
    let cfg = AppConfig::from_env()?;
    let _guard = init_telemetry(&cfg.telemetry)?;

    let state = build_state(&cfg).await?;
    sqlx::migrate!("./migrations").run(&state.db).await?;

    let app = build_router(state, &cfg)?;
    let listener = TcpListener::bind((cfg.http.host.as_str(), cfg.http.port)).await?;
    info!(addr=?listener.local_addr()?, "server.start");
    serve(listener, app).with_graceful_shutdown(shutdown_signal()).await?;
    Ok(())
}
async fn shutdown_signal() {
    use tokio::signal;
    let _ = signal::ctrl_c().await;
    tracing::info!("shutdown");
// use tokio::signal::unix::{signal, SignalKind};
// async fn shutdown_signal() {
//     let mut sigterm = signal(SignalKind::terminate()).unwrap();
//     tokio::select! {
//         _ = signal::ctrl_c() => {},
//         _ = sigterm.recv() => {},
//     }
//     tracing::info!("signal received, starting graceful shutdown");
}
use axum::{http::StatusCode, response::{IntoResponse, Response}, Json};
use serde::Serialize;
#[derive(Debug, Serialize)]
pub struct ApiErrorBody { code: &'static str, message: String }
pub enum ApiError {
    NotFound(String),
    BadRequest(String),
    Unauthorized,
    Internal(anyhow::Error),
}
impl IntoResponse for ApiError {
    fn into_response(self) -> Response {
        match self {
            ApiError::NotFound(m) =>
                (StatusCode::NOT_FOUND, Json(ApiErrorBody{ code: "not_found", message: m})).into_response(),
            ApiError::BadRequest(m) =>
                (StatusCode::BAD_REQUEST, Json(ApiErrorBody{ code: "bad_request", message: m})).into_response(),
            ApiError::Unauthorized =>
                (StatusCode::UNAUTHORIZED, Json(ApiErrorBody{ code: "unauthorized", message: "invalid or missing credentials".into()})).into_response(),
            ApiError::Internal(e) => {
                tracing::error!(err=?e, "internal");
                (StatusCode::INTERNAL_SERVER_ERROR, Json(ApiErrorBody{ code: "internal", message: "internal error".into()})).into_response()
            }
        }
    }
}
use axum::{extract::{State, Path}, Json};
use crate::domain::user::User;
use crate::dto::user::CreateUserRequest;
use crate::error::ApiError;
use crate::AppState;
    pub async fn create_user(
        State(app): State<AppState>,
        Json(req): Json<CreateUserRequest>,
    ) -> Result<Json<User>, ApiError> {
        let new = NewUser { email: req.email, name: req.name };
        let created = app.services.user.register(new).await.map_err(ApiError::Internal)?;
        Ok(Json(created))
    pub async fn get_user(
        State(app): State<AppState>,
        Path(id): Path<i64>,
    ) -> Result<Json<User>, ApiError> {
        let user = app.services.user.get(id).await?;
        Ok(Json(user))
    }
    pub async fn list_users(
        State(app): State<AppState>,
    ) -> Result<Json<Vec<User>>, ApiError> {
        let users = app.services.user.list().await?;
        Ok(Json(users))
    }
    impl From<anyhow::Error> for ApiError {
        fn from(e: anyhow::Error) -> Self { ApiError::Internal(e) }
    }
}
