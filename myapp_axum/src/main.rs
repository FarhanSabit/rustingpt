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
