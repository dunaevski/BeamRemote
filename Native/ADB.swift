import Foundation
import Security
import Network
import BigInt

// In-memory only. Never pass URLs, shell source, transcripts or raw device replies.
final class BeamLog:@unchecked Sendable {
    private static let store=BeamLog()
    private let lock=NSLock()
    private var lines=[String]()
    static func add(_ event:String){
        store.lock.lock();defer{store.lock.unlock()}
        let stamp=Int(ProcessInfo.processInfo.systemUptime)
        store.lines.append("\(stamp) "+event)
        if store.lines.count>48 {store.lines.removeFirst()}
    }
    static var report:String {
        store.lock.lock();defer{store.lock.unlock()}
        let build=Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String ?? "?"
        let version=Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "?"
        return (["Beam "+version+" ("+build+")"]+store.lines).joined(separator:"\n")
    }
    static func clear(){
        store.lock.lock();defer{store.lock.unlock()}
        store.lines.removeAll()
    }
}

// Classic adbd TCP, one authorized stick and one shell stream per connection.
// Never accept shell text or component names from shortcuts or widget URLs.
final class StickADB {
    struct Timeout:LocalizedError {
        let stage:String
        var errorDescription:String? {"Тайм-аут ADB · \(stage). Проверьте подключение и активное поле."}
    }
    // TCP connected, but adbd never answered the greeting.
    struct Busy:LocalizedError {
        var errorDescription:String? {"ADB проектора занят другим подключением, например с Mac. Проектор отвечает только одному. Отключите другое устройство и повторите. Если не помогло, перезагрузите проектор."}
    }
    private let connection:NWConnection
    private let id=UUID()
    private let slot:String?
    private let background:Bool
    private let lock=NSLock()
    private var stopped=false
    private var silent=false
    private var yielded=false
    private var sendLimit=4096
    private let account:String
    private let projectorMode:Bool
    private let textViaField:Bool
    private let useAppSwitch:Bool
    private let preferProjectivy:Bool
    private static let invalid=BeamError.message("Нет ответа по обычному ADB. Проверьте IP и порт сетевой отладки.")
    private static let denied=BeamError.message("Доступ не подтверждён. Примите запрос Beam на экране устройства и повторите проверку.")
    private static let keyError=BeamError.message("Не удалось подготовить ключ ADB.")
    init(_ device:Device,background:Bool=false)throws {
        guard device.usesADB || device.projectorADB,validIP(device.host),let number=device.adbPort,
              let port=NWEndpoint.Port(rawValue:number) else{throw Self.invalid}
        projectorMode=device.projectorADB
        slot=device.projectorADB ? device.host+":"+String(number):nil
        self.background=background
        textViaField=device.textViaField==true
        useAppSwitch=device.useAppSwitch==true
        preferProjectivy=device.preferProjectivyHDMI3==true
        #if WIDGET
        account="adb.widget."+device.host
        #else
        account="adb.identity."+device.id.uuidString
        #endif
        let tcp=NWProtocolTCP.Options()
        tcp.noDelay=true
        connection=NWConnection(host:NWEndpoint.Host(device.host),port:port,using:NWParameters(tls:nil,tcp:tcp))
    }
    private var handshake:Task<Void,Error>?
    // Begin authentication during the gesture. No shell is opened until it becomes a hold.
    func prepareHold(){
        guard projectorMode,handshake==nil else{return}
        handshake=Task {try await self.open("beam.adb.hold")}
    }
    func preparedForInput()async->Bool {
        guard let handshake else{return false}
        let timeout=Task { [weak self] in
            do {try await Task.sleep(nanoseconds:750_000_000)} catch {return}
            if !Task.isCancelled {self?.cancel()}
        }
        defer {timeout.cancel()}
        do {try await handshake.value;return !lock.withLock{stopped}}
        catch {return false}
    }
    func cancel(){
        lock.withLock{stopped=true}
        connection.cancel()
        if let slot {ADBSlot.shared.release(slot,id:id)}
    }
    deinit {if let slot {ADBSlot.shared.release(slot,id:id)}}
    // A remote key took the connection from a background download.
    var wasPreempted:Bool {lock.withLock{yielded}}
    private func open(_ label:String)async throws {
        if let slot {
            let limit=DispatchTime.now()+5
            while !ADBSlot.shared.take(slot,id:id,background:background,preempt:{[weak self] in
                self?.lock.withLock{self?.yielded=true}
                self?.cancel()
            }) {
                if lock.withLock({stopped}) {throw CancellationError()}
                guard DispatchTime.now()<limit else{throw BeamError.message("Beam ещё выполняет предыдущую команду ADB. Повторите позже.")}
                try await Task.sleep(nanoseconds:30_000_000)
            }
            if lock.withLock({stopped}) {
                ADBSlot.shared.release(slot,id:id)
                throw CancellationError()
            }
        }
        // adbd answers at once, even when the user still has to approve the key.
        let silence=DispatchWorkItem{[weak self] in
            guard let self else{return}
            self.lock.withLock{self.silent=true}
            self.connection.cancel()
        }
        if projectorMode {
            connection.stateUpdateHandler={state in
                if case .ready=state {DispatchQueue.global().asyncAfter(deadline:.now()+2.5,execute:silence)}
            }
        }
        defer {silence.cancel()}
        connection.start(queue:DispatchQueue(label:label))
        try await authorize{silence.cancel()}
    }

    private func identity()throws->SecKey {
        let options:[String:Any]=[kSecAttrKeyType as String:kSecAttrKeyTypeRSA,
                                  kSecAttrKeySizeInBits as String:2048,kSecAttrKeyClass as String:kSecAttrKeyClassPrivate]
        if let bytes=try Vault.read(account) {
            guard let key=SecKeyCreateWithData(bytes as CFData,options as CFDictionary,nil) else{throw Self.keyError}
            return key
        }
        let attrs:[String:Any]=[kSecAttrKeyType as String:kSecAttrKeyTypeRSA,kSecAttrKeySizeInBits as String:2048]
        guard let key=SecKeyCreateRandomKey(attrs as CFDictionary,nil),
              let data=SecKeyCopyExternalRepresentation(key,nil) as Data? else{throw Self.keyError}
        try Vault.write(data,account)
        return key
    }
    // Android's fixed-width little-endian RSAPublicKey wire format.
    private func publicKey(_ key:SecKey)throws->Data {
        guard let pub=SecKeyCopyPublicKey(key),let der=SecKeyCopyExternalRepresentation(pub,nil) as Data?,
              der.count==270,der.starts(with:[0x30,0x82,1,10,2,0x82,1,1,0]),
              der.suffix(5).elementsEqual([2,3,1,0,1]) else{throw Self.keyError}
        let modulus=BigUInt(der.subdata(in:9..<265))
        let word=BigUInt(1)<<32
        guard let inverse=modulus.inverse(word) else{throw Self.keyError}
        var bytes=ADBWire.le(64)
        bytes.append(ADBWire.le(UInt32(word-inverse)))
        bytes.append(contentsOf:der[9..<265].reversed())
        let rr=((BigUInt(1)<<4096) % modulus).serialize()
        bytes.append(contentsOf:rr.reversed())
        bytes.append(Data(count:256-rr.count))
        bytes.append(ADBWire.le(65537))
        return Data((bytes.base64EncodedString()+" Beam@iPhone\0").utf8)
    }
    private func send(_ command:String,_ a:UInt32,_ b:UInt32,_ data:Data=Data())async throws {
        let packet=ADBWire.packet(command,a,b,data)
        try await withCheckedThrowingContinuation { (resume:CheckedContinuation<Void,Error>) in
            connection.send(content:packet,completion:.contentProcessed{error in
                if error != nil {resume.resume(throwing:Self.invalid)}
                else {resume.resume(returning:())}
            })
        }
    }
    private func read(_ count:Int)async throws->Data {
        var result=Data()
        while result.count<count {
            let size=count-result.count
            let part:Data=try await withCheckedThrowingContinuation{resume in
                connection.receive(minimumIncompleteLength:1,maximumLength:size){chunk,_,_,_ in
                    guard let chunk,!chunk.isEmpty else{resume.resume(throwing:Self.invalid);return}
                    resume.resume(returning:chunk)
                }
            }
            result.append(part)
        }
        return result
    }
    private func receive()async throws->(String,UInt32,UInt32,Data) {
        let header=try await read(24)
        guard let length=ADBWire.length(header) else{throw Self.invalid}
        let payload=try await read(length)
        guard ADBWire.sum(payload)==ADBWire.word(header,16) else{throw Self.invalid}
        return (String(decoding:header.prefix(4),as:UTF8.self),ADBWire.word(header,4),ADBWire.word(header,8),payload)
    }
    private func authorize(_ answered:()->Void)async throws {
        try await send("CNXN",0x01000000,4096,Data("host::\0".utf8))
        for step in 0..<3 {
            let response:(String,UInt32,UInt32,Data)
            do {response=try await receive()}
            catch {
                if step==0,lock.withLock({silent}) {
                    BeamLog.add("ADB busy: no greeting")
                    throw Busy()
                }
                if step==2 {throw Self.denied}
                throw error
            }
            answered()
            let (command,kind,limit,token)=response
            if command=="STLS" {throw BeamError.message("Это порт беспроводной отладки с TLS. Нужен классический ADB по сети.")}
            if command=="CNXN" {
                if limit>=4096 {sendLimit=min(Int(limit),65536)}
                return
            }
            guard command=="AUTH",kind==1,token.count==20 else{throw Self.invalid}
            let key=try identity()
            if step==0 {
                guard let signature=SecKeyCreateSignature(key,.rsaSignatureDigestPKCS1v15SHA1,token as CFData,nil) as Data? else{throw Self.keyError}
                try await send("AUTH",2,0,signature)
            } else if step==1 {
                try await send("AUTH",3,0,publicKey(key))
            }
        }
        throw Self.denied
    }
    #if !WIDGET
    private func checked(_ script:String,input:Data=Data(),timeout:TimeInterval=10)async throws {
        let reply=try await execute(script,input:input,inputTimeout:timeout)
        guard ProjectorCommand.accepted(reply) else{throw BeamError.message("Устройство не подтвердило команду. Проверьте поддержку функции и доступ ADB.")}
    }
    func timerStatus()async throws->String {
        let reply=try await execute("""
        cd /data/local/tmp || exit 1
        read token pid deadline total 2>/dev/null < beam-sleep.id || exit
        case "$pid$deadline$total" in *[!0-9]*) exit;; esac
        kill -0 "$pid" 2>/dev/null || exit
        read uptime rest < /proc/uptime
        left=$((deadline-${uptime%%.*}))
        [ "$left" -gt 0 ] || exit
        if [ "$total" -gt 0 ]; then echo MOVIE; else echo "$left"; fi
        """,inputTimeout:4).trimmingCharacters(in:.whitespacesAndNewlines)
        if reply=="MOVIE" {return "Режим сна в конце видео"}
        if let n=Int(reply),n>0,n<=3600 {return "До сна около "+String((n+59)/60)+" мин"}
        return ""
    }
    func sleepTimer(minutes:Int,end:Int?=nil,title:String?=nil)async throws {
        guard projectorMode else{throw Self.invalid}
        if minutes==0 && end==nil {
            try await checked("rm -f /data/local/tmp/beam-sleep.id && echo BEAM_DONE")
            return
        }
        let token=UUID()
        guard let script=RemoteTools.sleepScript(minutes:minutes,end:end,token:token) else{throw Self.invalid}
        let input=Data(script.utf8)
        let expected=Data((end==nil ? "":title ?? "").utf8)
        guard end==nil || !expected.isEmpty else{throw Self.invalid}
        try await checked("""
        umask 077
        cd /data/local/tmp || exit 1
        f=beam-\(token.uuidString).sh
        trap 'rm -f "$f"' EXIT
        dd bs=1 count=\(input.count) of="$f" 2>/dev/null || exit 1
        [ "$(wc -c < "$f")" -eq \(input.count) ] || exit 1
        if [ \(expected.count) -gt 0 ]; then
          BEAM_EXPECTED=$(dd bs=1 count=\(expected.count) 2>/dev/null)
          export BEAM_EXPECTED
        fi
        sh "$f" </dev/null >/dev/null 2>&1 &
        pid=$!
        sleep 1
        read owner rest < beam-sleep.id
        kill -0 "$pid" && [ "$owner" = "\(token.uuidString)" ] && echo BEAM_DONE
        """,input:input+expected)
    }
    func openVideo(_ url:URL)async throws {
        guard let link=RemoteTools.webLink(url) else{throw BeamError.message("Нужна ссылка HTTP или HTTPS.")}
        let bytes=Data(link.utf8)
        try await checked("""
        url=$(dd bs=1 count=\(bytes.count) 2>/dev/null)
        [ "${#url}" -eq \(bytes.count) ] || exit 1
        am start -W -a android.intent.action.VIEW -d "$url" 2>&1 | grep -q '^Status: ok' && echo BEAM_DONE
        """,input:bytes,timeout:18)
    }
    func diagnostics()async throws->[String] {
        let reply=try await execute("""
        head -n 1 /proc/stat
        grep -E '^Mem(Total|Available|Free):' /proc/meminfo
        echo "UP $(cat /proc/uptime)"
        echo "TEMP $(cat /sys/class/thermal/thermal_zone0/temp 2>/dev/null)"
        df -h /data 2>/dev/null || df /data
        sleep 1
        head -n 1 /proc/stat
        """,inputTimeout:8)
        return RemoteTools.load(reply)
    }
    func manage(_ package:String,action:String)async throws {
        guard RemoteTools.package(package) else{throw Self.invalid}
        let script:String
        switch action {
        case "details":script="am start -W -a android.settings.APPLICATION_DETAILS_SETTINGS -d package:"+package+" | grep -q '^Status: ok'"
        case "stop":script="am force-stop "+package
        case "remove":script="pm list packages -3 | grep -Fxq 'package:"+package+"' && pm uninstall "+package+" | grep -q '^Success'"
        default:throw Self.invalid
        }
        try await checked(script+" && echo BEAM_DONE",timeout:25)
    }
    func upload(_ url:URL,progress:@escaping (Double)->Void)async throws->String {
        let values=try url.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey])
        guard values.isRegularFile==true,let size=values.fileSize,size>0 else{throw BeamError.message("Выберите непустой файл.")}
        let safe=String(url.lastPathComponent.prefix(80).map{"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-".contains($0) ? $0:"_"})
        let name="Beam-"+UUID().uuidString.prefix(8)+"-"+safe
        let result=try await execute("""
        cd /sdcard/Download || exit 1
        f=\(name)
        trap 'rm -f "$f.part"' EXIT
        [ ! -e "$f" ] && \(ShellInput.save(size,to:"\"$f.part\"")) && [ "$(wc -c < "$f.part")" -eq \(size) ] && mv "$f.part" "$f" && echo BEAM_DONE
        """,upload:(url,size),progress:progress)
        guard ProjectorCommand.accepted(result) else{throw BeamError.message("Не удалось сохранить файл в Download.")}
        return name
    }
    func adjust(_ value:Int,rate:Bool,title:String)async throws {
        guard let url=Bundle.main.url(forResource:"BeamCatalog",withExtension:"dex"),
              let data=try? Data(contentsOf:url),data.count<65536 else{throw Self.invalid}
        let name=Data(title.utf8).base64EncodedString()
        guard name.count<=560 else{throw Self.invalid}
        try await checked("""
        umask 077
        f=/data/local/tmp/beam-\(UUID().uuidString).dex
        trap 'rm -f "$f"' EXIT
        trap 'exit 1' HUP PIPE TERM
        \(ShellInput.save(data.count,to:"\"$f\"")) && chmod 400 "$f" &&
        CLASSPATH="$f" app_process /system/bin BeamCatalog \(rate ? "rate":"seek") \(value) \(name) 2>/dev/null
        """,input:data)
    }
    func install(_ apk:APKFile,progress:@escaping (Double)->Void)async throws {
        // PackageManager consumes exactly size bytes from stdin, no device-side file or user-supplied shell syntax.
        let result=try await execute("pm install -r -S "+String(apk.size),upload:(apk.url,apk.size),progress:progress)
        try APKFile.check(result)
    }
    #endif
    private func execute(_ service:String,input:Data=Data(),inputTimeout:TimeInterval?=nil,upload:(url:URL,size:Int)?=nil,progress:((Double)->Void)?=nil)async throws->String {
        let file=try upload.map{try FileHandle(forReadingFrom:$0.url)}
        defer {try? file?.close()}
        let total=upload?.size ?? input.count
        var lastProgress=0
        // Permit long transfers but bound idle time on a disconnected TV.
        func watchdog(_ seconds:TimeInterval)->DispatchWorkItem {
            let item=DispatchWorkItem{[weak self] in self?.cancel()}
            DispatchQueue.global().asyncAfter(deadline:.now()+seconds,execute:item)
            return item
        }
        let deadline=inputTimeout.map { DispatchTime.now() + $0 }
        var stage="подключение и авторизация"
        if inputTimeout != nil {BeamLog.add(total==0 ? "ADB shell: start":"ADB exec: start")}
        var timer=watchdog(inputTimeout ?? 40)
        var renewed=DispatchTime.now()
        defer {timer.cancel();cancel()}
        do {
            if let handshake {
                try await handshake.value
            } else {
                try await open("beam.adb")
            }
            stage="открытие команды"
            let mode=total==0 ? "shell:":"exec:"
            var offset=0
            try await send("OPEN",1,0,Data((mode+service+"\0").utf8))
            var result=Data()
            var remote:UInt32?
            while true {
                try Task.checkCancellation()
                let (command,id,local,payload)=try await receive()
                guard local==1,id>0,remote==nil || remote==id else{throw Self.invalid}
                switch command {
                case "OKAY":
                    remote=id
                    stage=offset<total ? "передача данных":"ответ устройства"
                    if file != nil,offset==total || DispatchTime.now() > renewed + 15 {
                        timer.cancel()
                        timer=watchdog(offset==total ? 180:60)
                        renewed = .now()
                    }
                    if file != nil,offset>lastProgress && (offset==total || offset-lastProgress>=max(total/200,65536)) {
                        lastProgress=offset
                        progress?(Double(offset)/Double(total))
                    }
                    if offset<total {
                        let end=min(total,offset+(file==nil && projectorMode ? 4096:sendLimit))
                        let chunk:Data
                        if let file {
                            guard let bytes=try file.read(upToCount:end-offset),!bytes.isEmpty else{throw APKError.changed}
                            chunk=bytes
                        } else {chunk=input.subdata(in:offset..<end)}
                        try await send("WRTE",1,id,chunk)
                        offset+=chunk.count
                    }
                case "WRTE":
                    guard remote==id,result.count+payload.count<=12_000_000 else{throw Self.invalid}
                    stage="завершение команды"
                    result.append(payload)
                    try await send("OKAY",1,id)
                case "CLSE":
                    try? await send("CLSE",1,id)
                    let reply=String(decoding:result,as:UTF8.self)
                    if file != nil && offset<total {
                        try APKFile.check(reply)
                        throw APKError.changed
                    }
                    if inputTimeout != nil {
                        let tokens=reply.split(whereSeparator:{$0.isNewline})
                        let flags=["BEAM_DONE","BEAM_DPAD","BEAM_FIELD_OK","BEAM_NO_FIELD","BEAM_UI_UNAVAILABLE","BEAM_CLIP_READY","BEAM_CLIP_DENIED","BEAM_CLIP_UNAVAILABLE","BEAM_SMARTTUBE_OPEN","BEAM_GOOGLE_OPEN","BEAM_LAUNCH_ERROR","BEAM_NO_SEARCH","BEAM_WEB_OK","BEAM_SEARCH_OK"]
                        let markers=flags.filter{tokens.contains(Substring($0))}
                        BeamLog.add("ADB: "+(markers.isEmpty ? "closed":markers.joined(separator:" ")))
                    }
                    return reply
                default:throw Self.invalid
                }
            }
        } catch {
            if let deadline,DispatchTime.now() >= deadline {
                BeamLog.add("ADB timeout: "+stage)
                throw Timeout(stage:stage)
            }
            if inputTimeout != nil {BeamLog.add("ADB failed: "+stage)}
            throw error
        }
    }
    #if !WIDGET
    // Java needs over a second to start on a stick. One resident reader answers in milliseconds.
    // Only for sticks: the projector serves a single network client and must stay free.
    private var remoteStream:UInt32=0
    private var pending=Data()
    private var turn:Task<String,Error>?
    private(set) var lastAsked=Date()
    var isOpen:Bool {remoteStream>0 && !lock.withLock{stopped}}
    func serve()async throws {
        guard !projectorMode,let url=Bundle.main.url(forResource:"BeamCatalog",withExtension:"dex"),
              let data=try? Data(contentsOf:url),data.count<65536 else{throw Self.invalid}
        try await limited(9) {
            try await self.open("beam.adb.serve")
            // The same pass removes helpers left behind by connections that broke off.
            let script="""
            umask 077
            f=/data/local/tmp/beam-\(UUID().uuidString).dex
            trap 'rm -f "$f"' EXIT
            trap 'exit 1' HUP PIPE TERM
            find /data/local/tmp -maxdepth 1 -name 'beam-*-*-*-*-*.dex' -mmin +5 -exec rm -f {} + 2>/dev/null </dev/null
            head -c \(data.count) > "$f" && chmod 400 "$f" || exit 1
            CLASSPATH="$f" app_process /system/bin BeamCatalog serve 2>/dev/null
            """
            try await self.send("OPEN",1,0,Data(("exec:"+script+"\0").utf8))
            var offset=0,stream:UInt32=0
            while offset<data.count {
                let (command,id,local,_)=try await self.receive()
                guard command=="OKAY",local==1,id>0 else{throw Self.invalid}
                stream=id
                let chunk=data.subdata(in:offset..<min(data.count,offset+self.sendLimit))
                try await self.send("WRTE",1,id,chunk)
                offset+=chunk.count
            }
            self.remoteStream=stream
            _=try await self.answer("BEAM_SERVE")
        }
    }
    // Requests are short and run one at a time, in the order of the taps.
    @MainActor func ask(_ line:String)async throws->String {
        lastAsked=Date()
        let previous=turn
        let task=Task { [self] in
            _=await previous?.result
            guard isOpen else{throw Self.invalid}
            return try await limited(3) {
                try await self.send("WRTE",1,self.remoteStream,Data((line+"\n").utf8))
                return try await self.answer("BEAM_END")
            }
        }
        turn=task
        return try await task.value
    }
    private func limited<T>(_ seconds:TimeInterval,_ work:()async throws->T)async throws->T {
        let timer=DispatchWorkItem{[weak self] in self?.cancel()}
        DispatchQueue.global().asyncAfter(deadline:.now()+seconds,execute:timer)
        defer {timer.cancel()}
        do {return try await work()} catch {cancel();throw error}
    }
    private func answer(_ marker:String)async throws->String {
        let end=Data((marker+"\n").utf8)
        while true {
            if let found=pending.range(of:end) {
                let reply=pending[..<found.lowerBound]
                pending=Data(pending[found.upperBound...])
                return String(decoding:reply,as:UTF8.self)
            }
            let (command,id,local,payload)=try await receive()
            guard local==1 else{throw Self.invalid}
            switch command {
            case "OKAY":continue
            case "WRTE":
                guard pending.count+payload.count<262_144 else{throw Self.invalid}
                pending.append(payload)
                try await send("OKAY",1,id)
            default:throw Self.invalid
            }
        }
    }
    // True only when the player with this very title has taken the command.
    func order(_ command:String,_ value:Int,title:String)async throws->Bool {
        let name=Data(title.utf8).base64EncodedString()
        guard ["play","seek","rate"].contains(command),name.count<=560 else{return false}
        return try await ask(command+" \(value) "+name).contains("BEAM_DONE")
    }
    func quickHDMI3()async throws->Bool {
        guard projectorMode,!preferProjectivy else{return false}
        return ProjectorCommand.accepted(try await execute(ProjectorCommand.quickHDMI3,inputTimeout:5))
    }
    func shift(_ shift:SessionKey.Shift)async throws {
        let result=try await execute(shift.script,inputTimeout:shift.timeout)
        guard ProjectorCommand.accepted(result) else{throw BeamError.message("Плеер не принял перемотку. Откройте видео в SmartTube.")}
    }
    func mediaKey(_ command:String,playing:Bool?=nil)async throws {
        let code:Int
        switch command {
        case "captions":code=175
        case "backward":code=89
        case "forward":code=90
        case "play":code=playing.map{$0 ? 126:127} ?? 85
        default:throw Self.invalid
        }
        // Newer Android delivers the key to the session without starting Java.
        let quick=command=="play" ? "[ \"$(getprop ro.build.version.sdk)\" -ge 31 ] && [ -z \"$(cmd media_session dispatch \(playing.map{$0 ? "play":"pause"} ?? "play-pause") 2>&1)\" ] && echo BEAM_DONE && exit\n":""
        let result=try await execute(quick+(projectorMode ? InputKey.fast:"")+"input keyevent \(code) && echo BEAM_DONE",inputTimeout:5)
        guard ProjectorCommand.accepted(result) else{throw Self.invalid}
    }
    func activeInput()async throws->Int? {
        guard projectorMode else{return nil}
        let reply=try await execute(ProjectorSource.query,inputTimeout:4)
        return ProjectorSource.input(reply)
    }
    func verifyProjector()async throws {
        guard projectorMode else{throw Self.invalid}
        let result=try await execute("echo BEAM_READY")
        guard result.trimmingCharacters(in:.whitespacesAndNewlines)=="BEAM_READY" else{
            throw BeamError.message("Проектор ответил, но проверка команды ADB не прошла.")
        }
    }
    func projector(_ command:ProjectorCommand,playing:Bool?=nil)async throws {
        guard projectorMode else{throw Self.invalid}
        let action:ProjectorCommand = command == .recent && useAppSwitch ? .appSwitch:command
        let reply=try await execute(action.script(preferProjectivy:preferProjectivy,playing:playing),inputTimeout:command == .hdmi3 ? 9:7)
        guard ProjectorCommand.accepted(reply) else{
            throw BeamError.message("Проектор отклонил команду ADB")
        }
    }
    func startRemoteMic()async throws {
        guard projectorMode else{throw Self.invalid}
        let reply=try await execute(ProjectorMic.script,inputTimeout:8)
        guard ProjectorCommand.accepted(reply) else{throw Self.invalid}
    }
    func openStickSearch()async throws {
        guard !projectorMode else{throw Self.invalid}
        let result=try await execute("input keyevent 84 && echo BEAM_DONE",inputTimeout:6)
        guard ProjectorCommand.accepted(result) else{throw BeamError.message("Стик не принял кнопку поиска.")}
    }
    func inspectProjector()async throws->String {
        guard projectorMode else{throw Self.invalid}
        let response=try await execute(ProjectorProbe.script,inputTimeout:10)
        let lines=response.split(whereSeparator:{$0.isNewline}).map(String.init)
        guard lines.contains("PROBE_END") else{throw Self.invalid}
        func flag(_ key:String)->String {
            if lines.contains(key+"=1"){return "вкл."}
            if lines.contains(key+"=0"){return "выкл."}
            return "нет данных"
        }
        let devices=lines.first(where:{$0.hasPrefix("cecdevices=")}).flatMap{Int($0.dropFirst(11))}
        let sdk=lines.first(where:{$0.hasPrefix("sdk=")}).flatMap{Int($0.dropFirst(4))}
        let report=["Android SDK "+(sdk.map{String($0)} ?? "?"),"HDMI-CEC — "+flag("cec"),"Устройства CEC — "+(devices.map{String($0)} ?? "?"),"Пробуждение — "+flag("wake"),
            "Служба HDMI — "+(lines.contains("SERVICE") ? "есть":"не найдена"),
            "SmartTube — "+(lines.contains("SMARTTUBE") ? "есть":"не найден"),
            "Клавиатура — "+(lines.contains("KEYBOARD") ? "видна":"не обнаружена"),
            "Медиасессия — "+(lines.contains("MEDIA") ? "есть":"не обнаружена")].joined(separator:"\n")
        BeamLog.add(report)
        return report
    }
    func openDeviceSettings()async throws {
        guard projectorMode else{throw Self.invalid}
        let result=try await execute("""
        for action in android.settings.HDMI_CEC_SETTINGS android.settings.SETTINGS; do
          if am start -W -a "$action" 2>&1 | grep -q '^Status: ok'; then echo BEAM_DONE; exit 0; fi
        done
        """,inputTimeout:12)
        guard ProjectorCommand.accepted(result) else{throw BeamError.message("Удерживайте «Меню» → More settings.")}
    }
    #endif
    func nowPlaying(readPanel:Bool=false)async throws->AndroidPlayback? {
        if projectorMode {
            // Xiaomi Android 6 grants shell DUMP but not MEDIA_CONTENT_CONTROL.
            // Only request the two time fields when SmartTube is in front.
            var panel="",payload=Data()
            if readPanel,let url=Bundle.main.url(forResource:"BeamCatalog",withExtension:"dex"),
               let data=try? Data(contentsOf:url),!data.isEmpty,data.count<65536 {
                payload=data
                panel=AndroidPlayback.panelQuery(file:"/data/local/tmp/beam-"+UUID().uuidString+".dex",size:data.count)
            }
            let query="""
            \(panel)
            echo "BEAM_UP $(cat /proc/uptime)"
            dumpsys window | grep mCurrentFocus=
            dumpsys media_session | grep -E '^[[:space:]]*(Sessions Stack|package=|active=|state=PlaybackState|metadata[:=])'
            echo BEAM_END
            """
            let reply=try await execute(query,input:payload,inputTimeout:readPanel ? 8:4)
            guard reply.trimmingCharacters(in:.whitespacesAndNewlines).hasSuffix("BEAM_END") else{throw Self.invalid}
            return AndroidPlayback.parseProjector(reply)
        }
        let dump="echo BEAM_UP $(cat /proc/uptime); dumpsys media_session | grep -E '^[[:space:]]*(Sessions Stack|package=|active=|state=|metadata[:=])'"
        guard let url=Bundle.main.url(forResource:"BeamCatalog",withExtension:"dex"),
              let data=try? Data(contentsOf:url),data.count<65536 else{
            return AndroidPlayback.parse(try await execute(dump,inputTimeout:4))
        }
        let file="/data/local/tmp/beam-"+UUID().uuidString+".dex"
        let script="""
        umask 077
        trap 'rm -f \(file)' EXIT
        trap 'exit 1' HUP PIPE TERM
        \(ShellInput.save(data.count,to:file)) && chmod 400 \(file)
        if [ "$(wc -c < \(file))" -eq \(data.count) ]; then
          mode=media
          if [ \(readPanel ? 1:0) = 1 ] && dumpsys window | grep mCurrentFocus= | grep -q 'com[.]google[.]android[.]youtube[.]tv/'; then mode=youtube; fi
          CLASSPATH=\(file) app_process /system/bin BeamCatalog "$mode" 2>/dev/null
        fi
        \(dump)
        """
        return AndroidPlayback.parse(try await execute(script,input:data,inputTimeout:6))
    }
    #if !WIDGET
    func keyboardVisible()async throws->Bool {
        let reply=try await execute("dumpsys input_method | grep -q 'mInputShown=true' && echo BEAM_IME",inputTimeout:3)
        return reply.split(whereSeparator:{$0.isNewline}).contains("BEAM_IME")
    }
    #endif
    #if !WIDGET
    func search(_ request:TVSearchRequest,smartTube:Bool=false)async throws {
        if projectorMode && !smartTube {
            let command=request.googleCommand
            let reply=try await execute(command.service,input:command.input,inputTimeout:15)
            guard reply.split(whereSeparator:{$0.isNewline}).contains("BEAM_GOOGLE_OPEN") else{
                throw BeamError.message("Не удалось открыть поиск Google на проекторе.")
            }
            return
        }
        if projectorMode {
            let command=request.smartTubeCommand
            let reply=try await execute(command.service,input:command.input,inputTimeout:15)
            guard reply.split(whereSeparator:{$0.isNewline}).contains("BEAM_SMARTTUBE_OPEN") else{
                throw BeamError.message("Не удалось подтвердить открытие поиска SmartTube. Откройте поиск в приложении и используйте клавиатуру Beam.")
            }
            return
        }
        let reply=try await execute(TVSearchRequest.script,input:request.input,inputTimeout:20)
        let lines=reply.split(whereSeparator:{$0.isNewline})
        guard lines.contains("BEAM_SEARCH_OK") || lines.contains("BEAM_WEB_OK") else{
            throw BeamError.message("Google не получил фокус. Выберите браузер по умолчанию на Android TV или откройте поиск в приложении и нажмите клавиатуру Beam.")
        }
    }
    func typeText(_ text:String)async throws {
        guard projectorMode,let value=ProjectorInput(text) else{throw Self.invalid}
        if !textViaField,let script=value.directScript {
            BeamLog.add("input: direct keys")
            let reply=try await execute(script,inputTimeout:8)
            guard ProjectorCommand.accepted(reply) else{
                throw BeamError.message("Проектор отклонил input text. Выберите поле ввода.")
            }
            return
        }
        guard let url=Bundle.main.url(forResource:"BeamCatalog",withExtension:"dex"),
              let utility=try? Data(contentsOf:url),utility.count<65536 else{throw Self.invalid}
        BeamLog.add("input: Android field")
        let reply=try await execute(value.pasteScript(size:utility.count),input:utility+value.bytes,inputTimeout:15)
        guard ProjectorCommand.accepted(reply) else{
            if reply.contains("BEAM_PASSWORD") {
                throw BeamError.message("Для пароля используйте клавиатуру проектора.")
            }
            if reply.contains("BEAM_CLIP_DENIED") {
                throw BeamError.message("Прошивка запретила запись в буфер обмена. Попробуйте латиницу или цифры.")
            }
            if reply.contains("BEAM_CLIP_READY") {
                throw BeamError.message("Текст скопирован в буфер проектора. Выберите «Вставить» в поле, если приложение это позволяет.")
            }
            throw BeamError.message("Не удалось запустить вставку через BeamCatalog. Латиница и цифры отправляются отдельно через Android.")
        }
    }
    func catalog(icons:Bool)async throws->StickCatalog {
        guard !projectorMode || icons else{throw Self.invalid}
        let query="cmd package query-activities --brief -a android.intent.action.MAIN -c android.intent.category."
        let list=query+"LEANBACK_LAUNCHER; "+query+"LAUNCHER; "+query+"HOME -p com.mitv.tvhome.atv"
        var script=list
        var utility=Data()
        if icons,let url=Bundle.main.url(forResource:"BeamCatalog",withExtension:"dex"),
           let bytes=try? Data(contentsOf:url),bytes.starts(with:Data("dex\n".utf8)),bytes.count<65_536 {
            utility=bytes
            // Only a bundled utility and a per-run temp path. No catalog field
            // or user input is ever interpolated into this operation.
            let file="/data/local/tmp/beam-"+UUID().uuidString+".dex"
            script="""
            umask 077
            trap 'rm -f \(file)' EXIT
            trap 'exit 1' HUP PIPE TERM
            \(ShellInput.save(bytes.count,to:file)) && chmod 400 \(file)
            \(list)
            if [ "$(wc -c < \(file))" -eq \(bytes.count) ]; then
              CLASSPATH=\(file) app_process /system/bin BeamCatalog
            fi
            """
        }
        let catalog=StickCatalog(try await execute(script,input:utility))
        guard !catalog.components.isEmpty else{throw BeamError.message("Стик не вернул список приложений через ADB.")}
        return catalog
    }
    func launch(_ component:String)async throws {
        guard !projectorMode,ADBWire.components(component).values.contains(component) else{throw Self.invalid}
        let reply=try await execute("am start -a android.intent.action.MAIN -n '"+component+"'")
        guard reply.contains("Starting:"),!reply.contains("Error"),!reply.contains("Exception") else{
            throw BeamError.message("Не удалось запустить приложение. Обновите список на стике.")
        }
    }
    #endif
}
