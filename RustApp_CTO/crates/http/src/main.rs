use axum::serve;
use axum::routing::get;
use axum::Router;
use std::net::SocketAddr;
use tokio::net::TcpListener;
use tracing::info;
use sqlx::migrate;

use crate::routes::build_router;
use crate::config::AppConfig;
use crate::telemetry::init_telemetry;
use infrastructure::db::pool::build_state;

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
}
