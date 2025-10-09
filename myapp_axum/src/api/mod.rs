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
