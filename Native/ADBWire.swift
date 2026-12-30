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
    case recent, quickMenu, hdmi3, appSwitch
    func script(preferProjectivy:Bool)->String {
        switch self {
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
