use axum::{Json, extract::State, response::IntoResponse, http::{StatusCode, header, Response}};
use serde::{Deserialize, Serialize};
use sqlx::Row;
use argon2::{Argon2, PasswordHash};
use crate::state::AppState;
use uuid::Uuid;
use sha2::{Sha256, Digest};
use std::fs;
use jsonwebtoken::{EncodingKey, Header, Algorithm, encode};
use time::{OffsetDateTime, Duration};
use cookie::{Cookie, SameSite};

#[derive(Deserialize)] pub struct LoginReq { pub email: String, pub password: String, pub device_id: Option<String>, pub otp: Option<String> }
#[derive(Serialize)] pub struct LoginResp { pub access_token: String, pub refresh_token_id: String }

fn read_private_key(path: &str) -> Vec<u8> { fs::read(path).unwrap_or_default() }

pub async fn login(State(state): State<AppState>, Json(req): Json<LoginReq>) -> impl IntoResponse {
    // fetch user
    let row = sqlx::query("SELECT id, password_hash FROM users WHERE email = $1").bind(&req.email).fetch_optional(&state.db).await.unwrap();
    let row = match row { Some(r) => r, None => return (StatusCode::UNAUTHORIZED, "invalid credentials") };
    let uid: uuid::Uuid = row.get("id"); let hash: String = row.get("password_hash");
    let parsed = PasswordHash::new(&hash).unwrap();
    if Argon2::default().verify_password(req.password.as_bytes(), &parsed).is_err() { return (StatusCode::UNAUTHORIZED, "invalid credentials"); }

    // build JWT with stronger claims (roles, scopes, device_id, session_id)
    let session_id = Uuid::new_v4();
    let roles = vec!["user".to_string()]; // load from db in real app
    let scopes = vec!["read:profile".to_string(), "refresh:token".to_string()];
    let iat = OffsetDateTime::now_utc().unix_timestamp();
    let exp = (OffsetDateTime::now_utc() + Duration::minutes(30)).unix_timestamp();
    let claims = serde_json::json!({"sub": uid.to_string(), "iat": iat, "exp": exp, "roles": roles, "scopes": scopes, "device_id": req.device_id.clone().unwrap_or_default(), "session_id": session_id.to_string() });
    let private = read_private_key(&state.jwt_private_path);
    let token = encode(&Header::new(Algorithm::RS256), &claims, &EncodingKey::from_rsa_pem(&private).unwrap()).unwrap();

    // create refresh token (opaque), store hash in DB and Redis mapping
    let refresh_id = Uuid::new_v4().to_string();
    let refresh_token = Uuid::new_v4().to_string();
    let mut hasher = Sha256::new(); hasher.update(refresh_token.as_bytes()); let rh = hex::encode(hasher.finalize());
    let device = req.device_id.clone().unwrap_or_else(|| "unknown".into());
    let _ = sqlx::query("INSERT INTO sessions (id,user_id,device_id,refresh_token_id,refresh_token_hash,expires_at,revoked) VALUES ($1,$2,$3,$4,$5,$6,false)")
        .bind(session_id).bind(uid).bind(device).bind(&refresh_id).bind(&rh).bind(chrono::Utc::now() + chrono::Duration::days(30))
        .execute(&state.db).await;
    let mut conn = state.redis.get_async_connection().await.unwrap();
    let _ : () = conn.set_ex(format!("refresh:{}", rh), session_id.to_string(), 60*60*24*30).await.unwrap();

    // Set secure HttpOnly SameSite cookie for refresh token (double-submit CSRF: set XSRF-TOKEN cookie too)
    let mut refresh_cookie = Cookie::build("refresh_token", refresh_token.clone())
        .path("/")
        .http_only(true)
        .secure(true)
        .same_site(SameSite::Strict)
        .max_age(time::Duration::days(30))
        .finish();
    let xsrf_value = uuid::Uuid::new_v4().to_string();
    let xsrf_cookie = Cookie::build("XSRF-TOKEN", xsrf_value.clone()).path("/").http_only(false).secure(true).same_site(SameSite::Strict).finish();

    let mut r = Response::builder().status(200).body(serde_json::to_string(&LoginResp { access_token: token, refresh_token_id: refresh_id }).unwrap()).unwrap();
    r.headers_mut().append(header::SET_COOKIE, refresh_cookie.to_string().parse().unwrap());
    r.headers_mut().append(header::SET_COOKIE, xsrf_cookie.to_string().parse().unwrap());
    r.headers_mut().insert("x-xsrf-token", header::HeaderValue::from_str(&xsrf_value).unwrap());
    r
}
