use crate::state::AppState;

pub struct RateLimiterMiddleware;

impl RateLimiterMiddleware {
    pub fn from_env(state: &AppState) -> Self {
        RateLimiterMiddleware
    }
}
