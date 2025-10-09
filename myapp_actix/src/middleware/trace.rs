use actix_web::{dev::{ServiceRequest, ServiceResponse, Transform, Service}, Error};
use futures::future::{LocalBoxFuture, Ready};
use std::task::{Context, Poll};
use std::pin::Pin;

pub struct TraceMiddleware;

impl<S, B> Transform<S, ServiceRequest> for TraceMiddleware
where
    S: Service<ServiceRequest, Response = ServiceResponse<B>, Error = Error> + 'static,
    B: 'static
{
    type Response = ServiceResponse<B>;
    type Error = Error;
    type Transform = TraceMiddlewareMiddleware<S>;
    type InitError = ();
    type Future = Ready<Result<Self::Transform, Self::InitError>>;

    fn new_transform(&self, service: S) -> Self::Future {
        std::future::ready(Ok(TraceMiddlewareMiddleware { service }))
    }
}

pub struct TraceMiddlewareMiddleware<S> { service: S }

impl<S, B> Service<ServiceRequest> for TraceMiddlewareMiddleware<S>
where
    S: Service<ServiceRequest, Response = ServiceResponse<B>, Error = Error> + 'static,
    B: 'static
{
    type Response = ServiceResponse<B>;
    type Error = Error;
    type Future = LocalBoxFuture<'static, Result<Self::Response, Self::Error>>;

    fn poll_ready(&self, cx: &mut Context<'_>) -> Poll<Result<(), Self::Error>> { self.service.poll_ready(cx) }

    fn call(&self, req: ServiceRequest) -> Self::Future {
        println!("TRACE request: {}", req.path());
        let fut = self.service.call(req);
        Box::pin(async move { let res = fut.await?; Ok(res) })
    }
}
