//! Installation is session-only unless the user opts into the Cloud Keychain writer.
mod cloud;
use std::collections::HashMap;
use std::ffi::{c_char, CStr, CString};
use std::path::Path;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::atomic::{AtomicU64, AtomicUsize};
use std::sync::{Arc, Mutex};
use std::time::Duration;
use steamwire::cdn::{depot::CdnChunks, CdnClient, DepotDownloader, DepotPlan, Progress};
use steamwire::cdn::{depot::ChunkSource, ChunkData, Server};
use steamwire::handlers::{auth::AuthSessionDetails, user::LogOnDetails};
use steamwire::{Config, SteamClient};

// buffer_unordered alone runs response decoding on the caller. Spawn the
// independent requests on worker threads and keep the verified writer ordered
// by offset. Each source keeps steamwire's server retries and checksum checks.
struct Workers<S: ChunkSource> {
    pool: Vec<Arc<S>>,
    turn: AtomicUsize,
    received: Arc<AtomicU64>,
}

impl<S: ChunkSource + Send + 'static> ChunkSource for Workers<S> {
    async fn chunk(&self, chunk: &ChunkData) -> steamwire::Result<Vec<u8>> {
        let n = self.turn.fetch_add(1, Ordering::Relaxed);
        let source = Arc::clone(&self.pool[n % self.pool.len()]);
        let data = chunk.clone();
        let result = tokio::spawn(async move { source.chunk(&data).await })
            .await
            .map_err(|_| steamwire::Error::Other("Steam download worker stopped".into()))??;
        self.received
            .fetch_add(chunk.compressed_length as u64, Ordering::Relaxed);
        Ok(result)
    }
}

const APP: u32 = 2052410;
const DEPOT: u32 = 2052411;
const COMPAT: u64 = 2393599331048596479;
const MANIFEST: u64 = 4772173697903585727;
static CANCEL: AtomicBool = AtomicBool::new(false);
static CONFIRMED: AtomicBool = AtomicBool::new(false);
static BUSY: AtomicBool = AtomicBool::new(false);
static LOGIN: Mutex<Option<(String, String)>> = Mutex::new(None);
static GUARD: Mutex<Option<String>> = Mutex::new(None);
type Notify = extern "C" fn(i32, *const c_char, u64, u64);

fn notify(cb: Notify, stage: i32, msg: &str, done: u64, total: u64) {
    if let Ok(c) = CString::new(msg) {
        cb(stage, c.as_ptr(), done, total);
    }
}

// Only exact archive names in the app's pinned profile can be written.
fn allowed(name: &str) -> bool {
    name.len() == 13
        && name.starts_with("data")
        && name.ends_with(".hfa")
        && name.as_bytes()[4..9].iter().all(u8::is_ascii_digit)
}

async fn sign_in(cb: Notify, persistent: bool) -> Result<(SteamClient, u64, String, String), i32> {
    let (client, _events) = SteamClient::connect(Config::default())
        .await
        .map_err(|_| 2)?;
    let details = AuthSessionDetails {
        persistent,
        device_friendly_name: "Mahoyo iOS".into(),
        ..Default::default()
    };
    let credentials = LOGIN.lock().map_err(|_| 11)?.take();
    let tokens = if let Some((name, password)) = credentials {
        let mut session = client
            .begin_auth_session_via_credentials(&name, &password, &details)
            .await
            .map_err(|_| 5)?;
        drop(password);
        if let Some(kind) = session.required_code() {
            notify(cb, 4, "", 0, 0);
            let code = tokio::time::timeout(Duration::from_secs(180), async {
                loop {
                    if let Some(value) = GUARD.lock().ok().and_then(|mut x| x.take()) {
                        return value;
                    }
                    tokio::time::sleep(Duration::from_millis(200)).await;
                }
            })
            .await
            .map_err(|_| 4)?;
            session.submit_code(&code, kind).await.map_err(|_| 4)?;
        }
        notify(cb, 5, "", 0, 0);
        tokio::time::timeout(Duration::from_secs(180), session.wait())
            .await
            .map_err(|_| 4)?
            .map_err(|_| 4)?
    } else {
        let mut session = client
            .begin_auth_session_via_qr(&details)
            .await
            .map_err(|_| 3)?;
        notify(cb, 1, session.challenge_url(), 0, 0);
        tokio::time::timeout(
            Duration::from_secs(180),
            session.wait(|url| notify(cb, 1, url, 0, 0)),
        )
        .await
        .map_err(|_| 4)?
        .map_err(|_| 4)?
    };
    notify(cb, 2, "", 0, 0);
    let logged = client
        .log_on(LogOnDetails {
            username: tokens.account_name.clone(),
            access_token: Some(tokens.refresh_token.clone()),
            should_remember_password: persistent,
            ..Default::default()
        })
        .await
        .map_err(|_| 5)?;
    Ok((
        client,
        logged.steam_id.as_u64(),
        tokens.account_name,
        tokens.refresh_token,
    ))
}

async fn run(dir: &Path, list: &str, cb: Notify, store: Option<cloud::Store>) -> Result<(), i32> {
    let mut wanted = HashMap::new();
    for row in list.lines() {
        let (name, value) = row.split_once(' ').ok_or(1)?;
        let size: u64 = value.parse().map_err(|_| 1)?;
        if !allowed(name) || size == 0 || size > (2 << 30) || wanted.insert(name, size).is_some() {
            return Err(1);
        }
    }
    if wanted.len() != 52 || !dir.is_dir() {
        return Err(1);
    }
    let (client, key) = {
        let (client, owner, user, token) = sign_in(cb, store.is_some()).await?;
        let key = client
            .get_depot_decryption_key(DEPOT, APP)
            .await
            .map_err(|_| 6)?;
        // A failed Keychain write must not invalidate the verified installation.
        let failed = store.is_some_and(|save| cloud::save_login(owner, user, token, save).is_err());
        notify(cb, 7, "", owner, u64::from(failed));
        (client, key)
    };
    let request = client
        .get_manifest_request_code(DEPOT, APP, MANIFEST, Some("public"), None)
        .await
        .map_err(|_| 7)?;
    if request == 0 {
        return Err(7);
    }
    let compat_code = client
        .get_manifest_request_code(DEPOT, APP, COMPAT, Some("public"), None)
        .await
        .map_err(|_| 12)?;
    if compat_code == 0 {
        return Err(12);
    }
    let mut servers: Vec<Server> = client
        .get_servers_for_steam_pipe(None, None)
        .await
        .map_err(|_| 8)?
        .into_iter()
        .filter(|s| s.allowed_app_ids.is_empty() || s.allowed_app_ids.contains(&APP))
        .collect();
    if servers.is_empty() {
        return Err(8);
    }
    let client_http = CdnClient::new();
    let mut pool = Vec::new();
    for _ in 0..servers.len().min(3) {
        pool.push(Arc::new(CdnChunks::new(
            client_http.clone(),
            servers.clone(),
            DEPOT,
            key.clone(),
        )));
        servers.rotate_left(1);
    }
    let source = &pool[0];
    let manifest = source.manifest(MANIFEST, request).await.map_err(|_| 7)?;
    let old = source.manifest(COMPAT, compat_code).await.map_err(|_| 12)?;
    let _ = client.log_off();
    let compat = DepotPlan::new(None, &old, |s| s == "WoH.exe");
    if old.depot_id != DEPOT
        || old.manifest_gid != COMPAT
        || compat.files.len() != 1
        || compat.files[0].file.total_size > 64 * 1024 * 1024
    {
        return Err(12);
    }
    wanted.insert("WoH.exe", 5970504);
    let plan = DepotPlan::new(None, &manifest, |name| wanted.contains_key(name));
    if manifest.manifest_gid != MANIFEST
        || manifest.depot_id != DEPOT
        || plan.files.len() != wanted.len()
        || !plan.symlinks.is_empty()
        || !plan.directories.is_empty()
        || !plan.removed.is_empty()
    {
        return Err(7);
    }
    let total = wanted.values().sum::<u64>() + compat.files[0].file.total_size;
    for f in &plan.files {
        if wanted.remove(f.file.file_name.as_str()) != Some(f.file.total_size) {
            return Err(7);
        }
        if let Ok(meta) = std::fs::symlink_metadata(dir.join(&f.file.file_name)) {
            if !meta.is_file() {
                return Err(1);
            }
        }
    }
    // Authentication alone must not start a multi-gigabyte transfer.
    notify(cb, 6, "", 0, total);
    while !CONFIRMED.load(Ordering::Acquire) {
        tokio::time::sleep(Duration::from_millis(100)).await;
    }
    let received = Arc::new(AtomicU64::new(0));
    let source = Workers {
        pool,
        turn: AtomicUsize::new(0),
        received: received.clone(),
    };
    let mut done = 0;
    let mut last = std::time::Instant::now();
    let mut previous = 0;
    let mut report = |event: Progress<'_>| match event {
        Progress::Chunk { name, bytes, .. } | Progress::UpToDate { name, size: bytes } => {
            done += bytes;
            if last.elapsed() >= Duration::from_millis(500) || done == total {
                let current = received.load(Ordering::Relaxed);
                let rate = (current - previous) as f64 / last.elapsed().as_secs_f64() / 1_000_000.0;
                notify(cb, 3, &format!("{name}   {rate:.1} MB/s"), done, total);
                previous = current;
                last = std::time::Instant::now();
            }
        }
        _ => (),
    };
    let downloader = DepotDownloader::with_source(source).with_parallel(12);
    let old_dir = dir.join("compat");
    std::fs::create_dir_all(&old_dir).map_err(|_| 1)?;
    if old_dir.is_symlink() {
        return Err(1);
    }
    downloader
        .download(&old_dir, &compat, &mut report)
        .await
        .map_err(|_| 12)?;
    downloader
        .download(dir, &plan, &mut report)
        .await
        .map_err(|_| 9)?;
    Ok(())
}

#[no_mangle]
pub extern "C" fn mh_confirm_steam() {
    CONFIRMED.store(true, Ordering::Release);
}

#[no_mangle]
pub extern "C" fn mh_cancel_steam() {
    CANCEL.store(true, Ordering::Release)
}

// Inputs come exclusively from the local installation sheet. No persistence.
#[no_mangle]
pub unsafe extern "C" fn mh_steam_login(user: *const c_char, password: *const c_char) {
    if BUSY.load(Ordering::Acquire) {
        return;
    }
    if let Ok(mut login) = LOGIN.lock() {
        *login = if user.is_null() || password.is_null() {
            None
        } else {
            Some((
                CStr::from_ptr(user).to_string_lossy().into_owned(),
                CStr::from_ptr(password).to_string_lossy().into_owned(),
            ))
        };
    }
}

#[no_mangle]
pub unsafe extern "C" fn mh_steam_guard(code: *const c_char) {
    if !code.is_null() && BUSY.load(Ordering::Acquire) {
        if let Ok(mut pending) = GUARD.lock() {
            *pending = Some(CStr::from_ptr(code).to_string_lossy().into_owned());
        }
    }
}

/// Safety: both C strings must remain valid until the synchronous call returns.
#[no_mangle]
pub unsafe extern "C" fn mh_steam_download(
    dir: *const c_char,
    files: *const c_char,
    cb: Notify,
    store: Option<cloud::Store>,
) -> i32 {
    if dir.is_null() || files.is_null() {
        return 1;
    }
    blocking(async {
        let dir = CStr::from_ptr(dir).to_str().map_err(|_| 1)?;
        let list = CStr::from_ptr(files).to_str().map_err(|_| 1)?;
        run(Path::new(dir), list, cb, store).await
    })
}

fn blocking(task: impl std::future::Future<Output = Result<(), i32>>) -> i32 {
    if BUSY.swap(true, Ordering::AcqRel) {
        return 1;
    }
    CANCEL.store(false, Ordering::Release);
    CONFIRMED.store(false, Ordering::Release);
    let status = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
        let runtime = tokio::runtime::Builder::new_multi_thread()
            .worker_threads(5)
            .enable_all()
            .build()
            .map_err(|_| 2)?;
        runtime.block_on(async {
            let transfer = task;
            tokio::pin!(transfer);
            loop {
                if CANCEL.load(Ordering::Acquire) {
                    return Err(10);
                }
                if let Ok(result) =
                    tokio::time::timeout(Duration::from_millis(250), &mut transfer).await
                {
                    return result;
                }
            }
        })
    }))
    .unwrap_or(Err(11));
    if let Ok(mut value) = LOGIN.lock() {
        *value = None;
    }
    if let Ok(mut value) = GUARD.lock() {
        *value = None;
    }
    BUSY.store(false, Ordering::Release);
    status.err().unwrap_or(0)
}

#[cfg(test)]
mod tests;
