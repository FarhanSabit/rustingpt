use actix_web::{web::Data, HttpResponse};
use serde::{Deserialize, Serialize};
use crate::state::AppState;
use totp_rs::{TOTP, Algorithm};
use base32;
use rand::RngCore;
use sqlx::Row;

#[derive(Deserialize)] pub struct EnrollReq { pub user_id: String }
#[derive(Serialize)] pub struct EnrollResp { pub uri: String, pub secret: String }

pub async fn enroll(state: Data<AppState>, req: web::Json<EnrollReq>) -> HttpResponse {
    let mut secret = [0u8;20]; rand::thread_rng().fill_bytes(&mut secret);
    let secret_b32 = base32::encode(base32::Alphabet::Rfc4648 { padding: false }, &secret);
    let totp = TOTP::new(Algorithm::SHA1, 6, 1, 30, secret.to_vec(), None, "MyApp".into()).unwrap();
    let uri = totp.get_url();
    let uid: uuid::Uuid = req.user_id.parse().unwrap();
    let _ = sqlx::query("INSERT INTO user_totp (user_id, secret_base32, enabled) VALUES ($1,$2,false) ON CONFLICT (user_id) DO UPDATE SET secret_base32 = $2")
        .bind(uid).bind(&secret_b32).execute(&state.db).await;
    HttpResponse::Ok().json(EnrollResp { uri, secret: secret_b32 })
}

#[derive(Deserialize)] pub struct VerifyReq { pub user_id: String, pub code: String }
pub async fn verify(state: Data<AppState>, req: web::Json<VerifyReq>) -> HttpResponse {
    let uid: uuid::Uuid = req.user_id.parse().unwrap();
    let row = sqlx::query("SELECT secret_base32 FROM user_totp WHERE user_id = $1").bind(uid).fetch_optional(&state.db).await.unwrap();
    let row = match row { Some(r) => r, None => return HttpResponse::NotFound().body("not found") };
    let secret: String = row.get("secret_base32");
    let bytes = base32::decode(base32::Alphabet::Rfc4648 { padding: false }, &secret).unwrap_or_default();
    let totp = TOTP::new(Algorithm::SHA1, 6, 1, 30, bytes, None, "MyApp".into()).unwrap();
    if totp.check_current(&req.code).unwrap_or(false) {
        let _ = sqlx::query("UPDATE user_totp SET enabled = true, verified_at = now() WHERE user_id = $1").bind(uid).execute(&state.db).await;
        HttpResponse::Ok().body("verified")
    } else { HttpResponse::Unauthorized().body("invalid code") }
}
