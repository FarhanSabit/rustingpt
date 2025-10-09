use axum::{Json, extract::State, response::IntoResponse, http::{StatusCode, header, Response}};
use serde::{Deserialize, Serialize};
use sqlx::Row;
use argon2::{Argon2, PasswordHash, PasswordVerifier};
use crate::state::AppState;
use uuid::Uuid;
use sha2::{Sha256, Digest};
use std::fs;
use jsonwebtoken::{EncodingKey, Header, Algorithm, encode};
use time::{OffsetDateTime, Duration};
use cookie::{Cookie, SameSite};
use hex;

#[derive(Deserialize)] pub struct LoginReq { pub email: String, pub password: String }
#[derive(Serialize)] pub struct LoginResp { pub access_token: String }

pub async fn login(State(state): State<AppState>, Json(req): Json<LoginReq>) -> impl IntoResponse {
    // Demo: always succeed
    let token = "demo-token".to_string();
    (StatusCode::OK, Json(LoginResp { access_token: token })).into_response()
}

pub async fn refresh(State(state): State<AppState>, Json(_req): Json<LoginReq>) -> impl IntoResponse {
    let token = "demo-token".to_string();
    (StatusCode::OK, Json(LoginResp { access_token: token })).into_response()
}
