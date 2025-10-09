use actix_web::{web::Data, HttpResponse};
use serde::{Deserialize, Serialize};
use crate::state::AppState;
use sqlx::Row;
use argon2::{Argon2, PasswordHash, PasswordVerifier};
use uuid::Uuid;
use sha2::{Sha256, Digest};
use jsonwebtoken::{EncodingKey, Header, Algorithm, encode};
use time::{OffsetDateTime, Duration};
use cookie::Cookie;
use hex;

#[derive(Deserialize)] pub struct LoginReq { pub email: String, pub password: String, pub device_id: Option<String>, pub otp: Option<String> }
#[derive(Serialize)] pub struct LoginResp { pub access_token: String, pub refresh_token_id: String }

fn hash_refresh_token(token: &str) -> String {
    let mut hasher = Sha256::new();
    hasher.update(token.as_bytes());
    hex::encode(hasher.finalize())
}

pub async fn login(state: Data<AppState>, req: web::Json<LoginReq>) -> HttpResponse {
    let row = sqlx::query("SELECT id, password_hash FROM users WHERE email = $1").bind(&req.email).fetch_optional(&state.db).await.unwrap();
    let row = match row { Some(r) => r, None => return HttpResponse::Unauthorized().body("invalid credentials") };
    let uid: uuid::Uuid = row.get("id"); let hash: String = row.get("password_hash");
    let parsed = PasswordHash::new(&hash).unwrap();
    if Argon2::default().verify_password(req.password.as_bytes(), &parsed).is_err() { return HttpResponse::Unauthorized().body("invalid credentials"); }

    let session_id = Uuid::new_v4();
    let roles = vec!["user".to_string()];
    let scopes = vec!["read:profile".to_string(), "refresh:token".to_string()];
    let iat = OffsetDateTime::now_utc().unix_timestamp();
    let exp = (OffsetDateTime::now_utc() + Duration::minutes(30)).unix_timestamp();
    let claims = serde_json::json!({"sub": uid.to_string(), "iat": iat, "exp": exp, "roles": roles, "scopes": scopes, "device_id": req.device_id.clone().unwrap_or_default(), "session_id": session_id.to_string() });

    let mut header = Header::new(Algorithm::RS256);
    header.kid = Some(state.keys.active_kid.clone());
    let token = encode(&header, &claims, &state.keys.encoding).unwrap();

    let refresh_id = Uuid::new_v4().to_string();
    let refresh_token = Uuid::new_v4().to_string();
    let rh = hash_refresh_token(&refresh_token);

    let device = req.device_id.clone().unwrap_or_else(|| "unknown".into());
    let _ = sqlx::query("INSERT INTO sessions (id,user_id,device_id,refresh_token_id,refresh_token_hash,expires_at,revoked) VALUES ($1,$2,$3,$4,$5,$6,false)")
        .bind(session_id).bind(uid).bind(device).bind(&refresh_id).bind(&rh).bind(chrono::Utc::now() + chrono::Duration::days(30))
        .execute(&state.db).await;

    let mut conn = state.redis.get_async_connection().await.unwrap();
    let _ : () = conn.set_ex(format!("refresh:{}", rh), session_id.to_string(), 60*60*24*30).await.unwrap();

    HttpResponse::Ok().json(LoginResp { access_token: token, refresh_token_id: refresh_id })
}

#[derive(Deserialize)] pub struct RefreshReq { pub refresh_token_id: String, pub refresh_token: String, pub device_id: Option<String> }
#[derive(Serialize)] pub struct RefreshResp { pub access_token: String, pub refresh_token: String, pub refresh_token_id: String }

pub async fn refresh(state: Data<AppState>, req: web::Json<RefreshReq>) -> HttpResponse {
    // Implementation similar to Axum's refresh logic
    HttpResponse::Ok().body("refresh placeholder")
}
