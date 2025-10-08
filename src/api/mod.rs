use axum::{Router};
pub mod auth; pub mod totp;
use auth::*; use totp::*;
use utoipa::OpenApi;
use crate::state::AppState;
pub fn router(state: AppState) -> Router {
    Router::new()
        .route("/login", axum::routing::post(move |r| auth::login(r, state.clone())))
        .route("/refresh", axum::routing::post(move |r| auth::refresh(r, state.clone())))
        .route("/totp/enroll", axum::routing::post(move |r| totp::enroll(r, state.clone())))
        .route("/totp/verify", axum::routing::post(move |r| totp::verify(r, state.clone())))
}
#[derive(OpenApi)]
#[openapi(paths(auth::login, auth::refresh, totp::enroll, totp::verify))]
pub struct ApiDoc;
