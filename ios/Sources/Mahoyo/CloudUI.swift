import UIKit
import Engine

extension Player {
    func refreshCloudControls() {
        cloudButton.isHidden = scene.str("scene") != "title" || !CloudSession.enabled
        cloudButton.setTitle(tr("cloud_sync_now"),for:.normal)
        cloudButton.isEnabled = cloudJob==nil
        if panelID=="settings" { settings() }
    }
    func addCloudControls(_ body:UIStackView) {
        let toggle = UISwitch()
        toggle.isOn = CloudSession.enabled
        toggle.accessibilityLabel = tr("cloud_title")
        toggle.addAction(UIAction { [weak self,weak toggle] _ in
            guard let self,let toggle else { return }
            if toggle.isOn {
                toggle.isOn = false
                self.cloudLogin()
            } else {
                if self.cloudJob != nil { mh_cancel_steam() }
                self.cloudAgain = false
                let deleted = CloudSession.disable()
                self.refreshCloudControls()
                if !deleted { self.message(tr("cloud_keychain_error")) }
            }
        },for:.valueChanged)
        line(body,[label(tr("cloud_title"),18),toggle],equal:false)
        if CloudSession.enabled {
            line(body,[button(tr("cloud_sync_now")) { [weak self] in self?.syncCloud(manual:true) }])
        }
    }
    func cloudLogin() {
        guard cloudJob == nil, presentedViewController == nil else { return }
        let ko = language == "ko"
        let a = UIAlertController(title:tr("cloud_title"),message:nil,preferredStyle:.alert)
        a.addAction(UIAlertAction(title:ko ? "QR로 로그인" : "Sign in with QR",style:.default) { [weak self] _ in self?.beginCloudLogin(false) })
        a.addAction(UIAlertAction(title:ko ? "계정 이름과 비밀번호" : "Account name and password",style:.default) { [weak self] _ in self?.beginCloudLogin(true) })
        a.addAction(UIAlertAction(title:tr("cancel"),style:.cancel))
        present(a,animated:true)
    }
    private func beginCloudLogin(_ password:Bool) {
        let sheet = SteamSheet()
        sheet.cloudLogin = true
        sheet.modalPresentationStyle = .fullScreen
        present(sheet,animated:true) { [weak self] in
            sheet.chooseLogin(password:password) { [weak self] error in
                guard let self else { return }
                self.refreshCloudControls()
                if let error { self.message(error.localizedDescription) }
                else { self.syncCloud(manual:true) }
            }
        }
    }
    func syncCloud(manual:Bool) {
        guard CloudSession.enabled else { if manual { cloudLogin() }; return }
        if prefs.bool(forKey:"cloudLoginNeeded") {
            if manual { cloudLogin() }
            return
        }
        if cloudJob != nil {
            if manual { message(tr("save_sync_busy")) }
            else { cloudAgain = true }
            return
        }
        if manual { message(tr("save_sync_busy")) }
        let job = CloudSync(self,manual:manual)
        cloudJob = job
        cloudButton.isEnabled = false
        job.start()
    }
}
