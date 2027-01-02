import ActivityKit
import SwiftUI
import UniformTypeIdentifiers
import ItsytvCore

struct RemoteSettings:View {
    @ObservedObject var home:Home
    @Environment(\.dismiss) private var dismiss
    @State private var draft:Device?
    @State private var library=false
    var body:some View {
        NavigationStack {
            List {
                Section {
                    VStack(spacing:16) {
                        DeviceHeader(kind:home.d.kind,title:home.d.name,detail:home.room.name+" · "+home.status)
                        Button{home.connect()}label:{Label("Подключить заново",systemImage:"arrow.clockwise")}.glassButton()
                    }.frame(maxWidth:.infinity)
                }.listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                Section {
                    Button{draft=home.d}label:{
                        HStack {
                            Label("Подключение и адрес",systemImage:"network").labelStyle(.tile(.blue))
                            Spacer()
                            Text(home.d.host).font(.subheadline).foregroundStyle(.secondary)
                            Image(systemName:"chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    if home.d.projectorADB || home.d.usesADB {
                        NavigationLink {AndroidTools(device:home.d,tiles:home.tiles)} label:{Label("Управление устройством",systemImage:"cpu").labelStyle(.tile(.gray))}
                    }
                }
                Section {
                    NavigationLink{LayoutEditor(home:home)}label:{Label("Вид пульта",systemImage:"slider.horizontal.3").labelStyle(.tile(.purple))}
                    Button{library=true}label:{
                        HStack {
                            Label("Приложения",systemImage:"square.grid.2x2.fill").labelStyle(.tile(.orange))
                            Spacer()
                            Image(systemName:"chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
            .navigationTitle("Устройство").navigationBarTitleDisplayMode(.inline)
            .toolbar{ToolbarItem(placement:.cancellationAction){CloseButton{dismiss()}}}
            .sheet(isPresented:$library){Library(home:home)}
            .sheet(item:$draft){value in DeviceEditor(home:home,value:value)}
        }
    }
}

private struct IconPicker:View {
    // The first one is the main icon and has no name for iOS.
    private static let icons:[(name:String?,image:String,title:String)]=[(nil,"IconScreen","Экран"),("AppIconRing","IconRing","Кольцо"),("AppIconRemote","IconRemote","Пульт")]
    @State private var chosen=UIApplication.shared.alternateIconName
    @State private var busy=false
    @State private var failed=false
    var body:some View {
        Section {
            HStack(alignment:.top) {
                ForEach(Self.icons,id:\.image) {icon in
                    let on=chosen==icon.name
                    Button {choose(icon.name)} label:{
                        VStack(spacing:8) {
                            Image(icon.image).resizable().frame(width:64,height:64)
                                .clipShape(RoundedRectangle(cornerRadius:14.5,style:.continuous))
                                .padding(4)
                                .overlay{RoundedRectangle(cornerRadius:18.5,style:.continuous).strokeBorder(on ? Color.accentColor:.clear,lineWidth:3)}
                            Text(icon.title).font(.footnote.weight(on ? .semibold:.regular)).foregroundStyle(on ? Color.accentColor:.primary)
                        }.frame(maxWidth:.infinity).contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(busy)
                    .accessibilityLabel(icon.title).accessibilityAddTraits(on ? .isSelected:[])
                }
            }.padding(.vertical,6)
        } header:{Text("Иконка приложения")} footer:{
            if failed {Text("iOS не дала сменить иконку. Попробуйте ещё раз.")}
        }
    }
    private func choose(_ name:String?) {
        guard name != UIApplication.shared.alternateIconName else{return}
        busy=true;failed=false
        Task {
            do {try await UIApplication.shared.setAlternateIconName(name);Haptics.play(.choose)}
            catch {failed=true}
            chosen=UIApplication.shared.alternateIconName
            busy=false
        }
    }
}

struct SettingsScreen:View {
    @ObservedObject var home:Home
    @Environment(\.dismiss) private var dismiss
    @State private var draft:Device?
    @State private var roomName=""
    @State private var newRoom=false
    @State private var rename:UUID?
    @State private var firstKind=Kind.ya
    @State private var removeRoom:UUID?
    @State private var confirmRemove=false
    @AppStorage(Haptics.setting) private var haptics=true
    @AppStorage(CoverColors.setting) private var coverGlow=true
    var body:some View {
        NavigationStack {
            List {
                Section("Дом"){
                    NavigationLink{roomList}label:{
                        Label("Комнаты и устройства",systemImage:"house.fill").labelStyle(.tile(.blue))
                    }
                    NavigationLink{BackupScreen(home:home)}label:{Label("Перенос и резервная копия",systemImage:"icloud.fill").labelStyle(.tile(.cyan))}
                }
                if Haptics.supported {
                    Section {
                        Toggle(isOn:$haptics){Label("Виброотклик",systemImage:"iphone.radiowaves.left.and.right").labelStyle(.tile(.pink))}.onChange(of:haptics){_,on in if on {Haptics.play(.key)}}
                    } header:{Text("Пульт")} footer:{
                        Text("iPhone отвечает вибрацией на нажатия, удержания и свайпы. Нужна системная настройка «Звуки, тактильные сигналы».")
                    }
                }
                Section {
                    Toggle(isOn:Binding(get:{home.automaticPlayer},set:{home.setAutomaticPlayer($0)})){Label("Автозапуск мини-плеера",systemImage:"play.fill").labelStyle(.tile(.green))}
                    if home.automaticPlayer && !ActivityAuthorizationInfo().areActivitiesEnabled {
                        Text("Разрешите Live Activities в настройках \(Haptics.device) для Beam.").font(.footnote)
                    }
                } header:{Text("Воспроизведение")} footer:{
                    Text("Когда Beam открыт и видео играет, название и кнопки управления появляются на экране блокировки и в Dynamic Island. Крестик скрывает мини-плеер до следующего видео.")
                }
                Section {
                    Toggle(isOn:$coverGlow){Label("Фон в цветах видео",systemImage:"paintpalette.fill").labelStyle(.tile(.purple))}
                } header:{Text("Оформление")} footer:{
                    Text("Пока идёт видео или музыка, фон пульта окрашивается в цвета обложки или значка приложения.")
                }
                if UIApplication.shared.supportsAlternateIcons {IconPicker()}
                Section("О приложении"){
                    LabeledContent("Версия",value:Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "—")
                    LabeledContent("Сборка",value:Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String ?? "—")
                    Text(Bundle.main.bundleIdentifier ?? "").font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
            .navigationTitle("Общие настройки")
            .toolbar{ToolbarItem(placement:.cancellationAction){CloseButton{dismiss()}}}
            .sheet(item:$draft){value in DeviceEditor(home:home,value:value)}
            .sheet(isPresented:$newRoom){
                NavigationStack{
                    Form{
                        TextField("Название комнаты",text:$roomName)
                        if rename==nil {
                            Picker("Первое устройство",selection:$firstKind){ForEach(Kind.allCases.filter{$0 != .console}){k in Text(k.title).tag(k)}}
                        }
                    }.navigationTitle(rename==nil ? "Новая комната":"Комната").navigationBarTitleDisplayMode(.inline)
                    .toolbar{
                        ToolbarItem(placement:.cancellationAction){CloseButton{newRoom=false}}
                        ToolbarItem(placement:.confirmationAction){SaveButton{
                            if let id=rename,let i=home.house.rooms.firstIndex(where:{$0.id==id}) {
                                home.house.rooms[i].name=roomName;home.snapshot(home.ready)
                            } else {
                                let d=Device(firstKind)
                                home.house.rooms.append(Room(name:roomName,devices:[d]))
                                home.select(d.id)
                            }
                            newRoom=false
                        }.disabled(roomName.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)}
                    }
                }.presentationDetents([.medium])
            }
            .confirmationDialog("Удалить комнату вместе с устройствами?",isPresented:$confirmRemove,titleVisibility:.visible){
                Button("Удалить",role:.destructive){
                    var h=home.house
                    h.rooms.removeAll{$0.id==removeRoom}
                    if h.roomID==removeRoom {h.roomID=h.rooms[0].id}
                    home.house=h;home.connect()
                }
            }
        }
    }
    private func about(_ item:Device)->String {
        let input=item.receiver != nil && item.input>0 ? "HDMI "+String(item.input):""
        if item.name==item.kind.title {return input.isEmpty ? (item.host.isEmpty ? "Без адреса":item.host):input}
        return input.isEmpty ? item.kind.title:item.kind.title+" · "+input
    }
    private var roomList:some View {
        List {
                ForEach(home.house.rooms){r in
                    Section {
                        ForEach(r.devices){item in
                            HStack(spacing:8) {
                            Button {
                                if item.kind == .console {draft=item}
                                else {home.select(item.id);dismiss()}
                            }label:{
                                HStack(spacing:12) {
                                    Label {
                                        VStack(alignment:.leading,spacing:2) {
                                            Text(item.name)
                                            Text(about(item)).font(.footnote).foregroundStyle(.secondary)
                                        }
                                    } icon:{Image(systemName:item.kind.symbol)}.labelStyle(.tile(item.kind.color))
                                    Spacer()
                                    if item.id==home.d.id {Image(systemName:"checkmark").fontWeight(.semibold).foregroundStyle(Color.accentColor).accessibilityLabel("Выбрано")}
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            Button{draft=item}label:{Image(systemName:"info.circle").font(.title3).foregroundStyle(Color.accentColor).frame(width:36,height:36)}
                                .buttonStyle(.borderless).accessibilityLabel("Параметры, "+item.name)
                            }
                        }
                        if r.id==home.room.id {
                            Menu {
                                ForEach(Kind.allCases){k in Button(k.title,systemImage:k.symbol){draft=Device(k)}}
                            } label:{Label("Добавить устройство",systemImage:"plus")}
                        }
                    } header:{
                        HStack{
                            Text(r.name); Spacer()
                            Menu {
                                Button("Переименовать",systemImage:"pencil"){roomName=r.name;rename=r.id;newRoom=true}
                                if home.house.rooms.count>1 {
                                    Button("Удалить комнату",systemImage:"trash",role:.destructive){removeRoom=r.id;confirmRemove=true}
                                }
                            }label:{Image(systemName:"ellipsis").frame(width:44,height:36).contentShape(Rectangle())}.accessibilityLabel("Действия с комнатой")
                        }
                    }
                }
        }.navigationTitle("Комнаты и устройства").navigationBarTitleDisplayMode(.inline)
        .toolbar{ToolbarItem(placement:.primaryAction){Button{roomName="";rename=nil;newRoom=true}label:{Label("Добавить комнату",systemImage:"plus")}}}
    }
}

struct DeviceEditor:View {
    @ObservedObject var home:Home
    @State var value:Device
    @State private var code=""
    @State private var port=""
    @State private var error=""
    @State private var deleting=false
    @State private var forget=false
    @State private var projector:Device?
    @State private var pairing=false
    @State private var pin=""
    @State private var originalHost:String?
    @State private var choosingApple=false
    @Environment(\.dismiss) var dismiss
    var index:Int { home.house.rooms.firstIndex{$0.devices.contains{ $0.id==value.id }} ?? home.house.rooms.firstIndex{$0.id==home.room.id} ?? 0 }
    var room:Room { home.house.rooms[index] }
    var exists:Bool {room.devices.contains{$0.id==value.id}}
    private var active:Bool {exists && home.d.id==value.id}
    private var sameHost:Bool {active && validIP(value.host) && value.host==home.d.host}
    private var pinEntry:some View {
        Group {
            TextField("Код с экрана ТВ",text:$pin)
                .keyboardType(value.kind == .apple ? .numberPad:.asciiCapable)
                .textInputAutocapitalization(.characters).autocorrectionDisabled()
            Button("Отправить код"){home.pin(pin);pin="";pairing=false}
                .disabled(value.kind == .apple ? (pin.count != 4 || !pin.allSatisfy{$0.isNumber}):(pin.utf8.count != 6 || !pin.allSatisfy{$0.isHexDigit}))
        }
    }
    private var appleConnection:some View {
        Section {
            Text(home.status).foregroundStyle(.secondary)
            if home.applePairing {
                pinEntry
            } else if choosingApple || !home.ready {
                ForEach(home.appleDevices){tv in
                    Button(tv.name){
                        value.appleID=tv.id
                        pin="";choosingApple=false
                        home.apple(tv)
                    }
                }
                if home.appleDevices.isEmpty {
                    VStack(alignment:.leading,spacing:10) {
                        Text("Поиск в локальной сети").font(.footnote).foregroundStyle(.secondary)
                        HStack(spacing:10) {
                            BeamSkeleton(radius:7).frame(width:32,height:32)
                            BeamSkeleton().frame(maxWidth:156).frame(height:14)
                        }
                    }.padding(.vertical,4)
                }
                if choosingApple {Button("Отменить выбор"){choosingApple=false}}
            } else {
                Button("Сменить Apple TV"){choosingApple=true}
            }
        } header:{Text("Сопряжение")} footer:{
            if home.applePairing {Text("Введите четыре цифры с экрана Apple TV.")}
            else if choosingApple || !home.ready {Text("Выберите приставку в той же сети Wi-Fi. Код появится на телевизоре.")}
            else {Text("Beam подключается к этой приставке автоматически.")}
        }
    }
    private var stickConnection:some View {
        Section {
            if sameHost {
                Text(home.status).foregroundStyle(.secondary)
                Button(home.ready ? "Сопрячь заново":"Сопрячь пульт"){
                    pin="";pairing=true;home.connect(pair:true)
                }
                if pairing {pinEntry}
            } else {Text("Укажите IP стика и сохраните его перед сопряжением.")}
        } header:{Text("Сопряжение пульта")} footer:{
            Text("Для кнопок и тачпада нужен шестизначный код с экрана стика.")
        }
    }
    private var projectorConnection:some View {
        Section {
            Button{originalHost=home.d.host;projector=value}label:{
                HStack{
                    Label("ADB проектора",systemImage:"network").labelStyle(.tile(.blue))
                    Spacer()
                    Text(value.projectorADB ? "Настроено":"Подключить").font(.subheadline).foregroundStyle(.secondary)
                    Image(systemName:"chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
        } header:{Text("Команды проектора")} footer:{
            Text("ADB нужен для прямого переключения HDMI 3 и удержания кнопок «Домой» и «Меню».")
        }
    }
    private func syncProjector(){
        guard let saved=room.devices.first(where:{$0.id==value.id}) else{return}
        value.adbPort=saved.adbPort
        value.useAppSwitch=saved.useAppSwitch
        value.preferProjectivyHDMI3=saved.preferProjectivyHDMI3
        if let original=originalHost,original != saved.host {value.host=saved.host;value.service=saved.service}
    }
    var body:some View {
        NavigationStack{
            Form{
                Section {
                    DeviceHeader(kind:value.kind,title:value.name.isEmpty ? value.kind.title:value.name,detail:"Комната «"+room.name+"»")
                }.listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                Section {
                    LabeledContent("Название"){TextField("Название",text:$value.name).multilineTextAlignment(.trailing)}
                    if value.kind != .apple && value.kind != .console {
                        LabeledContent("IP-адрес"){TextField("192.168.1.10",text:$value.host).keyboardType(.numbersAndPunctuation).multilineTextAlignment(.trailing)}
                            .onChange(of:value.host){_,ip in if home.nearby[value.service] != ip {value.service=""}}
                        ForEach(nearbyChoices,id:\.self){key in
                            Button {value.host=home.nearby[key] ?? "";value.service=key} label:{
                                Label((key.split(separator:"|").last.map(String.init) ?? key)+" · "+(home.nearby[key] ?? ""),systemImage:"wifi")
                            }
                        }
                    }
                } footer:{Text("Название видно в пульте и виджетах.")}
                if active && value.kind == .projector {projectorConnection}
                if active && value.kind == .apple {appleConnection}
                if value.kind == .stick {
                    stickConnection
                    Section {
                        Toggle("Подключить по ADB",isOn:Binding(
                            get:{value.usesADB},
                            set:{on in
                                value.adbPort=on ? 5555:nil
                                port=on ? "5555":""
                            }))
                        if value.usesADB {
                            HStack{
                                Text("Порт")
                                TextField("5555",text:$port).keyboardType(.numberPad).multilineTextAlignment(.trailing)
                            }
                            if sameHost && home.d.usesADB && port==String(home.d.adbPort ?? 0) {
                                Button{home.reload()}label:{Label("Обновить список и иконки",systemImage:"arrow.clockwise")}
                                    .disabled(home.loading)
                                if !home.adbStatus.isEmpty {Text(home.adbStatus).font(.footnote).foregroundStyle(.secondary)}
                            }
                        }
                    } header:{Text("Приложения и иконки")} footer:{
                        Text("Включите сетевую отладку на стике и подтвердите доступ. Через ADB Beam автоматически загружает названия и иконки с помощью временной утилиты BeamCatalog без установки APK.")
                    }.onAppear{if port.isEmpty,let n=value.adbPort {port=String(n)}}
                }
                if value.helper && !value.usesADB {
                    Section {
                        SecureField("Код из Beam TV",text:$code).textInputAutocapitalization(.characters).autocorrectionDisabled()
                        if (try? Vault.read(value.id.uuidString)) != nil {Toggle("Удалить сохранённый код",isOn:$forget)}
                    } header:{Text("Beam TV")} footer:{
                        Text(value.kind == .stick ? "Необязательно. Код из Beam TV позволяет получать приложения без ADB." : "Откройте Beam TV на телевизоре и введите код из 32 символов для управления.")
                    }
                }
                if value.kind != .projector {
                    Section {
                        Picker("Проектор",selection:$value.receiver){
                            Text("Независимо").tag(nil as UUID?)
                            ForEach(room.devices.filter{$0.kind == .projector}){d in Text(d.name).tag(Optional(d.id))}
                        }
                        if value.receiver != nil {
                            Picker("HDMI",selection:$value.input){ForEach(1...3,id:\.self){n in Text("HDMI \(n)").tag(n)}}
                        }
                    } header:{Text("Вход проектора")} footer:{
                        Text("При выборе устройства Beam переключит проектор на указанный HDMI.")
                    }.onChange(of:value.receiver){_,id in value.input=id==nil ? 0:max(1,value.input)}
                }
                if exists {Section{Button("Удалить устройство",role:.destructive){deleting=true}.frame(maxWidth:.infinity)}}
            }
            .alert(error,isPresented:Binding(get:{!error.isEmpty},set:{if !$0 {error=""}})){Button("OK"){}}
            .confirmationDialog("Удалить устройство?",isPresented:$deleting,titleVisibility:.visible){
                Button("Удалить",role:.destructive){
                    var h=home.house
                    h.rooms[index].devices.removeAll{$0.id==value.id}
                    for i in h.rooms[index].devices.indices where h.rooms[index].devices[i].receiver==value.id {
                        h.rooms[index].devices[i].input=0;h.rooms[index].devices[i].receiver=nil
                    }
                    guard h.valid else{error="Добавьте другое устройство или удалите комнату";return}
                    if home.consoleID==value.id {home.consoleID=nil}
                    home.house=h;home.connect();dismiss()
                }
            }
            .sheet(item:$projector,onDismiss:syncProjector){p in ProjectorSetup(home:home,device:p)}
            .onChange(of:home.ready){_,ready in if ready {pairing=false;pin=""}}
            .navigationTitle(exists ? "Параметры":"Новое устройство").navigationBarTitleDisplayMode(.inline)
            .toolbar{
                ToolbarItem(placement:.cancellationAction){CloseButton{dismiss()}}
                ToolbarItem(placement:.confirmationAction){SaveButton{save()}}
            }
        }
    }
    private var nearbyChoices:[String] {
        var seen=Set([value.host.trimmingCharacters(in:.whitespacesAndNewlines)])
        return home.nearby.keys.sorted().filter{key in
            guard matches(key),let ip=home.nearby[key],validIP(ip) else{return false}
            return seen.insert(ip).inserted
        }
    }
    func matches(_ key:String)->Bool {
        if value.kind == .projector{return key.hasPrefix("_mitv.")}
        return key.hasPrefix("_beamtv.") || (value.kind == .stick && key.hasPrefix("_androidtvremote2."))
    }
    func save(){
        guard !value.name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,value.host.isEmpty || validIP(value.host) else{error="Проверьте название и IPv4";return}
        if value.kind == .console && value.receiver==nil {error="Для Switch нужен вход проектора";return}
        if value.usesADB {
            guard validIP(value.host),let number=UInt16(port),number>0 else{error="Проверьте IP и порт ADB";return}
            value.adbPort=number
        }
        var h=home.house
        if exists {
            h.edit(value.id){current in
                let recent=current.recent
                current=value
                current.recent=recent
            }
        } else {h.rooms[index].devices.append(value)}
        guard h.valid else {error="Этот HDMI уже занят. Выберите другой вход.";return}
        do {
            if !value.usesADB && !code.isEmpty {
                guard let bytes=CodeFormat.parse(code) else{error="Нужно 32 символа 0–9 и A–F";return}
                try Vault.write(bytes,value.id.uuidString)
            } else if !value.usesADB && forget {Vault.remove(value.id.uuidString)}
        } catch {self.error=error.localizedDescription;return}
        let previous=room.devices.first{$0.id==value.id}
        home.house=h
        if value.kind != .console {
            if previous?.id != home.d.id || previous?.host != value.host || previous?.adbPort != value.adbPort || !code.isEmpty || forget {
                home.select(value.id)
            } else {home.snapshot(home.ready)}
        }
        else if home.consoleID==value.id {
            if previous?.input != value.input || previous?.receiver != value.receiver {home.input(value.id)}
            else {home.snapshot(home.ready)}
        }
        dismiss()
    }
}

struct LayoutEditor:View {
    @ObservedObject var home:Home
    var body:some View {
        List {
            Section {
                ForEach(home.d.sections.filter{$0 != "Входы" && $0 != "Громкость"},id:\.self){s in
                    Toggle(s,isOn:Binding(get:{!home.d.disabled.contains(s)},set:{show in
                        home.edit{d in if show{d.disabled.remove(s)}else{d.disabled.insert(s)}}
                    }))
                }.onMove{a,b in home.edit{$0.sections.removeAll{$0=="Входы" || $0=="Громкость"};$0.sections.move(fromOffsets:a,toOffset:b)}}
            } header:{Text("Разделы")} footer:{Text("«Изменить» позволяет перетащить строки.")}
            Section("Кнопки"){
                ForEach(home.d.buttons){button in
                    Toggle(isOn:Binding(get:{!home.d.disabled.contains(button.id)},set:{show in
                        home.edit{d in if show{d.disabled.remove(button.id)}else{d.disabled.insert(button.id)}}
                    })){Label(button.title,systemImage:button.symbol).labelStyle(.tile(.gray))}
                }.onMove{a,b in
                    var items=home.d.buttons
                    items.move(fromOffsets:a,toOffset:b)
                    home.edit{$0.buttonOrder=items.map(\.id)}
                }
            }
        }.toolbar{EditButton()}.navigationTitle("Вид пульта").navigationBarTitleDisplayMode(.inline).onDisappear{home.snapshot(home.ready)}
    }
}

extension UTType {static let beamCopy=UTType(exportedAs:"local.beam.backup")}
struct Archive:FileDocument {
    static var readableContentTypes:[UTType]{[.beamCopy]}
    var data:Data
    init(_ data:Data){self.data=data}
    init(configuration:ReadConfiguration)throws{data=configuration.file.regularFileContents ?? Data()}
    func fileWrapper(configuration:WriteConfiguration)throws->FileWrapper {FileWrapper(regularFileWithContents:data)}
}
// A file picked in Beam, tapped in Files or received over AirDrop.
struct CopyFile:Identifiable {
    let id=UUID()
    let data:Data
    init(_ url:URL)throws {
        let scoped=url.startAccessingSecurityScopedResource()
        defer {
            if scoped {url.stopAccessingSecurityScopedResource()}
            // iOS leaves its own copy of a received file here.
            if url.deletingLastPathComponent().lastPathComponent=="Inbox" {try? FileManager.default.removeItem(at:url)}
        }
        guard (try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0)<16_000_000 else{throw BeamError.message("Это не копия Beam")}
        // Waits until iCloud Drive has downloaded the file.
        var result:Swift.Result<Data,Error>?,failure:NSError?
        NSFileCoordinator().coordinate(readingItemAt:url,options:[],error:&failure){ready in result=Swift.Result{try Data(contentsOf:ready)}}
        if let failure {throw failure}
        guard let bytes=try result?.get() else{throw BeamError.message("Не удалось прочитать файл.")}
        data=bytes
    }
}
private struct ShareFile:UIViewControllerRepresentable {
    let url:URL
    func makeUIViewController(context:Context)->UIActivityViewController {UIActivityViewController(activityItems:[url],applicationActivities:nil)}
    func updateUIViewController(_ view:UIActivityViewController,context:Context){}
}
private struct PasswordField:View {
    let title:String
    @Binding var text:String
    @State private var visible=false
    var body:some View {
        HStack {
            Group {
                if visible {TextField(title,text:$text)} else {SecureField(title,text:$text)}
            }.textInputAutocapitalization(.never).autocorrectionDisabled()
            Button{visible.toggle()}label:{Image(systemName:visible ? "eye.slash":"eye").foregroundStyle(.secondary)}
                .buttonStyle(.plain).accessibilityLabel(visible ? "Скрыть пароль":"Показать пароль")
        }
    }
}
struct BackupScreen:View {
    private struct Shared:Identifiable {let id=UUID();let url:URL}
    @ObservedObject var home:Home
    @State private var document:Archive?
    @State private var exporting=false
    @State private var importing=false
    @State private var message=""
    @State private var shared:Shared?
    @State private var copy:CopyFile?
    private var name:String {"Beam "+Date().formatted(.iso8601.year().month().day())}
    private func make(_ done:(Data)throws->Void){
        do {try done(try Backup(home.house).file())} catch {message=error.localizedDescription}
    }
    var body:some View {
        Form{
            Section {
                Button{make{document=Archive($0);exporting=true}}label:{Label("Сохранить в iCloud или Файлы",systemImage:"icloud.and.arrow.up.fill").labelStyle(.tile(.cyan))}
                Button{
                    make {data in
                        let url=FileManager.default.temporaryDirectory.appendingPathComponent(name+".beam")
                        try data.write(to:url,options:[.atomic,.completeFileProtection])
                        shared=Shared(url:url)
                    }
                }label:{Label("Отправить по AirDrop",systemImage:"square.and.arrow.up").labelStyle(.tile(.blue))}
            } header:{Text("Сохранить")} footer:{
                Text("Комнаты, порядок приложений, настройки и подключения. Второе устройство заработает без повторного сопряжения. Файл даёт доступ к вашим телевизорам, не передавайте его другим.")
            }
            Section {
                Button{importing=true}label:{Label("Открыть копию",systemImage:"folder.fill").labelStyle(.tile(.green))}
            } header:{Text("Забрать на это устройство")} footer:{
                Text("Выберите файл Beam в iCloud Drive или «Файлах». Туда он попадает с другого устройства с тем же Apple ID.")
            }
        }.navigationTitle("Перенос и копия").navigationBarTitleDisplayMode(.inline)
        .alert(message,isPresented:Binding(get:{!message.isEmpty},set:{if !$0 {message=""}})){Button("OK"){}}
        .fileExporter(isPresented:$exporting,document:document,contentType:.beamCopy,defaultFilename:name){result in
            document=nil
            switch result {
            case .success:message="Копия сохранена"
            case .failure(let error):message=error.localizedDescription
            }
        }
        .fileImporter(isPresented:$importing,allowedContentTypes:[.beamCopy,.data]){result in
            do {copy=try CopyFile(result.get())} catch {message="Не удалось прочитать файл."}
        }
        .sheet(item:$shared,onDismiss:{
            let folder=FileManager.default.temporaryDirectory
            for file in (try? FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil)) ?? [] where file.pathExtension=="beam" {try? FileManager.default.removeItem(at:file)}
        }){ShareFile(url:$0.url).presentationDetents([.medium,.large])}
        .sheet(item:$copy){RestoreScreen(home:home,file:$0)}
    }
}
struct RestoreScreen:View {
    @ObservedObject var home:Home
    let file:CopyFile
    @Environment(\.dismiss) private var dismiss
    @State private var password=""
    @State private var backup:Backup?
    @State private var busy=false
    @State private var message=""
    @State private var confirm=false
    private func open(){
        busy=true;message=""
        let data=file.data,password=password
        Task {
            defer {busy=false}
            do {backup=try await Task.detached{try Backup.open(data,password)}.value;self.password=""}
            catch {message="Не удалось открыть копию. Проверьте пароль."}
        }
    }
    var body:some View {
        NavigationStack {
            Form {
                if let backup {
                    ForEach(backup.house.rooms){room in
                        Section(room.name){ForEach(room.devices){Label($0.name,systemImage:$0.kind.symbol).labelStyle(.tile($0.kind.color))}}
                    }
                    Section {
                        if let date=backup.created {LabeledContent("Создана",value:date.formatted(date:.abbreviated,time:.shortened))}
                        LabeledContent("Подключения",value:backup.hasKeys ? "Есть":"Нет")
                    } footer:{
                        Text(backup.hasKeys ? "Повторное сопряжение не понадобится, если телевизор его не отозвал.":"После переноса подключите телевизоры в параметрах каждого устройства.")
                    }
                } else if Backup.isSealed(file.data) {
                    Section {
                        PasswordField(title:"Пароль копии",text:$password)
                        Button("Открыть",action:open).disabled(busy || password.count<10)
                    } footer:{Text("Это старая копия, она зашифрована паролем, который вы придумали при сохранении.")}
                }
                if busy {ProgressView()}
            }.navigationTitle("Копия Beam").navigationBarTitleDisplayMode(.inline)
            .alert(message,isPresented:Binding(get:{!message.isEmpty},set:{if !$0 {message=""}})){
                Button("OK"){if backup==nil,!Backup.isSealed(file.data) {dismiss()}}
            }
            .safeAreaInset(edge:.bottom) {
                if let backup {
                    Button{confirm=true}label:{Text("Перенести на этот "+Haptics.device).fontWeight(.semibold).frame(maxWidth:.infinity,minHeight:36)}
                        .glassButton(prominent:true).padding(.horizontal,20).padding(.bottom,14)
                        .confirmationDialog("Заменить комнаты и настройки на этом \(Haptics.device)?",isPresented:$confirm,titleVisibility:.visible){
                            Button("Заменить",role:.destructive){
                                do {try home.adopt(backup);Haptics.play(.success);Panels.shared.close();dismiss()}
                                catch {message=error.localizedDescription}
                            }
                        }
                }
            }
            .toolbar{ToolbarItem(placement:.cancellationAction){CloseButton{dismiss()}}}
            .onAppear {
                guard backup==nil,!Backup.isSealed(file.data) else{return}
                do {backup=try Backup.open(file.data)} catch {message="Это не копия Beam или файл повреждён."}
            }
        }
    }
}

struct ProjectorSetup:View {
    @ObservedObject var home:Home
    let device:Device
    @Environment(\.dismiss) private var dismiss
    @State private var host:String
    @State private var port:String
    @State private var useAppSwitch:Bool
    @State private var launcher:Bool
    @State private var client:StickADB?
    @State private var message=""

    init(home:Home,device:Device){
        self.home=home;self.device=device
        _host=State(initialValue:device.host)
        _port=State(initialValue:String(device.adbPort ?? 5555))
        _useAppSwitch=State(initialValue:device.useAppSwitch==true)
        _launcher=State(initialValue:device.preferProjectivyHDMI3==true)
    }
    private var saved:Device? {
        home.house.rooms.flatMap(\.devices).first{$0.id==device.id && $0.kind == .projector}
    }
    private var configured:Device? {
        guard var p=saved,validIP(host),let number=UInt16(port),number>0 else{return nil}
        if p.host != host {p.service=""}
        p.useAppSwitch=useAppSwitch
        p.host=host;p.adbPort=number;p.preferProjectivyHDMI3=launcher
        return p
    }
    private func reset(){
        client?.cancel();client=nil;message=""
    }
    private func connect(){
        guard let p=configured,client==nil else{return}
        let link:StickADB
        do {link=try StickADB(p)} catch {message=error.localizedDescription;return}
        client=link
        message="Ожидание ответа. Если на проекторе появился запрос, разрешите подключение Beam."
        Task { @MainActor in
            defer {if client===link {client=nil}}
            do {
                try await link.verifyProjector()
                guard client===link,saved != nil else{return}
                home.house.edit(device.id){current in
                    current.useAppSwitch=p.useAppSwitch
                    current.host=p.host;current.service=p.service;current.adbPort=p.adbPort
                    current.preferProjectivyHDMI3=p.preferProjectivyHDMI3
                }
                home.sourceNotice=""
                if home.d.id==device.id {home.connect()}
                dismiss()
            } catch {
                guard client===link else{return}
                message=error.localizedDescription
            }
        }
    }
    var body:some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("IP проектора"){
                        TextField("192.168.1.10",text:$host).keyboardType(.numbersAndPunctuation)
                            .multilineTextAlignment(.trailing)
                    }
                    LabeledContent("Порт ADB"){
                        TextField("5555",text:$port).keyboardType(.numberPad).multilineTextAlignment(.trailing)
                    }
                } header:{Text(device.name)} footer:{
                    Text("Включите сетевую отладку на самом проекторе в доверенной сети. Нужен классический ADB, обычно на порту 5555. Порт MiReCo 6095 оставьте без изменений. Для недостающих значков Beam может временно запустить BeamCatalog без установки APK.")
                }
                Section{
                    Toggle("Команда недавних приложений",isOn:$useAppSwitch)
                } header:{Text("Удержание «Домой»")} footer:{
                    Text("Включите, если долгое нажатие не открывает список на проекторе. Beam отправит системную команду Android APP_SWITCH.")
                }
                Section{
                    Picker("Сначала пробовать",selection:$launcher){
                        Text("Xiaomi").tag(false)
                        Text("Projectivy").tag(true)
                    }
                } header:{Text("HDMI 3")} footer:{
                    Text("Если команда принята, но вход не сменился, выберите другой способ и подключитесь снова.")
                }
                if saved?.projectorADB==true {
                    Button("Отключить ADB в Beam",role:.destructive){
                        reset()
                        home.house.edit(device.id){$0.adbPort=nil}
                        if home.d.id==device.id {home.connect()}
                        dismiss()
                    }.frame(maxWidth:.infinity)
                }
            }
            .safeAreaInset(edge:.bottom) {
                VStack(spacing:10) {
                    let note=configured==nil ? "Проверьте IP и порт.":message
                    if !note.isEmpty {
                        Text(note).font(.footnote).foregroundStyle(client==nil ? Color.red:Color.primary).multilineTextAlignment(.center)
                            .padding(.horizontal,16).padding(.vertical,10).beamGlass()
                    }
                    Button{if client==nil {connect()} else {reset()}}label:{
                        HStack(spacing:10) {
                            if client != nil {ProgressView()}
                            Text(client != nil ? "Отменить":saved?.projectorADB==true ? "Сохранить":"Подключить").fontWeight(.semibold)
                        }.frame(maxWidth:.infinity,minHeight:36)
                    }.glassButton(prominent:client==nil).disabled(configured==nil)
                }.padding(.horizontal,20).padding(.bottom,14)
            }
            .onChange(of:host){_,_ in reset()}
            .onChange(of:port){_,_ in reset()}
            .onChange(of:useAppSwitch){_,_ in reset()}
            .onChange(of:launcher){_,_ in reset()}
            .onDisappear{reset()}
            .navigationTitle("ADB проектора").navigationBarTitleDisplayMode(.inline)
            .toolbar{ToolbarItem(placement:.cancellationAction){CloseButton{dismiss()}}}
        }
    }
}

private struct AndroidTools:View {
    let device:Device
    let tiles:[Tile]
    @State private var busy=false
    @State private var progress:Double?
    @State private var metrics=[String]()
    @State private var message=""
    @State private var link=""
    @State private var picker=false
    @State private var selected:Tile?
    @State private var action=""
    @State private var confirm=false
    @State private var removed=Set<String>()
    private func run(_ operation:@escaping (StickADB)async throws->String){
        guard !busy else{return}
        busy=true;message=""
        Task { @MainActor in
            defer {busy=false;progress=nil}
            do {message=try await operation(StickADB(device))}
            catch {message=error.localizedDescription}
        }
    }
    private func reload(){
        run {client in
            metrics=try await client.diagnostics()
            return metrics.isEmpty ? "Нет данных от устройства":""
        }
    }
    private func transfer(_ url:URL){
        run {client in
            let access=url.startAccessingSecurityScopedResource()
            defer {if access {url.stopAccessingSecurityScopedResource()}}
            progress=0
            let name=try await client.upload(url){value in
                Task { @MainActor in if busy {progress=value} }
            }
            return "Файл сохранён в Download/"+name
        }
    }
    // The report has the form "name  value"; storage puts three numbers on the second line.
    private func metric(_ line:String)->some View {
        let disk=line.hasPrefix("Хранилище"),parts=line.components(separatedBy:disk ? "\n":"  ")
        let sizes=disk ? (parts.last ?? "").split(separator:" ").map(String.init):[]
        let name=disk ? "Хранилище":parts.first ?? line
        let value=sizes.count==3 ? "свободно "+sizes[2]+" из "+sizes[0]:parts.dropFirst().joined(separator:" ")
        let look:(String,Color)=switch name {
        case "Процессор":("cpu",.blue)
        case "ОЗУ":("memorychip",.purple)
        case "После запуска":("clock.fill",.green)
        case "Термодатчик":("thermometer.medium",.orange)
        default:("internaldrive.fill",.gray)
        }
        return LabeledContent {Text(value).monospacedDigit()} label:{Label(name,systemImage:look.0).labelStyle(.tile(look.1))}
    }
    private func manage(_ tile:Tile,_ command:String){
        run {client in
            try await client.manage(tile.id,action:command)
            if command=="remove" {removed.insert(tile.id);return tile.name+" удалено"}
            if command=="stop" {return tile.name+" остановлено"}
            return "Открыта карточка на ТВ. В разделе хранилища выберите «Очистить кеш»."
        }
    }
    var body:some View {
        List {
            Section("Состояние") {
                ForEach(metrics,id:\.self){metric($0)}
                if metrics.isEmpty {
                    if busy {BeamSkeleton().frame(height:16).padding(.vertical,8)} else {Text("Нет данных").foregroundStyle(.secondary)}
                }
            }
            Section("Передача") {
                Button{picker=true}label:{Label("Отправить файл в Download",systemImage:"doc.fill").labelStyle(.tile(.blue))}
                HStack {
                    TextField("Ссылка https://…",text:$link).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    if let url=URL(string:link),RemoteTools.webLink(url) != nil {
                        Button("Открыть"){run {client in try await client.openVideo(url);return "Ссылка отправлена"}}.buttonStyle(.borderless)
                    }
                }
                if device.projectorADB {
                    Text("Для меню «Поделиться» создайте в «Командах» команду «Открыть видео на проекторе». Передайте ей входной URL и включите показ в меню «Поделиться».").font(.footnote).foregroundStyle(.secondary)
                }
            }
            Section("Приложения") {
                ForEach(tiles.filter{RemoteTools.package($0.id) && !removed.contains($0.id)}){tile in
                    Menu {
                        Button("Хранилище и кеш на ТВ",systemImage:"internaldrive"){manage(tile,"details")}
                        Button("Остановить",systemImage:"stop.circle",role:.destructive){selected=tile;action="stop";confirm=true}
                        Button("Удалить",systemImage:"trash",role:.destructive){selected=tile;action="remove";confirm=true}
                    } label:{
                        HStack(spacing:14) {
                            AppArt(device:device,tile:tile,width:36)
                            Text(tile.name).foregroundStyle(Color.primary).lineLimit(1)
                            Spacer()
                            Image(systemName:"ellipsis").foregroundStyle(.secondary)
                        }.contentShape(Rectangle())
                    }
                }
            }
        }.disabled(busy)
        .safeAreaInset(edge:.bottom) {
            if busy || !message.isEmpty {
                VStack {
                    if busy {
                        if let progress {ProgressView(value:progress)} else {ProgressView()}
                    } else {Text(message).font(.footnote)}
                }.padding(.horizontal,20).padding(.vertical,12).beamGlass().padding(.horizontal,20).padding(.bottom,8)
            }
        }
        .navigationTitle(device.name).navigationBarTitleDisplayMode(.inline)
        .toolbar{ToolbarItem(placement:.primaryAction){Button{reload()}label:{Label("Обновить показатели",systemImage:"arrow.clockwise")}.disabled(busy)}}
        .task {reload()}
        .fileImporter(isPresented:$picker,allowedContentTypes:[.data]){result in
            do {transfer(try result.get())} catch {message=error.localizedDescription}
        }
        .alert(action=="remove" ? "Удалить приложение?":"Остановить приложение?",isPresented:$confirm){
            Button("Отмена",role:.cancel){}
            Button(action=="remove" ? "Удалить":"Остановить",role:.destructive){
                if let selected {manage(selected,action)}
            }
        } message:{
            Text((selected?.name ?? "")+" · "+device.name+(action=="remove" ? "\nДанные приложения на устройстве будут удалены.":"\nВоспроизведение может прерваться."))
        }
    }
}
