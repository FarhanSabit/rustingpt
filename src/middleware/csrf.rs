use axum::{async_trait, extract::FromRequestParts, http::{request::Parts, StatusCode, Request}, middleware::Next, response::IntoResponse};
use crate::state::AppState;
use http::HeaderMap;

pub async fn csrf_protect<B>(req: Request<B>, next: Next<B>) -> impl IntoResponse {
    let method = req.method().as_str();
    if method == "POST" || method == "PUT" || method == "DELETE" || method == "PATCH" {
        // check header X-XSRF-TOKEN equals cookie XSRF-TOKEN (double-submit)
        let headers = req.headers();
        if let (Some(header_val), Some(cookie_header)) = (headers.get("x-xsrf-token"), headers.get("cookie")) {
            let cookie_header = cookie_header.to_str().unwrap_or_default();
            // naive parse cookie for XSRF-TOKEN
            if cookie_header.contains("XSRF-TOKEN=") {
                // extract value
                let parts: Vec<&str> = cookie_header.split("XSRF-TOKEN=").collect();
                if parts.len() > 1 {
                    let v = parts[1].split(';').next().unwrap_or_default();
                    if v != header_val.to_str().unwrap_or_default() {
                        return (StatusCode::FORBIDDEN, "invalid csrf").into_response();
                    }
                } else {
                    return (StatusCode::FORBIDDEN, "invalid csrf").into_response();
                }
            } else {
                return (StatusCode::FORBIDDEN, "missing csrf cookie").into_response();
            }
        } else {
            return (StatusCode::FORBIDDEN, "missing csrf").into_response();
        }
    }
    next.run(req).await
}
