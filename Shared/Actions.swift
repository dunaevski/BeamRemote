import Foundation
import WidgetKit
import AppIntents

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
        } else if target=="none",["volumeup","volumedown","play"].contains(action) {
            let device=home.d
            if !home.ready {home.connect()}
            for _ in 0..<24 {
                if home.ready || device.kind == .projector {break}
                try await Task.sleep(nanoseconds:250_000_000)
            }
            guard home.d.id==device.id else{return .result()}
            home.press(action)
        } else if let roomID=UUID(uuidString:room),let r=home.house.rooms.first(where:{$0.id==roomID}),let device=r.active,device.id.uuidString==target {
            if home.d.id != device.id || !home.ready {home.select(device.id)}
            if action=="source",let id=UUID(uuidString:value),home.sources.contains(where:{$0.id==id}){home.input(id)}
            else if action != "open" {
                for _ in 0..<24 {
                    if home.ready || device.kind == .projector {break}
                    try await Task.sleep(nanoseconds:250_000_000)
                }
                guard home.d.id==device.id else{return .result()}
                if action=="launch",let tile=home.widgetShortcut(device.id,value) {home.launch(tile)}
                else if ["volumeup","volumedown","play","home"].contains(action){home.press(action)}
            }
        }
        #endif
        return .result()
    }
}
