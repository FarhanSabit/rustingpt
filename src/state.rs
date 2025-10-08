use redis::AsyncCommands;
use sqlx::postgres::PgPoolOptions;
use std::sync::Arc;
#[derive(Clone)]
pub struct AppState { pub db: sqlx::PgPool, pub redis: Arc<redis::Client>, pub jwt_private_path: String, pub jwt_public_path: String }
impl AppState {
    pub async fn new() -> anyhow::Result<Self> {
        let db_url = std::env::var("DATABASE_URL").unwrap_or_else(|_| "postgres://postgres:postgres@127.0.0.1:5432/myapp".into());
        let redis_url = std::env::var("REDIS_URL").unwrap_or_else(|_| "redis://127.0.0.1/".into());
        let jwt_private_path = std::env::var("JWT_PRIVATE_KEY_PATH").unwrap_or_else(|_| "keys/private.pem".into());
        let jwt_public_path = std::env::var("JWT_PUBLIC_KEY_PATH").unwrap_or_else(|_| "keys/public.pem".into());
        let db = PgPoolOptions::new().connect(&db_url).await?;
        let redis = redis::Client::open(redis_url)?;
        Ok(Self { db, redis: Arc::new(redis), jwt_private_path, jwt_public_path })
    }
}
