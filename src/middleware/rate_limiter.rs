use axum::{extract::State, http::Request, middleware::Next, response::IntoResponse, http::StatusCode};
use crate::state::AppState;
use time::OffsetDateTime;
use std::collections::HashMap;
use std::env;
#[derive(Clone)] pub struct RateLimitConfig { pub window_seconds: u64, pub max_requests: usize }
#[derive(Clone)] pub struct EndpointRateLimits { pub limits: HashMap<String, RateLimitConfig> }
impl EndpointRateLimits {
    pub fn from_env() -> Self {
        let mut limits = HashMap::new();
        let login_window = env::var("RATE_LOGIN_WINDOW").unwrap_or("60".into()).parse::<u64>().unwrap_or(60);
        let login_max = env::var("RATE_LOGIN_MAX").unwrap_or("5".into()).parse::<usize>().unwrap_or(5);
        limits.insert("/api/login".into(), RateLimitConfig { window_seconds: login_window, max_requests: login_max });
        let refresh_window = env::var("RATE_REFRESH_WINDOW").unwrap_or("60".into()).parse::<u64>().unwrap_or(60);
        let refresh_max = env::var("RATE_REFRESH_MAX").unwrap_or("5".into()).parse::<usize>().unwrap_or(5);
        limits.insert("/api/refresh".into(), RateLimitConfig { window_seconds: refresh_window, max_requests: refresh_max });
        EndpointRateLimits { limits }
    }
}
pub fn layer(state: AppState, cfg: EndpointRateLimits) -> impl tower::Layer<axum::Router> + Clone {
    tower::ServiceBuilder::new().layer(axum::middleware::from_fn(move |req, next| {
        rate_limit(req, next, state.clone(), cfg.clone())
    }))
}
pub async fn rate_limit<B>(State(state): State<AppState>, req: Request<B>, next: Next<B>, cfg: EndpointRateLimits) -> impl IntoResponse where B: Send {
    let path = req.uri().path().to_string();
    let c = cfg.limits.get(&path).cloned().unwrap_or(RateLimitConfig { window_seconds: 60, max_requests: 100 });
    let key = req.headers().get("x-device-id").and_then(|h| h.to_str().ok()).unwrap_or("ip-unknown");
    let redis_key = format!("rate:{}:{}", key, path);
    let now = OffsetDateTime::now_utc().unix_timestamp();
    let mut conn = state.redis.get_async_connection().await.unwrap();
    let _: () = redis::cmd("ZREMRANGEBYSCORE").arg(&redis_key).arg(0).arg(now - c.window_seconds as i64).query_async(&mut conn).await.unwrap();
    let count: usize = redis::cmd("ZCARD").arg(&redis_key).query_async(&mut conn).await.unwrap_or(0);
    if count >= c.max_requests { return (StatusCode::TOO_MANY_REQUESTS, "Rate limit exceeded"); }
    let _: () = redis::cmd("ZADD").arg(&redis_key).arg(now).arg(now).query_async(&mut conn).await.unwrap();
    let _: () = redis::cmd("EXPIRE").arg(&redis_key).arg(c.window_seconds).query_async(&mut conn).await.unwrap();
    next.run(req).await
}
