import UIKit
import Engine

private func steamProgress(_ code:Int32, _ ptr:UnsafePointer<CChar>?, _ done:UInt64, _ total:UInt64) {
    let value = ptr.map { String(cString:$0) } ?? ""
    DispatchQueue.main.async { SteamSheet.current?.show(code,value,done,total) }
}

final class SteamSheet:UIViewController {
    static weak var current:SteamSheet?
    var cloudLogin = false
    var enableCloudOnInstall = false
    private var cloudSaveFailed = false
    let qr = UIImageView(), note = UILabel(), progress = UIProgressView(progressViewStyle:.default)
    let cancel = UIButton(type:.system), install = UIButton(type:.system)
    let ko = language == "ko"
    var previousIdle = false
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red:0.043,green:0.078,blue:0.137,alpha:1)
        note.textColor = .white
        note.numberOfLines = 0
        note.textAlignment = .center
        note.text = ko ? "Steam에 연결하는 중…" : "Connecting to Steam…"
        qr.contentMode = .scaleAspectFit
        qr.layer.magnificationFilter = .nearest
        qr.isHidden = true
        progress.isHidden = true
        cancel.setTitle(tr("cancel"),for:.normal)
        cancel.addAction(UIAction { [weak self] _ in
            self?.cancel.isEnabled = false
            mh_cancel_steam()
        },for:.touchUpInside)
        install.configuration = .filled()
        install.setTitle(ko ? "Steam에서 바로 설치" : "Install from Steam",for:.normal)
        install.isHidden = true
        install.addAction(UIAction { [weak self] _ in
            self?.install.isHidden = true
            self?.note.text = tr("loading")
            mh_confirm_steam()
        },for:.touchUpInside)
        let stack = UIStackView(arrangedSubviews:[qr,note,progress,install,cancel])
        stack.axis = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        let safe = view.safeAreaLayoutGuide
        let preferred = qr.heightAnchor.constraint(equalToConstant:265)
        preferred.priority = .defaultHigh
        NSLayoutConstraint.activate([stack.centerXAnchor.constraint(equalTo:safe.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo:safe.centerYAnchor),
            stack.widthAnchor.constraint(equalTo:safe.widthAnchor,multiplier:0.86),
            stack.heightAnchor.constraint(lessThanOrEqualTo:safe.heightAnchor,constant:-10),
            preferred,cancel.heightAnchor.constraint(equalToConstant:44)])
        previousIdle = UIApplication.shared.isIdleTimerDisabled
        UIApplication.shared.isIdleTimerDisabled = true
        Self.current = self
    }
    func show(_ stage:Int32,_ value:String,_ done:UInt64,_ total:UInt64) {
        if stage == 7 {
            if CloudSession.owner == 0 { prefs.set(String(done),forKey:"steamOwner") }
            cloudSaveFailed = total != 0
            return
        }
        qr.isHidden = stage != 1
        progress.isHidden = stage != 3
        if stage == 1 {
            guard let generator = CIFilter(name:"CIQRCodeGenerator") else { return }
            generator.setValue(Data(value.utf8),forKey:"inputMessage")
            guard let output = generator.outputImage?.transformed(by:CGAffineTransform(scaleX:8,y:8)),
                  let cg = CIContext().createCGImage(output,from:output.extent) else { return }
            let pad:CGFloat = 24
            qr.image = UIGraphicsImageRenderer(size:CGSize(width:output.extent.width+2*pad,height:output.extent.height+2*pad)).image { context in
                UIColor.white.setFill()
                context.fill(CGRect(origin:.zero,size:CGSize(width:output.extent.width+2*pad,height:output.extent.height+2*pad)))
                UIImage(cgImage:cg).draw(at:CGPoint(x:pad,y:pad))
            }
            note.text = ko ? "다른 기기의 Steam Guard로 QR 코드를 스캔하세요." : "Scan with Steam Guard on another device."
        } else if stage == 4 {
            note.text = "Steam Guard"
            let prompt = UIAlertController(title:"Steam Guard",message:ko ? "이메일 또는 Steam 앱의 인증 코드를 입력하세요." : "Enter the code from your email or Steam app.",preferredStyle:.alert)
            prompt.addTextField { field in
                field.textContentType = .oneTimeCode
                field.autocapitalizationType = .allCharacters
                field.autocorrectionType = .no
            }
            prompt.addAction(UIAlertAction(title:tr("cancel"),style:.cancel) { _ in mh_cancel_steam() })
            prompt.addAction(UIAlertAction(title:tr("ok"),style:.default) { [weak prompt] _ in
                guard let field = prompt?.textFields?.first else { return }
                mh_steam_guard(field.text?.trimmingCharacters(in:.whitespacesAndNewlines) ?? "")
                field.text = nil
            })
            present(prompt,animated:true)
        } else if stage == 6 {
            let gb = Double(total)/1e9
            note.text = ko ? String(format:"소유권 확인 완료 · %.2f GB\n설치 중에는 앱을 열어 두세요.",gb) :
                String(format:"Access confirmed · %.2f GB\nKeep the app open while installing.",gb)
            if cloudSaveFailed { note.text = (note.text ?? "") + "\n" + tr("cloud_keychain_error") }
            install.isHidden = false
        } else if stage == 5 {
            note.text = ko ? "Steam 앱에 로그인 요청이 표시되면 승인하세요." : "Approve the sign-in request in Steam if prompted."
        } else if stage == 2 {
            note.text = ko ? "게임 소유권 확인 중…" : "Checking game access…"
        } else if total > 0 {
            progress.progress = Float(done)/Float(total)
            note.text = value + String(format:"   %.1f%%",Double(done)*100/Double(total))
        }
    }
    func chooseLogin(password:Bool,complete:@escaping (Error?)->Void) {
        if !password {
            mh_steam_login(nil,nil)
            download(complete:complete)
        } else {
            let form = UIAlertController(title:"Steam",message:nil,preferredStyle:.alert)
            form.addTextField { f in
                f.textContentType = .username
                f.autocapitalizationType = .none
                f.autocorrectionType = .no
                f.placeholder = self.ko ? "Steam 계정 이름":"Steam account name"
            }
            form.addTextField { f in
                f.isSecureTextEntry = true
                f.textContentType = .password
                f.placeholder = self.ko ? "비밀번호":"Password"
            }
            form.addAction(UIAlertAction(title:tr("cancel"),style:.cancel) { _ in self.finish(Failure(tr("cancel")),complete:complete) })
            form.addAction(UIAlertAction(title:self.ko ? "로그인":"Sign in",style:.default) { [weak form] _ in
                guard let fields = form?.textFields, let user = fields.first?.text, let password = fields.last?.text,
                      !user.isEmpty, !password.isEmpty else { self.finish(Failure(tr("cancel")),complete:complete); return }
                mh_steam_login(user,password)
                fields.forEach { $0.text = nil }
                self.download(complete:complete)
            })
            present(form,animated:true)
        }
    }
    private func finish(_ result:Error?,complete:@escaping (Error?)->Void) {
        Self.current = nil
        qr.image = nil
        mh_steam_login(nil,nil)
        UIApplication.shared.isIdleTimerDisabled = previousIdle
        if let modal = presentedViewController {
            modal.dismiss(animated:false) { self.dismiss(animated:true) { complete(result) } }
        } else { dismiss(animated:true) { complete(result) } }
    }
    private func download(complete:@escaping (Error?)->Void) {
        DispatchQueue.global(qos:.utility).async {
            var problem:Error?
            do {
                try files.createDirectory(at:gameRoot,withIntermediateDirectories:true)
                let rows = resource("steam12-source-profile").rows("archives")
                let list = rows.map { $0.str("name")+" "+$0.str("bytes") }.joined(separator:"\n")
                let rc:Int32
                if self.cloudLogin {
                    rc = mh_cloud_login(CloudSession.owner,steamProgress,storeCloudCredential)
                } else if self.enableCloudOnInstall {
                    rc = mh_steam_download(gameRoot.path,list,steamProgress,storeCloudCredential)
                } else {
                    rc = mh_steam_download(gameRoot.path,list,steamProgress,nil)
                }
                if rc == 14 { throw Failure(tr("cloud_account_mismatch")) }
                if rc == 15 { throw Failure(tr("cloud_keychain_error")) }
                if rc != 0 {
                    let messages = self.ko ?
                      ["","설치 폴더 확인 필요","Steam 연결 실패","QR 요청 실패","인증 만료 또는 취소","Steam 로그인 실패","이 계정의 게임 접근 권한을 확인하세요.","지원 버전 확인 실패","다운로드 서버 연결 실패","전송 중단. 다시 로그인하면 이어받습니다.","취소했습니다.","Steam 작업 실패","Steam 1.1 호환 파일을 가져오지 못했습니다."] :
                      ["","Check the install folder","Connection failed","QR request failed","Login expired","Login failed","Check game ownership","Game version unavailable","Content server unavailable","Transfer interrupted. Sign in again to resume.","Cancelled","Steam operation failed","Steam 1.1 compatibility file unavailable."]
                    throw Failure(messages.indices.contains(Int(rc)) ? messages[Int(rc)] : "Steam · \(rc)")
                }
            } catch { problem = error }
            let result = problem
            DispatchQueue.main.async {
                self.finish(result,complete:complete)
            }
        }
    }
}
