import Foundation
import WidgetKit
import AppIntents
import ActivityKit

struct RoomChoice:AppEntity {
    static var typeDisplayRepresentation:TypeDisplayRepresentation = "Комната"
    static var defaultQuery=RoomQuery()
    let id:String
    let name:String
    var displayRepresentation:DisplayRepresentation { DisplayRepresentation(title:"\(name)") }
}
struct RoomQuery:EntityQuery {
    func entities(for identifiers:[String]) async throws->[RoomChoice] {
        try await suggestedEntities().filter{identifiers.contains($0.id)}
    }
    func suggestedEntities()async throws->[RoomChoice] {
        Snapshot.rooms.map{RoomChoice(id:$0.id.uuidString,name:$0.name)}
    }
}
struct SelectRoom:WidgetConfigurationIntent {
    static var title:LocalizedStringResource="Пульт комнаты"
    @Parameter(title:"Комната") var room:RoomChoice?
}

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
        config.timeoutIntervalForResource=2
        config.httpMaximumConnectionsPerHost=1
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration:config,delegate:ProjectorVolume(),delegateQueue:nil)
    }()
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,
                    newRequest request:URLRequest,completionHandler:@escaping(URLRequest?)->Void){
        completionHandler(nil)
    }
    static func send(_ address:String,_ action:String)async throws {
        guard let host=Snapshot.localHost(address),action=="volumeup" || action=="volumedown",
              let url=URL(string:"http://"+host+":6095/controller?action=keyevent&keycode="+action)
        else{throw URLError(.badURL)}
        let (data,response)=try await session.data(from:url)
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
    }
    let session:UUID
    let deviceID:UUID
    let deviceName:String
    let apple:Bool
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
