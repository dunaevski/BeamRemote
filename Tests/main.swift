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
h.edit(tv.id){$0.name="Спальня";$0.favorites=[Tile("Мой плеер","com.player")]}
precondition(h.selected.name=="Спальня" && h.rooms[0].active==stick)
h.select(stick.id)
precondition(h.selected.host=="192.168.10.12" && h.selected.favorites.isEmpty)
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
custom.favorites=[Tile("Tv","com.example.tv")]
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
