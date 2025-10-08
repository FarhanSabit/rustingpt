use axum::{Router};
mod state; mod api; mod middleware; mod auth; mod totp;
use utoipa_swagger_ui::SwaggerUi;
#[tokio::main]
async fn main() -> anyhow::Result<()> {
    dotenvy::dotenv().ok();
    tracing_subscriber::fmt::init();
    let state = state::AppState::new().await?;
    let app = Router::new()
        .nest("/api", api::router(state.clone()))
        .merge(SwaggerUi::new("/swagger-ui").url("/api-doc/openapi.json", api::ApiDoc::openapi()))
        .layer(middleware::trace::layer())
        .layer(middleware::rate_limiter::layer(state.clone(), middleware::rate_limiter::EndpointRateLimits::from_env()));
    axum::Server::bind(&"0.0.0.0:3000".parse()?).serve(app.into_make_service()).await?;
    Ok(())
}
