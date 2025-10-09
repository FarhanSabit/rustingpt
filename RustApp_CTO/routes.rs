use axum::{Router, routing::{get, post}};
use tower_http::{trace::TraceLayer, timeout::TimeoutLayer, request_id::MakeRequestUuid, limit::RequestBodyLimitLayer, cors::CorsLayer};
use tower_governor::{GovernorLayer, governor::GovernorConfigBuilder};
use std::time::Duration;

use crate::api::{health::health, users::*};
use crate::middleware::{auth::auth_layer, trace::request_id_layer};
use crate::telemetry::make_trace;

pub fn build_router(state: AppState, cfg: &AppConfig) -> anyhow::Result<Router> {
    let governor = GovernorConfigBuilder::default()
        .per_second(5).burst_size(20).finish()
        .expect("rate-limit");

    let cors = CorsLayer::permissive(); // tighten in prod

    let api = Router::new()
        .route("/health", get(health))
        .route("/users", post(create_user).get(list_users))
        .route("/users/:id", get(get_user))
        .layer(auth_layer(cfg)) // JWT/OIDC
        .layer(RequestBodyLimitLayer::new(1 * 1024 * 1024)) // 1MB
        ;

    Ok(Router::new()
        .nest("/api/v1", api)
        .with_state(state)
        .layer(cors)
        .layer(TimeoutLayer::new(Duration::from_secs(10)))
        .layer(TraceLayer::new_for_http().make_span_with(make_trace()))
        .layer(request_id_layer(MakeRequestUuid))
        .layer(GovernorLayer::new(&governor)))
}
use crates_infrastructure::db::AppState;
use crates_http::config::AppConfig;
