//! Steam Cloud for App 2052410 only. No deletes. Never return credentials or
//! signed URLs in progress/error strings. Native conversion runs in a staging directory.
use super::{blocking, sign_in, Notify, APP, DEPOT};
use reqwest::Client;
use sha1::{Digest, Sha1};
use std::collections::BTreeMap;
use std::ffi::{c_char, c_void, CStr};
use std::fs;
use std::io::Read;
use std::path::Path;
use std::time::{Duration, SystemTime, UNIX_EPOCH};
use steamwire::handlers::user::LogOnDetails;
use steamwire::protos::steam::*;
use steamwire::services::Cloud;
use steamwire::{Config, EResult, SteamClient};

const MAX: usize = 16 * 1024 * 1024;
const DB: &str = "Witch.gdb";
type Files = BTreeMap<String, Remote>;
type Service<'a> = Cloud<'a, SteamClient>;
type Result<T> = std::result::Result<T, i32>;
pub(super) type Store = extern "C" fn(u64, *const u8, usize) -> i32;
type Prepare = extern "C" fn(*mut c_void) -> i32;
#[derive(Debug)]
struct Remote {
    path: String,
    sha: Vec<u8>,
    size: usize,
}

fn slot(n: usize) -> String {
    format!("WitchOnTheHolyNight{n:03}.sud")
}
fn permitted(name: &str) -> bool {
    name == DB
        || name
            .strip_prefix("WitchOnTheHolyNight")
            .and_then(|s| s.strip_suffix(".sud"))
            .is_some_and(|n| n.len() == 3 && n.bytes().all(|c| c.is_ascii_digit()) && n < "120")
}

fn entries(list: &CCloudGetAppFileChangelistResponse) -> Result<Files> {
    if list.is_only_delta() {
        return Err(21);
    }
    let mut files = Files::new();
    for f in &list.files {
        if f.persist_state() != ECloudStoragePersistState::KECloudStoragePersistStatePersisted {
            continue;
        }
        let prefix = match f.path_prefix_index {
            None => "",
            Some(i) => list.path_prefixes.get(i as usize).ok_or(21)?.as_str(),
        };
        let path = format!("{prefix}{}", f.file_name());
        let norm = path.replace('\\', "/");
        let norm = norm.strip_prefix("%GameInstall%").unwrap_or(&norm);
        let norm = norm.strip_prefix('/').unwrap_or(norm);
        let name = norm.rsplit('/').next().ok_or(21)?;
        if !permitted(name) {
            continue;
        }
        if (name == DB && norm != DB)
            || (name != DB && norm != format!("UserData/{name}"))
            || f.sha_file().len() != 20
            || !(1..=MAX).contains(&(f.raw_file_size() as usize))
            || files.contains_key(name)
        {
            return Err(21);
        }
        files.insert(
            name.to_string(),
            Remote {
                path,
                sha: f.sha_file().to_vec(),
                size: f.raw_file_size() as usize,
            },
        );
    }
    Ok(files)
}
fn path_for(name: &str, files: &Files) -> String {
    if let Some(f) = files.get(name) {
        return f.path.clone();
    }
    let root = files
        .get(DB)
        .and_then(|f| f.path.strip_suffix(DB))
        .unwrap_or("%GameInstall%");
    if name == DB {
        return format!("{root}{DB}");
    }
    for (key, f) in files {
        if key != DB {
            if let Some(dir) = f.path.strip_suffix(key) {
                return format!("{dir}{name}");
            }
        }
    }
    format!("{root}UserData/{name}")
}

fn endpoint(host: &str, path: &str) -> Result<String> {
    if host.is_empty() || host.contains(['/', '\\', '@', '?', '#']) || !path.starts_with('/') {
        return Err(21);
    }
    Ok(format!("https://{host}{path}"))
}
fn verify(body: &[u8], file: &Remote) -> Result<Vec<u8>> {
    let valid = |b: &[u8]| b.len() == file.size && Sha1::digest(b).as_slice() == file.sha;
    if valid(body) {
        return Ok(body.to_vec());
    }
    let mut raw = Vec::new();
    if body.starts_with(&[31, 139]) {
        flate2::read::GzDecoder::new(body)
            .take(file.size as u64 + 1)
            .read_to_end(&mut raw)
            .map_err(|_| 22)?;
    } else if body.starts_with(b"PK\x03\x04") && body.len() >= 30 {
        let word = |i: usize| u16::from_le_bytes([body[i], body[i + 1]]) as usize;
        let start = 30 + word(26) + word(28);
        let stream = body.get(start..).ok_or(22)?;
        match word(8) {
            0 => raw.extend_from_slice(stream.get(..file.size).ok_or(22)?),
            8 => {
                flate2::read::DeflateDecoder::new(stream)
                    .take(file.size as u64 + 1)
                    .read_to_end(&mut raw)
                    .map_err(|_| 22)?;
            }
            _ => return Err(22),
        }
    }
    if !valid(&raw) {
        return Err(22);
    }
    Ok(raw)
}
async fn listing(cloud: &Service<'_>, since: u64) -> Result<CCloudGetAppFileChangelistResponse> {
    let request = CCloudGetAppFileChangelistRequest {
        appid: Some(APP),
        synced_change_number: Some(since),
    };
    tokio::time::timeout(
        Duration::from_secs(40),
        cloud.get_app_file_changelist(request),
    )
    .await
    .map_err(|_| 20)?
    .map_err(|_| 20)
}
async fn fetch(cloud: &Service<'_>, http: &Client, entry: &Remote) -> Result<Vec<u8>> {
    let response = cloud
        .client_file_download(CCloudClientFileDownloadRequest {
            appid: Some(APP),
            filename: Some(entry.path.clone()),
            ..Default::default()
        })
        .await
        .map_err(|_| 22)?;
    if response.encrypted()
        || response.is_explicit_delete()
        || response.raw_file_size() as usize != entry.size
        || response.sha_file() != entry.sha
    {
        return Err(22);
    }
    let mut request = http.get(endpoint(response.url_host(), response.url_path())?);
    for h in &response.request_headers {
        request = request.header(h.name(), h.value())
    }
    let mut reply = request.send().await.map_err(|_| 22)?;
    if !reply.status().is_success() {
        return Err(22);
    }
    let mut body = Vec::new();
    while let Some(chunk) = reply.chunk().await.map_err(|_| 22)? {
        if body.len() + chunk.len() > MAX + 65536 {
            return Err(22);
        }
        body.extend_from_slice(&chunk)
    }
    verify(&body, entry)
}

async fn send_one(
    cloud: &Service<'_>,
    http: &Client,
    batch: u64,
    path: &str,
    data: &[u8],
) -> Result<()> {
    let hash = Sha1::digest(data).to_vec();
    let info = cloud
        .client_begin_file_upload(CCloudClientBeginFileUploadRequest {
            appid: Some(APP),
            filename: Some(path.to_string()),
            file_sha: Some(hash.clone()),
            file_size: Some(data.len() as u32),
            raw_file_size: Some(data.len() as u32),
            time_stamp: Some(
                SystemTime::now()
                    .duration_since(UNIX_EPOCH)
                    .map_err(|_| 24)?
                    .as_secs(),
            ),
            can_encrypt: Some(false),
            upload_batch_id: Some(batch),
            platforms_to_sync: Some(u32::MAX),
            ..Default::default()
        })
        .await
        .map_err(|_| 24)?;
    if info.encrypt_file() {
        return Err(24);
    }
    for block in &info.block_requests {
        let address = endpoint(block.url_host(), block.url_path())?;
        let mut request = match block.http_method() {
            3 => http.post(address),
            4 => http.put(address),
            _ => return Err(24),
        };
        for header in &block.request_headers {
            request = request.header(header.name(), header.value())
        }
        let body = if !block.explicit_body_data().is_empty() {
            block.explicit_body_data().to_vec()
        } else {
            let at = block.block_offset() as usize;
            let end = at.checked_add(block.block_length() as usize).ok_or(24)?;
            data.get(at..end).ok_or(24)?.to_vec()
        };
        if !request
            .body(body)
            .send()
            .await
            .map_err(|_| 24)?
            .status()
            .is_success()
        {
            return Err(24);
        }
    }
    let response = cloud
        .client_commit_file_upload(CCloudClientCommitFileUploadRequest {
            transfer_succeeded: Some(true),
            appid: Some(APP),
            file_sha: Some(hash),
            filename: Some(path.to_string()),
        })
        .await
        .map_err(|_| 24)?;
    if !response.file_committed() {
        return Err(24);
    }
    Ok(())
}

async fn exchange(
    client: &SteamClient,
    work: &Path,
    client_id: u64,
    context: *mut c_void,
    prepare: Prepare,
) -> Result<()> {
    let cloud = Cloud::new(client);
    let http = Client::builder()
        .redirect(reqwest::redirect::Policy::none())
        .timeout(Duration::from_secs(60))
        .build()
        .map_err(|_| 20)?;
    let list = listing(&cloud, 0).await?;
    let revision = list.current_change_number.ok_or(21)?;
    let remote = entries(&list)?;
    let incoming = work.join("incoming");
    let outgoing = work.join("outgoing");
    fs::create_dir(&incoming).map_err(|_| 26)?;
    fs::create_dir(&outgoing).map_err(|_| 26)?;
    let parent = work.parent().ok_or(26)?;
    let cache = parent.join(format!("checked-{}", client.steam_id().ok_or(14)?.as_u64()));
    fs::create_dir_all(&cache).map_err(|_| 26)?;
    for (name, entry) in &remote {
        let cached = cache.join(name);
        let bytes = match fs::read(&cached) {
            Ok(data) if data.len() == entry.size && Sha1::digest(&data).as_slice() == entry.sha => {
                data
            }
            _ => {
                let bytes = fetch(&cloud, &http, entry).await?;
                fs::write(&cached, &bytes).map_err(|_| 26)?;
                bytes
            }
        };
        fs::write(incoming.join(name), bytes).map_err(|_| 26)?;
    }
    // Only local files can be changed by the converter. Recheck the cloud
    // revision after replay, immediately before beginning a write transaction.
    if prepare(context) != 1 {
        return Err(26);
    }
    if listing(&cloud, revision).await?.current_change_number != Some(revision) {
        return Err(23);
    }
    let mut changes = Vec::new();
    for entry in fs::read_dir(outgoing).map_err(|_| 26)? {
        let path = entry.map_err(|_| 26)?.path();
        let name = path.file_name().and_then(|n| n.to_str()).ok_or(26)?;
        if !permitted(name) || path.is_symlink() || !path.is_file() {
            return Err(26);
        }
        let data = fs::read(&path).map_err(|_| 26)?;
        if data.is_empty() || data.len() > MAX || (name == DB && !remote.contains_key(DB)) {
            return Err(26);
        }
        changes.push((name.to_string(), path_for(name, &remote), data));
    }
    if changes.is_empty() {
        return Ok(());
    }
    let batch = cloud
        .begin_app_upload_batch(CCloudBeginAppUploadBatchRequest {
            appid: Some(APP),
            machine_name: Some("Mahoyo iOS".to_string()),
            files_to_upload: changes.iter().map(|(_, path, _)| path.clone()).collect(),
            files_to_delete: vec![],
            client_id: Some(client_id),
            app_build_id: Some(27223256),
        })
        .await
        .map_err(|_| 24)?;
    let id = batch.batch_id();
    if id == 0 {
        return Err(24);
    }
    let result = async {
        if revision.checked_add(1) != batch.app_change_number {
            return Err(23);
        }
        for (_, path, data) in &changes {
            send_one(&cloud, &http, id, path, data).await?
        }
        Ok(())
    }
    .await;
    let complete = CCloudCompleteAppUploadBatchRequest {
        appid: Some(APP),
        batch_id: Some(id),
        batch_eresult: Some(if result.is_ok() { 1 } else { 2 }),
    };
    let committed = cloud.complete_app_upload_batch_blocking(complete).await;
    result?;
    committed.map_err(|_| 24)?;
    let end = listing(&cloud, 0).await?;
    if end.current_change_number != batch.app_change_number {
        return Err(23);
    }
    let verified = entries(&end)?;
    for (name, _, data) in changes {
        if verified.get(&name).ok_or(25)?.sha != Sha1::digest(data).as_slice() {
            return Err(25);
        }
    }
    Ok(())
}

pub(super) fn save_login(id: u64, user: String, token: String, store: Store) -> Result<()> {
    let credential = serde_json::to_vec(&(id, user, token)).map_err(|_| 15)?;
    if store(id, credential.as_ptr(), credential.len()) != 1 {
        return Err(15);
    }
    Ok(())
}

#[no_mangle]
pub extern "C" fn mh_cloud_login(owner: u64, cb: Notify, store: Store) -> i32 {
    blocking(async {
        let (client, id, user, token) = sign_in(cb, true).await?;
        if id == 0 || owner != 0 && id != owner {
            return Err(14);
        }
        client
            .get_depot_decryption_key(DEPOT, APP)
            .await
            .map_err(|_| 6)?;
        let _ = client.log_off();
        save_login(id, user, token, store)
    })
}

/// The opaque Keychain value and the staging context live for this call only.
#[no_mangle]
pub unsafe extern "C" fn mh_cloud_exchange(
    dir: *const c_char,
    owner: u64,
    client_id: u64,
    bytes: *const u8,
    len: usize,
    context: *mut c_void,
    prepare: Prepare,
) -> i32 {
    if dir.is_null()
        || bytes.is_null()
        || len > 65536
        || context.is_null()
        || owner == 0
        || client_id == 0
    {
        return 1;
    }
    blocking(async {
        let directory = CStr::from_ptr(dir).to_str().map_err(|_| 26)?;
        let (id, user, token): (u64, String, String) =
            serde_json::from_slice(std::slice::from_raw_parts(bytes, len)).map_err(|_| 5)?;
        if id != owner {
            return Err(14);
        }
        let (client, _events) = SteamClient::connect(Config::default())
            .await
            .map_err(|_| 2)?;
        let logged = client
            .log_on(LogOnDetails {
                username: user,
                access_token: Some(token),
                should_remember_password: true,
                ..Default::default()
            })
            .await
            .map_err(|err| match err.result() {
                Some(
                    EResult::InvalidPassword
                    | EResult::AccessDenied
                    | EResult::NotLoggedOn
                    | EResult::Revoked
                    | EResult::Expired
                    | EResult::AccountLogonDenied
                    | EResult::InvalidLoginAuthCode
                    | EResult::AccountLoginDeniedNeedTwoFactor,
                ) => 5,
                _ => 2,
            })?;
        if logged.steam_id.as_u64() != owner {
            return Err(14);
        }
        let result = exchange(&client, Path::new(directory), client_id, context, prepare).await;
        let _ = client.log_off();
        result
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn login_matches_the_cloud_exchange_format_and_reports_keychain_failure() {
        extern "C" fn accept(owner: u64, data: *const u8, len: usize) -> i32 {
            let bytes = unsafe { std::slice::from_raw_parts(data, len) };
            let decoded = serde_json::from_slice::<(u64, String, String)>(bytes);
            i32::from(matches!(decoded, Ok((42, user, token))
                if owner == 42 && user == "test" && token == "sample"))
        }
        extern "C" fn reject(_: u64, _: *const u8, _: usize) -> i32 {
            0
        }
        assert_eq!(
            save_login(42, "test".into(), "sample".into(), accept),
            Ok(())
        );
        assert_eq!(
            save_login(42, "test".into(), "sample".into(), reject),
            Err(15)
        );
    }

    #[test]
    fn scoped_paths_and_duplicates() {
        assert!(permitted(&slot(119)));
        assert!(!permitted(&slot(120)));
        assert!(!permitted("WitchOnTheHolyNight-01.sud"));
        let name = slot(0);
        let mut list = CCloudGetAppFileChangelistResponse {
            path_prefixes: vec!["%GameInstall%UserData\\".into()],
            ..Default::default()
        };
        let record = CCloudAppFileInfo {
            file_name: Some(name.clone()),
            path_prefix_index: Some(0),
            raw_file_size: Some(5),
            sha_file: Some(vec![0; 20]),
            ..Default::default()
        };
        list.files.push(record.clone());
        list.files.push(CCloudAppFileInfo {
            file_name: Some(slot(120)),
            ..record.clone()
        });
        let files = entries(&list).unwrap();
        assert_eq!(files.len(), 1);
        assert_eq!(
            path_for(&slot(11), &files),
            "%GameInstall%UserData\\WitchOnTheHolyNight011.sud"
        );
        list.files.push(record.clone());
        assert!(entries(&list).is_err());
        list.files[2].path_prefix_index = Some(3);
        assert!(entries(&list).is_err());
    }
    #[test]
    fn checks_cloud_digest_before_conversion() {
        let file = Remote {
            path: String::new(),
            size: 3,
            sha: Sha1::digest(b"abc").to_vec(),
        };
        assert_eq!(verify(b"abc", &file).unwrap(), b"abc");
        assert!(verify(b"abd", &file).is_err());
        assert!(verify(b"PK\x03\x04", &file).is_err());
    }
}
