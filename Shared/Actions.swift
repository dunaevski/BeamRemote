import Foundation
import SwiftUI
import WidgetKit
import AppIntents
import ActivityKit

struct BeamAction:AppIntent {
    static var title:LocalizedStringResource="Управлять через Beam"
    static var openAppWhenRun:Bool=true
    @Parameter(title:"Комната") var room:String
    @Parameter(title:"Устройство") var target:String
    @Parameter(title:"Действие") var action:String
    @Parameter(title:"Значение") var value:String
    init(){}
    init(_ s:Snapshot,_ action:String,_ value:String="none"){
        room=s.id.uuidString;target=s.target?.uuidString ?? "none";self.action=action;self.value=value
    }
    @MainActor func perform()async throws->some IntentResult {
        #if !WIDGET
        let home=Home.shared
        if action=="keyboard" || action=="voice" {
            if target != "none" {
                guard let r=home.house.rooms.first(where:{$0.id.uuidString==room}),
                      let device=r.active,device.id.uuidString==target else{return .result()}
                if home.d.id != device.id {home.select(device.id)}
            }
            let destination=home.d.id
            if !home.ready {home.connect()}
            if action=="voice" {
                for _ in 0..<24 {
                    if home.ready || home.d.kind == .projector {break}
                    try await Task.sleep(nanoseconds:250_000_000)
                }
                guard home.d.id==destination else{return .result()}
                home.assistant()
            } else {home.openPanel(.keyboard)}
        } else if action=="open",let r=home.house.rooms.first(where:{$0.id.uuidString==room}),
                  let device=r.active,home.d.id != device.id {
            home.select(device.id)
        }
        #endif
        return .result()
    }
}

// These commands require the app's paired transports and private keychain,
// including when the widget has no shared container after re-signing.
struct BeamRemoteAction:LiveActivityIntent {
    static var title:LocalizedStringResource="Команда пульта Beam"
    static var openAppWhenRun:Bool=false
    static var isDiscoverable:Bool=false
    #if compiler(>=6.4)
    @available(iOS 27.0, *)
    static var allowedExecutionTargets:IntentExecutionTargets { .main }
    #endif
    @Parameter(title:"Комната") var room:String
    @Parameter(title:"Устройство") var target:String
    @Parameter(title:"Действие") var action:String
    @Parameter(title:"Значение") var value:String
    init(){}
    init(_ s:Snapshot,_ action:String,_ value:String="none"){
        room=s.id.uuidString;target=s.target?.uuidString ?? "none";self.action=action;self.value=value
    }
    @MainActor func perform()async throws->some IntentResult {
        #if !WIDGET
        let home=Home.shared
        let device:Device
        if target=="none" {
            guard ["volumeup","volumedown","play","home"].contains(action) else{return .result()}
            if action=="play",value != "none" {
                guard let host=Snapshot.localHost(value),let match=home.dockDevices.first(where:{$0.kind == .projector && $0.host==host}) else{return .result()}
                device=match
            } else {device=home.d}
        } else {
            guard let r=home.house.rooms.first(where:{$0.id.uuidString==room}),
                  let active=r.active,active.id.uuidString==target else{return .result()}
            device=active
        }
        if action=="volumeup" || action=="volumedown" {
            try await home.widgetVolume(device,action)
        } else {
            try await home.widgetCommand(device,action,value)
        }
        #endif
        return .result()
    }
}

// The dedicated session keeps volume independent of slow application list requests.
final class ProjectorVolume:NSObject,URLSessionTaskDelegate,@unchecked Sendable {
    private static let session:URLSession = {
        let config=URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest=3
        config.timeoutIntervalForResource=8
        config.httpMaximumConnectionsPerHost=1
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration:config,delegate:ProjectorVolume(),delegateQueue:nil)
    }()
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,
                    newRequest request:URLRequest,completionHandler:@escaping(URLRequest?)->Void){
        completionHandler(nil)
    }
    // iOS ignores taps on a widget until the previous intent has returned. Queue the
    // request on the single connection, which keeps the order, and return at once.
    static func post(_ address:String,_ action:String,done:@escaping @Sendable(Bool)->Void={_ in}) {
        guard let url=try? link(address,action) else{done(false);return}
        #if WIDGET
        let finished=DispatchSemaphore(value:0)
        ProcessInfo.processInfo.performExpiringActivity(withReason:"Beam volume") { expired in
            if !expired {_=finished.wait(timeout:.now()+8)}
        }
        #endif
        session.dataTask(with:url) { data,response,_ in
            #if WIDGET
            finished.signal()
            #endif
            done(data != nil && (try? check(data!,response)) != nil)
        }.resume()
    }
    // Runs on the same connection, so it sees the result of the keys sent before.
    static func read(_ address:String)async->Int? {
        guard let host=Snapshot.localHost(address),let url=URL(string:"http://"+host+":6095/controller?action=getvolume") else{return nil}
        var request=URLRequest(url:url)
        request.timeoutInterval=1
        return (try? await session.data(for:request)).flatMap{level($0.0)}
    }
    // Any HTTP reply proves that the projector is on. Wi-Fi may lose one request, so ask twice.
    static func answers(_ address:String)async->Bool {
        guard let host=Snapshot.localHost(address),let url=URL(string:"http://"+host+":6095/controller?action=getvolume") else{return false}
        for limit in [1.0,2.0] {
            var request=URLRequest(url:url)
            request.timeoutInterval=limit
            if let reply=try? await session.data(for:request),reply.1 is HTTPURLResponse {return true}
        }
        return false
    }
    static func level(_ data:Data?)->Int? {
        let object=(try? JSONSerialization.jsonObject(with:data ?? Data())) as? [String:Any]
        let values=object?["data"] as? [String:Any] ?? object
        let number=values?["volume"] ?? values?["Volume"] ?? object?["data"]
        let value=(number as? Int) ?? Int(number as? String ?? "")
        return value.flatMap{(0...100).contains($0) ? $0:nil}
    }
    private static func link(_ address:String,_ action:String)throws->URL {
        guard let host=Snapshot.localHost(address),action=="volumeup" || action=="volumedown",
              let url=URL(string:"http://"+host+":6095/controller?action=keyevent&keycode="+action)
        else{throw URLError(.badURL)}
        return url
    }
    private static func check(_ data:Data,_ response:URLResponse?)throws {
        guard let http=response as? HTTPURLResponse,(200..<300).contains(http.statusCode) else{throw URLError(.badServerResponse)}
        if let json=try? JSONSerialization.jsonObject(with:data) as? [String:Any],
           let code=json["status"] as? Int,code != 0 {throw URLError(.badServerResponse)}
    }
}

struct BeamPlayer:ActivityAttributes {
    struct ContentState:Codable,Hashable {
        let title:String
        let playing:Bool
        let clock:PlaybackClock?
        var skip:Bool?=nil
        var art:Data?=nil
        var colors:[Int]?=nil
    }
    // ActivityKit refuses more than 4 KB for the attributes and the state together.
    func fits(_ state:ContentState)->Bool {
        let parts=[try? JSONEncoder().encode(self),try? JSONEncoder().encode(state)]
        return parts.reduce(0){$0+($1?.count ?? 4096)}<3800
    }
    let session:UUID
    let deviceID:UUID
    let deviceName:String
    let apple:Bool
    var kind:Kind?=nil
}

extension Kind {
    var color:Color {
        switch self {
        case .projector:return .indigo
        case .stick:return .orange
        case .apple:return Color(uiColor:.darkGray)
        case .ya:return .red
        case .console:return .pink
        }
    }
}

struct PlayerAction:LiveActivityIntent {
    static var title:LocalizedStringResource="Мини-плеер Beam"
    static var openAppWhenRun:Bool=false
    static var isDiscoverable:Bool=false
    @Parameter(title:"Сеанс") var session:String
    @Parameter(title:"Команда") var command:String
    init(){}
    init(_ player:BeamPlayer,_ command:String){
        session=player.session.uuidString
        self.command=command
    }
    @MainActor func perform()async throws->some IntentResult {
        #if !WIDGET
        if let id=UUID(uuidString:session) {
            try await Home.shared.playerAction(id,command)
        }
        #endif
        return .result()
    }
}

#if !WIDGET
struct SendVideoToBeam:AppIntent {
    static var title:LocalizedStringResource="Открыть видео на проекторе"
    static var description=IntentDescription("Открывает ссылку на проекторе текущей комнаты через ADB.")
    static var openAppWhenRun:Bool=true
    @Parameter(title:"Ссылка на видео") var url:URL
    @MainActor func perform()async throws->some IntentResult {
        let home=Home.shared
        guard let device=home.room.projector(for:home.d) ?? home.room.devices.first(where:{$0.kind == .projector}),
              device.projectorADB else{throw BeamError.message("В текущей комнате нужен проектор с ADB.")}
        try await StickADB(device).openVideo(url)
        return .result()
    }
}
#endif
