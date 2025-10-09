pub struct SqlxUserRepo { pub db: sqlx::PgPool }

#[async_trait::async_trait]
impl UserRepo for SqlxUserRepo {
    async fn create(&self, u: NewUser) -> anyhow::Result<User> {
        let rec = sqlx::query_as!(
            User,
            r#"INSERT INTO users (id, email, name, created_at)
               VALUES ($1,$2,$3, now())
               RETURNING id, email, name, created_at"#,
            uuid::Uuid::new_v4(), u.email, u.name
        ).fetch_one(&self.db).await?;
        Ok(rec)
    }
    /*
    get, list, exists_by_email ...
    */
}
--- a/file:///d%3A/Git%20Repos/GPTs/RustApp_CTO/main.rs
+++ b/file:///d%3A/Git%20Repos/GPTs/RustApp_CTO/main.rs
@@ -1,6 +1,7 @@
 use tracing::info;