import Foundation

enum ADBWire {
    static func le(_ n:UInt32)->Data {
        withUnsafeBytes(of:n.littleEndian){Data($0)}
    }
    static func word(_ data:Data,_ offset:Int)->UInt32 {
        data.dropFirst(offset).prefix(4).reversed().reduce(UInt32(0)){($0<<8) | UInt32($1)}
    }
    static func sum(_ data:Data)->UInt32 {data.reduce(UInt32(0)){$0 &+ UInt32($1)}}
    static func packet(_ command:String,_ a:UInt32,_ b:UInt32,_ data:Data)->Data {
        var result=Data(command.utf8)
        let magic = ~word(result,0)
        for value in [a,b,UInt32(data.count),sum(data),magic] {result.append(le(value))}
        result.append(data)
        return result
    }
    static func length(_ header:Data)->Int? {
        guard header.count==24,word(header,0) == ~word(header,20),word(header,12)<=4096 else{return nil}
        return Int(word(header,12))
    }
    static func components(_ text:String)->[String:String] {
        var apps=[String:String]()
        for line in text.split(whereSeparator:{$0.isNewline}) {
            let item=String(line).trimmingCharacters(in:.whitespaces)
            guard item.utf8.count<=512,
                  item.range(of:"^[A-Za-z][A-Za-z0-9_]*(\\.[A-Za-z0-9_]+)+/[.A-Za-z0-9_$]+$",options:.regularExpression) != nil,
                  let package=item.split(separator:"/").first else{continue}
            if apps[String(package)]==nil {apps[String(package)]=item}
        }
        return apps
    }
}

struct StickCatalog {
    var components:[String:String]
    var names=[String:String]()
    var icons=[String:Data]()
    init(_ text:String){
        components=ADBWire.components(text)
        for line in text.split(whereSeparator:{$0.isNewline}) where line.hasPrefix("BEAM\t") {
            let fields=line.split(separator:"\t",omittingEmptySubsequences:false)
            guard fields.count==4,let entry=ADBWire.components(String(fields[1])).first else{continue}
            components[entry.key]=entry.value
            if fields[2].count<2048,let bytes=Data(base64Encoded:String(fields[2])),
               let name=String(data:bytes,encoding:.utf8),!name.isEmpty {
                names[entry.key]=String(name.prefix(128))
            }
            if fields[3].count<100_000,let bytes=Data(base64Encoded:String(fields[3])),
               bytes.count>24 {
                let icon=bytes.starts(with:[137,80,78,71,13,10,26,10]) &&
                    bytes[16..<24].elementsEqual([0,0,0,96,0,0,0,96])
                let banner=bytes.starts(with:[255,216,255]) && bytes.suffix(2).elementsEqual([255,217])
                if icon || banner {icons[entry.key]=bytes}
            }
        }
    }
}

// Only fixed projector actions are sent. The source number is a Xiaomi
// ExternalSourceActivity input ID, not an Android key code.
enum ProjectorCommand {
    case recent, quickMenu, hdmi3, appSwitch, playback
    func script(preferProjectivy:Bool)->String {
        switch self {
        case .playback:return "input keyevent 85 && echo BEAM_DONE"
        case .appSwitch:return "input keyevent 187 && echo BEAM_DONE"
        case .recent,.quickMenu:
            // Match a remote's input source. Older Android builds only accept the plain form.
            let key=self == .recent ? "3":"82"
            return """
            result=$(input dpad keyevent --longpress \(key) 2>&1)
            if [ $? -eq 0 ] && [ -z "$result" ]; then
              echo BEAM_DONE
            else
              input keyevent --longpress \(key) && echo BEAM_DONE
            fi
            """
        case .hdmi3:
            let xiaomi="am start -W -n com.xiaomi.mitv.tvplayer/.ExternalSourceActivity --ei input 25"
            let launcher="am start -W -n com.spocky.projengmenu/.ui.guidedActions.activities.input.SourceHDMI3Activity"
            let first=preferProjectivy ? launcher:xiaomi
            let second=preferProjectivy ? xiaomi:launcher
            return """
            if \(first) 2>&1 | grep -q '^Status: ok'; then
              echo BEAM_DONE
            elif \(second) 2>&1 | grep -q '^Status: ok'; then
              echo BEAM_DONE
            fi
            """
        }
    }
    static func accepted(_ reply:String)->Bool {
        reply.split(whereSeparator:{$0.isNewline}).contains("BEAM_DONE") &&
        !["Error","Exception","Permission Denial","Unknown option","usage:"].contains(where:{reply.localizedCaseInsensitiveContains($0)})
    }
}

// Remote v2 uses the current IME and field counters, not a local sequence number.
struct StickIME {
    private(set) var showCount=0
    private var ime:Int?,field:Int?
    private var fallback=(0,0)
    private static func varint(_ n:Int)->[UInt8] {
        var value=n,out=[UInt8]()
        while value>=128 {out.append(UInt8(value & 127)|128);value >>= 7}
        out.append(UInt8(value));return out
    }
    private static func bytes(_ tag:Int,_ payload:[UInt8])->[UInt8] {
        varint(tag*8+2)+varint(payload.count)+payload
    }
    private static func number(_ tag:Int,_ value:Int)->[UInt8] {varint(tag*8)+varint(value)}
    func frame(_ text:String)->Data {
        let n=text.utf16.count
        let object=Self.number(1,n)+Self.number(2,n)+Self.bytes(3,Array(text.utf8))
        let edit=Self.number(1,1)+Self.bytes(2,object)
        let batch=Self.number(1,ime ?? fallback.0)+Self.number(2,field ?? fallback.1)+Self.bytes(3,edit)
        let envelope=Self.bytes(21,batch)
        return Data(Self.varint(envelope.count)+envelope)
    }
    mutating func receive(_ data:ArraySlice<UInt8>){
        func fields(_ input:ArraySlice<UInt8>)->([Int:Int],[Int:ArraySlice<UInt8>]){
            var rest=input,numbers=[Int:Int](),parts=[Int:ArraySlice<UInt8>]()
            func read()->Int? {
                var value=0
                for shift in stride(from:0,to:35,by:7){
                    guard let b=rest.popFirst() else{return nil}
                    value |= Int(b & 127)<<shift
                    if b<128{return value}
                }
                return nil
            }
            while let tag=read(),tag>0 {
                if tag&7==0,let v=read(){numbers[tag>>3]=v}
                else if tag&7==2,let n=read(),n<=rest.count {
                    parts[tag>>3]=rest.prefix(n);rest=rest.dropFirst(n)
                } else {break}
            }
            return (numbers,parts)
        }
        let parts=fields(data).1
        if let message=parts[20] {
            let info=fields(message).1
            ime=info[1].flatMap{fields($0).0[1]}
            field=info[2].flatMap{fields($0).0[1]}
        }
        if let message=parts[21] {
            let status=fields(message).0
            fallback=(status[1] ?? 0,status[2] ?? 0)
        }
        if let message=parts[22],let status=fields(message).1[2] {
            field=fields(status).0[1] ?? 0
            showCount += 1
        }
    }
}

enum SpokenAction:Equatable {
    case key(String),source(Int),app(String),dictate(String)
    static func parse(_ raw:String)->SpokenAction {
        let clean=raw.trimmingCharacters(in:.whitespacesAndNewlines.union(.punctuationCharacters))
        let phrase=clean.lowercased().replacingOccurrences(of:"ё",with:"е")
        switch phrase {
        case "пауза","продолжить","продолжи","старт","воспроизведение","стоп":return .key("play")
        case "громче","погромче","прибавь звук":return .key("volumeup")
        case "тише","потише","убавь звук":return .key("volumedown")
        case "назад","вернись":return .key("back")
        case "домой","главный экран":return .key("home")
        case "вверх":return .key("up")
        case "вниз":return .key("down")
        case "влево":return .key("left")
        case "вправо":return .key("right")
        case "окей","ок","выбрать":return .key("enter")
        case "проектор","на проектор":return .source(0)
        case "стик","тв стик","hdmi 1":return .source(1)
        case "свич","switch","nintendo switch","hdmi 2":return .source(2)
        case "apple tv","эпл тв","эппл тв","hdmi 3":return .source(3)
        default:
            for prefix in ["открой ","запусти "] where phrase.hasPrefix(prefix) {
                return .app(String(phrase.dropFirst(prefix.count)))
            }
            for prefix in ["найди ","введи "] where phrase.hasPrefix(prefix) {
                return .dictate(String(clean.dropFirst(prefix.count)))
            }
            return .dictate(raw)
        }
    }
}
