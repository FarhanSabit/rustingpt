use tower_http::request_id::{MakeRequestUuid, SetRequestIdLayer};
use http::header;
pub fn layer() -> SetRequestIdLayer<MakeRequestUuid> {
    SetRequestIdLayer::new(header::HeaderName::from_static("x-request-id"), MakeRequestUuid)
}
