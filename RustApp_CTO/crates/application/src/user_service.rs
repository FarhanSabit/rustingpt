use crate::application::ports::UserRepo;
use crate::domain::user::{NewUser, User};
use validator::Validate;

pub struct UserService<R: UserRepo> {
    repo: R,
}

impl<R: UserRepo> UserService<R> {
    pub fn new(repo: R) -> Self {
        Self { repo }
    }

    pub async fn register(&self, mut u: NewUser) -> anyhow::Result<User> {
        u.validate()?;
        if self.repo.exists_by_email(&u.email).await? {
            anyhow::bail!("email_taken");
        }
        self.repo.create(u).await
    }

    pub async fn get(&self, id: i64) -> anyhow::Result<User> {
        let user = self.repo.get(id).await?;
        Ok(user)
    }

    pub async fn list(&self) -> anyhow::Result<Vec<User>> {
        let users = self.repo.list().await?;
        Ok(users)
    }
}
