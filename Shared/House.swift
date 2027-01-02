import Foundation

enum Kind:String,Codable,CaseIterable,Identifiable {
    case projector, stick, apple, ya, console
    var automaticKeyboard:Bool { self == .projector || self == .stick || self == .apple || self == .ya }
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
    var shortName:String {
        switch self {
        case .projector:return "Проектор"
        case .stick:return "Стик"
        case .console:return "Switch"
        case .apple:return "Apple TV"
        case .ya:return "Яндекс"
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
enum PlaybackRoute:String,Codable,CaseIterable {
    case remote="Кнопка пульта", session="Медиасессия", miLink="MiLink"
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
    var adbPort:UInt16?
    var useAppSwitch:Bool?
    var playbackRoute:PlaybackRoute?
    var textViaField:Bool?
    var preferProjectivyHDMI3:Bool?
    var projectorADB:Bool {kind == .projector && (adbPort ?? 0)>0}
    var usesADB:Bool {kind == .stick && (adbPort ?? 0)>0}
    var hidden:Set<String>?
    func isHidden(_ package:String)->Bool {hidden?.contains(package)==true}
    mutating func toggleVisibility(_ package:String){
        var ids=hidden ?? []
        if !ids.insert(package).inserted {ids.remove(package)}
        hidden=ids
    }
    func shown(_ items:[Tile])->[Tile] {items.filter{!isHidden($0.id)}}
    func hiddenApps(_ items:[Tile])->[Tile] {items.filter{isHidden($0.id)}}
    var appOrder:[String]?
    func orderedApps(_ catalog:[Tile])->[Tile] {
        var byID=[String:Tile]()
        for tile in recent + catalog { byID[tile.id]=tile }
        var ids=Set<String>()
        let order=(appOrder ?? []) + (catalog + recent).map(\.id)
        return order.compactMap{ids.insert($0).inserted ? byID[$0]:nil}
    }
    // A search result only reorders its own slots. Keep every other row in place.
    mutating func applyOrder(_ ids:[String],to rows:[Tile]){
        let selected=Set(ids)
        let all=rows.map(\.id)
        guard ids.count==selected.count,selected.isSubset(of:Set(all)) else{return}
        var moved=ids.makeIterator()
        appOrder=all.map{selected.contains($0) ? (moved.next() ?? $0):$0}
    }
    func shortTitle(returning:Bool)->String {kind == .projector && returning ? "Назад":kind.shortName}
    var recent:[Tile] = []
    var sections = ["Кнопки","Громкость","Входы","Приложения"]
    var disabled:Set<String> = []
    var buttonOrder:[String]?
    var touch = true
    init(_ kind:Kind, host:String = "", input:Int = 0, receiver:UUID? = nil) {
        self.kind=kind; name=kind.title; self.host=host; self.input=input; self.receiver=receiver
    }
    var helper:Bool { kind == .ya || kind == .stick }
}
// What the widget shows for a device before its remote has been opened again.
struct WidgetShelf:Codable,Equatable {
    var tiles=[Tile]()
    var icons=[String:Data]()
    func shown(_ device:Device)->[Tile] {
        let known=Set(tiles.map(\.id))
        return device.shown(device.orderedApps(tiles)).filter{known.contains($0.id)}
    }
}
struct Room:Identifiable,Codable,Hashable {
    var id = UUID()
    var name:String
    var devices:[Device]
    var last:UUID?
    func projector(for device:Device)->Device? {
        let target=device.kind == .projector ? device.id:device.receiver
        return devices.first{$0.kind == .projector && $0.id==target}
    }
    var inputs:[Device] {
        guard let active else{return []}
        let receiver=active.kind == .projector ? active.id:active.receiver
        guard let receiver else{return []}
        return devices.filter{$0.receiver==receiver && $0.input>0}.sorted{$0.input<$1.input}
    }
    // The widget also offers the way back while another source is selected.
    func widgetSources(game:Bool)->[Device] {
        guard let active,game || active.kind != .projector,let owner=projector(for:active) else{return inputs}
        return [owner]+inputs
    }
    // Waking this Apple TV switches the projector on through HDMI-CEC.
    func waker(for projector:Device)->Device? {
        devices.first{$0.receiver==projector.id && $0.input>0 && $0.kind == .apple && !$0.appleID.isEmpty}
    }
    // The projector first, then everything connected to it.
    var switchable:[Device] {
        guard let active,let owner=projector(for:active) ?? devices.first(where:{$0.kind == .projector}) else{return []}
        return [owner]+devices.filter{$0.receiver==owner.id && $0.input>0}.sorted{$0.input<$1.input}
    }
    func remote(for projector:Device,input:Int)->Device {
        guard input>0 else{return projector}
        return devices.first{$0.receiver==projector.id && $0.input==input} ?? projector
    }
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

// A dismissal applies to the current item, including pauses and reconnects.
struct PlayerAutostart {
    private var dismissedDevice:UUID?
    private var dismissedTitle:String?
    mutating func dismiss(device:UUID,title:String) {
        dismissedDevice=device
        dismissedTitle=title
    }
    func shouldStart(device:UUID,title:String,playing:Bool,enabled:Bool,foreground:Bool)->Bool {
        enabled && foreground && playing && (device != dismissedDevice || title != dismissedTitle)
    }
}

// A provisioning profile describes allowed groups, not the final signed entitlements.
// Return only the permission status. Never retain or display profile data.
enum GroupPermission {
    static func allowed(_ group:String,profile:Data)->Bool? {
        guard !group.isEmpty,let start=profile.range(of:Data("<?xml".utf8)),
              let end=profile.range(of:Data("</plist>".utf8),in:start.lowerBound..<profile.endIndex),
              let plist=try? PropertyListSerialization.propertyList(from:profile.subdata(in:start.lowerBound..<end.upperBound),format:nil) as? [String:Any],
              let entitlements=plist["Entitlements"] as? [String:Any] else{return nil}
        let groups=entitlements["com.apple.security.application-groups"] as? [String] ?? []
        return groups.contains(group) || groups.contains("*")
    }
}

// Turns changes of the phone's own volume into key presses.
struct VolumeSteps {
    // Away from both ends, so that either key still changes something.
    let rest:Float
    private var last:Float
    init(_ level:Float) {rest=min(0.9375,max(0.0625,level));last=rest}
    // Returns true for the upper key. Ignores the return to the resting level and jumps
    // made by headphones or a slider: one press is a sixteenth.
    mutating func change(_ value:Float)->Bool? {
        let before=last
        last=value
        guard abs(value-rest)>0.01,abs(value-before)>0.001,abs(value-before)<0.2 else{return nil}
        return value>before
    }
}

// A phone held above the face also points down, so it has to lie still first.
struct FacePosture {
    private(set) var down=false
    // A phone in the hand is never perfectly still.
    private(set) var moving=false
    private var still=0
    private var last:(Double,Double,Double)?
    // Gravity along z is +1 when the screen faces the table. Samples arrive every 0.3 s.
    mutating func add(_ x:Double,_ y:Double,_ z:Double) {
        let moved=last.map{max(abs($0.0-x),abs($0.1-y),abs($0.2-z))} ?? 1
        last=(x,y,z)
        moving=moved>=0.02
        still=moving ? 0:still+1
        down=down ? z>0.6:z>0.85 && still>=2
    }
    // Without a covered proximity sensor, as on iPad, wait about five seconds.
    func resting(near:Bool)->Bool {down && (near || still>=17)}
}

// How often Beam asks the devices. Nobody notices a slower poll while the phone lies untouched,
// and the first touch or movement asks at once.
enum PollPace {
    case live,calm,resting
    static let calmAfter:TimeInterval=30
    static func current(used:Date,now:Date,resting:Bool)->PollPace {
        resting ? .resting:now.timeIntervalSince(used)<calmAfter ? .live:.calm
    }
    // Milliseconds. The reader on the stick expects a question at least every 20 seconds.
    func playback(projector:Bool,playing:Bool)->UInt64 {
        switch self {
        case .live:return projector ? 2000:1000
        case .calm:return projector ? (playing ? 6000:10_000):4000
        case .resting:return 15_000
        }
    }
    func seconds(_ live:UInt64)->UInt64 {
        switch self {
        case .live:return live
        case .calm:return live*2
        case .resting:return max(30,live)
        }
    }
}

// A level that the widget has set or read by itself, without the app.
struct VolumeMark:Codable {
    var host:String
    var volume:String
    var stamp=Date()
}

struct Snapshot:Codable {
    var id:UUID
    var name:String
    var device:String
    var status:String
    var updated:Date?
    var shortcuts:[Tile]?
    var sources:[Tile]
    var canPlay:Bool
    var target:UUID?
    var media:String?
    var projectorHost:String?
    var projectorPort:UInt16?
    var mediaUpdated:Date?
    var playbackClock:PlaybackClock?
    var mediaExpiry:Date? {(mediaUpdated ?? updated).map{PlaybackClock.expiry(playbackClock,playing:playing==true,from:$0)}}
    func fresh(at date:Date)->Snapshot {
        var row=self
        if mediaExpiry.map({date >= $0}) ?? true {row.media=nil;row.playing=nil;row.playbackClock=nil;row.art=nil;row.colors=nil}
        // Somebody may have used another remote since then.
        if date.timeIntervalSince(volumeAt ?? .distantPast)>3600 {row.volume=nil}
        return row
    }
    var playing:Bool?
    // The player accepts ten-second steps.
    var skip:Bool?
    var skips:Bool {media != nil && skip==true}
    var kind:Kind?
    // Small pictures: the cover or the app that plays, and the icons of the shortcuts.
    var art:Data?
    var colors:[Int]?
    var icons:[String:Data]?
    // "8" or "8/15", and when the device reported it.
    var volume:String?
    var volumeAt:Date?
    var volumeLevel:(now:Int,top:Int?)? {
        let parts=(volume ?? "").split(separator:"/").map{Int($0.trimmingCharacters(in:.whitespaces))}
        guard let first=parts.first,let now=first else{return nil}
        return (now,parts.count>1 ? parts[1].flatMap{$0>0 ? $0:nil}:nil)
    }
    // The next level is shown at once. The device confirms it later.
    func volumeStep(_ up:Bool)->String? {
        guard let level=volumeLevel else{return nil}
        let next=min(level.top ?? 100,max(0,level.now+(up ? 1:-1)))
        return level.top.map{String(next)+"/"+String($0)} ?? String(next)
    }
    // The projector that Beam can switch on, whether it is silent, and when it was asked to start.
    var wakeHost:String?
    var wakeName:String?
    var off:Bool?
    var waking:Date?
    static let startTime:TimeInterval=100
    func starting(at date:Date)->Bool {waking.map{(0..<Self.startTime).contains(date.timeIntervalSince($0))} ?? false}
    // The widget asks the projector itself while the app is closed.
    mutating func takeAnswer(_ alive:Bool,at date:Date){
        guard wakeHost != nil else{return}
        off = !alive
        if alive || !starting(at:date) {waking=nil}
    }
    // Nothing plays on a projector that is off, whichever remote was used last.
    func shown(at date:Date)->Snapshot {
        guard wakeHost != nil,off==true || starting(at:date) else{return self}
        var row=self
        row.off=true
        row.device=wakeName ?? Kind.projector.title;row.kind = .projector
        row.status=starting(at:date) ? "Включается…":"Выключен или не в сети"
        row.media=nil;row.playing=nil;row.playbackClock=nil;row.skip=nil;row.art=nil;row.colors=nil;row.volume=nil
        return row
    }
    mutating func takeVolume(_ mark:VolumeMark?){
        guard let mark,mark.host==projectorHost,mark.stamp>(volumeAt ?? .distantPast) else{return}
        volume=mark.volume;volumeAt=mark.stamp
    }
    mutating func keepArt(_ old:Snapshot?){
        guard media != nil,art==nil,let old,old.target==target,old.media==media else{return}
        art=old.art;colors=old.colors
    }
    var withoutPictures:Snapshot {
        var row=self
        row.art=nil;row.icons=nil
        return row
    }
    static let empty=Snapshot(id:UUID(),name:"Beam",device:"Пульт Beam",status:"",shortcuts:[],sources:[],canPlay:false)
    static func localHost(_ value:String?)->String? {
        guard let host=value?.trimmingCharacters(in:.whitespacesAndNewlines) else{return nil}
        let parts=host.split(separator:".",omittingEmptySubsequences:false)
        let bytes=parts.compactMap{UInt8($0)}
        guard bytes.count==4,bytes.map({String($0)}).joined(separator:".")==host,
              bytes[0]==10 || (bytes[0]==192 && bytes[1]==168) ||
              (bytes[0]==172 && (16...31).contains(bytes[1])) else{return nil}
        return host
    }
    static func selection(_ rooms:[Snapshot],id:String?,pinned:Bool)->Snapshot? {
        rooms.first{$0.id.uuidString==id} ?? (pinned ? nil:rooms.first)
    }
    static var shared:UserDefaults? {
        #if os(iOS) || os(macOS)
        let configured=Bundle.main.object(forInfoDictionaryKey:"BeamGroup") as? String
        var bundle=Bundle.main.bundleIdentifier ?? ""
        #if WIDGET
        if let dot=bundle.lastIndex(of:"."){bundle=String(bundle[..<dot])}
        #endif
        for group in [configured,"group."+bundle].compactMap({$0}) where !group.isEmpty {
            if FileManager.default.containerURL(forSecurityApplicationGroupIdentifier:group) != nil {
                return UserDefaults(suiteName:group)
            }
        }
        return nil
        #else
        return nil
        #endif
    }
    // Without a shared container each process keeps its own copy. The widget gets one from WidgetRelay.
    static var store:UserDefaults {
        if let shared,shared.data(forKey:"snapshots") != nil {return shared}
        return .standard
    }
    static var rooms:[Snapshot] {
        guard let data=store.data(forKey:"snapshots") else{return []}
        return (try? JSONDecoder().decode([Snapshot].self,from:data)) ?? []
    }
    func url(_ command:String="open",_ argument:String="")->URL {
        if target==nil,let host=Self.localHost(projectorHost) {
            return URL(string:"beamremote://projector/"+host)!
        }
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
