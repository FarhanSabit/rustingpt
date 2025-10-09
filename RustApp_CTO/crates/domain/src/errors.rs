use thiserror::Error;

#[derive(Error, Debug)]
pub enum DomainError {
    #[error("validation error: {0}")]
    Validation(#[from] validator::ValidationErrors),
    #[error("email already taken")]
    EmailTaken,
    #[error("user not found")]
    UserNotFound,
}
