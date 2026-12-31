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
    private lazy var monitor:URLSession = {
        let config=URLSessionConfiguration.ephemeral
        config.timeoutIntervalForResource=2
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration:config,delegate:self,delegateQueue:nil)
    }()
    @MainActor func responds(_ host:String)async->Bool {
        guard validIP(host),let url=URL(string:"http://\(host):6095/controller?action=getvolume") else{return false}
        // Any HTTP status proves the projector is reachable, including 404.
        do {let (_,response)=try await monitor.data(from:url);return response is HTTPURLResponse}
        catch {return false}
    }
    func volume(_ host:String, done:@escaping (Int?) -> Void) {
        guard validIP(host),let url = URL(string:"http://\(host):6095/controller?action=getvolume") else { return }
        client.dataTask(with:url) { data,_,_ in
            let obj = (try? JSONSerialization.jsonObject(with:data ?? Data())) as? [String:Any]
            let values = obj?["data"] as? [String:Any] ?? obj
            let number = values?["volume"] ?? values?["Volume"] ?? obj?["data"]
            let value = (number as? Int) ?? Int(number as? String ?? "")
            DispatchQueue.main.async { done(value.flatMap { (0...100).contains($0) ? $0 : nil }) }
        }.resume()
    }
    func request(_ host:String,_ key:String,_ launch:Bool, done:@escaping (String,[Tile]?) -> Void) {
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
            func finish(_ message:String,_ items:[Tile]? = nil) {
                DispatchQueue.main.async { done(message,items) }
            }
            guard let http = response as? HTTPURLResponse,(200..<300).contains(http.statusCode) else {
                let code=(response as? HTTPURLResponse)?.statusCode
                finish(error?.localizedDescription ?? code.map{"Проектор · HTTP "+String($0)} ?? "Нет ответа от проектора"); return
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
            var items = [String:Tile]()
            for row in rows {
                if let id = row["PackageName"] as? String {
                    items[id] = Tile(row["AppName"] as? String ?? id,id,row["IconURL"] as? String)
                }
            }
            finish("Приложений · \(items.count)",items.values.sorted { $0.name < $1.name })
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

    private var voiceToken:UUID?
    private var voiceSession:Int?
    func requestVoice(_ token:UUID,host:String)->Bool {
        guard connected(host),voiceToken==nil else{return false}
        voiceToken=token
        guard send("search",host) else{voiceToken=nil;return false}
        return true
    }
    func voiceReady(_ token:UUID)->Bool {voiceToken==token && voiceSession != nil && ready}
    func sendAudio(_ data:Data,token:UUID)->Bool {
        guard voiceToken==token,let id=voiceSession,ready,let remote,(8192...20480).contains(data.count) else{return false}
        remote.send(StickIME.voicePacket(id,audio:data))
        return true
    }
    func finishVoice(_ token:UUID){
        guard voiceToken==token else{return}
        if let id=voiceSession {remote?.send(StickIME.voicePacket(id,end:true))}
        voiceSession=nil;voiceToken=nil
    }
    var onKeyboard:(()->Void)?
    var keyboardRevision:Int {ime.showCount}
    private var ime=StickIME()
    func typeText(_ value:String,_ ip:String)->Bool {
        guard connected(ip),let remote else{return false}
        remote.send(ime.frame(value));return true
    }
    var onState: ((String,String?,Int?,Int?) -> Void)?
    func stop() {
        if let voiceToken {finishVoice(voiceToken)}
        generation += 1
        remote?.disconnect(); pairing?.disconnect(); ready=false; waiting=false
        notify = { _ in }; onState=nil;onKeyboard=nil
    }
    func connected(_ ip:String) -> Bool { ready && ip == host }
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
        let identity:SecIdentity, pub:SecKey
        do { (identity,pub)=try TVIdentity.load().install() }
        catch { update(error.localizedDescription); return }
        let crypto=CryptoManager()
        crypto.clientPublicCertificate = { .Result(pub) }
        let tls=TLSManager { .Result([[kSecImportItemIdentity as String:identity]] as CFArray) }
        tls.secTrustClosure = { trust in
            crypto.serverPublicCertificate = {
                guard let key = SecTrustCopyKey(trust) else { return .Error(.secTrustCopyKeyError) }
                return .Result(key)
            }
        }
        let connection = RemoteManager(tls,CommandNetwork.DeviceInfo("Beam","iPhone","1.0","Beam","235"))
        remote = connection
        ime=StickIME()
        let stream = TVUpdates()
        stream.onIME={ [weak self] value in
            DispatchQueue.main.async {
                guard let self,self.generation==attempt else{return}
                let show=value.showCount != self.ime.showCount
                self.ime=value
                if let id=value.voiceStart,self.voiceToken != nil,self.voiceSession==nil {
                    self.voiceSession=id
                    self.remote?.send(StickIME.voicePacket(id))
                }
                if let id=value.voiceEnd,self.voiceSession==id {self.voiceSession=nil;self.voiceToken=nil}
                if show && self.voiceToken==nil {self.onKeyboard?()}
            }
        }
        connection.receiveData = { [weak self] data,_ in
            guard let bytes = data else { return }
            stream.append(bytes) { package, level, maximum in
                DispatchQueue.main.async {
                    guard let self = self, self.generation == attempt else { return }
                    self.onState?(ip,package,level,maximum)
                }
            }
        }
        connection.stateChanged = { [weak self] state in
            DispatchQueue.main.async {
                guard let self = self, self.generation == attempt else { return }
                switch state {
                case .paired(let package):
                    self.onState?(ip,package,nil,nil)
                    self.ready = true
                    update("TV Stick · подключён")
                case .error:
                    self.ready = false
                    update("Проверь IP и сопряжение в настройках")
                case .idle: self.ready = false;update("Стик отключился")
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
    func send(_ action:String,_ ip:String,_ direction:Direction = .SHORT) -> Bool {
        guard ready,ip == host,let connection = remote else { return false }
        let keys:[String:UInt] = ["submit":66,"search":84,"volumeup":24,"volumedown":25,"apps":284,"up":19,"down":20,"left":21,"right":22,"enter":23,"home":3,"back":4,"power":26,"menu":82,"play":85]
        if let n = keys[action], let key = Key(rawValue:n) { connection.send(KeyPress(key,direction)) }
        else if (action.hasPrefix("https://") || action.hasPrefix("market://details?id=")) && action.utf8.count < 120 { connection.send(DeepLink(action)) }
        else { return false }
        return true
    }
}

// Android TV Remote v2 sends length-prefixed messages. A TCP read can
// include multiple frames or only the first bytes of a message.
final class TVUpdates {
    var onIME:((StickIME)->Void)?
    private var ime=StickIME()
    private var frames=RemoteFrames()
    func append(_ bytes:Data, report:(String?,Int?,Int?)->Void) {
        for packet in frames.append(bytes) {
            let frame=Array(packet)
            let count=frame.prefix(while:{$0>=128}).count+1
            guard frame.count>=count+2 else{continue}
            ime.receive(frame.dropFirst(count))
            onIME?(ime)
            if let name=RemotePackage.decode(frame.dropFirst(count)) {
                report(name,nil,nil)
            } else if count == 1, frame[1] == 146 && frame[2] == 3,
                      let vol = VolumeLevel(frame), let n = vol.volumeLevel,
                      let maxValue = vol.volumeMax, maxValue > 0, n <= maxValue {
                report(nil,Int(n),Int(maxValue))
            }
        }
    }
}

// Short, bounded MiLink gesture for firmware where the HTTP controller
// cannot represent a long press or rejects HDMI 3.
enum ProjectorKey {
    static func send(_ key:UInt32,host:String,hold:Bool)async->Bool {
        guard validIP(host) else{return false}
        let link=NWConnection(host:NWEndpoint.Host(host),port:6091,using:.tcp)
        let timeout=DispatchWorkItem{link.cancel()}
        DispatchQueue.global().asyncAfter(deadline:.now()+3,execute:timeout)
        defer {timeout.cancel();link.cancel()}
        link.start(queue:DispatchQueue(label:"beam.projector.keys"))
        func sendEvent(_ id:UInt32,up:Bool=false)async throws {
            let frame=MiLinkWire.packet(key:key,sequence:id,up:up,repeats:id-1)
            try await withCheckedThrowingContinuation{(c:CheckedContinuation<Void,Error>) in
                link.send(content:frame,completion:.contentProcessed{error in
                    if let error {c.resume(throwing:error)} else {c.resume(returning:())}
                })
            }
        }
        do {
            let count:UInt32=hold ? 13:1
            for n in 1...count {
                try await sendEvent(n)
                if hold {try await Task.sleep(nanoseconds:100_000_000)}
            }
            try await sendEvent(count+1,up:true)
            var reply=Data()
            while reply.count<4096 {
                let part:Data?=await withCheckedContinuation{c in
                    link.receive(minimumIncompleteLength:1,maximumLength:4096){data,_,_,_ in c.resume(returning:data)}
                }
                guard let part,!part.isEmpty else{break}
                reply.append(part)
                if MiLinkWire.acknowledged(reply,sequence:1){return true}
            }
        } catch {return false}
        return false
    }
}
