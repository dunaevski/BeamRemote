import Foundation
import Security
import Network

func validIP(_ host:String) -> Bool {
    guard IPv4Address(host) != nil else { return false }
    let parts = host.split(separator:".").compactMap { UInt8($0) }
    guard parts.count == 4 else { return false }
    return parts[0] == 10 || (parts[0] == 192 && parts[1] == 168) ||
        (parts[0] == 172 && (16...31).contains(parts[1]))
}

final class Xiaomi: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    static let shared = Xiaomi()
    private lazy var client: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpMaximumConnectionsPerHost = 1
        config.timeoutIntervalForRequest = 4
        config.timeoutIntervalForResource = 7
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config, delegate:self, delegateQueue:nil)
    }()
    func urlSession(_ session:URLSession, task:URLSessionTask, willPerformHTTPRedirection response:HTTPURLResponse,
                    newRequest request:URLRequest, completionHandler:@escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
    func request(_ host:String,_ key:String,_ launch:Bool, done:@escaping (String,[Shortcut]?) -> Void) {
        let query:String
        if launch {
            guard key.range(of:"^[A-Za-z0-9_]+([.][A-Za-z0-9_]+)+$",options:.regularExpression) != nil else {
                done("Проверь имя пакета",nil); return
            }
            query = "startapp&type=packagename&packagename=" + key
        } else if key == "list" {
            query = "getinstalledapp&count=999&changeIcon=1"
        } else if key.hasPrefix("hdmi") {
            query = "changesource&source=" + key
        } else {
            query = "keyevent&keycode=" + key
        }
        guard validIP(host), let url = URL(string:"http://\(host):6095/controller?action=\(query)") else {
            done("Проверь адрес",nil); return
        }
        client.dataTask(with:url) { data,response,error in
            func finish(_ message:String,_ items:[Shortcut]? = nil) {
                DispatchQueue.main.async { done(message,items) }
            }
            guard let http = response as? HTTPURLResponse,(200..<300).contains(http.statusCode) else {
                finish(error?.localizedDescription ?? "Ошибка HTTP проектора"); return
            }
            let json = (try? JSONSerialization.jsonObject(with:data ?? Data())) as? [String:Any]
            if let status = json?["status"] as? Int, status != 0 {
                finish("Проектор отклонил запрос · \(status)"); return
            }
            guard key == "list" else { finish("Проектор · запрос отправлен"); return }
            let payload = json?["data"] as? [String:Any] ?? json
            guard let rows = payload?["AppInfo"] as? [[String:Any]] else {
                finish("Прошивка не вернула список. Введи имя пакета."); return
            }
            var items = [String:String]()
            for row in rows {
                if let id = row["PackageName"] as? String {
                    items[id] = row["AppName"] as? String ?? id
                }
            }
            finish("Приложений · \(items.count)",items.map { Shortcut($0.value,$0.key) }.sorted { $0.name < $1.name })
        }.resume()
    }
}

final class Stick {
    static let shared = Stick()
    private var pairing:PairingManager?
    private var remote:RemoteManager?
    private var host = ""
    private var ready = false
    private var waiting = false
    private var generation = 0
    private var notify: (String)->Void = { _ in }

    func start(_ ip:String,_ pair:Bool,_ update:@escaping (String)->Void) {
        guard validIP(ip) else { return }
        generation += 1
        let attempt = generation
        remote?.disconnect()
        pairing?.disconnect()
        ready = false
        waiting = false
        host = ip
        notify = update
        guard let der = Bundle.main.url(forResource:"client",withExtension:"der"),
              let p12 = Bundle.main.url(forResource:"client",withExtension:"p12") else {
            update("Отсутствует сертификат пульта"); return
        }
        let crypto = CryptoManager()
        crypto.clientPublicCertificate = { CertManager().getSecKey(der) }
        let tls = TLSManager { CertManager().cert(p12,"Beam-local") }
        tls.secTrustClosure = { trust in
            crypto.serverPublicCertificate = {
                guard let key = SecTrustCopyKey(trust) else { return .Error(.secTrustCopyKeyError) }
                return .Result(key)
            }
        }
        let connection = RemoteManager(tls,CommandNetwork.DeviceInfo("Beam","iPhone","1.0","Beam","235"))
        remote = connection
        connection.stateChanged = { [weak self] state in
            DispatchQueue.main.async {
                guard let self = self, self.generation == attempt else { return }
                switch state {
                case .paired:
                    self.ready = true
                    update("TV Stick · подключён")
                case .error:
                    self.ready = false
                    update("Проверь IP и сопряжение в настройках")
                case .idle: self.ready = false
                default: break
                }
            }
        }
        guard pair else { connection.connect(ip); return }
        let setup = PairingManager(tls,crypto)
        pairing = setup
        setup.stateChanged = { [weak self] state in
            DispatchQueue.main.async {
                guard let self = self, self.generation == attempt else { return }
                switch state {
                case .waitingCode:
                    self.waiting = true
                    update("Введи код с экрана стика")
                case .successPaired:
                    self.waiting = false
                    update("Код принят · подключение…")
                    connection.connect(ip)
                case .error:
                    self.waiting = false
                    update("Повтори сопряжение и проверь код")
                default: break
                }
            }
        }
        setup.connect(ip,"Beam","iPhone")
    }
    func code(_ value:String,_ ip:String) {
        guard waiting && ip == host else { notify("Сначала начни сопряжение"); return }
        pairing?.sendSecret(value)
    }
    func send(_ action:String,_ ip:String) -> Bool {
        guard ready,ip == host,let connection = remote else { return false }
        let keys:[String:UInt] = ["up":19,"down":20,"left":21,"right":22,"enter":23,"home":3,"back":4,"power":26,"menu":82,"play":85]
        if let n = keys[action], let key = Key(rawValue:n) { connection.send(KeyPress(key)) }
        else if action.hasPrefix("https://") && action.utf8.count < 120 { connection.send(DeepLink(action)) }
        else { return false }
        return true
    }
}
