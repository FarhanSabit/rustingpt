use actix_web::{App, HttpServer, web};
mod state;
mod auth;
mod totp;
mod middleware;

use state::AppState;

#[actix_web::main]
async fn main() -> anyhow::Result<()> {
    dotenvy::dotenv().ok();
    tracing_subscriber::fmt::init();
    let state = AppState::new().await?;
    let bind = format!("{}:{}", std::env::var("APP_HOST").unwrap_or("0.0.0.0".into()), std::env::var("APP_PORT").unwrap_or("3000".into()));

    HttpServer::new(move || {
        App::new()
            .app_data(web::Data::new(state.clone()))
            .wrap(middleware::trace::TraceMiddleware)
            .wrap(middleware::rate_limiter::RateLimiterMiddleware::from_env(&state))
            .service(web::scope("/api")
                .route("/login", web::post().to(auth::login))
                .route("/refresh", web::post().to(auth::refresh))
                .route("/totp/enroll", web::post().to(totp::enroll))
                .route("/totp/verify", web::post().to(totp::verify))
            )
    })
    .bind(bind)?
    .run()
    .await?;

    Ok(())
}
