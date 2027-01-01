use super::*;
use sha1::{Digest, Sha1};
use steamwire::cdn::{DepotManifest, FileData};

#[derive(Default)]
struct Sample {
    active: AtomicUsize,
    peak: AtomicUsize,
    fetched: AtomicUsize,
}
impl ChunkSource for Sample {
    async fn chunk(&self, c: &ChunkData) -> steamwire::Result<Vec<u8>> {
        let current = self.active.fetch_add(1, Ordering::SeqCst) + 1;
        self.peak.fetch_max(current, Ordering::SeqCst);
        self.fetched.fetch_add(1, Ordering::SeqCst);
        // Synchronous work here would serialize on the old async-only path.
        std::thread::sleep(Duration::from_millis(30));
        self.active.fetch_sub(1, Ordering::SeqCst);
        Ok(vec![(c.offset / 1024 + 1) as u8; 1024])
    }
}

#[test]
fn parallel_decode_resumes_and_checks_data() {
    let dir = std::env::temp_dir().join(format!(
        "mahoyo-qa-{}-{}",
        std::process::id(),
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap()
            .as_nanos()
    ));
    std::fs::create_dir(&dir).unwrap();
    let mut data = Vec::new();
    let mut chunks = Vec::new();
    for n in 1..=16 {
        let block = vec![n; 1024];
        chunks.push(ChunkData {
            chunk_id: Sha1::digest(&block).to_vec(),
            offset: data.len() as u64,
            uncompressed_length: 1024,
            compressed_length: 512,
            ..Default::default()
        });
        data.extend(block);
    }
    let name = "data00000.hfa";
    let file = FileData {
        file_name: name.into(),
        total_size: data.len() as u64,
        file_hash: Sha1::digest(&data).to_vec(),
        chunks,
        ..Default::default()
    };
    let manifest = DepotManifest {
        files: vec![file],
        ..Default::default()
    };
    let plan = DepotPlan::new(None, &manifest, allowed);
    let mut previous = data[..4096].to_vec();
    previous[14] ^= 1;
    let partial = dir.join("data00000.hfa.steamwire-partial");
    std::fs::write(&partial, previous).unwrap();
    let mock = Arc::new(Sample::default());
    let network = Arc::new(AtomicU64::new(0));
    let worker = Workers {
        pool: vec![mock.clone()],
        turn: AtomicUsize::new(0),
        received: network.clone(),
    };
    let downloader = DepotDownloader::with_source(worker).with_parallel(12);
    let rt = tokio::runtime::Builder::new_multi_thread()
        .worker_threads(5)
        .enable_all()
        .build()
        .unwrap();
    rt.block_on(downloader.download(&dir, &plan, |_| {}))
        .unwrap();
    assert_eq!(std::fs::read(dir.join(name)).unwrap(), data);
    assert_eq!(mock.fetched.load(Ordering::SeqCst), 13);
    assert_eq!(network.load(Ordering::SeqCst), 13 * 512);
    assert!(mock.peak.load(Ordering::SeqCst) > 1);
    println!(
        "peak simultaneous decodes: {}",
        mock.peak.load(Ordering::SeqCst)
    );
    rt.block_on(downloader.download(&dir, &plan, |_| {}))
        .unwrap();
    assert_eq!(mock.fetched.load(Ordering::SeqCst), 13);
    std::fs::remove_file(dir.join(name)).unwrap();
    std::fs::remove_dir(dir).unwrap();
}
