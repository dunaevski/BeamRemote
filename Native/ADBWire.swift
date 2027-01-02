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

// Receives exactly this many bytes, when nothing else follows on stdin. Android 6 has no
// "head -c", and its dd counts short reads as whole blocks, so the rest is asked for again.
enum ShellInput {
    static func save(_ size:Int,to file:String)->String {
        "{ head -c \(size) >\(file) 2>/dev/null || { o=;while z=$(wc -c <\(file));[ $z -lt \(size) ]&&[ \"$z\" != \"$o\" ];do o=$z;c=$(((\(size)-z)/65536));dd bs=65536 count=$((c?c:1)) 2>/dev/null >>\(file);done;[ $z -eq \(size) ];}; }"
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
            if fields[3].count<220_000,let bytes=Data(base64Encoded:String(fields[3])),
               bytes.count>24 {
                let icon=bytes.starts(with:[137,80,78,71,13,10,26,10]) &&
                    [96,192].contains(bytes[19]) && bytes[16..<24].elementsEqual([0,0,0,bytes[19],0,0,0,bytes[19]])
                let banner=bytes.starts(with:[255,216,255]) && bytes.suffix(2).elementsEqual([255,217])
                if icon || banner {icons[entry.key]=bytes}
            }
        }
    }
}

// adbd on Android 6 serves one network client. TCP accepts a second one, but its
// CNXN is never read and the socket leaks until adbd restarts. Queue our own.
final class ADBSlot:@unchecked Sendable {
    static let shared=ADBSlot()
    private struct Holder {let id:UUID;let background:Bool;let preempt:()->Void}
    private let lock=NSLock()
    private var holders=[String:Holder]()
    private var free=[String:DispatchTime]()
    // The device needs a moment to notice that the previous client has left.
    private let settle:TimeInterval
    init(settle:TimeInterval=0.1){self.settle=settle}
    func take(_ key:String,id:UUID,background:Bool=false,preempt:@escaping()->Void={})->Bool {
        lock.lock()
        if let current=holders[key] {
            lock.unlock()
            if current.id==id {return true}
            // Remote keys must not wait for artwork.
            if current.background && !background {current.preempt()}
            return false
        }
        defer {lock.unlock()}
        if let time=free[key],DispatchTime.now()<time {return false}
        holders[key]=Holder(id:id,background:background,preempt:preempt)
        return true
    }
    func release(_ key:String,id:UUID){
        lock.lock();defer{lock.unlock()}
        guard holders[key]?.id==id else{return}
        holders[key]=nil
        free[key]=DispatchTime.now()+settle
    }
}

// A connected CEC device is not necessarily the input currently on screen.
enum ProjectorSource {
    static let query="""
    dumpsys window | grep mCurrentFocus=
    dumpsys hdmi_control | grep -E 'mActivePortId|mActiveRoutingPath|mActiveSource:|mActiveSource='
    """
    // Zero denotes the projector UI. Unknown focus must not change the remote.
    static func input(_ reply:String)->Int? {
        let lines=reply.components(separatedBy:.newlines).map{$0.trimmingCharacters(in:.whitespaces)}
        guard let focus=lines.first(where:{$0.hasPrefix("mCurrentFocus=")}),focus.contains("/") else{return nil}
        guard focus.contains("ExternalSourceActivity") || focus.contains("com.xiaomi.mitv.tvplayer/") else{
            if focus.contains("com.android.systemui/") || focus.contains("com.android.permissioncontroller/") {return nil}
            return 0
        }
        for key in ["mActivePortId","mActiveRoutingPath","mActiveSource"] {
            guard let line=lines.first(where:{$0.hasPrefix(key+":") || $0.hasPrefix(key+"=")}) else{continue}
            let value=line.dropFirst(key.count+1).trimmingCharacters(in:.whitespaces)
            if key=="mActivePortId",let port=Int(value),(1...3).contains(port) {return port}
            if let marker=value.range(of:"0x",options:[.backwards,.caseInsensitive]),
               let path=Int(value[marker.upperBound...].prefix(while:{$0.isHexDigit}),radix:16),
               (1...3).contains(path >> 12) {return path >> 12}
        }
        return nil
    }
}

// A null global setting means the default, so ask the HDMI service itself.
enum ProjectorProbe {
    static let script="""
    echo "sdk=$(getprop ro.build.version.sdk)"
    hdmi=$(dumpsys hdmi_control 2>/dev/null)
    case "$hdmi" in
      *"mHdmiControlEnabled: true"*) echo cec=1 ;;
      *"mHdmiControlEnabled: false"*) echo cec=0 ;;
      *) echo "cec=$(settings get global hdmi_control_enabled)" ;;
    esac
    echo "cecdevices=$(($(echo "$hdmi" | grep -o 'logical_address: 0x0*[1-9A-Fa-f][0-9A-Fa-f]*' | sort -u | wc -l)))"
    echo "wake=$(settings get global hdmi_control_auto_wakeup_enabled)"
    service list | grep -q hdmi_control && echo SERVICE
    dumpsys input_method | grep -q 'mInputShown=true' && echo KEYBOARD
    pm path org.smarttube.stable | grep -q '^package:' && echo SMARTTUBE
    dumpsys media_session | grep -q 'state=PlaybackState' && echo MEDIA
    echo PROBE_END
    """
}

// The remote's microphone key starts com.xiaomi.voicecontrol. If the owner removed it, Android only
// logs an error. This helper waits for that line and opens Google (key 219). It survives an ADB
// disconnect but not a reboot, so Beam checks it after connecting. Keep it below 1024 bytes.
enum ProjectorMic {
    static let script="""
    f=/data/local/tmp/.beam_mic
    on() { grep -q beam_mic /proc/$(cat $f 2>/dev/null)/cmdline 2>/dev/null; }
    if on; then echo BEAM_DONE; exit; fi
    [ -d /system/app/VoiceControl ] || { echo BEAM_DONE; exit; }
    pm list packages com.xiaomi.voicecontrol | grep -q package: && { echo BEAM_DONE; exit; }
    setsid sh -c 'echo $$ >/data/local/tmp/.beam_mic
    logcat -b system -v brief -T 1 -s ActivityManager:W | while read -r l; do
    case "$l" in *mitv.voice.KEYDOWN*VoiceControlService*"not found"*) input keyevent 219;; esac
    done' beam_mic </dev/null >/dev/null 2>&1 &
    sleep 1
    on && echo BEAM_DONE
    """
}

// Only fixed projector actions are sent. The source number is a Xiaomi
// ExternalSourceActivity input ID, not an Android key code.
// Android 6 starts Java for every "input" call, which takes over a second.
// The media session service accepts the same key at once. Checked on SDK 23 only.
enum SessionKey {
    static let send="k(){ service call media_session 3 i32 1 i32 2 i32 -1 i32 257 i32 0 i32 $1 i32 0 i32 0 i32 0 i32 0 i64 0 i64 0 i32 0 >/dev/null; }"
    static let old="[ \"$(getprop ro.build.version.sdk 2>/dev/null)\" = 23 ]"
    // SmartTube moves 15 seconds forward and 5 seconds back for each key.
    struct Shift:Equatable {
        let forward:Int,back:Int
        var seconds:Double {Double(forward*15-back*5)}
        init?(_ seconds:Double){
            guard seconds.isFinite,abs(seconds)<86400 else{return nil}
            let steps=Int((seconds/5).rounded())
            guard steps != 0 else{return nil}
            forward=steps>0 ? (steps+2)/3:0
            back=forward*3-steps
        }
        var script:String {
            """
            \(SessionKey.old) && dumpsys media_session | grep -A14 package=org.smarttube.stable | grep -q active=true || { echo BEAM_NO_SEEK; exit; }
            \(SessionKey.send)
            r(){ n=$2; while [ $n -ge 4 ]; do k $1 & k $1 & k $1 & k $1 & wait; n=$((n-4)); done; while [ $n -gt 0 ]; do k $1; n=$((n-1)); done; }
            r 90 \(forward); r 89 \(back); echo BEAM_DONE
            """
        }
        var timeout:TimeInterval {5+Double(forward+back)/50}
    }
}

// The same for every other key: on SDK 23 hand the event to the input service directly.
// If the service refuses it, the stock command runs as before. Checked on MiProjLAS2.
enum InputKey {
    static let fast="""
    y=$(getprop ro.build.version.sdk);[ "$y" = 23 ] && input(){ for n;do :;done
    e(){ read u r </proc/uptime;t=${u%.*}${u#*.}0;o=$(service call input 5 i32 1 i32 2 i32 -1 i32 257 i32 $1 i32 $n i32 $2 i32 0 i32 0 i32 $3 i64 $t i64 $t i32 0);}
    e 0 0 0;[ "$2" = --longpress ]&&e 0 1 128;e 1 0 0
    case "$o" in *' 00000001 '*);;*)command input "$@";;esac;}

    """
}

enum ProjectorCommand {
    case recent, quickMenu, hdmi3, appSwitch, playback, mediaSession, home
    // "am" starts Java as well. The activity service opens the HDMI 3 screen in a third of a second.
    // Without BEAM_DONE the app runs the full script below.
    static let quickHDMI3="""
    shown(){ dumpsys window | grep mCurrentFocus= | grep -q 'com.xiaomi.mitv.tvplayer/.*ExternalSourceActivity'; }
    [ "$(getprop ro.build.version.sdk)" = 23 ] || exit
    if shown && dumpsys hdmi_control | grep -q 'mActivePortId[:=] *3'; then echo BEAM_DONE; exit; fi
    p=com.xiaomi.mitv.tvplayer
    service call activity 3 null s16 com.android.shell i32 -1 i32 0 i32 -1 i32 268435456 i32 -1 s16 $p s16 $p.ExternalSourceActivity i32 0 i32 0 i32 0 i32 0 i32 -2 i32 28 i32 1279544898 i32 1 s16 input i32 1 i32 25 i32 -1 null i32 -1 i32 0 i32 0 i32 0 i32 0 | grep -q 'Parcel(00000000 0000000[023] ' || exit
    for i in 1 2 3 4 5 6 7 8 9 10 11 12; do sleep 0.1; shown && { echo BEAM_DONE; exit; }; done
    """
    // The shell service of Android 6 takes 1024 bytes. Indentation is only for the reader.
    private static func compact(_ text:String)->String {
        text.components(separatedBy:"\n").map{$0.trimmingCharacters(in:.whitespaces)}.joined(separator:"\n")
    }
    func script(preferProjectivy:Bool,playing:Bool?=nil)->String {
        switch self {
        case .home:return InputKey.fast+"input keyevent 3 && echo BEAM_DONE"
        case .playback:
            // SmartTube handles KEYCODE_MEDIA_PLAY_PAUSE in its player.
            // It reports 6 while buffering, both paused and playing, so the app says what it wants.
            return Self.compact("""
            \(InputKey.fast)\(SessionKey.send)
            s(){ l=$(dumpsys media_session | grep state=PlaybackState | head -1); l=${l%%,*}; echo ${l##*=}; }
            if [ "$y" = 23 ] && [ "$(dumpsys media_session | grep -c active=true)" = 2 ]; then
              case "$(s)" in
                6) k \(playing==true ? 126:127); echo BEAM_DONE; exit;;
                3) k 127; w=2;;
                2) k 126; w=36;;
                *) w=;;
              esac
              for i in 1 2 3 4 5 6 7 8; do
                [ -n "$w" ] || break
                case "$w" in *$(s)*) echo BEAM_DONE; exit;; esac
                sleep 0.1
              done
            fi
            out=$(input dpad keyevent 85 2>&1)
            if [ $? = 0 ] && [ -z "$out" ]; then echo BEAM_DPAD; echo BEAM_DONE
            else input keyevent 85 && echo BEAM_DONE; fi
            """)
        case .mediaSession:
            // Match the foreground package before considering background playback.
            // Keep the entire shell service below Android 6's 1024-byte limit.
            return Self.compact("""
            \(SessionKey.old) && { \(SessionKey.send); media(){ k ${key:-85}; }; }
            state() {
              f=$(dumpsys window | grep mCurrentFocus=)
              f=${f%%/*}
              f=${f##* }
              dumpsys media_session | (
                b=
                while read -r l; do
                  case "$l" in
                    "Sessions Stack"*) break;;
                    package=*) p=${l#package=};;
                    state=PlaybackState*"{state="[236],*)
                      s=${l#*\\{state=}
                      s=${s%%,*}
                      if [ -n "$p" ] && [ "$p" = "$f" ]; then echo "$s"; exit; fi
                      [ "$s" = 3 ] && b=3;;
                  esac
                done
                echo "$b"
              )
            }
            case "$(state)" in
              3) action=pause; key=127; before=3 ;;
              2) action=play; key=126; before=2 ;;
              *) media dispatch play-pause 2>/dev/null || input keyevent 85
                 [ $? = 0 ] && echo BEAM_DONE; exit ;;
            esac
            media dispatch "$action" >/dev/null 2>&1 || { input keyevent "$key" && echo BEAM_DONE; exit; }
            sleep 0.3
            if [ "$(state)" = "$before" ]; then input keyevent "$key" || exit 1; fi
            echo BEAM_DONE
            """)
        case .appSwitch:return InputKey.fast+"input keyevent 187 && echo BEAM_DONE"
        case .recent,.quickMenu:
            // MiProjLAS2 (SDK 23) rejects a source before --longpress and wastes a second on it.
            let key=self == .recent ? "3":"82"
            return InputKey.fast+"input keyevent --longpress \(key) && echo BEAM_DONE"
        case .hdmi3:
            let xiaomi="am start -W -n com.xiaomi.mitv.tvplayer/.ExternalSourceActivity --ei input 25"
            let launcher="am start -W -n com.spocky.projengmenu/.ui.guidedActions.activities.input.SourceHDMI3Activity"
            let first=preferProjectivy ? launcher:xiaomi
            let second=preferProjectivy ? xiaomi:launcher
            return """
            shown() { dumpsys window | grep 'mCurrentFocus=' | grep -q 'com.xiaomi.mitv.tvplayer/.*ExternalSourceActivity'; }
            external() { sleep 1; shown; }
            if shown && dumpsys hdmi_control | grep -q 'mActivePortId[:=] *3'; then echo BEAM_DONE; exit; fi
            result=$(\(first) 2>&1)
            if echo "$result" | grep -q '^Status: ok' && ! echo "$result" | grep -qi 'task has been brought' && external; then
              echo BEAM_DONE
            elif \(second) 2>&1 | grep -q '^Status: ok' && external; then
              echo BEAM_DONE
            else
              input keyevent 245 && external && echo BEAM_DONE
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
struct StickKeyboardGate {
    private var until=Date.distantPast
    mutating func command(_ key:String,at now:Date=Date()) {
        until=key=="enter" ? now.addingTimeInterval(2):.distantPast
    }
    mutating func consume(at now:Date=Date())->Bool {
        defer {until = .distantPast}
        return now<until
    }
}

struct StickIME {
    private(set) var showCount=0
    private(set) var voiceStart:Int?
    private(set) var voiceEnd:Int?
    private var lastField:Int?
    static func voicePacket(_ id:Int,audio:Data?=nil,end:Bool=false)->Data {
        // The TV reads 8 kHz samples as big-endian. Little-endian speech is never recognized.
        let samples=audio.map{data->[UInt8] in
            var out=Array(data)
            for i in stride(from:0,to:out.count-1,by:2) {out.swapAt(i,i+1)}
            return out
        }
        let contents=number(1,id)+(samples.map{bytes(2,$0)} ?? [])
        let body=bytes(end ? 32:(audio==nil ? 30:31),contents)
        return Data(varint(body.count)+body)
    }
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
        voiceStart=parts[30].map{fields($0).0[1] ?? 0}
        voiceEnd=parts[32].map{fields($0).0[1] ?? 0}
        if let message=parts[20] {
            let info=fields(message).1
            ime=info[1].flatMap{fields($0).0[1]}
            field=info[2].flatMap{fields($0).0[1]}
            if let field,field>0,field != lastField {showCount+=1}
            lastField=field
        }
        if let message=parts[21] {
            let status=fields(message).0
            fallback=(status[1] ?? 0,status[2] ?? 0)
        }
        if let message=parts[22] {
            if let status=fields(message).1[2] {field=fields(status).0[1] ?? 0}
            if field==nil || field==0 || lastField != field {showCount+=1}
            lastField=field
        }
    }
}

// A dictated search. Beam has no spoken commands of its own.
enum SpokenQuery {
    static func clean(_ raw:String)->String {
        let text=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        for prefix in ["найди ","поищи ","поиск "] where text.lowercased().hasPrefix(prefix) {
            let rest=text.dropFirst(prefix.count).trimmingCharacters(in:.whitespaces)
            return rest.isEmpty ? text:rest
        }
        return text
    }
}

// Speech level for the Android TV voice channel, mono 16-bit at 8 kHz.
// Quiet speech is raised without clipping. Only levels are kept, never audio.
struct VoiceLevel {
    var rate=8000.0
    private static let target=12000.0,floor=1000.0
    private var envelope=VoiceLevel.floor
    private var noise=60.0
    private var voiced=0.0,silence=0.0
    private(set) var gain=1.0
    private(set) var peak=0
    var heard:Bool {voiced>=0.2}
    var finished:Bool {heard && silence>=2}
    mutating func process(_ data:Data)->Data {
        var samples=[Int16](repeating:0,count:data.count/2)
        guard !samples.isEmpty else{return data}
        _=samples.withUnsafeMutableBytes{data.copyBytes(to:$0)}
        var top=0,sum=0.0
        for value in samples {
            top=max(top,Int(value.magnitude));sum+=Double(value)*Double(value)
        }
        let seconds=Double(samples.count)/rate
        let rms=(sum/Double(samples.count)).squareRoot()
        peak=max(peak,top)
        if rms>max(150,noise*3) {voiced+=seconds;silence=0} else {silence+=seconds}
        noise=max(1,min(rms,noise*pow(1.35,seconds)))
        envelope=max(Self.floor,Double(top),envelope*exp(-seconds/1.5))
        // The envelope never falls below this block's peak, so gain cannot clip it.
        let next=max(1,Self.target/envelope)
        let start=min(gain,next),step=(next-start)/Double(samples.count)
        for i in samples.indices {
            let value=Double(samples[i])*(start+step*Double(i+1))
            samples[i]=Int16(max(-32767,min(32767,value.rounded())))
        }
        gain=next
        return samples.withUnsafeBytes{Data($0)}
    }
}

struct ProjectorInput {
    let bytes:Data
    let ascii:Bool
    init?(_ text:String){
        guard (1...512).contains(text.utf8.count),!text.utf8.contains(0) else{return nil}
        ascii=text.utf8.allSatisfy{(32...126).contains($0) && $0 != 37}
        bytes=Data(text.utf8)
    }
    // Keep the legacy shell service under 1024 bytes. Only this allowlist
    // can go into a command. Quotes, percent escapes and Unicode use stdin.
    var directScript:String? {
        guard bytes.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) ||
            (48...57).contains($0) || [32,45,46,95].contains($0) }) else{return nil}
        let encoded=String(decoding:bytes,as:UTF8.self).replacingOccurrences(of:" ",with:"%s")
        guard encoded.utf8.count<=950 else{return nil}
        return "input text '\(encoded)' && echo BEAM_DONE"
    }
    func pasteScript(size:Int)->String{
        let file="/data/local/tmp/beam-"+UUID().uuidString+".dex"
        return """
        umask 077
        f=\(file)
        trap 'rm -f "$f"' EXIT
        dd bs=1 count=\(size) of="$f" 2>/dev/null || exit 1
        chmod 400 "$f" || exit 1
        BEAM_INPUT=$(dd bs=1 count=\(bytes.count) 2>/dev/null; printf .)
        BEAM_INPUT=\u{24}{BEAM_INPUT%.}
        export BEAM_INPUT
        result=$(BEAM_ASCII=\(ascii ? 1:0) CLASSPATH="$f" app_process /system/bin BeamCatalog input 2>&1)
        case "$result" in
          *BEAM_NO_FIELD*) echo BEAM_NO_FIELD ;;
          *BEAM_UI_UNAVAILABLE*) echo BEAM_UI_UNAVAILABLE ;;
        esac
        case "$result" in
          *BEAM_FIELD_OK*) echo BEAM_FIELD_OK; echo BEAM_DONE ;;
          *BEAM_PASSWORD*) echo BEAM_PASSWORD ;;
          *BEAM_CLIP_READY*) echo BEAM_CLIP_READY ;;
          *BEAM_CLIP_DENIED*) echo BEAM_CLIP_DENIED ;;
          *) if [ \(ascii ? 1:0) = 1 ]; then
               x=$BEAM_INPUT
               v=
               while [ "$x" != "${x#* }" ]; do v="$v${x%% *}%s"; x=${x#* }; done
               input text "$v$x" && echo BEAM_DONE
             else echo BEAM_CLIP_UNAVAILABLE; fi ;;
        esac
        """
    }
}

// Inspect the ZIP directory without unpacking any entries. Android checks the signature.
enum APKError:LocalizedError {
    case invalid,changed,rejected(String)
    var errorDescription:String? {
        switch self {
        case .invalid:return "Выберите отдельный файл .apk с AndroidManifest.xml. Наборы XAPK, APKS и APKM не поддерживаются."
        case .changed:return "Файл изменился или не прочитан полностью. Выберите его заново."
        case .rejected(let reason):return reason
        }
    }
}

final class APKFile:Identifiable {
    let id=UUID()
    let name:String
    let size:Int
    let url:URL
    init(copying original:URL)throws {
        guard original.pathExtension.lowercased()=="apk",
              try original.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile==true else{throw APKError.invalid}
        name=original.lastPathComponent
        let temp=FileManager.default.temporaryDirectory.appendingPathComponent("Beam-"+UUID().uuidString+".apk")
        do {
            try FileManager.default.copyItem(at:original,to:temp)
            size=try Self.inspect(temp)
            url=temp
        } catch {try? FileManager.default.removeItem(at:temp);throw error}
    }
    deinit {try? FileManager.default.removeItem(at:url)}
    private static func inspect(_ url:URL)throws->Int {
        let file=try FileHandle(forReadingFrom:url)
        defer {try? file.close()}
        let length=try file.seekToEnd()
        guard length>=30,length<=UInt64(UInt32.max) else{throw APKError.invalid}
        let size=Int(length)
        func read(_ pos:Int,_ count:Int)throws->Data {
            guard pos>=0,count>=0,pos<=size-count else{throw APKError.invalid}
            try file.seek(toOffset:UInt64(pos))
            guard let data=try file.read(upToCount:count),data.count==count else{throw APKError.changed}
            return data
        }
        func short(_ data:Data,_ i:Int)->Int {Int(data[i]) | (Int(data[i+1])<<8)}
        guard try read(0,4)==Data([80,75,3,4]) else{throw APKError.invalid}
        let tailSize=min(65557,size),tail=try read(size-tailSize,tailSize)
        guard let end=tail.range(of:Data([80,75,5,6]),options:.backwards)?.lowerBound,
              end+22<=tailSize,end+22+short(tail,end+20)==tailSize else{throw APKError.invalid}
        let count=short(tail,end+10)
        var cursor=Int(ADBWire.word(tail,end+16))
        let limit=size-tailSize+end
        guard cursor+Int(ADBWire.word(tail,end+12))==limit else{throw APKError.invalid}
        var found=false
        for _ in 0..<count {
            let header=try read(cursor,46)
            guard ADBWire.word(header,0)==0x02014b50 else{throw APKError.invalid}
            let n=short(header,28)
            if n==19,try read(cursor+46,n)==Data("AndroidManifest.xml".utf8){found=true}
            cursor+=46+n+short(header,30)+short(header,32)
            guard cursor<=limit else{throw APKError.invalid}
        }
        guard found,cursor==limit else{throw APKError.invalid}
        return size
    }
    static func check(_ reply:String)throws {
        let lines=reply.split(whereSeparator:{$0.isNewline}).map{$0.trimmingCharacters(in:.whitespaces)}
        if lines.last=="Success" && !reply.contains("Failure"){return}
        let errors=[
            ("UPDATE_INCOMPATIBLE","Приложение уже установлено с другой подписью. Нужен APK от того же разработчика."),
            ("VERSION_DOWNGRADE","На устройстве установлена более новая версия."),
            ("INSUFFICIENT_STORAGE","На устройстве недостаточно места."),
            ("NO_MATCHING_ABIS","APK не подходит для процессора устройства."),
            ("OLDER_SDK","Для этого APK нужна более новая версия Android."),
            ("USER_RESTRICTED","Устройство запретило установку. Проверьте разрешение установки по ADB."),
            ("MISSING_SPLIT","Нужен полный APK, а не часть набора."),
            ("PARSE_FAILED","Android не смог проверить APK или его подпись."),
            ("Unknown option","Прошивка не поддерживает потоковую установку по ADB.")
        ]
        for (code,message) in errors where reply.contains(code){throw APKError.rejected(message)}
        let detail=lines.first{$0.contains("INSTALL_") || $0.contains("Failure") || $0.contains("Error")}
        throw APKError.rejected(String((detail ?? "Android не подтвердил установку. Проверьте экран устройства и список приложений.").prefix(220)))
    }
}

struct PlaybackClock:Hashable,Codable {
    let elapsed:Double?
    let duration:Double?
    let rate:Double
    let stamp:Date
    init?(elapsed:Double?,duration:Double?,rate:Double,stamp:Date=Date()){
        self.elapsed=elapsed.flatMap{$0.isFinite && $0>=0 ? $0:nil}
        self.duration=duration.flatMap{$0.isFinite && $0>0 ? $0:nil}
        guard self.elapsed != nil || self.duration != nil else{return nil}
        self.rate=rate.isFinite ? rate:0
        self.stamp=stamp
    }
    static func format(_ n:Double)->String {
        guard n.isFinite,n>=0,n<1e9 else{return "—"}
        let t=Int(n)
        return t>=3600 ? String(format:"%d:%02d:%02d",t/3600,t/60%60,t%60):String(format:"%d:%02d",t/60,t%60)
    }
    func position(at date:Date)->Double? {
        guard let elapsed else{return nil}
        let time=elapsed+max(0,date.timeIntervalSince(stamp))*rate
        return max(0,min(time,duration ?? time))
    }
    // iOS stops the app in the background, so a title outlives the last reply.
    // A known film stays until its end, everything else for half an hour.
    static func expiry(_ clock:PlaybackClock?,playing:Bool,from date:Date)->Date {
        guard playing,let clock,clock.rate==1,let duration=clock.duration,let elapsed=clock.position(at:date) else{
            return date.addingTimeInterval(1800)
        }
        return date.addingTimeInterval(min(28800,max(60,duration-elapsed)))
    }
    func seekTarget(forward:Bool,at date:Date)->Double? {
        guard let current=position(at:date) else{return nil}
        return min(duration ?? .greatestFiniteMagnitude,max(0,current+(forward ? 10:-10)))
    }
    func label(at date:Date)->String {
        var parts=[String]()
        if let time=position(at:date) {parts.append(Self.format(time))}
        if let duration {parts.append((elapsed==nil ? "Длительность ":"")+Self.format(duration))}
        return parts.joined(separator:" / ")
    }
}
struct AndroidPlayback:Equatable {
    let title:String
    let playing:Bool
    var clock:PlaybackClock?
    var smartTube=false
    var controls=0
    var buffering=false
    var youtube=false
    var package=""
    static func panelQuery(file:String,size:Int)->String {
        """
        umask 077
        f="\(file)"
        trap 'rm -f "$f"' EXIT
        \(ShellInput.save(size,to:"\"$f\"")) && chmod 400 "$f"
        if [ "$(wc -c < "$f")" -eq \(size) ] && dumpsys window | grep mCurrentFocus= | grep -q 'org[.]smarttube[.]stable/'; then
          CLASSPATH="$f" app_process /system/bin BeamCatalog panel 2>/dev/null
        fi
        """
    }
    private static func panelSeconds(_ text:Substring)->Double? {
        let parts=text.split(separator:":",omittingEmptySubsequences:false)
        guard (2...3).contains(parts.count),parts.allSatisfy({!$0.isEmpty && $0.count<=3 && $0.allSatisfy(\.isNumber)}),
              parts.dropFirst().allSatisfy({(Int($0) ?? 60)<60}) else{return nil}
        return parts.reduce(0){$0*60+(Double($1) ?? 0)}
    }
    mutating func reuseDuration(title previous:String?,clock old:PlaybackClock?) {
        guard smartTube || youtube,title==previous,title != "Плеер не передал название",
              let clock,clock.duration==nil,let duration=old?.duration,
              let elapsed=clock.elapsed,elapsed<=duration else{return}
        self.clock=PlaybackClock(elapsed:elapsed,duration:duration,rate:clock.rate,stamp:clock.stamp)
    }
    static func parse(_ reply:String)->AndroidPlayback? {
        guard var item=parseStick(reply) else{return nil}
        guard item.youtube,item.clock?.duration==nil,let clock=item.clock,let elapsed=clock.elapsed,
              let line=reply.split(whereSeparator:{$0.isNewline}).first(where:{$0.hasPrefix("BEAM_YT_PANEL ")}) else{return item}
        let parts=line.split(separator:" ")
        guard parts.count==3,let position=panelSeconds(parts[1]),let total=panelSeconds(parts[2]),
              total>0,position<=total,elapsed<=total,abs(position-elapsed)<=8 else{return item}
        item.clock=PlaybackClock(elapsed:elapsed,duration:total,rate:clock.rate,stamp:clock.stamp)
        return item
    }
    private static func parseStick(_ reply:String)->AndroidPlayback? {
        var rich:AndroidPlayback?
        for line in reply.split(whereSeparator:{$0.isNewline}) where line.hasPrefix("BEAM_MEDIA ") {
            let fields=line.split(separator:" ")
            guard (6...8).contains(fields.count),fields[1]=="2" || fields[1]=="3",
                  let data=Data(base64Encoded:String(fields[5])),let title=String(data:data,encoding:.utf8),!title.isEmpty else{continue}
            let running=fields[1]=="3"
            let clock=PlaybackClock(elapsed:Double(fields[2]).map{$0/1000},duration:Double(fields[3]).map{$0/1000},
                                    rate:running ? Double(fields[4]) ?? 1:0)
            let flags=fields.count>=7 && title.count<=160 ? Int(fields[6]) ?? 0:0
            let item=AndroidPlayback(title:String(title.prefix(160)),playing:running,clock:clock,controls:flags,youtube:fields.count==8 && fields[7]=="com.google.android.youtube.tv",
                                     package:fields.count==8 ? String(fields[7]):"")
            if running {return item}
            if rich==nil {rich=item}
        }
        var clock:PlaybackClock?
        var youtube=false,uptime:Double?,package=""
        var active=true,playing:Bool?,paused:AndroidPlayback?
        for line in reply.components(separatedBy:.newlines) {
            let field=line.trimmingCharacters(in:.whitespaces)
            if field.hasPrefix("Sessions Stack") {break}
            if field.hasPrefix("BEAM_UP ") {
                uptime=field.split(separator:" ").dropFirst().first.flatMap{Double($0)}
            } else if field.hasPrefix("package=") {
                package=String(field.dropFirst(8))
                youtube=package=="com.google.android.youtube.tv"
                active=true;playing=nil
            } else if field.hasPrefix("active=") {
                active = !field.hasPrefix("active=false")
                playing=nil
            } else if field.hasPrefix("state=") {
                playing=nil
                guard active,let start=field.range(of:"{state=") else{continue}
                let state=field[start.upperBound...].prefix(while:{$0 != "," && $0 != " "})
                if state=="3" || state.hasPrefix("PLAYING") {playing=true}
                if state=="2" || state.hasPrefix("PAUSED") {playing=false}
                func number(_ key:String)->Double? {
                    guard let pos=field.range(of:key) else{return nil}
                    return Double(field[pos.upperBound...].prefix(while:{"0123456789.-".contains($0)}))
                }
                let rate=playing==true ? number("speed=") ?? 1:0
                var elapsed=number("position=").map{$0/1000}
                if youtube,let initial=elapsed,initial>=0,let uptime,let stamp=number("updated="),stamp>0 {
                    elapsed=initial+max(0,uptime-stamp/1000)*rate
                }
                clock=PlaybackClock(elapsed:elapsed,duration:nil,rate:rate)
            } else if field.hasPrefix("metadata"),let running=playing {
                playing=nil
                guard let start=field.range(of:"description=") else{continue}
                let parts=field[start.upperBound...].components(separatedBy:", ")
                let names=parts.filter{!$0.isEmpty && $0 != "null"}
                let title=names.joined(separator:", ")
                guard !title.isEmpty else{continue}
                let item=AndroidPlayback(title:String(title.prefix(160)),playing:running,clock:clock,youtube:youtube,package:package)
                if running {return item}
                if paused==nil {paused=item}
            }
        }
        return rich ?? paused
    }

    // Xiaomi Android 6 repeats the same sessions in a different order below Sessions Stack.
    static func parseProjector(_ reply:String)->AndroidPlayback? {
        var panelPosition:Double?,panelDuration:Double?
        var uptime:Double?,focus:String?,package:String?
        var background:AndroidPlayback?
        var active=false
        var pending:(playing:Bool,clock:PlaybackClock?,buffering:Bool)?
        var focused:AndroidPlayback?
        func finish(_ title:String="") {
            guard let state=pending else{return}
            pending=nil
            // SmartTube appends volatile view counts and relative dates after the author.
            let name=package=="org.smarttube.stable" ? title.components(separatedBy:" • ")[0]:title
            var item=AndroidPlayback(title:name.isEmpty ? "Плеер не передал название":String(name.prefix(160)),
                                     playing:state.playing,clock:state.clock)
            item.buffering=state.buffering
            item.package=package ?? ""
            if focus != nil && package==focus {
                item.smartTube=package=="org.smarttube.stable"
                item.controls=item.smartTube && active ? 1:0
                if item.smartTube,let total=panelDuration,
                   let elapsed=state.clock?.elapsed,elapsed<=total,
                   panelPosition.map({$0<=total && abs($0-elapsed)<=8}) ?? true {
                    item.clock=PlaybackClock(elapsed:min(total,elapsed),duration:total,rate:state.clock?.rate ?? 0)
                }
                if focused==nil {focused=item}
            } else if state.playing && background==nil {background=item}
        }
        for line in reply.components(separatedBy:.newlines) {
            let field=line.trimmingCharacters(in:.whitespaces)
            if field.hasPrefix("Sessions Stack") {break}
            if field.hasPrefix("BEAM_PANEL ") {
                let parts=field.split(separator:" ")
                guard parts.count==3,let total=panelSeconds(parts[2]),total>0,
                      parts[1]=="-" || panelSeconds(parts[1]) != nil else{continue}
                panelPosition=panelSeconds(parts[1])
                panelDuration=total
            } else if field.hasPrefix("BEAM_UP ") {
                uptime=field.split(separator:" ").dropFirst().first.flatMap{Double($0)}
            } else if field.hasPrefix("mCurrentFocus="),let slash=field.firstIndex(of:"/") {
                focus=field[..<slash].split(separator:" ").last.map(String.init)
            } else if field.hasPrefix("package=") {
                finish()
                active=false
                package=String(field.dropFirst(8))
            } else if field.hasPrefix("active=") {
                // Inactive SmartTube sessions are valid, including on pause in the foreground.
                // They only lose the seek keys.
                active=field.hasPrefix("active=true")
            } else if field.hasPrefix("state=") {
                finish()
                guard let start=field.range(of:"{state=") else{continue}
                let state=field[start.upperBound...].prefix(while:{$0 != "," && $0 != " "})
                let running=state=="3" || state.hasPrefix("PLAYING")
                let buffering=state=="6" || state.hasPrefix("BUFFERING")
                guard running || state=="2" || state.hasPrefix("PAUSED") || buffering else{continue}
                func number(_ key:String)->Double? {
                    guard let pos=field.range(of:key) else{return nil}
                    return Double(field[pos.upperBound...].prefix(while:{"0123456789.-".contains($0)}))
                }
                let rate=running ? number("speed=") ?? 1:0
                let raw=number(", position="),updated=number("updated=")
                var elapsed=raw.map{$0/1000}
                if let position=elapsed,position>=0,let uptime,let updated,updated>0 {
                    elapsed=position+max(0,uptime-updated/1000)*rate
                }
                let clock=PlaybackClock(elapsed:elapsed,duration:nil,rate:rate)
                pending=(running,clock,buffering)
            } else if field.hasPrefix("metadata"),let start=field.range(of:"description=") {
                let parts=field[start.upperBound...].components(separatedBy:", ")
                finish(parts.filter{!$0.isEmpty && $0 != "null"}.joined(separator:", "))
            }
        }
        finish()
        return focused ?? background
    }
}

struct TVSearchRequest {
    let query:String
    let input:Data
    init?(_ text:String){
        let cleaned=text.split(whereSeparator:{$0.isWhitespace}).joined(separator:" ")
        guard !cleaned.isEmpty,cleaned.utf8.count<=512,!cleaned.utf8.contains(0),
              let encoded=cleaned.addingPercentEncoding(withAllowedCharacters:.alphanumerics) else{return nil}
        query=cleaned
        input=Data((cleaned+"\nhttps://www.google.com/search?q="+encoded+"\n").utf8)
    }
    // Android 6 Katniss does not resolve a package-only SEARCH intent.
    // Without clear-task every search adds a window, and Back returns to the previous one.
    var googleCommand:(service:String,input:Data) {
        let script="""
        am start -W --activity-clear-task -a android.intent.action.SEARCH -n com.google.android.katniss/.search.SearchActivity --es query "$q" --es user_query "$q" 2>&1 | grep -q 'Status: ok' || { echo BEAM_LAUNCH_ERROR; exit 1; }
        for i in 1 2 3; do
          sleep 1
          if dumpsys window | grep 'mCurrentFocus=' | grep -q 'com[.]google[.]android[.]katniss/.*Search'; then
            echo BEAM_GOOGLE_OPEN; exit 0
          fi
        done
        echo BEAM_NO_SEARCH
        """
        // Avoid stdin on legacy adbd for simple dictation. Never interpolate shell syntax.
        let safe=CharacterSet.alphanumerics.union(CharacterSet(charactersIn:" .,-?!"))
        if query.unicodeScalars.allSatisfy({safe.contains($0)}),script.utf8.count+query.utf8.count<990 {
            return ("q='"+query+"'\n"+script,Data())
        }
        return ("IFS= read -r q || exit 1\n"+script,Data((query+"\n").utf8))
    }
    var smartTubeURL:String {
        let safe=CharacterSet(charactersIn:"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        return "youtube://search?query="+(query.addingPercentEncoding(withAllowedCharacters:safe) ?? "")
    }
    // Older Android 6 adbd versions can block on stdin. The inline URI only
    // contains our fixed prefix, ASCII letters/digits and percent escapes.
    var smartTubeCommand:(service:String,input:Data) {
        let script="""
        pkg=org.smarttube.stable
        am start -a android.intent.action.VIEW -n "$pkg/com.liskovsoft.smartyoutubetv2.tv.ui.main.SplashActivity" -d "$url" 2>&1 | grep -Eq 'Error|Exception' && { echo BEAM_LAUNCH_ERROR; exit 1; }
        for i in 1 2 3 4; do
          sleep 1
          if dumpsys window | grep 'mCurrentFocus=' | grep -Eq 'org[.]smarttube[.]stable/.*Search.*Activity'; then
            echo BEAM_SMARTTUBE_OPEN; exit 0
          fi
        done
        echo BEAM_NO_SEARCH
        """
        let inline="url='"+smartTubeURL+"'\n"+script
        if inline.utf8.count<=1000 {return (inline,Data())}
        return ("IFS= read -r url || exit 1\n"+script,Data((smartTubeURL+"\n").utf8))
    }
    static let script="""
    IFS= read -r query || exit 1
    IFS= read -r url || exit 1
    focused() {
      sleep 1
      dumpsys window | grep 'mCurrentFocus=' | grep -Fq " $1/"
    }
    browser=$(cmd package resolve-activity --brief -a android.intent.action.VIEW -d https://example.invalid 2>/dev/null | tail -1 | cut -d/ -f1)
    case "$browser" in
      ""|android|com.google.android.googlequicksearchbox|*[!a-zA-Z0-9._]*) ;;
      *) if am start -W -a android.intent.action.VIEW -p "$browser" -d "$url" 2>&1 | grep -q '^Status: ok' && focused "$browser"; then
           echo BEAM_WEB_OK; exit 0
         fi ;;
    esac
    pkg=com.google.android.katniss
    pm path "$pkg" | grep -q ^package: || pkg=com.google.android.googlequicksearchbox
    pm path "$pkg" | grep -q ^package: || exit 1
    if am start -W -a android.intent.action.SEARCH -p "$pkg" --es query "$query" 2>&1 | grep -q '^Status: ok'; then
      focused "$pkg" && echo BEAM_SEARCH_OK
    fi
    """
}

enum RemoteTools {
    static func webLink(_ url:URL)->String? {
        guard let scheme=url.scheme?.lowercased(),["http","https"].contains(scheme),
              let host=url.host,!host.isEmpty,url.user==nil,url.password==nil,
              url.absoluteString.utf8.count<=4096 else{return nil}
        return url.absoluteString
    }
    static func package(_ id:String)->Bool {
        id.utf8.count<256 && id.range(of:"^[A-Za-z][A-Za-z0-9_]*(\\.[A-Za-z][A-Za-z0-9_]*)+$",options:.regularExpression) != nil
        && !id.contains(where:{$0.isNewline})
    }
    static func load(_ reply:String)->[String] {
        let lines=reply.components(separatedBy:.newlines)
        func numbers(_ line:String)->[Double] {line.split(whereSeparator:{$0.isWhitespace}).compactMap{Double($0)}}
        var result=[String]()
        let samples=lines.filter{$0.hasPrefix("cpu ")}.map(numbers)
        if let a=samples.first,let b=samples.last,a.count>=4,b.count>=4 {
            let total=b.prefix(8).reduce(0,+)-a.prefix(8).reduce(0,+)
            if total>0 {result.append(String(format:"Процессор  %.0f %%",max(0,min(100,100*(1-(b[3]-a[3])/total)))))}
        }
        func field(_ key:String)->Double? {lines.first{$0.hasPrefix(key)}.flatMap{numbers($0).first}}
        if let total=field("MemTotal:"),let free=field("MemAvailable:") ?? field("MemFree:") {
            result.append(String(format:"ОЗУ  %.0f из %.0f МБ занято",(total-free)/1024,total/1024))
        }
        if let seconds=field("UP "),seconds>=0,seconds<1e10 {
            result.append("После запуска  "+String(Int(seconds)/3600)+" ч "+String(Int(seconds)/60%60)+" мин")
        }
        if let t=field("TEMP "),t>0,t<150000 {
            result.append(String(format:"Термодатчик  %.1f °C",t>1000 ? t/1000:t))
        }
        if let disk=lines.first(where:{$0.contains("/data") && !$0.contains("Filesystem")}) {
            result.append("Хранилище · всего / занято / свободно\n"+disk.split(whereSeparator:{$0.isWhitespace}).dropFirst().prefix(3).joined(separator:"   "))
        }
        return result
    }

    // Only numeric constants and a fresh token are inserted. Never execute media metadata.
    static func sleepScript(minutes:Int,end:Int?,token:UUID)->String? {
        guard [15,30,60].contains(minutes) && end==nil || minutes==0 && (1...604800).contains(end ?? 0) else{return nil}
        return #"""
        trap '' HUP
        cd /data/local/tmp || exit 1
        key=\#(token.uuidString)
        current(){ read owner rest 2>/dev/null < beam-sleep.id && [ "$owner" = "$key" ]; }
        uptime(){ read up rest < /proc/uptime; now=${up%%.*}; }
        uptime
        deadline=$((now+\#(minutes*60)))
        total=\#(end ?? 0)
        if [ "$total" -gt 0 ]; then
          deadline=$((now+total+14400))
          near=0
          sample(){
            dumpsys media_session | while IFS= read -r line; do
              case "$line" in
                *"Sessions Stack"*) break;;
                *"package="*) pkg=${line#*package=}; state=;;
                *"state=PlaybackState"*) state=$line;;
                *"metadata:"*"description="*|*"metadata="*"description="*)
                  [ "$pkg" = org.smarttube.stable ] || continue
                  echo "$state"
                  title=${line#*description=}
                  title=${title%% • *}
                  title=${title%, null}
                  printf '%s\n' "${title%, null}"
                  break;;
              esac
            done
          }
        fi
        if [ "$total" -gt 0 ]; then
          original=$(sample | tail -n 1)
          [ -n "$BEAM_EXPECTED" ] || exit 1
          case "$original" in "$BEAM_EXPECTED"*) ;; *) exit 1;; esac
        fi
        echo "$key $$ $deadline $total" > "beam-sleep.$key" && mv -f "beam-sleep.$key" beam-sleep.id || exit 1
        while current; do
          uptime
          if [ "$total" -eq 0 ]; then
            [ "$now" -lt "$deadline" ] || break
          else
            [ "$now" -lt "$deadline" ] || exit
            dumpsys window | grep mCurrentFocus= | grep -q 'org[.]smarttube[.]stable/' || exit
            reply=$(sample)
            title=$(printf '%s\n' "$reply" | tail -n 1)
            state=$(printf '%s\n' "$reply" | head -n 1)
            if [ "$original" != "$title" ]; then
              [ "$near" = 1 ] && [ -n "$title" ] && break
              exit
            fi
            case "$state" in
              *"{state=3,"*"speed=1.0,"*)
                pos=${state#*, position=}; pos=${pos%%,*}
                stamp=${state#*updated=}; stamp=${stamp%%[!0-9]*}
                case "$pos$stamp" in *[!0-9]*) exit;; esac
                [ -n "$pos" ] && [ -n "$stamp" ] && [ "$stamp" -gt 0 ] || exit
                left=$((total-pos/1000-now+stamp/1000))
                if [ "$left" -le 0 ]; then
                  [ "$near" = 1 ] && break
                  exit
                fi
                near=0
                [ "$left" -gt 6 ] || near=1;;
              *"{state=2,"*|*"{state=6,"*) near=0;;
              *"{state=1,"*) [ "$near" = 1 ] && break; exit;;
              *) exit;;
            esac
          fi
          sleep 3 || exit
        done
        current && input keyevent 223
        """#
    }
}
