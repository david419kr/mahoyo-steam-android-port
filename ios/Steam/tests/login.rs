//! Explicitly opt in to a live QR handshake. Never print the URL, poll for
//! approval, log in to an account or access a depot.
use std::time::Duration;
use steamwire::{handlers::auth::AuthSessionDetails, Config, SteamClient};

#[test]
#[ignore = "requires the public Steam connection manager"]
fn anonymous_qr_challenge() {
    let runtime = tokio::runtime::Builder::new_multi_thread()
        .worker_threads(2)
        .enable_all()
        .build()
        .unwrap();
    runtime.block_on(async {
        tokio::time::timeout(Duration::from_secs(45), async {
            let (client, _events) = SteamClient::connect(Config::default())
                .await
                .expect("CM connection");
            let details = AuthSessionDetails {
                persistent: false,
                device_friendly_name: "Mahoyo iOS".into(),
                ..Default::default()
            };
            let session = client
                .begin_auth_session_via_qr(&details)
                .await
                .expect("start QR session");
            assert!(session.challenge_url().starts_with("https://"));
        })
        .await
        .expect("Steam QR request timed out")
    });
}
