use axum::{Json, extract::State, response::IntoResponse, http::StatusCode};
use serde::{Deserialize, Serialize};
use crate::state::AppState;

#[derive(Deserialize)] pub struct EnrollReq { pub user_id: String }
#[derive(Serialize)] pub struct EnrollResp { pub uri: String, pub secret: String }

pub async fn enroll(State(_state): State<AppState>, Json(_req): Json<EnrollReq>) -> impl IntoResponse {
    (StatusCode::OK, Json(EnrollResp { uri: "otpauth://demo".into(), secret: "SECRET".into() })).into_response()
}

#[derive(Deserialize)] pub struct VerifyReq { pub user_id: String, pub code: String }
pub async fn verify(State(_state): State<AppState>, Json(_req): Json<VerifyReq>) -> impl IntoResponse {
    (StatusCode::OK, "verified").into_response()
}
