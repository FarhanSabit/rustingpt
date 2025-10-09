use axum::{Router};
use crates_http::{routes::build_router, config::AppConfig, telemetry::init_telemetry}; // if you export modules
use tracing::info;

#[tokio::main]
async fn main() -> anyhow::Result<()> {
    dotenvy::dotenv().ok();
    let cfg = AppConfig::from_env()?;
    let _guard = init_telemetry(&cfg.telemetry)?;

    let state = crates_infrastructure::db::pool::build_state(&cfg).await?;
    sqlx::migrate!("./migrations").run(&state.db).await?;

    let app = build_router(state, &cfg)?;
    let listener = tokio::net::TcpListener::bind((cfg.http.host.as_str(), cfg.http.port)).await?;
    info!(addr=?listener.local_addr()?, "server.start");
    axum::serve(listener, app).with_graceful_shutdown(shutdown_signal()).await?;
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
impl From<anyhow::Error> for ApiError {
    fn from(e: anyhow::Error) -> Self { ApiError::Internal(e) }
}
impl From<sqlx::Error> for ApiError {
    fn from(e: sqlx::Error) -> Self {
        match e {
            sqlx::Error::RowNotFound => ApiError::NotFound("record not found".into()),
            _ => ApiError::Internal(e.into()),
        }
    }
}
impl From<jsonwebtoken::errors::Error> for ApiError {
    fn from(e: jsonwebtoken::errors::Error) -> Self {
        match e.kind() {
            jsonwebtoken::errors::ErrorKind::InvalidToken |
            jsonwebtoken::errors::ErrorKind::InvalidIssuer |
            jsonwebtoken::errors::ErrorKind::ExpiredSignature => ApiError::Unauthorized,
            _ => ApiError::Internal(e.into()),
        }
    }
}
impl From<serde_json::Error> for ApiError {
    fn from(e: serde_json::Error) -> Self { ApiError::BadRequest(e.to_string()) }
}
impl From<axum::extract::rejection::JsonRejection> for ApiError {
    fn from(e: axum::extract::rejection::JsonRejection) -> Self { ApiError::BadRequest(e.to_string()) }
}
impl From<axum::extract::rejection::PathRejection> for ApiError {
    fn from(e: axum::extract::rejection::PathRejection) -> Self { ApiError::BadRequest(e.to_string()) }
}
impl From<axum::extract::rejection::QueryRejection> for ApiError {
    fn from(e: axum::extract::rejection::QueryRejection) -> Self { ApiError::BadRequest(e.to_string()) }
}
impl From<axum::extract::rejection::TypedHeaderRejection> for ApiError {
    fn from(e: axum::extract::rejection::TypedHeaderRejection) -> Self { ApiError::BadRequest(e.to_string()) }
}
impl From<axum::extract::rejection::ExtensionRejection> for ApiError {
    fn from(e: axum::extract::rejection::ExtensionRejection) -> Self { ApiError::Internal(e.into()) }
}
impl From<axum::extract::rejection::RequestRejection> for ApiError {
    fn from(e: axum::extract::rejection::RequestRejection) -> Self { ApiError::BadRequest(e.to_string()) }
}
impl From<axum::extract::rejection::StateRejection> for ApiError {
    fn from(e: axum::extract::rejection::StateRejection) -> Self { ApiError::Internal(e.into()) }
}
impl From<axum::extract::rejection::FormRejection> for ApiError {
    fn from(e: axum::extract::rejection::FormRejection) -> Self { ApiError::BadRequest(e.to_string()) }
}
impl From<axum::extract::rejection::MultipartRejection> for ApiError {
    fn from(e: axum::extract::rejection::MultipartRejection) -> Self { ApiError::BadRequest(e.to_string()) }
}
impl From<axum::extract::rejection::HeaderRejection> for ApiError {
    fn from(e: axum::extract::rejection::HeaderRejection) -> Self { ApiError::BadRequest(e.to_string()) }
}
impl From<axum::extract::rejection::CookieRejection> for ApiError {
    fn from(e: axum::extract::rejection::CookieRejection) -> Self { ApiError::BadRequest(e.to_string()) }
}
impl From<axum::extract::rejection::JsonContentTypeRejection> for ApiError {
    fn from(e: axum::extract::rejection::JsonContentTypeRejection) -> Self { ApiError::BadRequest(e.to_string()) }
}
impl From<axum::extract::rejection::BytesRejection> for ApiError {
    fn from(e: axum::extract::rejection::BytesRejection) -> Self { ApiError::BadRequest(e.to_string()) }
}
impl From<axum::extract::rejection::RawBodyRejection> for ApiError {
    fn from(e: axum::extract::rejection::RawBodyRejection) -> Self { ApiError::BadRequest(e.to_string()) }
}
impl From<axum::extract::rejection::TypedHeaderParseError> for ApiError {
    fn from(e: axum::extract::rejection::TypedHeaderParseError) -> Self { ApiError::BadRequest(e.to_string()) }
}
impl From<axum::extract::rejection::FormContentTypeRejection> for ApiError {
    fn from(e: axum::extract::rejection::FormContentTypeRejection) -> Self { ApiError::BadRequest(e.to_string()) }
}
impl From<axum::extract::rejection::MultipartContentTypeRejection> for ApiError {
    fn from(e: axum::extract::rejection::MultipartContentTypeRejection) -> Self { ApiError::BadRequest(e.to_string()) }
}
impl From<axum::extract::rejection::HeaderParseError> for ApiError {
    fn from(e: axum::extract::rejection::HeaderParseError) -> Self { ApiError::BadRequest(e.to_string()) }
}
impl From<axum::extract::rejection::CookieParseError> for ApiError {
    fn from(e: axum::extract::rejection::CookieParseError) -> Self { ApiError::BadRequest(e.to_string()) }
}
impl From<axum::extract::rejection::QueryParseError> for ApiError {
    fn from(e: axum::extract::rejection::QueryParseError) -> Self { ApiError::BadRequest(e.to_string()) }
}
impl From<axum::extract::rejection::PathParseError> for ApiError {
    fn from(e: axum::extract::rejection::PathParseError) -> Self { ApiError::BadRequest(e.to_string()) }
}
impl From<axum::extract::rejection::FormParseError> for ApiError {
    fn from(e: axum::extract::rejection::FormParseError) -> Self { ApiError::BadRequest(e.to_string()) }
}
impl From<axum::extract::rejection::MultipartParseError> for ApiError {
    fn from(e: axum::extract::rejection::MultipartParseError) -> Self { ApiError::BadRequest(e.to_string()) }
}
impl From<axum::extract::rejection::BytesParseError> for ApiError {
    fn from(e: axum::extract::rejection::BytesParseError) -> Self { ApiError::BadRequest(e.to_string()) }
}
impl From<axum::extract::rejection::RawBodyParseError> for ApiError {
    fn from(e: axum::extract::rejection::RawBodyParseError) -> Self { ApiError::BadRequest(e.to_string()) }
}
impl From<axum::extract::rejection::StateParseError> for ApiError {
    fn from(e: axum::extract::rejection::StateParseError) -> Self { ApiError::Internal(e.into()) }
}
impl From<axum::extract::rejection::RequestParseError> for ApiError {
    fn from(e: axum::extract::rejection::RequestParseError) -> Self { ApiError::BadRequest(e.to_string()) }
}
impl From<axum::extract::rejection::ExtensionParseError> for ApiError {
    fn from(e: axum::extract::rejection::ExtensionParseError) -> Self { ApiError::Internal(e.into()) }
}