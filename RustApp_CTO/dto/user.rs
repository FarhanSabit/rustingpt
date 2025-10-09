#[derive(serde::Deserialize, validator::Validate)]
pub struct CreateUserRequest {
    #[validate(email)] pub email: String,
    #[validate(length(min = 2, max = 64))] pub name: String,
}

pub async fn create_user(
    State(app): State<AppState>,
    Json(req): Json<CreateUserRequest>,
) -> Result<Json<User>, ApiError> {
    let new = NewUser { email: req.email, name: req.name };
    let created = app.services.user.register(new).await.map_err(ApiError::Internal)?;
    Ok(Json(created))
}
pub async fn get_user(
    State(app): State<AppState>,
    Path(id): Path<i64>,
) -> Result<Json<User>, ApiError> {
    let user = app.services.user.get(id).await?;
    Ok(Json(user))
}
pub async fn list_users(
    State(app): State<AppState>,
) -> Result<Json<Vec<User>>, ApiError> {
    let users = app.services.user.list().await?;
    Ok(Json(users))
}
use axum::{extract::{State, Path}, Json};
use crate::domain::user::User;
use crate::dto::user::CreateUserRequest;
use crate::error::ApiError;
use crate::AppState;
