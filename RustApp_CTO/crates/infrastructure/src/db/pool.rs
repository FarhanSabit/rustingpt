use sqlx::PgPool;
use crate::application::user_service::UserService;
use crate::infrastructure::db::user_repo_sqlx::SqlxUserRepo;

#[derive(Clone)]
pub struct AppState {
    pub db: PgPool,
    pub services: Services,
}

#[derive(Clone)]
pub struct Services {
    pub user: UserService<SqlxUserRepo>,
}

pub async fn build_state(cfg: &crate::http::config::AppConfig) -> anyhow::Result<AppState> {
    let db = PgPool::connect(&cfg.db.url).await?;
    let user_repo = SqlxUserRepo { db: db.clone() };
    let user_service = UserService::new(user_repo);
    let services = Services { user: user_service };
    Ok(AppState { db, services })
}
