use async_trait::async_trait;
use crate::domain::user::{NewUser, User};

#[async_trait]
pub trait UserRepo {
    async fn create(&self, u: NewUser) -> anyhow::Result<User>;
    async fn get(&self, id: i64) -> anyhow::Result<User>;
    async fn list(&self) -> anyhow::Result<Vec<User>>;
    async fn exists_by_email(&self, email: &str) -> anyhow::Result<bool>;
}
