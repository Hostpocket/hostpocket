use std::net::SocketAddr;

#[tokio::main]
async fn main() -> anyhow::Result<()> {
    tracing_subscriber::fmt()
        .with_env_filter(
            tracing_subscriber::EnvFilter::try_from_default_env()
                .unwrap_or_else(|_| "tether_signaling=info,axum=info".into()),
        )
        .init();

    let port: u16 = std::env::var("PORT")
        .ok()
        .and_then(|p| p.parse().ok())
        .unwrap_or(8787);
    // TETHER_BIND=127.0.0.1 hides the relay behind a local reverse proxy
    // (e.g. Apache/nginx terminating the public side). Default stays 0.0.0.0.
    let bind: std::net::IpAddr = std::env::var("TETHER_BIND")
        .ok()
        .and_then(|b| b.parse().ok())
        .unwrap_or_else(|| [0, 0, 0, 0].into());
    let addr = SocketAddr::from((bind, port));
    let (_local, handle) = tether_signaling::serve(addr).await?;
    handle.await?;
    Ok(())
}
