use axum::{extract::State, http::Request, middleware::Next, response::IntoResponse, http::StatusCode};
use crate::state::AppState;
pub struct EndpointRateLimits;
impl EndpointRateLimits { pub fn from_env() -> Self { Self } }
pub fn layer(_state: AppState, _cfg: EndpointRateLimits) -> impl tower::Layer<axum::Router> + Clone { tower::ServiceBuilder::new() }
