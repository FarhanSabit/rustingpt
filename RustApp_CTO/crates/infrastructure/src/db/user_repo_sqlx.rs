use async_trait::async_trait;
use sqlx::PgPool;
use crate::application::ports::UserRepo;
use crate::domain::user::{NewUser, User};

pub struct SqlxUserRepo {
    pub db: PgPool,
}

#[async_trait]
impl UserRepo for SqlxUserRepo {
    async fn create(&self, u: NewUser) -> anyhow::Result<User> {
        let rec = sqlx::query_as!(
            User,
            r#"INSERT INTO users (id, email, name, created_at)
               VALUES ($1, $2, $3, now())
               RETURNING id, email, name, created_at"#,
            uuid::Uuid::new_v4(),
            u.email,
            u.name
        )
        .fetch_one(&self.db)
        .await?;
        Ok(rec)
    }

    async fn get(&self, id: i64) -> anyhow::Result<User> {
        let user = sqlx::query_as!(
            User,
            "SELECT id, email, name, created_at FROM users WHERE id = $1",
            id
        )
        .fetch_one(&self.db)
        .await?;
        Ok(user)
    }

    async fn list(&self) -> anyhow::Result<Vec<User>> {
        let users = sqlx::query_as!(
            User,
            "SELECT id, email, name, created_at FROM users ORDER BY created_at DESC"
        )
        .fetch_all(&self.db)
        .await?;
        Ok(users)
    }

    async fn exists_by_email(&self, email: &str) -> anyhow::Result<bool> {
        let count: (i64,) = sqlx::query_as(
            "SELECT COUNT(*) FROM users WHERE email = $1"
        )
        .bind(email)
        .fetch_one(&self.db)
        .await?;
        Ok(count.0 > 0)
    }
}
