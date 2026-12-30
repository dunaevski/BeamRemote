import Foundation

enum Kind:String,Codable,CaseIterable,Identifiable {
    case projector, stick, apple, ya, console
    var id:String { rawValue }
    var title:String {
        switch self {
        case .projector: return "Проектор"
        case .stick: return "TV Stick"
        case .apple: return "Apple TV"
        case .ya: return "Яндекс ТВ Станция"
        case .console: return "Nintendo Switch"
        }
    }
    var symbol:String {
        switch self {
        case .projector:return "videoprojector"
        case .stick:return "tv"
        case .apple:return "appletv.fill"
        case .ya:return "tv.fill"
        case .console:return "gamecontroller.fill"
        }
    }
}
struct Tile:Identifiable,Codable,Hashable {
    let id:String
    var name:String
    var icon:String?
    init(_ name:String,_ id:String,_ icon:String? = nil){ self.id=id; self.name=name; self.icon=icon }
}
struct Device:Identifiable,Codable,Hashable {
    var id = UUID()
    var name:String
    var kind:Kind
    var host = ""
    var input:Int
    var receiver:UUID?
    var service = ""
    var appleID = ""
    var favorites:[Tile] = []
    var adbIcons:Bool?
    var adbPort:UInt16?
    var projectorADB:Bool {kind == .projector && (adbPort ?? 0)>0}
    var usesADB:Bool {kind == .stick && (adbPort ?? 0)>0}
    var appOrder:[String]?
    func orderedApps(_ catalog:[Tile])->[Tile] {
        var byID=[String:Tile]()
        for tile in recent + favorites + catalog { byID[tile.id]=tile }
        var ids=Set<String>()
        let order=(appOrder ?? []) + (favorites + catalog + recent).map(\.id)
        return order.compactMap{ids.insert($0).inserted ? byID[$0]:nil}
    }
    func remoteTiles(_ ordered:[Tile])->[Tile] {
        let pinned=Set(favorites.map(\.id))
        let visible=ordered.filter{!hidden.contains($0.id)}
        let starred=visible.filter{pinned.contains($0.id)}
        return starred.isEmpty ? visible:starred
    }
    var orderedFavorites:[Tile] {
        let pinned=Set(favorites.map(\.id)).subtracting(hidden)
        return orderedApps([]).filter{pinned.contains($0.id)}
    }
    var recent:[Tile] = []
    var hidden:Set<String> = []
    var sections = ["Кнопки","Громкость","Входы","Приложения"]
    var disabled:Set<String> = []
    var buttonOrder:[String]?
    var touch = true
    init(_ kind:Kind, host:String = "", input:Int = 0, receiver:UUID? = nil) {
        self.kind=kind; name=kind.title; self.host=host; self.input=input; self.receiver=receiver
    }
    var helper:Bool { kind == .ya || kind == .stick }
}
struct Room:Identifiable,Codable,Hashable {
    var id = UUID()
    var name:String
    var devices:[Device]
    var last:UUID?
    var active:Device? { devices.first { $0.id == last && $0.kind != .console } ?? devices.first { $0.kind != .console } }
}
struct House:Codable {
    var rooms:[Room]
    var roomID:UUID
    var current:Room { rooms.first { $0.id == roomID } ?? rooms[0] }
    var selected:Device { current.active! }
    mutating func select(_ id:UUID) {
        guard let i=rooms.firstIndex(where:{ $0.devices.contains { $0.id == id && $0.kind != .console } }) else { return }
        roomID=rooms[i].id; rooms[i].last=id
    }
    mutating func edit(_ id:UUID,_ update:(inout Device)->Void) {
        for i in rooms.indices {
            if let j=rooms[i].devices.firstIndex(where:{$0.id == id}) {
                update(&rooms[i].devices[j]); return
            }
        }
    }
    var valid:Bool {
        let all=rooms.flatMap(\.devices)
        guard !rooms.isEmpty,rooms.contains(where:{$0.id==roomID}),Set(rooms.map(\.id)).count == rooms.count,
              Set(all.map(\.id)).count == all.count else { return false }
        for r in rooms {
            guard r.active != nil else { return false }
            var ports=Set<String>()
            for d in r.devices where d.input != 0 {
                guard let owner=d.receiver,(1...3).contains(d.input),d.kind != .projector,
                      r.devices.contains(where:{$0.id==owner && $0.kind == .projector}),
                      ports.insert(owner.uuidString+String(d.input)).inserted else { return false }
            }
        }
        return true
    }
    static func migrated(_ store:UserDefaults = .standard)->House {
        let p=Device(.projector,host:store.string(forKey:"projector") ?? "")
        var s=Device(.stick,host:store.string(forKey:"stick") ?? "",input:1,receiver:p.id)
        s.recent=(store.stringArray(forKey:"recent."+s.host) ?? []).map{Tile($0,$0)}
        let room=Room(name:"Кинозал",devices:[p,s,Device(.console,input:2,receiver:p.id),Device(.apple,input:3,receiver:p.id)],last:store.bool(forKey:"selectedStick") ? s.id:p.id)
        return House(rooms:[room,Room(name:"Вторая комната",devices:[Device(.ya)])],roomID:room.id)
    }
}

struct Snapshot:Codable {
    var id:UUID
    var name:String
    var device:String
    var status:String
    var updated:Date?
    var favorites:[Tile]
    var sources:[Tile]
    var canPlay:Bool
    var target:UUID?
    var media:String?
    var playing:Bool?
    static let empty=Snapshot(id:UUID(),name:"Beam",device:"Последний пульт",status:"",favorites:[],sources:[],canPlay:false)
    static var shared:UserDefaults? {
        #if os(iOS) || os(macOS)
        guard let group=Bundle.main.object(forInfoDictionaryKey:"BeamGroup") as? String,!group.isEmpty,
              FileManager.default.containerURL(forSecurityApplicationGroupIdentifier:group) != nil else{return nil}
        return UserDefaults(suiteName:group)
        #else
        return nil
        #endif
    }
    static var rooms:[Snapshot] {
        guard let data=shared?.data(forKey:"snapshots") else{return []}
        return (try? JSONDecoder().decode([Snapshot].self,from:data)) ?? []
    }
    func url(_ command:String="open",_ argument:String="")->URL {
        var c=URLComponents(string:"beamremote://room/"+id.uuidString)!
        c.queryItems=[URLQueryItem(name:"command",value:command),URLQueryItem(name:"value",value:argument)]
        return c.url!
    }
}

enum CodeFormat {
    static func parse(_ s:String)->Data? {
        let compact=s.filter{!$0.isWhitespace && $0 != "-"}
        guard compact.utf8.count==32,compact.allSatisfy({ $0.isHexDigit }) else{return nil}
        var bytes=Data()
        for i in stride(from:0,to:32,by:2){
            guard let byte=UInt8(compact.dropFirst(i).prefix(2),radix:16) else{return nil}
            bytes.append(byte)
        }
        return bytes
    }
}
