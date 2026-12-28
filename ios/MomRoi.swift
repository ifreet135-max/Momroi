import UIKit
import WebKit
import CoreLocation
import UserNotifications

let kho = UserDefaults.standard

/// Gửi vị trí 24/24. iOS luôn hiện dấu định vị màu xanh khi app chạy nền để chủ máy biết.
final class DinhVi: NSObject, CLLocationManagerDelegate {
    static let chung = DinhVi()
    private let lm = CLLocationManager()
    private var cuoi: CLLocation?
    private var guiLuc = Date.distantPast
    private var guiO: CLLocation?
    private var dangGui = false
    private var nhip: Timer?
    private(set) var chay = false
    private var rao: CLLocation?
    private var henLuc = Date.distantPast
    var khiDoi: (() -> Void)?

    var bat: Bool { return kho.bool(forKey: "bat") }
    var quyen: String {
        switch lm.authorizationStatus {
        case .authorizedAlways: return "luon"
        case .authorizedWhenInUse: return "dung"
        default: return "khong"
        }
    }

    override init() {
        super.init()
        lm.delegate = self
        lm.desiredAccuracy = kCLLocationAccuracyHundredMeters
        lm.distanceFilter = kCLDistanceFilterNone
        lm.pausesLocationUpdatesAutomatically = false
        lm.activityType = .other
        UIDevice.current.isBatteryMonitoringEnabled = true
    }

    func batDau() {
        guard bat else { return }
        switch lm.authorizationStatus {
        case .notDetermined: lm.requestWhenInUseAuthorization(); return
        case .denied, .restricted: chay = false; khiDoi?(); return
        default: break
        }
        lm.allowsBackgroundLocationUpdates = true
        lm.showsBackgroundLocationIndicator = true
        lm.startUpdatingLocation()
        // Giúp iOS mở lại app khi hệ thống đã tắt nó và máy di chuyển.
        lm.startMonitoringSignificantLocationChanges()
        lm.startMonitoringVisits()
        henNhacMoLai(sau: 45 * 60)
        if !chay {
            chay = true
            nhip?.invalidate()
            nhip = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
                self?.gui()
                self?.henNhacMoLai(sau: 45 * 60)
            }
        }
        khiDoi?()
    }

    func tat() {
        kho.set(false, forKey: "bat")
        kho.removeObject(forKey: "may")
        lm.stopUpdatingLocation()
        lm.stopMonitoringSignificantLocationChanges()
        lm.stopMonitoringVisits()
        for r in lm.monitoredRegions { lm.stopMonitoring(for: r) }
        rao = nil
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["molai"])
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["molai"])
        nhip?.invalidate()
        nhip = nil
        cuoi = nil
        guiO = nil
        chay = false
        khiDoi?()
    }

    /// Hàng rào ảo quanh chỗ đang đứng: ra khỏi đó thì iOS có thể mở lại app đã bị tắt.
    private func datRao(_ l: CLLocation) {
        guard CLLocationManager.isMonitoringAvailable(for: CLCircularRegion.self) else { return }
        if let c = rao, c.distance(from: l) < 60 { return }
        rao = l
        let r = CLCircularRegion(center: l.coordinate, radius: 100, identifier: "quanhday")
        r.notifyOnEntry = false
        r.notifyOnExit = true
        lm.startMonitoring(for: r)
    }

    /// App còn chạy thì lời nhắc này bị dời mãi về sau. Nó chỉ hiện khi app đã bị tắt.
    private func henNhacMoLai(sau: TimeInterval, xong: (() -> Void)? = nil) {
        if xong == nil && Date().timeIntervalSince(henLuc) < 300 { return }
        henLuc = Date()
        let nd = UNMutableNotificationContent()
        nd.title = "Định vị đang tạm dừng"
        nd.body = "Chạm để Móm tiếp tục chia sẻ vị trí với người ấy."
        nd.sound = .default
        let y = UNNotificationRequest(identifier: "molai", content: nd, trigger: UNTimeIntervalNotificationTrigger(timeInterval: sau, repeats: false))
        UNUserNotificationCenter.current().add(y) { _ in xong?() }
    }

    /// Người dùng vuốt xoá app.
    func sapBiTat() {
        guard bat && chay else { return }
        if let l = cuoi { rao = nil; datRao(l) }
        let cho = DispatchSemaphore(value: 0)
        henNhacMoLai(sau: 3) { cho.signal() }
        _ = cho.wait(timeout: .now() + 2)
    }

    func locationManager(_ manager: CLLocationManager, didExitRegion region: CLRegion) { batDau() }
    func locationManager(_ manager: CLLocationManager, didVisit visit: CLVisit) { batDau() }

    func xinLuon() {
        if lm.authorizationStatus == .authorizedWhenInUse && !kho.bool(forKey: "daXinLuon") {
            kho.set(true, forKey: "daXinLuon")
            lm.requestAlwaysAuthorization()
        } else if let u = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(u)
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if bat { batDau() }
        khiDoi?()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let l = locations.last, l.horizontalAccuracy >= 0 else { return }
        cuoi = l
        datRao(l)
        let cho = Date().timeIntervalSince(guiLuc)
        let xa = guiO.map { $0.distance(from: l) > 30 } ?? true
        if cho > 60 || (xa && cho > 15) { gui() }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}

    /// Mất mạng thì giữ lại, nhịp sau tự gửi lại.
    private func gui() {
        guard bat, !dangGui, let l = cuoi,
              let may = kho.dictionary(forKey: "may") as? [String: String],
              let ma = may["ma"], let goc = may["url"], let khoa = may["key"],
              let u = URL(string: goc + "/rest/v1/rpc/gui_vi_tri") else { return }
        dangGui = true
        let pin = UIDevice.current.batteryLevel
        let tuoi = max(0, Int(Date().timeIntervalSince(l.timestamp)))
        let o: [String: Any] = ["p_ma": ma, "p_lat": l.coordinate.latitude, "p_lng": l.coordinate.longitude,
                                "p_sai_so": l.horizontalAccuracy, "p_pin": pin < 0 ? -1 : Int(pin * 100), "p_tuoi_giay": tuoi]
        var r = URLRequest(url: u, timeoutInterval: 15)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue(khoa, forHTTPHeaderField: "apikey")
        r.httpBody = try? JSONSerialization.data(withJSONObject: o)
        var viec = UIBackgroundTaskIdentifier.invalid
        viec = UIApplication.shared.beginBackgroundTask {
            UIApplication.shared.endBackgroundTask(viec)
            viec = .invalid
        }
        URLSession.shared.dataTask(with: r) { d, resp, _ in
            let ok = (resp as? HTTPURLResponse)?.statusCode == 200
            let chu = d.flatMap { String(data: $0, encoding: .utf8) }?.trimmingCharacters(in: .whitespacesAndNewlines)
            DispatchQueue.main.async {
                self.dangGui = false
                if ok && chu == "true" {
                    self.guiLuc = Date()
                    self.guiO = l
                } else if ok && chu == "false" && (kho.dictionary(forKey: "may")?["ma"] as? String) == ma {
                    self.tat() // đã tắt chia sẻ hoặc chuyển sang máy khác
                }
                if viec != .invalid {
                    UIApplication.shared.endBackgroundTask(viec)
                    viec = .invalid
                }
            }
        }.resume()
    }
}

final class ManHinh: UIViewController, WKScriptMessageHandler, WKNavigationDelegate {
    private var web: WKWebView!
    override var preferredStatusBarStyle: UIStatusBarStyle { return .darkContent }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 1, green: 0.945, blue: 0.96, alpha: 1)
        let c = WKWebViewConfiguration()
        c.userContentController.add(self, name: "momroi")
        c.applicationNameForUserAgent = "MomRoi/1.1 (vn.momroi.app)"
        web = WKWebView(frame: view.bounds, configuration: c)
        web.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        web.navigationDelegate = self
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.scrollView.bounces = false
        view.addSubview(web)
        DinhVi.chung.khiDoi = { [weak self] in self?.baoTrangThai() }
        nap()
    }

    private func nap() {
        guard let u = Bundle.main.url(forResource: "index", withExtension: "html"),
              let s = try? String(contentsOf: u, encoding: .utf8) else { return }
        let kv = Data((kho.string(forKey: "kv") ?? "{}").utf8).base64EncodedString()
        web.loadHTMLString(s.replacingOccurrences(of: "__KV__", with: kv), baseURL: URL(string: "https://momroi.local/"))
    }

    func baoTrangThai() {
        guard web != nil else { return }
        let d = DinhVi.chung
        let chay = d.chay, quyen = d.quyen
        DispatchQueue.global().async {
            let gps = CLLocationManager.locationServicesEnabled()
            DispatchQueue.main.async {
                self.web.evaluateJavaScript("window.trangThai&&trangThai({nen:'ios',chay:\(chay),quyen:'\(quyen)',pin:true,gps:\(gps)})", completionHandler: nil)
            }
        }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { nap() }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if navigationAction.navigationType == .linkActivated, let u = navigationAction.request.url {
            moNgoai(u.absoluteString)
            decisionHandler(.cancel)
        } else {
            decisionHandler(.allow)
        }
    }

    private func moNgoai(_ s: String) {
        if s.hasPrefix("https://"), let u = URL(string: s) { UIApplication.shared.open(u) }
    }

    private func moCaiDat() {
        if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let o = message.body as? [String: Any], let lenh = o["lenh"] as? String else { return }
        let x = o["x"] as? String ?? ""
        switch lenh {
        case "luu": kho.set(x, forKey: "kv")
        case "bat":
            guard let j = try? JSONSerialization.jsonObject(with: Data(x.utf8)), let may = j as? [String: String] else { return }
            kho.set(may, forKey: "may")
            kho.set(true, forKey: "bat")
            if DinhVi.chung.quyen == "khong" && kho.bool(forKey: "daXin") { moCaiDat() }
            kho.set(true, forKey: "daXin")
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
            DinhVi.chung.batDau()
        case "tat": DinhVi.chung.tat()
        case "hoi": baoTrangThai()
        case "quyen": DinhVi.chung.xinLuon()
        case "gps", "caidatapp": moCaiDat()
        case "xinbao": UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        case "nhac": datNhac(x)
        case "chep": UIPasteboard.general.string = x
        case "mo": moNgoai(x)
        case "chiase":
            let v = UIActivityViewController(activityItems: [x], applicationActivities: nil)
            v.popoverPresentationController?.sourceView = view
            v.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
            present(v, animated: true)
        default: break
        }
    }

    private func datNhac(_ s: String) {
        let tt = UNUserNotificationCenter.current()
        tt.removePendingNotificationRequests(withIdentifiers: (0..<40).map { "nhac\($0)" })
        guard let j = try? JSONSerialization.jsonObject(with: Data(s.utf8)), let ds = j as? [[String: Any]] else { return }
        for (n, o) in ds.enumerated() {
            guard let at = (o["at"] as? NSNumber)?.doubleValue else { continue }
            let con = at / 1000 - Date().timeIntervalSince1970
            if con < 1 { continue }
            let nd = UNMutableNotificationContent()
            nd.title = o["t"] as? String ?? "Móm Rồi"
            nd.body = o["b"] as? String ?? ""
            nd.sound = .default
            tt.add(UNNotificationRequest(identifier: "nhac\(n)", content: nd, trigger: UNTimeIntervalNotificationTrigger(timeInterval: con, repeats: false)))
        }
    }
}

@main
final class UngDung: UIResponder, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    var window: UIWindow?
    private let man = ManHinh()

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        let w = UIWindow(frame: UIScreen.main.bounds)
        w.rootViewController = man
        w.makeKeyAndVisible()
        window = w
        DinhVi.chung.batDau()
        return true
    }

    func applicationWillTerminate(_ application: UIApplication) {
        DinhVi.chung.sapBiTat()
    }

    func applicationDidBecomeActive(_ application: UIApplication) {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["molai"])
        DinhVi.chung.batDau()
        man.baoTrangThai()
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}
