import Foundation
precondition(Kind.projector.automaticKeyboard && !Kind.console.automaticKeyboard)
precondition(Kind.stick.automaticKeyboard && Kind.apple.automaticKeyboard && Kind.ya.automaticKeyboard)
let suite = "BeamTests-"+UUID().uuidString
let storage = UserDefaults(suiteName:suite)!
defer {storage.removePersistentDomain(forName:suite)}
storage.set("192.168.10.11",forKey:"projector")
storage.set("192.168.10.12",forKey:"stick")
storage.set(true,forKey:"selectedStick")
storage.set(["com.example"],forKey:"recent.192.168.10.12")
var h=House.migrated(storage)
precondition(h.valid && h.selected.kind == .stick && h.selected.recent.first?.id=="com.example")
let stick=h.selected
let tv=h.rooms[1].devices[0]
precondition(tv.kind == .ya && tv.receiver==nil && tv.input==0)
h.select(tv.id)
h.edit(tv.id){$0.name="Спальня";$0.appOrder=["com.player"]}
precondition(h.selected.name=="Спальня" && h.rooms[0].active==stick)
h.select(stick.id)
precondition(h.selected.host=="192.168.10.12" && h.selected.appOrder==nil)
let encoded=try JSONEncoder().encode(h)
let restored=try JSONDecoder().decode(House.self,from:encoded)
precondition(restored.valid && restored.rooms==h.rooms)
h.edit(stick.id){$0.input=3}
precondition(!h.valid)
h.edit(stick.id){$0.input=1;$0.receiver=tv.id}
precondition(!h.valid)
precondition(CodeFormat.parse("0102 0304 0506 0708 090A 0B0C 0D0E 0F10")==Data((1...16).map { UInt8($0) }))
precondition(CodeFormat.parse("1234")==nil)
print("Миграция, комнаты, входы, настройки и формат кода проверены.")
var custom=restored.selected
custom.appOrder=["org.demo","com.example.tv"]
let catalog=[Tile("Example","com.example.tv"),Tile("Demo","org.demo")]
precondition(custom.orderedApps(catalog).map(\.name)==["Demo","Example","com.example"])
precondition(restored.selected.appOrder==nil)
let packageFrame:[UInt8]=[162,1,13,10,11,98,9]+Array("com.vk.tv".utf8)
precondition(RemotePackage.decode(packageFrame[...])=="com.vk.tv")
for index in packageFrame.indices {precondition(RemotePackage.decode(packageFrame.prefix(index))==nil)}
let longLabel=[UInt8](repeating:98,count:120)
let longFrame:[UInt8]=[162,1,136,1,10,133,1,18,120]+longLabel+[98,9]+Array("com.vk.tv".utf8)
precondition(RemotePackage.decode(longFrame[...])=="com.vk.tv")
precondition(!custom.usesADB)
custom.adbPort=5555
precondition(custom.usesADB)
let storedStick=try JSONDecoder().decode(Device.self,from:JSONEncoder().encode(custom))
precondition(storedStick.adbPort==5555 && storedStick.appOrder==custom.appOrder)
let payload=Data("host::\0".utf8)
let packet=ADBWire.packet("CNXN",0x01000000,4096,payload)
precondition(ADBWire.length(Data(packet.prefix(24)))==payload.count)
precondition(ADBWire.word(packet,8)==4096 && ADBWire.word(packet,16)==562)
precondition(ADBWire.length(Data(packet.prefix(23)))==nil)
var broken=Data(packet.prefix(24))
broken[22] ^= 1
precondition(ADBWire.length(broken)==nil)
let examples="org.demo/.TV\r\norg.demo/.Main\r\nnet.media/net.media.App$Start\nbad.app/.App; id\nxyz.test/.Open'\nno activities found"
precondition(ADBWire.components(examples)==["org.demo":"org.demo/.TV","net.media":"net.media/net.media.App$Start"])
print("ADB packet, component filtering and settings OK")
let hdmi3=MiLinkWire.packet(key:245,sequence:1,up:false)
precondition(hdmi3.count==68 && hdmi3.prefix(10).elementsEqual([4,0,65,1,0,0,0,1,0,58]))
precondition(hdmi3[20..<25].elementsEqual([3,0,0,0,245]))
let menu=MiLinkWire.packet(key:82,sequence:2,up:false,repeats:1)
precondition(menu[24]==82 && menu[34]==1 && menu[39]==0)
let release=MiLinkWire.packet(key:3,sequence:10,up:true,repeats:9)
precondition(release[19]==1 && release[34]==0 && release[39]==0)
let response=Data([4,0,5,2,0,0,0,1])
precondition(MiLinkWire.acknowledged(response,sequence:1))
precondition(!MiLinkWire.acknowledged(response,sequence:2))
precondition(!MiLinkWire.acknowledged(Data(response.prefix(7)),sequence:1))
let testIcon=Data([137,80,78,71,13,10,26,10,0,0,0,13,73,72,68,82,0,0,0,96,0,0,0,96,0])
let catalogReply="org.demo/.Activity\r\nBEAM\torg.demo/org.demo.Activity\t"+Data("Кино".utf8).base64EncodedString()+"\t"+testIcon.base64EncodedString()+"\norg.test/.Main\nBEAM\tbad.app/.App'\tAAAA\t\n"
let testCatalog=StickCatalog(catalogReply)
precondition(testCatalog.components.count==2 && testCatalog.names["org.demo"]=="Кино" && testCatalog.icons["org.demo"]==testIcon)
for (side,ok) in [(UInt8(192),true),(UInt8(128),false)] {
    var icon=testIcon;icon[19]=side;icon[23]=side
    let reply=StickCatalog("BEAM\torg.demo/.Main\tQXBw\t"+icon.base64EncodedString()+"\n")
    precondition((reply.icons["org.demo"]==icon)==ok)
}
print("MiLink packets, HDMI 3, long presses and ADB icon data OK")
let order=[Tile("First","one"),Tile("Second","two"),Tile("Third","three")]
var display=Device(.projector)
var old=try JSONSerialization.jsonObject(with:JSONEncoder().encode(display)) as! [String:Any]
old["favorites"]=[["name":"Third","id":"three"]]
old["hidden"]=["one"]
old["appOrder"]=["two","three","one"]
let upgraded=try JSONDecoder().decode(Device.self,from:JSONSerialization.data(withJSONObject:old))
precondition(upgraded.orderedApps(order).map(\.id)==["two","three","one"])
var visibility=upgraded
precondition(visibility.shown(visibility.orderedApps(order)).map(\.id)==["two","three"])
visibility.toggleVisibility("two")
let restoredVisibility=try JSONDecoder().decode(Device.self,from:JSONEncoder().encode(visibility))
precondition(restoredVisibility.isHidden("two") && restoredVisibility.isHidden("one"))
visibility.toggleVisibility("one")
precondition(visibility.shown(visibility.orderedApps(order)).map(\.id)==["three","one"])
var moving=upgraded
moving.applyOrder(["one","two","three"],to:moving.orderedApps(order))
precondition(moving.orderedApps(order).map(\.id)==["one","two","three"])
moving.applyOrder(["three","one"],to:moving.orderedApps(order))
precondition(moving.orderedApps(order).map(\.id)==["three","two","one"])
precondition(moving.shown(moving.orderedApps(order)).map(\.id)==["three","two"])
let savedOrder=try JSONDecoder().decode(Device.self,from:JSONEncoder().encode(moving))
precondition(savedOrder.orderedApps(order.reversed()).map(\.id)==["three","two","one"])
print("Ordering both directions, filtered rows, visibility and persistence OK")
var separated=savedOrder
let before=separated.orderedApps(order)
precondition(separated.hiddenApps(before).map(\.id)==["one"])
separated.applyOrder(["two","three"],to:before)
let after=separated.orderedApps(order)
precondition(separated.shown(after).map(\.id)==["two","three"])
precondition(separated.hiddenApps(after).map(\.id)==["one"])
separated.toggleVisibility("one")
precondition(separated.hiddenApps(after).isEmpty && separated.shown(after).map(\.id)==["two","three","one"])
print("Hidden section, visible-only moves and restoration OK")
let sources=[Kind.apple,.stick,.console].map{Device($0,input:1,receiver:display.id)}
let cinema=Room(name:"Cinema",devices:[display]+sources)
for source in sources+[display] {precondition(cinema.projector(for:source)?.id==display.id)}
precondition(cinema.projector(for:Device(.ya))==nil)
precondition(Room(name:"Other",devices:[Device(.projector)]).projector(for:sources[0])==nil)
precondition(!sources[1].isHidden("two"))
precondition(upgraded.shortTitle(returning:true)=="Назад")
precondition(Device(.console).shortTitle(returning:false)=="Switch")
display.adbPort=5555
precondition(display.projectorADB && !display.usesADB)
let banner=Data([255,216,255]+Array(repeating:0,count:32)+[255,217])
let bannerCatalog=StickCatalog("BEAM\torg.demo/.TV\tQXBw\t"+banner.base64EncodedString()+"\n")
precondition(bannerCatalog.icons["org.demo"]==banner)
print("Legacy favorites, manual order, labels and projector configuration OK")

let longMenu=MiLinkWire.packet(key:82,sequence:6,up:false,repeats:5)
precondition(longMenu[39]==128 && longMenu[34]==5)
precondition(ProjectorCommand.appSwitch.script(preferProjectivy:false).contains("keyevent 187 "))
// MiProjLAS2 rejects "input dpad keyevent --longpress", verified on the device.
precondition(!ProjectorCommand.quickMenu.script(preferProjectivy:false).contains("dpad"))
let slot=ADBSlot(settle:0),first=UUID(),second=UUID()
var preempted=false
precondition(slot.take("a",id:first) && slot.take("a",id:first) && !slot.take("a",id:second) && slot.take("b",id:second))
slot.release("a",id:second)
precondition(!slot.take("a",id:second))
slot.release("a",id:first)
precondition(slot.take("a",id:second,background:true,preempt:{preempted=true;slot.release("a",id:second)}))
precondition(!slot.take("a",id:first,background:true) && !preempted)
precondition(!slot.take("a",id:first) && preempted && slot.take("a",id:first))
let settling=ADBSlot(settle:0.05)
precondition(settling.take("a",id:first))
settling.release("a",id:first)
precondition(!settling.take("a",id:second))
usleep(80_000)
precondition(settling.take("a",id:second))
func probe(_ hdmi:String,_ setting:String)->String {
    shellReply("getprop(){ echo 23; }\nservice(){ :; }\npm(){ :; }\nsettings(){ echo \(setting); }\ndumpsys(){ [ $1 = hdmi_control ] && echo '\(hdmi)'; }\n"+ProjectorProbe.script,Data())
}
let cecOn=probe("mHdmiControlEnabled: true\nlogical_address: 0x00\nlogical_address: 0x04\nlogical_address: 0x0B\nlogical_address: 0x04","null")
precondition(cecOn.contains("cec=1\n") && cecOn.contains("cecdevices=2\n") && cecOn.contains("wake=null\n"))
precondition(probe("mHdmiControlEnabled: false","null").contains("cec=0\n") && probe("","1").contains("cec=1\n"))
print("Single ADB connection and HDMI service probe OK")
precondition(ProjectorCommand.recent.script(preferProjectivy:false).contains("--longpress 3 "))
precondition(ProjectorCommand.quickMenu.script(preferProjectivy:false).contains("--longpress 82 "))
precondition(ProjectorCommand.hdmi3.script(preferProjectivy:false).contains("result=$(am start -W -n com.xiaomi.mitv.tvplayer/.ExternalSourceActivity --ei input 25"))
precondition(ProjectorCommand.hdmi3.script(preferProjectivy:true).contains("result=$(am start -W -n com.spocky.projengmenu/"))
precondition(ProjectorCommand.accepted("BEAM_DONE\r\n"))
precondition(!ProjectorCommand.accepted("Error: not found\nBEAM_DONE"))
precondition(!ProjectorCommand.accepted("failed"))
print("HDMI source order and projector HOME and MENU holds OK")

precondition(SpokenQuery.clean("Найди Кино") == "Кино")
precondition(SpokenQuery.clean(" пауза ") == "пауза")
precondition(SpokenQuery.clean("Переключи на Apple TV") == "Переключи на Apple TV")
precondition(SpokenQuery.clean("Найди ") == "Найди")
precondition(ProjectorCommand.playback.script(preferProjectivy:false).contains("keyevent 85"))
var keyboard=StickIME()
keyboard.receive([0xa2,1,8,10,2,8,7,18,2,8,9][...])
precondition(keyboard.showCount==1)
keyboard.receive([0xb2,1,4,18,2,8,9][...])
precondition(keyboard.showCount==1)
keyboard.receive([0xb2,1,4,18,2,8,11][...])
precondition(keyboard.showCount==2)
let imePayload=keyboard.frame("Я")
precondition(Array(imePayload)==[21,170,1,18,8,7,16,11,26,12,8,1,18,8,8,1,16,1,26,2,208,175])
let unicode=String(repeating:"я",count:120)
precondition(keyboard.frame(unicode).suffix(240)==Data(unicode.utf8))
print("Spoken queries, projector media toggle and UTF-8 Android TV keyboard frames OK")
keyboard.receive([0xb2,1,0][...])
precondition(keyboard.showCount==2)
keyboard.receive([0xf2,1,2,8,31][...])
precondition(keyboard.voiceStart==31 && keyboard.voiceEnd==nil)
keyboard.receive([0x82,2,2,8,31][...])
precondition(keyboard.voiceEnd==31 && keyboard.voiceStart==nil)
precondition(Array(StickIME.voicePacket(31))==[5,242,1,2,8,31])
precondition(Array(StickIME.voicePacket(31,end:true))==[5,130,2,2,8,31])
let sample=StickIME.voicePacket(31,audio:Data(repeating:1,count:8192))
precondition(sample.count==8203 && sample.suffix(8192)==Data(repeating:1,count:8192))
precondition(ProjectorMic.script.utf8.count<1018)
let micMocks="grep(){ [ \"$1\" = -q ] && [ \"$2\" = package: ]; }\npm(){ :; }\nsetsid(){ echo STARTED; }\n"
precondition(!shellReply(micMocks+ProjectorMic.script,Data()).contains("STARTED"))
// The stick expects big-endian samples.
precondition(Array(StickIME.voicePacket(1,audio:Data([1,2,3,4])).suffix(4))==[2,1,4,3])
let direct=ProjectorInput("Hello TV 123")!
precondition(direct.ascii && direct.bytes==Data("Hello TV 123".utf8))
precondition(!direct.pasteScript(size:10).contains("Hello") && direct.pasteScript(size:10).contains("BEAM_ASCII=1"))
let cyrillic=ProjectorInput("Привет, мир!")!
precondition(!cyrillic.ascii && !cyrillic.pasteScript(size:10).contains("Привет"))
precondition(ProjectorInput("")==nil && ProjectorInput("a\0b")==nil && ProjectorInput(String(repeating:"я",count:257))==nil)
precondition(ProjectorInput("100%s")?.ascii==false)
print("Projector text paths, IME focus and Android TV voice packets OK")

func testAPK()throws {
    // Minimal ZIP directory fixture. Signature and manifest semantics are Android's job.
    let url=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".apk")
    defer {try? FileManager.default.removeItem(at:url)}
    let name=Data("AndroidManifest.xml".utf8)
    let local=ADBWire.le(0x04034b50)+Data(count:22)+ADBWire.le(UInt32(name.count))+name
    let central=ADBWire.le(0x02014b50)+Data(count:24)+ADBWire.le(UInt32(name.count))+Data(count:14)+name
    var archive=local+central+ADBWire.le(0x06054b50)
    archive+=Data([0,0,0,0,1,0,1,0])
    archive+=ADBWire.le(UInt32(central.count))
    archive+=ADBWire.le(UInt32(local.count))
    archive+=Data([0,0])
    try archive.write(to:url)
    let file=try APKFile(copying:url)
    precondition(file.size==archive.count && file.url != url)
    try Data("invalid".utf8).write(to:url)
    precondition((try? APKFile(copying:url))==nil)
    precondition((try? Data(contentsOf:file.url))==archive)
    try APKFile.check("Performing Streamed Install\r\nSuccess\r\n")
    for failure in ["","Failure [INSTALL_FAILED_VERSION_DOWNGRADE]","Success\nFailure","Not Success"] {
        do {try APKFile.check(failure);preconditionFailure()} catch APKError.rejected { }
    }
}
try testAPK()
print("APK inspection, immutable file copy and Android install replies OK")
let search=TVSearchRequest("  Привет\nмир & 42  ")!
precondition(search.query=="Привет мир & 42")
let searchFields=String(decoding:search.input,as:UTF8.self).split(separator:"\n")
precondition(searchFields.count==2 && searchFields[1].hasPrefix("https://www.google.com/search?q="))
precondition(String(searchFields[1]).removingPercentEncoding=="https://www.google.com/search?q=Привет мир & 42")
precondition(TVSearchRequest(" \n ")==nil && TVSearchRequest("a\0b")==nil)
precondition(!TVSearchRequest.script.contains(search.query))
keyboard.receive([0xf2,1,0][...])
precondition(keyboard.voiceStart==0)
print("Voice search queries, encoding and zero session ID OK")

precondition(cyrillic.pasteScript(size:7248).contains("BEAM_FIELD_OK"))
precondition(!TVSearchRequest.script.contains("GLOBAL_SEARCH") && TVSearchRequest.script.contains("mCurrentFocus"))
precondition(TVSearchRequest.script.utf8.count<1018 && direct.pasteScript(size:7248).utf8.count<1018)

// Exercise the actual Android shell snippets with local substitutes for TV commands.
func shellReply(_ script:String,_ input:Data)->String {
    let process=Process(),stdin=Pipe(),stdout=Pipe()
    process.executableURL=URL(fileURLWithPath:"/bin/sh")
    process.arguments=["-c",script]
    process.standardInput=stdin;process.standardOutput=stdout
    try! process.run()
    stdin.fileHandleForWriting.write(input)
    stdin.fileHandleForWriting.closeFile()
    let reply=stdout.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return String(decoding:reply,as:UTF8.self)
}
func searchReply(_ browser:String,_ focus:String)->String {
    let mocks="""
    sleep(){ :; }
    cmd(){ echo "\(browser)/.Browser"; }
    pm(){ echo package:google; }
    input(){ echo "key $2"; }
    am(){ echo "Status: ok"; }
    dumpsys(){ echo "mCurrentFocus=Window{abc u0 \(focus)/.Search}"; }

    """
    return shellReply(mocks+TVSearchRequest.script,search.input)
}
precondition(searchReply("org.browser","org.browser")=="BEAM_WEB_OK\n")
precondition(searchReply("android","com.google.android.katniss")=="BEAM_SEARCH_OK\n")
precondition(searchReply("android","com.google.android.youtube.tv")=="")
let shellMocks="""
app_process(){ [ "$BEAM_INPUT" = 'Привет, мир!' ] && echo BEAM_FIELD_OK; }
input(){ echo "$2"; }

"""
func projection(_ value:ProjectorInput)->String {
    let script=value.pasteScript(size:3).replacingOccurrences(of:"/data/local/tmp/",with:NSTemporaryDirectory()+"/")
    return shellReply(shellMocks+script,Data([0,1,2])+value.bytes)
}
precondition(projection(cyrillic)=="BEAM_FIELD_OK\nBEAM_DONE\n")
precondition(projection(direct)=="Hello%sTV%s123\nBEAM_DONE\n")
print("Projector field, key fallback, browser, Google focus and background YouTube checks OK")

precondition(ProjectorInput("Beam123")?.directScript=="input text 'Beam123' && echo BEAM_DONE")
precondition(direct.directScript=="input text 'Hello%sTV%s123' && echo BEAM_DONE")
for query in ["'","A;B","$(id)","x\ny","100%s","Привет","a&b","x|y","x\0y"] {
    precondition(ProjectorInput(query)?.directScript==nil)
}
precondition(!TVSearchRequest.script.contains("input keyevent"))
precondition(!search.smartTubeCommand.service.contains("katniss"))
precondition(ProjectorCommand.home.script(preferProjectivy:false)==InputKey.fast+"input keyevent 3 && echo BEAM_DONE")
// The key goes straight to the input service on SDK 23. Elsewhere, and when the service refuses, "input" runs.
func keys(_ command:ProjectorCommand,sdk:Int=23,reply:String="00000000 00000001")->String {
    shellReply("""
    exec 3>&1 2>/dev/null
    input(){ echo "STOCK $*"; }
    command(){ shift; echo "STOCK $*"; }
    getprop(){ echo \(sdk); }
    service(){ echo "${13} ${15} ${17} ${23}" >&3; echo "Result: Parcel(\(reply)   '........')"; }

    """+command.script(preferProjectivy:false),Data())
}
precondition(keys(.home)=="0 3 0 0\n1 3 0 0\nBEAM_DONE\n" && keys(.recent)=="0 3 0 0\n0 3 1 128\n1 3 0 0\nBEAM_DONE\n")
precondition(keys(.home,sdk:34)=="STOCK keyevent 3\nBEAM_DONE\n")
precondition(keys(.quickMenu,reply:"00000000 00000000").hasSuffix("1 82 0 0\nSTOCK keyevent --longpress 82\nBEAM_DONE\n"))
func hdmiQuick(sdk:Int=23,result:Int=2,opens:Bool=true)->String {
    shellReply("""
    F=$(mktemp -u); trap 'rm -f "$F"' EXIT
    sleep(){ :; }
    getprop(){ echo \(sdk); }
    service(){ [ "${38} ${42}" = "input 25" ] && \(opens ? "touch \"$F\"":":"); echo "Result: Parcel(00000000 0000000\(result)   '........')"; }
    dumpsys(){ [ -f "$F" ] && echo 'mCurrentFocus=Window{u0 com.xiaomi.mitv.tvplayer/com.xiaomi.mitv.tvplayer.ExternalSourceActivity}'; }

    """+ProjectorCommand.quickHDMI3,Data())
}
precondition(ProjectorCommand.quickHDMI3.utf8.count<1018)
precondition(hdmiQuick(opens:false)=="" && hdmiQuick(sdk:34)=="" && hdmiQuick(result:8)=="")
precondition(hdmiQuick()=="BEAM_DONE\n")
let blob=Data((0..<150_001).map{UInt8($0 % 251)})
for head in ["","head(){ echo 'head: not integer: c' >&2; return 1; }\n"] {
    let save=head+"f=$(mktemp); trap 'rm -f \"$f\"' EXIT; "+ShellInput.save(blob.count,to:"\"$f\"")+" && cksum < \"$f\"; printf x"
    let sum=shellReply("cksum",blob)
    precondition(shellReply(save,blob)==sum+"x" && shellReply(save,blob.dropLast(7)) != sum+"x")
}
print("Direct projector keys, quick HDMI 3 and uploads without head OK")
let smartURL=search.smartTubeURL
precondition(smartURL.removingPercentEncoding=="youtube://search?query=Привет мир & 42")
let smartMocks="""
sleep(){ :; }
am(){ echo "Status: ok"; }
dumpsys(){ echo "mCurrentFocus=Window{abc u0 org.smarttube.stable/.SearchTagsActivity}"; }

"""
precondition(shellReply(smartMocks+search.smartTubeCommand.service,search.smartTubeCommand.input)=="BEAM_SMARTTUBE_OPEN\n")
let clipboardMock="app_process(){ echo BEAM_CLIP_READY; }\n"
let clipboardScript=cyrillic.pasteScript(size:3).replacingOccurrences(of:"/data/local/tmp/",with:NSTemporaryDirectory()+"/")
precondition(shellReply(clipboardMock+clipboardScript,Data([0,1,2])+cyrillic.bytes)=="BEAM_CLIP_READY\n")
print("SDK 23 direct input, clipboard-only outcome and SmartTube search routing OK")

var stream=RemoteFrames()
let imeUpdate=Data([7,0xb2,1,4,18,2,8,11])
let startFrame=Data([5,194,2,2,8,1])
let pingFrame=Data([4,66,2,8,7])
var handshake=SecondConfigurationResponse()
precondition(stream.append(imeUpdate.prefix(4)).isEmpty)
let packets=stream.append(imeUpdate.suffix(4)+pingFrame+startFrame.prefix(2))
precondition(packets==[imeUpdate,pingFrame])
for part in packets {precondition(!handshake.parse(part))}
precondition(stream.append(startFrame.suffix(4))==[startFrame])
precondition(handshake.parse(startFrame))
precondition(handshake.parse(Data([3,194,2,0])))
let largePacket=Data([128,1])+Data(repeating:1,count:128)
precondition(stream.append(largePacket+startFrame)==[largePacket,startFrame])
var gate=StickKeyboardGate()
let stamp=Date()
precondition(!gate.consume(at:stamp))
gate.command("enter",at:stamp)
precondition(gate.consume(at:stamp) && !gate.consume(at:stamp))
gate.command("enter",at:stamp)
gate.command("back",at:stamp)
precondition(!gate.consume(at:stamp))
gate.command("enter",at:stamp)
precondition(!gate.consume(at:stamp.addingTimeInterval(3)))
print("Coalesced IME, split RemoteStart, standby and keyboard dismissal checks OK")

let mediaScript=ProjectorCommand.mediaSession.script(preferProjectivy:false)
func mediaTest(_ focus:String,_ sessions:String)->String {
    let mock="""
    sleep(){ :; }
    media(){ return 0; }
    dumpsys(){
      if [ "$1" = window ]; then echo "mCurrentFocus=Window{u0 \(focus)/.Main}"
      else printf '%s\\n' '\(sessions)'; fi
    }
    input(){ echo "key $2"; }

    """
    return shellReply(mock+mediaScript,Data())
}
precondition(mediaScript.utf8.count<1018 && !mediaScript.contains("sed ") && !mediaScript.contains("grep -m"))
precondition(!direct.pasteScript(size:7248).contains("sed "))
precondition(projection(ProjectorInput(" a  b ")!)=="%sa%s%sb%s\nBEAM_DONE\n")
let hdmiScript=ProjectorCommand.hdmi3.script(preferProjectivy:false)
let hdmiMocks="""
sleep(){ :; }
am(){ echo 'Status: ok'; }
input(){ echo "key $2"; }
dumpsys(){ echo 'mCurrentFocus=Window{u0 org.smarttube.stable/.BrowseActivity}'; }

"""
precondition(!ProjectorCommand.accepted(shellReply(hdmiMocks+hdmiScript,Data())))
let externalMocks=hdmiMocks.replacingOccurrences(of:"org.smarttube.stable/.BrowseActivity",with:"com.xiaomi.mitv.tvplayer/.ExternalSourceActivity")
precondition(shellReply(externalMocks+hdmiScript,Data())=="BEAM_DONE\n")
precondition(hdmiScript.utf8.count<1018 && ProjectorCommand.hdmi3.script(preferProjectivy:true).utf8.count<1018)
func hdmiSwitch(port:Int)->String {
    shellReply("""
    sleep(){ :; }
    am(){ echo AM >&2; echo 'Status: ok'; }
    dumpsys(){ echo 'mCurrentFocus=Window{u0 com.xiaomi.mitv.tvplayer/.ExternalSourceActivity}'; echo 'mActivePortId: \(port)'; }

    """+hdmiScript.replacingOccurrences(of:"result=$(",with:"echo SWITCH; result=$("),Data())
}
precondition(hdmiSwitch(port:3)=="BEAM_DONE\n" && hdmiSwitch(port:1)=="SWITCH\nBEAM_DONE\n")
print("Projector pause/resume and HDMI focus checks OK")

let ordinary=TVSearchRequest("Beam123")!.smartTubeCommand
precondition(ordinary.input.isEmpty && ordinary.service.contains("youtube://search?query=Beam123"))
let longSearch=TVSearchRequest(String(repeating:"я",count:250))!.smartTubeCommand
precondition(!longSearch.input.isEmpty && longSearch.service.utf8.count<1018)
precondition(shellReply(smartMocks+longSearch.service,longSearch.input)=="BEAM_SMARTTUBE_OPEN\n")
let suspicious=TVSearchRequest("a' & $(id)")!
precondition(!suspicious.smartTubeCommand.service.contains(suspicious.query))
let googleMocks=smartMocks.replacingOccurrences(of:"org.smarttube.stable/.SearchTagsActivity",with:"com.google.android.katniss/.search.SearchActivity")
let google=TVSearchRequest("Привет мир")!.googleCommand
precondition(google.input.isEmpty && google.service.utf8.count<1018)
precondition(google.service.contains("--activity-clear-task") && !google.service.contains("smarttube") && google.service.contains("--es query \"$q\""))
precondition(shellReply(googleMocks+google.service,google.input)=="BEAM_GOOGLE_OPEN\n")
precondition(shellReply(smartMocks+google.service,google.input)=="BEAM_NO_SEARCH\n")
precondition(shellReply(googleMocks.replacingOccurrences(of:"Status: ok",with:"Error")+google.service,google.input)=="BEAM_LAUNCH_ERROR\n")
let literal=suspicious.googleCommand
precondition(!literal.service.contains(suspicious.query) && literal.input==Data((suspicious.query+"\n").utf8))
precondition(shellReply(googleMocks+literal.service,literal.input)=="BEAM_GOOGLE_OPEN\n")
print("Projector Google Search launch, focus and literal query OK")
let browse=smartMocks.replacingOccurrences(of:"SearchTagsActivity",with:"BrowseActivity")
precondition(shellReply(browse+ordinary.service,ordinary.input)=="BEAM_NO_SEARCH\n")
let pauseMock="input(){ [ \"$1\" = dpad ] && [ \"$3\" = 85 ]; }\n"
precondition(shellReply(pauseMock+ProjectorCommand.playback.script(preferProjectivy:false),Data())=="BEAM_DPAD\nBEAM_DONE\n")
display.textViaField=true;display.playbackRoute = .miLink
let savedRoute=try JSONDecoder().decode(Device.self,from:JSONEncoder().encode(display))
precondition(savedRoute.playbackRoute == .miLink && savedRoute.textViaField==true)
print("SmartTube search, DPAD media key and projector options OK")

let pausedSession="""
    active=true
    state=PlaybackState {state=2, position=120}
    metadata: size=3, description=Podcast, null, null
"""
let runningSession="""
    active=true
    state=PlaybackState {state=PLAYING(3), position=0}
    metadata: size=2, description=Море, Луна, null
"""
let parsedPause=AndroidPlayback.parse(pausedSession)
precondition(parsedPause?.title=="Podcast" && parsedPause?.playing==false && parsedPause?.clock?.elapsed==0.12)
let parsedPlay=AndroidPlayback.parse(pausedSession+"\n"+runningSession)
precondition(parsedPlay?.title=="Море, Луна" && parsedPlay?.playing==true)
let inactivePlay=runningSession.replacingOccurrences(of:"active=true",with:"active=false")
precondition(AndroidPlayback.parseProjector(inactivePlay)?.playing==true)
precondition(AndroidPlayback.parse(pausedSession.replacingOccurrences(of:"Podcast",with:"null"))==nil)
precondition(AndroidPlayback.parse("Permission Denial")==nil)
var recentMedia=Snapshot.empty
recentMedia.media="Episode"
recentMedia.playing=true
recentMedia.mediaUpdated=Date(timeIntervalSince1970:1000)
recentMedia.updated=Date(timeIntervalSince1970:2799)
precondition(recentMedia.fresh(at:recentMedia.updated!).media=="Episode")
let stale=recentMedia.fresh(at:Date(timeIntervalSince1970:2800))
precondition(stale.media==nil && stale.playing==nil && stale.device==recentMedia.device)
print("Android playback selection and widget title expiry OK")
for host in ["127.0.0.1","172.32.0.1","192.168.1.1:80","10.0.0.1/","10.0.0.1@host","10.0.0.01","10.0.0.256","10.1",""] {
    precondition(Snapshot.localHost(host)==nil)
}
var automaticWidget=Snapshot.empty
automaticWidget.projectorHost=Snapshot.localHost(" 192.168.1.23 ")
automaticWidget.projectorPort=5555
automaticWidget.target=UUID()
precondition(automaticWidget.url().host=="room")
print("Automatic widget address validation and room link OK")
let richTitle=Data("Серия 3".utf8).base64EncodedString()
let rich=AndroidPlayback.parse("BEAM_MEDIA 3 62000 3640000 1.0 "+richTitle+"\n"+runningSession)!
precondition(rich.title=="Серия 3" && rich.clock?.duration==3640)
let start=Date(timeIntervalSince1970:0)
let clock=PlaybackClock(elapsed:62,duration:3640,rate:1,stamp:start)!
precondition(clock.label(at:start.addingTimeInterval(10))=="1:12 / 1:00:40")
precondition(clock.label(at:start.addingTimeInterval(4000))=="1:00:40 / 1:00:40")
precondition(PlaybackClock(elapsed:62,duration:.nan,rate:0,stamp:start)?.label(at:Date())=="1:02")
precondition(PlaybackClock(elapsed:-1,duration:.infinity,rate:1)==nil)
precondition(Snapshot.selection([automaticWidget],id:automaticWidget.id.uuidString,pinned:false)?.target==automaticWidget.target)
precondition(Snapshot.selection([automaticWidget],id:"missing",pinned:true)==nil)
print("Automatic room selection, Android metadata, playback progress and paused/live streams OK")

// Anonymized Android 6 session formats. Inactive SmartTube can be in front.
let tubeSession="""
  package=org.smarttube.stable
  active=false
  state=PlaybackState {state=3, position=82, buffered position=3800, speed=1.0, updated=1533323}
  metadata:size=8, description=Название ролика, Автор • 61 тыс. просмотров • 14 часов назад, null
"""
let tubePaused="""
  package=org.smarttube.stable
  active=false
  state=PlaybackState {state=2, position=159578, buffered position=195699, speed=0.0, updated=1692819}
  metadata:size=8, description=Название ролика, Автор, null
"""
let seekable=AndroidPlayback.parseProjector("BEAM_UP 1692.819 1.0\nmCurrentFocus=Window{1 u0 org.smarttube.stable/.Main}\n"+tubePaused.replacingOccurrences(of:"active=false",with:"active=true"))
precondition(seekable?.controls==1 && seekable?.playing==false)
precondition(AndroidPlayback.parseProjector("BEAM_UP 1692.819 1.0\nmCurrentFocus=Window{1 u0 org.smarttube.stable/.Main}\n"+tubePaused)?.controls==0)
// On Android 6 the key goes straight to the session, "input" is only the fallback.
func projectorMock(_ sessions:Int,_ works:Bool)->String {"""
    F=$(mktemp); echo 3 > "$F"; trap 'rm -f "$F"' EXIT
    getprop(){ echo 23; }
    sleep(){ :; }
    service(){ echo "KEY ${15}" >&2; \(works ? "[ ${15} = 127 ] && echo 2 > \"$F\"":":"); }
    dumpsys(){ for i in 1 \(sessions==2 ? "2":""); do echo "package=org.smarttube.stable"; echo "active=true"; echo "state=PlaybackState {state=$(cat "$F"), position=1}"; done; }
    input(){ echo INPUT; }
    command(){ echo INPUT; }

    """}
let quickPause=ProjectorCommand.playback.script(preferProjectivy:false)
precondition(quickPause.utf8.count<1018)
precondition(shellReply(projectorMock(2,true)+quickPause,Data())=="BEAM_DONE\n")
precondition(shellReply(projectorMock(2,false)+quickPause,Data()).contains("INPUT"))
let busy=projectorMock(2,false).replacingOccurrences(of:"echo 3 >",with:"echo 6 >").replacingOccurrences(of:">&2",with:"")
precondition(shellReply(busy+quickPause,Data())=="BEAM_DONE\n" && quickPause.contains("6) k 127"))
precondition(ProjectorCommand.playback.script(preferProjectivy:false,playing:true).contains("6) k 126"))
precondition(shellReply(projectorMock(1,true)+quickPause,Data()).contains("INPUT"))
precondition(SessionKey.Shift(10).map{[$0.forward,$0.back]}==[1,1] && SessionKey.Shift(-10).map{[$0.forward,$0.back]}==[0,2])
precondition(SessionKey.Shift(600).map{[$0.forward,$0.back]}==[40,0] && SessionKey.Shift(1)==nil && SessionKey.Shift(.nan)==nil)
for seconds in stride(from:-3600.0,through:3600,by:5) where seconds != 0 {
    let shift=SessionKey.Shift(seconds)!
    precondition(shift.seconds==seconds && shift.forward>=0 && shift.back>=0)
}
let longShift=SessionKey.Shift(-36000)!
precondition(longShift.script.utf8.count<1018 && shellReply(projectorMock(2,true)+SessionKey.Shift(70)!.script,Data())=="BEAM_DONE\n")
precondition(!ProjectorCommand.accepted(shellReply("getprop(){ echo 34; }\n"+longShift.script,Data())))
print("Projector quick pause and SmartTube seek OK")
let vlcPlaying="""
  package=org.videolan.vlc
  active=true
  state=PlaybackState {state=3, position=1401, buffered position=0, speed=1.0, updated=1963956}
  metadata:size=10, description=Название фильма, null, null
"""
let vlcPaused="""
  package=org.videolan.vlc
  active=true
  state=PlaybackState {state=2, position=27000, speed=0.0, updated=1963956}
  metadata:size=10, description=Фильм, часть 2, null, null
"""
func projectorPlayback(_ focus:String,_ sessions:String)->AndroidPlayback? {
    AndroidPlayback.parseProjector("BEAM_UP 1692.819 400.0\nmCurrentFocus=Window{123 u0 "+focus+"/.Main}\n"+sessions+"\nBEAM_END")
}
let tube=projectorPlayback("org.smarttube.stable",tubeSession)!
precondition(tube.title.hasPrefix("Название ролика, Автор") && tube.playing && abs(tube.clock!.elapsed!-159.578)<0.001)
let jumped=tubeSession.replacingOccurrences(of:"position=82,",with:"position=60000,").replacingOccurrences(of:"updated=1533323",with:"updated=1692819")
precondition(projectorPlayback("org.smarttube.stable",jumped)?.clock?.elapsed==60)
let tubePause=projectorPlayback("org.smarttube.stable",tubePaused)!
precondition(!tubePause.playing && tubePause.clock?.elapsed==159.578 && tubePause.clock?.rate==0)
let both=tubePaused+"\n"+vlcPaused
let vlc=projectorPlayback("org.videolan.vlc",both+"\nSessions Stack\n"+tubeSession)!
precondition(vlc.title=="Фильм, часть 2" && !vlc.playing && vlc.clock?.elapsed==27)
precondition(projectorPlayback("launcher",both)==nil)
precondition(projectorPlayback("launcher",tubeSession)?.playing==true)
precondition(projectorPlayback("org.videolan.vlc",tubeSession+"\n"+vlcPaused)?.title==vlc.title)
precondition(projectorPlayback("org.smarttube.stable",tubeSession.replacingOccurrences(of:"state=3",with:"state=6"))?.clock?.rate==0)
precondition(projectorPlayback("org.smarttube.stable",tubeSession.components(separatedBy:"metadata")[0])?.clock != nil)
recentMedia.playbackClock=tube.clock
let savedMedia=try JSONDecoder().decode(Snapshot.self,from:JSONEncoder().encode(recentMedia))
precondition(savedMedia.playbackClock==tube.clock && savedMedia.fresh(at:Date(timeIntervalSince1970:2800)).playbackClock==nil)
print("Projector focus, fallback, playback position and widget clock expiry OK")

let oldTube=tubePaused.replacingOccurrences(of:"position=159578",with:"position=162073").replacingOccurrences(of:"updated=1692819",with:"updated=1928824")
let movie=oldTube+"\n"+vlcPlaying
let playingVLC=AndroidPlayback.parseProjector("BEAM_UP 1967.956 0.0\nmCurrentFocus=Window{123 u0 org.videolan.vlc/.Main}\n"+movie)!
precondition(playingVLC.title=="Название фильма" && playingVLC.playing && abs(playingVLC.clock!.elapsed!-5.401)<0.001)
let stopped=vlcPlaying.replacingOccurrences(of:"active=true",with:"active=false").replacingOccurrences(of:"state=3",with:"state=1")
let idle=oldTube+"\n"+stopped+"\nSessions Stack\n"+vlcPlaying
precondition(projectorPlayback("launcher",idle)==nil)
precondition(AndroidPlayback.parseProjector("mCurrentFocus=null\n"+movie)?.title==playingVLC.title)
precondition(AndroidPlayback.parseProjector("mCurrentFocus=null\n"+both)==nil)
precondition(projectorPlayback("org.smarttube.stable",tubeSession.components(separatedBy:"metadata")[0])?.title=="Плеер не передал название")
precondition(tube.clock?.duration==nil && playingVLC.clock?.duration==nil)
precondition(mediaTest("org.videolan.vlc",movie)=="key 127\nBEAM_DONE\n")
precondition(mediaTest("org.videolan.vlc",tubeSession+"\n"+vlcPaused)=="key 126\nBEAM_DONE\n")
precondition(mediaTest("org.smarttube.stable",tubePaused)=="key 126\nBEAM_DONE\n")
precondition(mediaTest("launcher",idle)=="BEAM_DONE\n")
precondition(mediaTest("launcher",movie)=="key 127\nBEAM_DONE\n")
automaticWidget.media=tube.title;automaticWidget.playing=true;automaticWidget.playbackClock=tube.clock
automaticWidget.mediaUpdated=start
automaticWidget.updated=start.addingTimeInterval(44)
let restoredWidget=try JSONDecoder().decode(Snapshot.self,from:JSONEncoder().encode(automaticWidget))
precondition(restoredWidget.projectorPort==5555 && restoredWidget.projectorHost==automaticWidget.projectorHost)
let expiredWidget=restoredWidget.fresh(at:start.addingTimeInterval(1800))
precondition(expiredWidget.media==nil && expiredWidget.playing==nil && expiredWidget.playbackClock==nil)
print("Projector session commands, stopped playback and automatic widget expiry OK")
precondition(clock.seekTarget(forward:false,at:start.addingTimeInterval(2))==54)
precondition(clock.seekTarget(forward:true,at:start.addingTimeInterval(2))==74)
precondition(clock.seekTarget(forward:true,at:start.addingTimeInterval(3576))==3640)
precondition(PlaybackClock(elapsed:3,duration:nil,rate:0)?.seekTarget(forward:false,at:Date())==0)
precondition(PlaybackClock(elapsed:nil,duration:20,rate:0)?.seekTarget(forward:true,at:Date())==nil)
print("Mini-player seek targets, pause and media boundaries OK")
let panelMock="""
dumpsys(){ echo 'mCurrentFocus=Window{123 u0 org.smarttube.stable/.Main}'; }
app_process(){ echo 'BEAM_PANEL 2:39 6:38'; }

"""
let panelFile=NSTemporaryDirectory()+UUID().uuidString
let panelTimes=shellReply(panelMock+AndroidPlayback.panelQuery(file:panelFile,size:3),Data([1,2,3]))
precondition(panelTimes.contains("BEAM_PANEL") && !FileManager.default.fileExists(atPath:panelFile))
precondition(projectorPlayback("org.smarttube.stable","BEAM_PANEL - 6:38\n"+tubePaused)?.clock?.duration==398)
precondition(projectorPlayback("org.smarttube.stable","BEAM_PANEL_UNAVAILABLE\n"+tubePaused)?.clock?.duration==nil)
precondition(projectorPlayback("org.videolan.vlc",panelTimes+"\n"+vlcPlaying)?.clock?.duration==nil)
let otherFocus=panelMock.replacingOccurrences(of:"org.smarttube.stable",with:"org.videolan.vlc")
precondition(shellReply(otherFocus+AndroidPlayback.panelQuery(file:panelFile,size:3),Data([1,2,3])).isEmpty)
precondition(!FileManager.default.fileExists(atPath:panelFile))
let timedTube=projectorPlayback("org.smarttube.stable",panelTimes+"\n"+tubePaused)!
precondition(timedTube.clock?.label(at:Date())=="2:39 / 6:38")
var resumedTube=tube
resumedTube.reuseDuration(title:timedTube.title,clock:timedTube.clock)
precondition(resumedTube.clock?.duration==398)
var otherTube=tube
otherTube.reuseDuration(title:"Другой ролик",clock:timedTube.clock)
precondition(otherTube.clock?.duration==nil)
precondition(projectorPlayback("org.smarttube.stable",panelTimes.replacingOccurrences(of:"2:39",with:"0:00")+"\n"+tubePaused)?.clock?.duration==nil)
precondition(projectorPlayback("org.smarttube.stable",panelTimes.replacingOccurrences(of:"6:38",with:"1:06:38")+"\n"+tubePaused)?.clock?.duration==3998)
print("SmartTube panel time filtering, matching and duration reuse OK")
let externalWindow="mCurrentFocus=Window{u0 com.xiaomi.mitv.tvplayer/.ExternalSourceActivity}\n"
precondition(ProjectorSource.input(externalWindow+"mActivePortId: 3")==3)
precondition(ProjectorSource.input(externalWindow+"mActiveRoutingPath: 0x2100")==2)
precondition(ProjectorSource.input(externalWindow+"mActiveSource: (0x04, 0x1000)")==1)
precondition(ProjectorSource.input(externalWindow+"mActivePortId: -1")==nil)
precondition(ProjectorSource.input("mCurrentFocus=null\nmActivePortId: 2")==nil)
precondition(ProjectorSource.input("mCurrentFocus=Window{u0 launcher/.Home}\nmActivePortId: 3")==0)
let connectedTV=Device(.apple,input:3,receiver:display.id)
let otherRoomStick=Device(.stick,input:1,receiver:UUID())
let activeRoom=Room(name:"Test",devices:[display,connectedTV,otherRoomStick])
precondition(activeRoom.remote(for:display,input:3).id==connectedTV.id)
precondition(activeRoom.remote(for:display,input:1).id==display.id)
precondition(activeRoom.remote(for:display,input:0).id==display.id)
print("HDMI focus, routing paths, room isolation and projector fallback OK")
var autoPlayer=PlayerAutostart()
func shouldStartPlayer(_ title:String,playing:Bool=true,enabled:Bool=true,foreground:Bool=true)->Bool {
    autoPlayer.shouldStart(device:display.id,title:title,playing:playing,enabled:enabled,foreground:foreground)
}
precondition(shouldStartPlayer("Episode"))
precondition(!shouldStartPlayer("Episode",playing:false))
precondition(!shouldStartPlayer("Episode",enabled:false))
precondition(!shouldStartPlayer("Episode",foreground:false))
autoPlayer.dismiss(device:display.id,title:"Episode")
precondition(!shouldStartPlayer("Episode") && shouldStartPlayer("Next"))
precondition(autoPlayer.shouldStart(device:connectedTV.id,title:"Episode",playing:true,enabled:true,foreground:true))
let sampleEntitlements=["Entitlements":["com.apple.security.application-groups":["group.test"]]]
let sampleProfile=try PropertyListSerialization.data(fromPropertyList:sampleEntitlements,format:.xml,options:0)
let wrappedProfile=Data([0,1,2])+sampleProfile+Data([255,0,1])
precondition(GroupPermission.allowed("group.test",profile:wrappedProfile)==true)
precondition(GroupPermission.allowed("group.other",profile:wrappedProfile)==false)
precondition(GroupPermission.allowed("group.test",profile:Data())==nil)
print("Live Activity autostart, dismissal and signed profile group checks OK")

let filmStart=Date(timeIntervalSince1970:5000)
let film=PlaybackClock(elapsed:600,duration:4200,rate:1,stamp:filmStart)
precondition(PlaybackClock.expiry(film,playing:true,from:filmStart.addingTimeInterval(600))==filmStart.addingTimeInterval(3600))
precondition(PlaybackClock.expiry(film,playing:false,from:filmStart)==filmStart.addingTimeInterval(1800))
precondition(PlaybackClock.expiry(PlaybackClock(elapsed:0,duration:90000,rate:1,stamp:filmStart),playing:true,from:filmStart)==filmStart.addingTimeInterval(28800))

// The widget must receive the remote without an App Group, and nobody else may read it.
let relayID="0F8C2C52-52A0-4D0A-9D2B-0B8E7C0F1A11"
let appFolder=URL(fileURLWithPath:"/private/var/containers/Bundle/Application/"+relayID+"/Beam.app")
let relayKey=WidgetRelay.key(appFolder)!
let extensionKey=WidgetRelay.key(appFolder.appendingPathComponent("PlugIns/BeamWidgets.appex"))!
precondition(relayKey==extensionKey && WidgetRelay.key(URL(fileURLWithPath:"/Applications/Beam.app"))==nil)
let strangerKey=WidgetRelay.key(URL(fileURLWithPath:"/var/containers/Bundle/Application/"+UUID().uuidString+"/Beam.app"))!
let relayed=WidgetState(rooms:[automaticWidget],room:automaticWidget.id.uuidString)
let sealed=WidgetRelay.seal(relayed,relayKey)!
precondition(WidgetRelay.open(sealed,extensionKey)?.rooms.first?.media==automaticWidget.media)
// Pictures travel with the state, but never make it too large for the reader.
var pictured=automaticWidget
pictured.kind = .projector;pictured.art=Data(repeating:7,count:9_000);pictured.icons=["app":Data(repeating:9,count:4_000)]
let small=WidgetRelay.open(WidgetRelay.seal(WidgetState(rooms:[pictured],room:""),relayKey)!,extensionKey)?.rooms.first
precondition(small?.art==pictured.art && small?.icons==pictured.icons && small?.kind == .projector)
pictured.art=Data(repeating:7,count:WidgetRelay.limit)
let heavy=WidgetRelay.seal(WidgetState(rooms:[pictured],room:""),relayKey)!
let trimmed=WidgetRelay.open(heavy,extensionKey)?.rooms.first
precondition(heavy.count<WidgetRelay.limit && trimmed?.art==nil && trimmed?.icons==nil && trimmed?.media==pictured.media)
// A cover stays with its own video and its own device only.
var playing=pictured
playing.media="A";playing.art=Data([1]);playing.colors=[1]
var next=playing
next.art=nil;next.colors=nil
var same=next;same.keepArt(playing)
var other=next;other.media="B";other.keepArt(playing)
var moved=next;moved.target=UUID();moved.keepArt(playing)
precondition(same.art==playing.art && same.colors==[1] && other.art==nil && moved.art==nil)
precondition(playing.fresh(at:.distantFuture).art==nil)
precondition(WidgetRelay.open(sealed,strangerKey)==nil && WidgetRelay.open(sealed.dropLast(),relayKey)==nil)
precondition(sealed.range(of:Data((automaticWidget.media ?? "?").utf8))==nil)
// The widget offers the projector only while another source is selected.
let home4=Device(.projector),stick4=Device(.stick,input:1,receiver:home4.id),game4=Device(.console,input:2,receiver:home4.id)
var room4=Room(name:"R",devices:[home4,stick4,game4],last:home4.id)
precondition(room4.widgetSources(game:false).map(\.id)==[stick4.id,game4.id])
precondition(room4.widgetSources(game:true).map(\.id)==[home4.id,stick4.id,game4.id])
room4.last=stick4.id
precondition(room4.widgetSources(game:false).map(\.id)==[home4.id,stick4.id,game4.id])
precondition(Room(name:"Y",devices:[Device(.ya)]).widgetSources(game:false).isEmpty)
// The icon menu starts with the projector, also while one of its inputs is selected.
precondition(room4.switchable.map(\.id)==[home4.id,stick4.id,game4.id])
precondition(Room(name:"Y",devices:[Device(.ya)]).switchable.isEmpty)
// Untouched, Beam asks less often. Any use brings the fast polls back.
let used=Date(timeIntervalSince1970:0)
precondition(PollPace.current(used:used,now:used.addingTimeInterval(29),resting:false) == .live)
precondition(PollPace.current(used:used,now:used.addingTimeInterval(31),resting:false) == .calm)
precondition(PollPace.current(used:used,now:used,resting:true) == .resting)
precondition(PollPace.live.playback(projector:false,playing:true)==1000 && PollPace.live.playback(projector:true,playing:true)==2000)
for pace in [PollPace.live,.calm,.resting] {precondition(pace.playback(projector:false,playing:false)<20_000 && pace.seconds(5)>=5)}
// Only a paired Apple TV on an input of the projector can switch it on.
var tv4=Device(.apple,input:3,receiver:home4.id)
room4.devices.append(tv4)
precondition(room4.waker(for:home4)==nil)
tv4.appleID="A";room4.devices[3]=tv4
precondition(room4.waker(for:home4)?.id==tv4.id)
// A projector that is off replaces any remote in the widget until it answers or has had time to start.
var asleep=playing
let pressed=Date(timeIntervalSince1970:1_000_000)
asleep.takeAnswer(false,at:pressed)
precondition(asleep.off==nil && asleep.shown(at:pressed).media==playing.media)
asleep.wakeHost="192.168.0.20";asleep.wakeName="P"
asleep.takeAnswer(false,at:pressed)
precondition(asleep.shown(at:pressed).media==nil && asleep.shown(at:pressed).device=="P" && asleep.shown(at:pressed).kind == .projector)
asleep.waking=pressed
asleep.takeAnswer(false,at:pressed.addingTimeInterval(50))
precondition(asleep.waking != nil && asleep.shown(at:pressed.addingTimeInterval(50)).status=="Включается…")
var awake4=asleep;awake4.takeAnswer(true,at:pressed.addingTimeInterval(60))
precondition(awake4.off==false && awake4.waking==nil && awake4.shown(at:pressed.addingTimeInterval(60)).media==playing.media)
asleep.takeAnswer(false,at:pressed.addingTimeInterval(101))
precondition(asleep.off==true && asleep.waking==nil)
// Saved apps keep their names and the owner's order and visibility.
var shelved=Device(.stick);shelved.appOrder=["a.two","a.one"];shelved.hidden=["a.three"];shelved.recent=[Tile("raw","a.one")]
let shelf4=WidgetShelf(tiles:[Tile("One","a.one"),Tile("Two","a.two"),Tile("Three","a.three")])
precondition(shelf4.shown(shelved).map(\.name)==["Two","One"] && WidgetShelf().shown(shelved).isEmpty)
// The widget changes the level at once and then trusts the newest report.
var loud=automaticWidget
loud.projectorHost="192.168.0.2";loud.volume="8";loud.volumeAt=Date(timeIntervalSince1970:100)
precondition(loud.volumeStep(true)=="9" && loud.volumeStep(false)=="7")
loud.takeVolume(VolumeMark(host:"192.168.0.2",volume:"9",stamp:Date(timeIntervalSince1970:99)))
loud.takeVolume(VolumeMark(host:"192.168.0.3",volume:"9",stamp:Date(timeIntervalSince1970:101)))
precondition(loud.volume=="8")
loud.takeVolume(VolumeMark(host:"192.168.0.2",volume:"15/15",stamp:Date(timeIntervalSince1970:101)))
precondition(loud.volumeStep(true)=="15/15" && loud.volumeStep(false)=="14/15" && loud.volumeLevel?.top==15)
precondition(loud.fresh(at:Date(timeIntervalSince1970:3000)).volume=="15/15" && loud.fresh(at:Date(timeIntervalSince1970:4000)).volume==nil)
loud.volume="0";precondition(loud.volumeStep(false)=="0")
loud.volume="";precondition(loud.volumeStep(true)==nil && loud.volumeLevel==nil)
// Side keys: presses count, putting the phone's level back does not.
var keys=VolumeSteps(0.5)
precondition(keys.change(0.5625)==true && keys.change(0.625)==true && keys.change(0.5)==nil)
precondition(keys.change(0.4375)==false && keys.change(0.5)==nil && keys.change(0.9)==nil)
precondition(VolumeSteps(0).rest>0 && VolumeSteps(1).rest<1)
var quiet=VolumeSteps(0)
precondition(quiet.change(0.0625)==nil && quiet.change(0)==false)
// The screen rests only when the phone lies still with its face down.
var face=FacePosture()
for _ in 0..<30 {face.add(0,0,-1)}
precondition(!face.down && !face.resting(near:true))
face.add(0,0,1)
precondition(!face.down)
for _ in 0..<2 {face.add(0,0,1)}
precondition(face.down && face.resting(near:true) && !face.resting(near:false))
for _ in 0..<17 {face.add(0,0,1)}
precondition(face.resting(near:false))
face.add(0,0.7,0.5)
precondition(!face.down && !face.resting(near:true))
// Held above the face: it points down, but the hand keeps moving.
var held=FacePosture()
for step in 0..<60 {held.add(step%2==0 ? 0.05:0,0,0.97)}
precondition(!held.down && !held.resting(near:false))
// The widget offers ten-second steps only while it shows a video that supports them.
var steps=automaticWidget
steps.media="Фильм";steps.skip=true
precondition(steps.skips && steps.fresh(at:.distantFuture).skips==false)
steps.skip=nil
precondition(!steps.skips)
let relayPorts:[UInt16]=[47731,47732]
let relay=RelayServer(relayKey,ports:relayPorts)
let relayCheck1=await WidgetRelay.fetch(extensionKey,ports:relayPorts)
precondition(relayCheck1==nil)
relay.publish(relayed)
var received:WidgetState?
for _ in 0..<20 {
    received=await WidgetRelay.fetch(extensionKey,ports:relayPorts)
    if received != nil {break}
    try await Task.sleep(nanoseconds:50_000_000)
}
precondition(received?.room==relayed.room && received?.rooms.first?.projectorHost==automaticWidget.projectorHost)
// A reload right after waking up must already find the new state.
for round in 1...5 {
    var next=relayed
    next.room="round \(round)"
    relay.publish(next);relay.restart()
    await withCheckedContinuation{done in relay.whenReady {done.resume()}}
    let fresh=await WidgetRelay.fetch(extensionKey,ports:relayPorts)
    precondition(fresh?.room==next.room)
}
// The app may sleep only after the widget has read the latest state.
final class Flag:@unchecked Sendable {var on=false}
let wasRead=Flag(),timedOut=Flag()
relay.publish(relayed);relay.whenRead(within:5) {wasRead.on=true}
try await Task.sleep(nanoseconds:200_000_000)
precondition(!wasRead.on)
let readCheck=await WidgetRelay.fetch(extensionKey,ports:relayPorts)
try await Task.sleep(nanoseconds:100_000_000)
precondition(readCheck != nil && wasRead.on)
relay.publish(relayed);relay.whenRead(within:0.1) {timedOut.on=true}
try await Task.sleep(nanoseconds:300_000_000)
precondition(timedOut.on)
let relayCheck2=await WidgetRelay.fetch(strangerKey,ports:relayPorts)
precondition(relayCheck2==nil)
relay.restart()
try await Task.sleep(nanoseconds:300_000_000)
let relayCheck3=await WidgetRelay.fetch(extensionKey,ports:relayPorts)
precondition(relayCheck3 != nil)
relay.stop()
print("Widget relay without an App Group, encryption and film expiry OK")

precondition(RemoteTools.webLink(URL(string:"https://example.org/watch?a=1&b=2")!) != nil)
for bad in ["file:///tmp/video","https://user:pass@example.org/","javascript:alert(1)","ftp://example.org/file"] {
    precondition(RemoteTools.webLink(URL(string:bad)!)==nil)
}
precondition(RemoteTools.package("org.smarttube.stable"))
for bad in ["--user","x.y; echo", "app.name\n","a.b c","com..example"] {precondition(!RemoteTools.package(bad))}
let report320=RemoteTools.load("cpu  1 0 0 10 0\nMemTotal: 2048 kB\nMemAvailable: 1024 kB\nUP 3720.5 0\nTEMP 42000\n/dev/test 8G 3G 5G 38% /data\ncpu  2 0 0 11 0")
precondition(report320.count==5 && report320[0].contains("50 %"))
precondition(AndroidPlayback.parse("BEAM_MEDIA 3 62000 3640000 1.0 "+richTitle+" 3")?.controls==3)
precondition(rich.controls==0)
let timerID=UUID()
precondition(RemoteTools.sleepScript(minutes:1,end:nil,token:timerID)==nil)
precondition(RemoteTools.sleepScript(minutes:0,end:-1,token:timerID)==nil)
func timerReply(_ minutes:Int,_ end:Int?,cancel:Bool=false,changed:Bool=false)->String {
    let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try! FileManager.default.createDirectory(at:dir,withIntermediateDirectories:false)
    defer {try? FileManager.default.removeItem(at:dir)}
    let script=RemoteTools.sleepScript(minutes:minutes,end:end,token:timerID)!
        .replacingOccurrences(of:"/data/local/tmp",with:dir.path)
        .replacingOccurrences(of:"read up rest < /proc/uptime",with:"up=$testTime")
    let mock="""
    BEAM_EXPECTED='\(changed ? "Other":"Название ролика, Автор")'
    testTime=1693
    sleep(){ testTime=$((testTime+\(end==nil ? 900:3))); \(cancel ? "rm -f beam-sleep.id":":"); }
    input(){ echo "$* $testTime"; }
    dumpsys(){ if [ "$1" = window ]; then echo 'mCurrentFocus=org.smarttube.stable/.Main'; else echo '\(tubeSession)'; fi; }

    """
    return shellReply(mock+script,Data())
}
for minutes in [15,30,60] {
    precondition(timerReply(minutes,nil)=="keyevent 223 "+String(1693+minutes*60)+"\n")
}
precondition(timerReply(15,nil,cancel:true).isEmpty)
precondition(timerReply(0,166,changed:true).isEmpty)
precondition(timerReply(0,166).contains("keyevent 223"))
print("Sleep schedules, cancellation, movie completion, device statistics, controls and URL validation OK")

func tone(_ amplitude:Double,_ seconds:Double)->Data {
    let wave=(0..<Int(seconds*8000)).map{Int16(amplitude*sin(Double($0)*2 * .pi*400/8000))}
    return wave.withUnsafeBytes{Data($0)}
}
func loudest(_ data:Data)->Int {
    data.withUnsafeBytes{$0.bindMemory(to:Int16.self).map{Int($0.magnitude)}.max() ?? 0}
}
func speak(_ level:inout VoiceLevel,_ amplitude:Double,_ seconds:Double)->Int {
    (0..<Int((seconds*10).rounded())).map{_ in loudest(level.process(tone(amplitude,0.1)))}.max() ?? 0
}
// Quiet speech is raised, loud speech is not clipped, and noise is not speech.
var quietVoice=VoiceLevel()
let quietPeak=speak(&quietVoice,500,1)
precondition(quietPeak>5000 && quietPeak<=12001 && quietVoice.heard && !quietVoice.finished)
var suddenVoice=VoiceLevel()
_=speak(&suddenVoice,40,1)
precondition(!suddenVoice.heard && !suddenVoice.finished)
let suddenPeak=speak(&suddenVoice,30000,1)
precondition(suddenPeak>=29000 && suddenPeak<=30001 && suddenVoice.gain==1)
_=speak(&suddenVoice,20,1.5)
precondition(!suddenVoice.finished)
_=speak(&suddenVoice,20,0.7)
precondition(suddenVoice.finished)
precondition(tone(500,0.1).count==quietVoice.process(tone(500,0.1)).count && quietVoice.process(Data()).isEmpty)
let ytPanel="BEAM_YT_PANEL 1:02 31:07\n"
let ytRaw="BEAM_MEDIA 3 62000 -1 1.0 "+richTitle+" 1 com.google.android.youtube.tv"
let ytVideo=AndroidPlayback.parse(ytPanel+ytRaw)!
precondition(ytVideo.package=="com.google.android.youtube.tv" && playingVLC.package=="org.videolan.vlc")
precondition(ytVideo.youtube && ytVideo.clock?.duration==1867 && ytVideo.controls==1)
precondition(AndroidPlayback.parse(ytPanel+ytRaw.replacingOccurrences(of:" -1 ",with:" 120000 "))?.clock?.duration==120)
precondition(AndroidPlayback.parse(ytPanel+ytRaw.replacingOccurrences(of:"youtube.tv",with:"other"))?.clock?.duration==nil)
precondition(AndroidPlayback.parse("BEAM_YT_PANEL 4:02 31:07\n"+ytRaw)?.clock?.duration==nil)
let ytDump="BEAM_UP 70.0 0\npackage=com.google.android.youtube.tv\nactive=true\nstate=PlaybackState {state=3, position=2000, speed=1.0, updated=10000}\nmetadata:size=5, description=Example, Channel, null"
precondition(AndroidPlayback.parse(ytPanel+ytDump)?.clock?.duration==1867)
var ytLater=AndroidPlayback.parse(ytRaw)!
ytLater.reuseDuration(title:ytVideo.title,clock:ytVideo.clock)
precondition(ytLater.clock?.duration==1867)
print("YouTube TV panel, session priority and Assistant speech level OK")
