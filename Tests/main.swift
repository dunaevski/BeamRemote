import Foundation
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
precondition(ProjectorCommand.quickMenu.script(preferProjectivy:false).contains("input dpad keyevent --longpress 82 "))
precondition(ProjectorCommand.recent.script(preferProjectivy:false).contains("--longpress 3 "))
precondition(ProjectorCommand.quickMenu.script(preferProjectivy:false).contains("--longpress 82 "))
precondition(ProjectorCommand.hdmi3.script(preferProjectivy:false).hasPrefix("if am start -W -n com.xiaomi.mitv.tvplayer/.ExternalSourceActivity --ei input 25"))
precondition(ProjectorCommand.hdmi3.script(preferProjectivy:true).hasPrefix("if am start -W -n com.spocky.projengmenu/"))
precondition(ProjectorCommand.accepted("BEAM_DONE\r\n"))
precondition(!ProjectorCommand.accepted("Error: not found\nBEAM_DONE"))
precondition(!ProjectorCommand.accepted("failed"))
print("HDMI source order and projector HOME and MENU holds OK")

precondition(SpokenAction.parse("Громче!") == .key("volumeup"))
precondition(SpokenAction.parse("Продолжить") == .key("play"))
precondition(SpokenAction.parse("Найди Кино") == .dictate("Кино"))
precondition(SpokenAction.parse("Открой Netflix") == .app("netflix"))
precondition(SpokenAction.parse("Эппл ТВ") == .source(3))
precondition(SpokenAction.parse("фильм про паузу") == .dictate("фильм про паузу"))
precondition(ProjectorCommand.playback.script(preferProjectivy:false).contains("keyevent 85"))
var keyboard=StickIME()
keyboard.receive([0xa2,1,8,10,2,8,7,18,2,8,9][...])
keyboard.receive([0xb2,1,4,18,2,8,11][...])
precondition(keyboard.showCount==1)
let imePayload=keyboard.frame("Я")
precondition(Array(imePayload)==[21,170,1,18,8,7,16,11,26,12,8,1,18,8,8,1,16,1,26,2,208,175])
let unicode=String(repeating:"я",count:120)
precondition(keyboard.frame(unicode).suffix(240)==Data(unicode.utf8))
print("Voice commands, projector media toggle and UTF-8 Android TV keyboard frames OK")
