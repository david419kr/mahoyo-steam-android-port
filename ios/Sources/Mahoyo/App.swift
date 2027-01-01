import SwiftUI
import CommonCrypto
import Darwin
import Engine

@main
struct MahoyoApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var delegate
    var body: some Scene {
        WindowGroup { Host().ignoresSafeArea().statusBarHidden(true) }
    }
}
final class AppDelegate: NSObject, UIApplicationDelegate {
    static weak var playingWindow:UIWindow?
    func application(_ application:UIApplication, supportedInterfaceOrientationsFor window:UIWindow?) -> UIInterfaceOrientationMask {
        guard let active = Self.playingWindow, window == nil || window === active else { return .allButUpsideDown }
        return .landscape
    }
}
struct Host: UIViewControllerRepresentable {
    func makeUIViewController(context:Context) -> Launcher { Launcher() }
    func updateUIViewController(_ controller:Launcher,context:Context) {}
}

final class Launcher: UIViewController {
    let status = UILabel(), bar = UIProgressView(progressViewStyle:.default)
    let primary = UIButton(type:.system), secondary = UIButton(type:.system)
    private let setup = UIStackView()
    private let spinner = UIActivityIndicatorView(style:.large)
    private var openOnAppearance = true
    private var loading = false
    private var verification:Progress?
    private let receipt = gameRoot.appendingPathComponent(".verified-27223256")
    private var downloaded:Bool { files.fileExists(atPath:receipt.path) }
    private var completeFiles:Bool {
        let list = resource("steam12-source-profile").rows("archives")
        guard list.count == 52 else { return false }
        return (list.map { $0.str("name") } + ["WoH.exe","compat/WoH.exe"]).allSatisfy {
            files.fileExists(atPath:gameRoot.appendingPathComponent($0).path)
        }
    }
    private var installed:Bool { files.fileExists(atPath:engineRoot.appendingPathComponent(".steam-ready").path) }
    private var ko:Bool { language == "ko" }
    override var preferredStatusBarStyle:UIStatusBarStyle { .lightContent }
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red:0.043,green:0.078,blue:0.137,alpha:1)
        let title = UILabel()
        title.text = language == "ko" ? "마법사의 밤" : "WITCH ON THE HOLY NIGHT"
        title.font = .systemFont(ofSize:29,weight:.semibold)
        title.adjustsFontSizeToFitWidth = true
        title.textAlignment = .center
        title.textColor = .white
        status.textColor = UIColor(white:0.83,alpha:1)
        status.numberOfLines = 0
        status.textAlignment = .center
        status.font = .systemFont(ofSize:15)
        bar.isHidden = true
        primary.configuration = .filled()
        primary.tintColor = .init(red:0.20,green:0.40,blue:0.64,alpha:1)
        primary.addTarget(self,action:#selector(begin),for:.touchUpInside)
        secondary.addTarget(self,action:#selector(passwordLogin),for:.touchUpInside)
        let stack = setup
        [title,status,bar,primary,secondary].forEach { stack.addArrangedSubview($0) }
        spinner.color = .white
        spinner.center = CGPoint(x:view.bounds.midX,y:view.bounds.midY)
        spinner.autoresizingMask = [.flexibleLeftMargin,.flexibleRightMargin,.flexibleTopMargin,.flexibleBottomMargin]
        view.addSubview(spinner)
        stack.isHidden = installed
        stack.axis = .vertical
        stack.spacing = 18
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([stack.centerXAnchor.constraint(equalTo:safe.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo:safe.centerYAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualToConstant:440),
            stack.widthAnchor.constraint(lessThanOrEqualTo:safe.widthAnchor,constant:-38),
            stack.widthAnchor.constraint(greaterThanOrEqualToConstant:260),
            primary.heightAnchor.constraint(equalToConstant:48)])
        refresh()
        if !installed && downloaded { prepareGame() }
        NotificationCenter.default.addObserver(self,selector:#selector(pauseVerification),
            name:UIApplication.didEnterBackgroundNotification,object:nil)
    }
    override func viewDidAppear(_ animated:Bool) {
        super.viewDidAppear(animated)
        if openOnAppearance && installed && !loading {
            openOnAppearance = false
            begin()
        } else if !loading {
            setup.isHidden = false
            refresh()
        }
    }
    func refresh(_ note:String? = nil) {
        if loading { return }
        let ready = installed
        let saved = downloaded
        let pending = !ready && !saved && completeFiles
        secondary.isHidden = ready || saved
        primary.setTitle(ready ? tr("retry") : saved ? (ko ? "게임 데이터 준비" : "Prepare game") :
            pending ? (ko ? "파일 검증 계속" : "Resume verification") : (ko ? "Steam QR로 로그인" : "Sign in with Steam QR"),for:.normal)
        secondary.setTitle(pending ? (ko ? "Steam에서 파일 복구" : "Repair from Steam") :
            (ko ? "계정 이름과 비밀번호로 로그인" : "Use account name and password"),for:.normal)
        status.text = note ?? (ready ? nil : saved ? (ko ? "Steam 데이터 다운로드 및 검증 완료" : "Steam files verified") :
            pending ? (ko ? "다운로드 완료" : "Download complete") : (ko ? "게임을 보유한 Steam 계정으로 로그인하세요." : "Sign in with a Steam account that owns the game."))
        status.isHidden = status.text == nil
    }
    @objc func passwordLogin() { login(true) }
    private func login(_ password:Bool) {
        guard !loading else { return }
        // Steam needs the persistence choice before it issues a QR challenge or accepts credentials.
        guard CloudSession.owner == 0 && !CloudSession.enabled else {
            startInstallLogin(password,cloud:false)
            return
        }
        let prompt = UIAlertController(title:tr("cloud_install_title"),message:tr("cloud_install_message"),preferredStyle:.alert)
        prompt.addAction(UIAlertAction(title:tr("cloud_later"),style:.default) { [weak self] _ in
            self?.startInstallLogin(password,cloud:false)
        })
        prompt.addAction(UIAlertAction(title:tr("cloud_enable"),style:.default) { [weak self] _ in
            self?.startInstallLogin(password,cloud:true)
        })
        present(prompt,animated:true)
    }
    private func startInstallLogin(_ password:Bool,cloud:Bool) {
        busy(true)
        let sheet = SteamSheet()
        sheet.enableCloudOnInstall = cloud
        sheet.modalPresentationStyle = .fullScreen
        present(sheet,animated:true) { [weak self] in
            sheet.chooseLogin(password:password) { [weak self] error in
                guard let self else { return }
                if let error { self.failed(error) }
                else { self.verifyDownload() }
            }
        }
    }
    func busy(_ flag:Bool) {
        loading = flag
        primary.isEnabled = !flag
        secondary.isEnabled = !flag
        status.isHidden = false
        bar.isHidden = !flag
        bar.progress = 0
    }
    @objc func begin() {
        if verification != nil { pauseVerification(); return }
        guard installed else {
            if downloaded { prepareGame() } else if completeFiles { verifyDownload() } else { login(false) }
            return
        }
        guard !loading else { return }
        openOnAppearance = false
        setup.isHidden = true
        spinner.startAnimating()
        busy(true)
        DispatchQueue.global(qos:.userInitiated).async {
            do {
                let media = try MediaStore(root:gameRoot)
                let engine = try Runtime(root:engineRoot)
                let scene = engine.send()
                media.dialogueFont(language).preload(media)
                let renderer = try SceneRenderer(media:media)
                for layer in scene.rows("layers") {
                    let name = layer.str("image")
                    if !name.isEmpty && renderer.texture(name) == nil { throw Failure(tr("game_data_error")+" · "+name) }
                }
                DispatchQueue.main.async {
                    self.busy(false)
                    self.spinner.stopAnimating()
                    let player = Player(engine:engine,renderer:renderer)
                    player.modalPresentationStyle = .fullScreen
                    AppDelegate.playingWindow = self.view.window
                    self.present(player,animated:false) {
                        self.view.window?.windowScene?.requestGeometryUpdate(.iOS(interfaceOrientations:.landscape))
                    }
                }
            } catch { self.failed(error) }
        }
    }
    func failed(_ error:Error) {
        DispatchQueue.main.async { self.busy(false); self.spinner.stopAnimating(); self.setup.isHidden = false; self.refresh(error.localizedDescription) }
    }
    @objc private func pauseVerification() {
        verification?.cancel()
    }
    override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        pauseVerification()
    }
    private func verifyDownload() {
        guard verification == nil else { return }
        busy(true)
        let task = Progress(totalUnitCount:54)
        verification = task
        primary.setTitle(ko ? "검증 일시 정지" : "Pause verification",for:.normal)
        primary.isEnabled = true
        secondary.isHidden = true
        let idle = UIApplication.shared.isIdleTimerDisabled
        UIApplication.shared.isIdleTimerDisabled = true
        DispatchQueue.global(qos:.utility).async {
            var problem:Error?
            do {
                try Self.verify(task) { name,fraction in
                    DispatchQueue.main.async {
                        guard self.verification === task else { return }
                        self.status.text = name + String(format:"  %.1f%%",fraction*100)
                        self.bar.progress = fraction
                    }
                }
                if !task.isCancelled { try Data("27223256\n".utf8).write(to:self.receipt,options:.atomic) }
            } catch { problem = error }
            let result = problem
            DispatchQueue.main.async {
                UIApplication.shared.isIdleTimerDisabled = idle
                self.verification = nil
                self.busy(false)
                if task.isCancelled { self.refresh(self.ko ? "검증 일시 정지됨" : "Verification paused") }
                else if let result { self.refresh(result.localizedDescription) }
                else { self.prepareGame() }
            }
        }
    }
    // The whole 18 GB traversal uses one fixed allocation. No autoreleased
    // NSData objects and no per-block UI callbacks survive a read.
    static func verify(_ task:Progress, progress:(String,Float)->Void) throws {
        var rows = resource("steam12-source-profile").rows("archives")
        guard rows.count==52 else { throw Failure("Steam 1.2 profile") }
        rows.append(["name":"WoH.exe","bytes":5970504,"sha256":"59ba31018c67aa022e78b6e42ab131440bed65f46e1eee645fe159d9b3694482"])
        rows.append(["name":"compat/WoH.exe","bytes":6237464,"sha256":"7a718cfca3fccafd9d7984e41206473a6152098d6e0f7374c52abf1581b6ad9a"])
        let total = rows.reduce(Int64(0)) { $0 + Int64($1.num("bytes")) }
        let capacity = 512*1024
        let block = UnsafeMutableRawPointer.allocate(byteCount:capacity,alignment:64)
        defer { block.deallocate() }
        var completed:Int64 = 0, last:UInt64 = 0
        let checkpoint = files.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("Verified-27223256")
        try files.createDirectory(at:checkpoint,withIntermediateDirectories:true)
        for (i,row) in rows.enumerated() {
            if task.isCancelled { return }
            try autoreleasepool {
                let name = row.str("name")
                var file = gameRoot.appendingPathComponent(name)
                let fd = Darwin.open(file.path,O_RDONLY|O_NOFOLLOW)
                guard fd >= 0 else { throw Failure(name+" · "+tr("game_data_error")) }
                defer { Darwin.close(fd) }
                var info = stat()
                guard fstat(fd,&info)==0, info.st_size == Int64(row.num("bytes")) else { throw Failure(name+" · size") }
                let token = Data("\(row.str("sha256")):\(info.st_ino):\(info.st_size):\(info.st_mtimespec.tv_sec):\(info.st_mtimespec.tv_nsec)".utf8)
                let stamp = checkpoint.appendingPathComponent(String(i))
                if (try? Data(contentsOf:stamp)) == token {
                    completed += info.st_size
                    return
                }
                var hash = CC_SHA256_CTX()
                guard CC_SHA256_Init(&hash)==1 else { throw Failure("SHA-256") }
                var readBytes:Int64 = 0
                while readBytes < info.st_size {
                    if task.isCancelled { return }
                    let n = Darwin.read(fd,block,capacity)
                    if n<0 && errno==EINTR { continue }
                    guard n>0,CC_SHA256_Update(&hash,block,CC_LONG(n))==1 else { throw Failure(name+" · read") }
                    readBytes += Int64(n)
                    let now = DispatchTime.now().uptimeNanoseconds
                    if now-last >= 250_000_000 {
                        last = now
                        progress(name,Float(completed+readBytes)/Float(total))
                    }
                }
                var bytes = [UInt8](repeating:0,count:32)
                guard CC_SHA256_Final(&bytes,&hash)==1, bytes.map({String(format:"%02x",$0)}).joined()==row.str("sha256")
                    else { throw Failure(name+" · SHA-256") }
                completed += readBytes
                try token.write(to:stamp,options:.atomic)
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try? file.setResourceValues(values)
            }
        }
    }
    private func prepareGame() {
        guard !loading, downloaded else { return }
        busy(true)
        status.text = ko ? "게임 데이터 준비 중…" : "Preparing game data…"
        primary.setTitle(tr("loading"),for:.normal)
        secondary.isHidden = true
        bar.progress = 0.05
        let idle = UIApplication.shared.isIdleTimerDisabled
        UIApplication.shared.isIdleTimerDisabled = true
        DispatchQueue.global(qos:.userInitiated).async {
            defer { DispatchQueue.main.async { UIApplication.shared.isIdleTimerDisabled = idle } }
            do {
                let stage = gameRoot.appendingPathComponent(".preparing",isDirectory:true)
                let fresh = stage.appendingPathComponent("engine",isDirectory:true)
                if files.fileExists(atPath:stage.path) { try files.removeItem(at:stage) }
                try files.createDirectory(at:fresh,withIntermediateDirectories:true)
                defer { try? files.removeItem(at:stage) }
                guard let rules = Bundle.main.url(forResource:"install-rules",withExtension:"txt") else {
                    throw Failure("Missing installation rules")
                }
                let code = mh_prepare_tables(gameRoot.appendingPathComponent("compat/WoH.exe").path,
                                             gameRoot.appendingPathComponent("WoH.exe").path,fresh.path,rules.path)
                guard code == 0 else { throw Failure(tr("game_data_error")+" · tables \(code)") }
                DispatchQueue.main.async { self.bar.progress = 0.32 }
                let archives = resource("steam12-source-profile").rows("archives").map {
                    gameRoot.appendingPathComponent($0.str("name")).path
                }.joined(separator:"\n")
                guard mh_prepare_archive(archives,fresh.path) == 1 else {
                    throw Failure(tr("game_data_error")+" · HFA")
                }
                DispatchQueue.main.async { self.bar.progress = 0.92 }
                _ = try Runtime(root:fresh)
                _ = try MediaStore(root:stage)
                if files.fileExists(atPath:engineRoot.path) {
                    _ = try files.replaceItemAt(engineRoot,withItemAt:fresh)
                } else { try files.moveItem(at:fresh,to:engineRoot) }
                DispatchQueue.main.async { self.busy(false); self.begin() }
            } catch { self.failed(error) }
        }
    }
}
