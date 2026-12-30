import SwiftUI
import UniformTypeIdentifiers
import ItsytvCore

struct RemoteSettings:View {
    @ObservedObject var home:Home
    @Environment(\.dismiss) private var dismiss
    @State private var draft:Device?
    @State private var projector:Device?
    @State private var pairing=false
    @State private var pin=""
    @State private var library=false
    var body:some View {
        NavigationStack {
            List {
                if let p=home.linkedProjector {
                    Section {
                        Button{projector=p}label:{
                            HStack{
                                Label("ADB проектора",systemImage:"videoprojector")
                                Spacer()
                                Text(p.projectorADB ? "Проверить":"Подключить").font(.subheadline)
                                Image(systemName:"chevron.right").font(.caption)
                            }
                        }
                    } footer:{Text("Для HDMI 3 и удержания кнопок «Домой» и «Меню»")}
                }
                Section("Подключение"){
                    Button{draft=home.d}label:{
                        HStack{
                            SourceIcon(kind:home.d.kind)
                            VStack(alignment:.leading,spacing:4){
                                Text("Параметры устройства").font(.headline)
                                Text(home.room.name+" · "+(home.d.host.isEmpty ? "Настроить":home.d.host))
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName:"chevron.right").foregroundStyle(.secondary)
                        }
                    }.buttonStyle(.plain)
                    HStack{
                        Circle().fill(home.ready ? Color.green:Color.orange).frame(width:9,height:9)
                        Text(home.status).font(.subheadline)
                        Spacer()
                        Button{home.connect()}label:{Image(systemName:"arrow.clockwise").frame(width:44,height:44)}
                            .buttonStyle(.borderless).accessibilityLabel("Подключить заново")
                    }
                    if home.d.kind == .stick {
                        if home.d.usesADB {
                            StickIcons(home:home)
                            Button("Обновить список по ADB"){home.reload()}.disabled(home.loading)
                        }
                        Button{pin="";pairing=true;home.connect(pair:true)}label:{Label("Сопрячь пульт со стиком",systemImage:"link")}
                    }
                    if home.d.kind == .apple {
                        DisclosureGroup("Найти Apple TV",isExpanded:$pairing){
                            ForEach(home.appleDevices){tv in Button(tv.name){home.apple(tv)}}
                            if home.appleDevices.isEmpty {Text("Поиск Apple TV в локальной сети…").font(.footnote)}
                        }
                    }
                    if (home.d.kind == .stick && pairing) || home.applePairing {
                        TextField("Код с экрана ТВ",text:$pin).keyboardType(.asciiCapable).autocorrectionDisabled().textInputAutocapitalization(.characters)
                        Button("Отправить код"){home.pin(pin);pin="";pairing=false}
                            .disabled(home.d.kind == .apple ? (pin.count != 4 || !pin.allSatisfy{$0.isNumber}):(pin.utf8.count != 6 || !pin.allSatisfy{$0.isHexDigit}))
                    }
                }
                Section("Персонализация"){
                    NavigationLink{LayoutEditor(home:home)}label:{Label("Вид пульта",systemImage:"slider.horizontal.3")}
                    Button{library=true}label:{Label("Приложения и порядок",systemImage:"square.grid.2x2.fill")}
                }
            }
            .navigationTitle(home.d.name)
            .onChange(of:home.d.id){_,_ in pairing=false;pin=""}
            .toolbar{ToolbarItem(placement:.confirmationAction){Button("Готово"){dismiss()}}}
            .sheet(item:$projector){p in ProjectorSetup(home:home,device:p)}
            .sheet(isPresented:$library){Library(home:home)}
            .sheet(item:$draft){value in DeviceEditor(home:home,value:value)}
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
    var body:some View {
        NavigationStack {
            List {
                Section("Дом"){
                    NavigationLink{roomList}label:{
                        Label("Комнаты и устройства",systemImage:"house.fill")
                    }
                    NavigationLink{BackupScreen(home:home)}label:{Label("Резервная копия",systemImage:"externaldrive.fill")}
                }
                Section {
                    LabeledContent("Данные виджета",value:Snapshot.shared==nil ? "Нет доступа":"Доступны")
                } header:{Text("Виджеты")} footer:{
                    Text(Snapshot.shared==nil ? "Команды открывают последний пульт. Для названий и комнат в GBox сохраните расширение и общую App Group в обоих профилях.":"Beam сохраняет состояние при подключении. Виджет показывает давность данных и открывает Beam для выполнения команд.")
                }
                Section("О приложении"){
                    LabeledContent("Версия",value:Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "—")
                    LabeledContent("Сборка",value:Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String ?? "—")
                    Text(Bundle.main.bundleIdentifier ?? "").font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
            .navigationTitle("Общие настройки")
            .toolbar{ToolbarItem(placement:.confirmationAction){Button("Готово"){dismiss()}}}
            .sheet(item:$draft){value in DeviceEditor(home:home,value:value)}
            .sheet(isPresented:$newRoom){
                NavigationStack{
                    Form{
                        TextField("Название комнаты",text:$roomName)
                        if rename==nil {
                            Picker("Первое устройство",selection:$firstKind){ForEach(Kind.allCases.filter{$0 != .console}){k in Text(k.title).tag(k)}}
                        }
                    }.navigationTitle("Комната")
                    .toolbar{
                        Button("Сохранить"){
                            if let id=rename,let i=home.house.rooms.firstIndex(where:{$0.id==id}) {
                                home.house.rooms[i].name=roomName;home.snapshot(home.ready)
                            } else {
                                let d=Device(firstKind)
                                home.house.rooms.append(Room(name:roomName,devices:[d]))
                                home.select(d.id)
                            }
                            newRoom=false
                        }.disabled(roomName.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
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
    private var roomList:some View {
        List {
                ForEach(home.house.rooms){r in
                    Section {
                        ForEach(r.devices){item in
                            Button {
                                if item.kind == .console {draft=item}
                                else {home.select(item.id);dismiss()}
                            }label:{
                                HStack{
                                    Label(item.name,systemImage:item.kind.symbol).foregroundStyle(Color.primary)
                                    Spacer()
                                    if item.kind == .console {Image(systemName:"chevron.right")}
                                    else if item.id==home.d.id {Image(systemName:"checkmark")}
                                }.contentShape(Rectangle())
                            }
                        }
                        if r.id==home.room.id {
                            Menu("Добавить устройство"){
                                ForEach(Kind.allCases){ k in Button(k.title){draft=Device(k)} }
                            }
                        }
                    } header:{
                        HStack{
                            Text(r.name); Spacer()
                            Menu {
                                Button("Переименовать"){roomName=r.name;rename=r.id;newRoom=true}
                                if home.house.rooms.count>1 {
                                    Button("Удалить комнату",role:.destructive){removeRoom=r.id;confirmRemove=true}
                                }
                            }label:{Image(systemName:"ellipsis.circle").frame(width:44,height:44)}
                        }
                    }
                }
                Button{roomName="";rename=nil;newRoom=true}label:{Label("Добавить комнату",systemImage:"plus.circle.fill")}
        }.navigationTitle("Комнаты и устройства").navigationBarTitleDisplayMode(.inline)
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
    @Environment(\.dismiss) var dismiss
    var index:Int { home.house.rooms.firstIndex{$0.devices.contains{ $0.id==value.id }} ?? home.house.rooms.firstIndex{$0.id==home.room.id} ?? 0 }
    var room:Room { home.house.rooms[index] }
    var exists:Bool {room.devices.contains{$0.id==value.id}}
    var body:some View {
        NavigationStack{
            Form{
                Section(room.name){
                    TextField("Название",text:$value.name)
                    if value.kind != .apple && value.kind != .console {
                        TextField("Локальный IPv4",text:$value.host).keyboardType(.numbersAndPunctuation)
                            .onChange(of:value.host){_,ip in if home.nearby[value.service] != ip {value.service=""}}
                        ForEach(home.nearby.keys.sorted().filter(matches),id:\.self){key in
                            Button((key.split(separator:"|").last.map(String.init) ?? key)+" · "+(home.nearby[key] ?? "")){
                                value.host=home.nearby[key] ?? "";value.service=key
                            }
                        }
                    }
                    if value.kind == .apple {Text("Сохраните устройство и выберите Apple TV в списке обнаруженных устройств.").font(.footnote)}
                }
                if value.kind == .stick {
                    Section {
                        Toggle("Приложения через ADB",isOn:Binding(
                            get:{value.usesADB},
                            set:{on in
                                value.adbPort=on ? 5555:nil
                                if on && value.adbIcons==nil {value.adbIcons=true}
                                port=on ? "5555":""
                            }))
                        if value.usesADB {
                            Toggle("Названия и иконки со стика",isOn:Binding(
                                get:{value.adbIcons==true},set:{value.adbIcons=$0}))
                            Text("Для чтения иконок Beam временно запускает BeamCatalog через ADB без установки APK. После завершения файл удаляется.").font(.footnote).foregroundStyle(.secondary)
                            HStack{
                                Text("Порт")
                                TextField("5555",text:$port).keyboardType(.numberPad).multilineTextAlignment(.trailing)
                            }
                        }
                    } header:{Text("TV Stick без APK")} footer:{
                        Text("Включите сетевую отладку на стике, сохраните и подтвердите ключ Beam на телевизоре. Только классический ADB в доверенной сети. Порт сопряжения по коду не поддерживается.")
                    }.onAppear{if port.isEmpty,let n=value.adbPort {port=String(n)}}
                }
                if value.helper && !value.usesADB {
                    Section {
                        SecureField("Код из Beam TV",text:$code).textInputAutocapitalization(.characters).autocorrectionDisabled()
                        if (try? Vault.read(value.id.uuidString)) != nil {Toggle("Удалить сохранённый код",isOn:$forget)}
                    } header:{Text("Beam TV")} footer:{
                        Text("Откройте Beam TV на телевизоре и введите 32 символа. Для стика это дополнение к обычному сопряжению, для Яндекс ТВ — основной способ подключения.")
                    }
                }
                if value.kind != .projector {
                    Section("Вход проектора"){
                        Picker("Проектор",selection:$value.receiver){
                            Text("Независимо").tag(nil as UUID?)
                            ForEach(room.devices.filter{$0.kind == .projector}){d in Text(d.name).tag(Optional(d.id))}
                        }
                        if value.receiver != nil {
                            Picker("HDMI",selection:$value.input){ForEach(1...3,id:\.self){n in Text("HDMI \(n)").tag(n)}}
                        }
                    }.onChange(of:value.receiver){_,id in value.input=id==nil ? 0:max(1,value.input)}
                }
                if !error.isEmpty {Text(error).foregroundStyle(.red)}
                if exists {Button("Удалить устройство",role:.destructive){deleting=true}}
            }
            .confirmationDialog("Удалить устройство?",isPresented:$deleting,titleVisibility:.visible){
                Button("Удалить",role:.destructive){
                    var h=home.house
                    h.rooms[index].devices.removeAll{$0.id==value.id}
                    for i in h.rooms[index].devices.indices where h.rooms[index].devices[i].receiver==value.id {
                        h.rooms[index].devices[i].input=0;h.rooms[index].devices[i].receiver=nil
                    }
                    guard h.valid else{error="Добавьте другое устройство или удалите комнату";return}
                    home.house=h;home.connect();dismiss()
                }
            }
            .navigationTitle(value.kind.title).navigationBarTitleDisplayMode(.inline)
            .toolbar{
                ToolbarItem(placement:.cancellationAction){Button("Отмена"){dismiss()}}
                ToolbarItem(placement:.confirmationAction){Button("Сохранить"){save()}}
            }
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
        if exists {h.edit(value.id){$0=value}} else {h.rooms[index].devices.append(value)}
        guard h.valid else {error="Этот HDMI уже занят. Выберите другой вход.";return}
        do {
            if !value.usesADB && !code.isEmpty {
                guard let bytes=CodeFormat.parse(code) else{error="Нужно 32 символа 0–9 и A–F";return}
                try Vault.write(bytes,value.id.uuidString)
            } else if !value.usesADB && forget {Vault.remove(value.id.uuidString)}
        } catch {self.error=error.localizedDescription;return}
        home.house=h;home.select(value.id);dismiss()
    }
}

struct LayoutEditor:View {
    @ObservedObject var home:Home
    var body:some View {
        List {
            Section(home.d.name){
                ForEach(home.d.sections.filter{$0 != "Входы"},id:\.self){s in
                    Toggle(s,isOn:Binding(get:{!home.d.disabled.contains(s)},set:{show in
                        home.edit{d in if show{d.disabled.remove(s)}else{d.disabled.insert(s)}}
                    }))
                }.onMove{a,b in home.edit{$0.sections.removeAll{$0=="Входы"};$0.sections.move(fromOffsets:a,toOffset:b)}}
            }
            Section("Кнопки"){
                ForEach(home.d.buttons){button in
                    Toggle(button.title,isOn:Binding(get:{!home.d.disabled.contains(button.id)},set:{show in
                        home.edit{d in if show{d.disabled.remove(button.id)}else{d.disabled.insert(button.id)}}
                    }))
                }.onMove{a,b in
                    var items=home.d.buttons
                    items.move(fromOffsets:a,toOffset:b)
                    home.edit{$0.buttonOrder=items.map(\.id)}
                }
            }
        }.toolbar{EditButton()}.navigationTitle("Вид пульта").onDisappear{home.snapshot(home.ready)}
    }
}

struct Archive:FileDocument {
    static var readableContentTypes:[UTType]{[.data]}
    var data:Data
    init(_ data:Data){self.data=data}
    init(configuration:ReadConfiguration)throws{data=configuration.file.regularFileContents ?? Data()}
    func fileWrapper(configuration:WriteConfiguration)throws->FileWrapper {FileWrapper(regularFileWithContents:data)}
}
struct BackupScreen:View {
    @ObservedObject var home:Home
    @State private var password=""
    @State private var document:Archive?
    @State private var exporting=false
    @State private var importing=false
    @State private var message=""
    @State private var legacy=false
    @State private var legacyIdentity:TVIdentity?
    @State private var importLegacy=false
    @State private var pending:Backup?
    @State private var confirm=false
    var body:some View {
        Form{
            Section {
                SecureField("Пароль от 10 символов",text:$password)
                Button("Создать копию"){
                    do {document=Archive(try Backup(home.house).seal(password));exporting=true}
                    catch {message=error.localizedDescription}
                }.disabled(password.count<10)
                Button("Восстановить из файла"){importing=true}.disabled(password.count<10)
            }footer:{Text("Сохраните файл в «Файлы» до удаления Beam. Он содержит адреса, настройки и ключи подключений. При утере пароля восстановить его нельзя.")}
            Section {
                Button("Импортировать client.p12 из Beam 1.1"){legacy=true}
                    .fileImporter(isPresented:$legacy,allowedContentTypes:[.data]){ result in
                        do {
                            let url=try result.get()
                            let scoped=url.startAccessingSecurityScopedResource()
                            defer{if scoped{url.stopAccessingSecurityScopedResource()}}
                            guard (try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0)<100_000 else{throw TVIdentity.failure}
                            legacyIdentity=try TVIdentity.legacy(Data(contentsOf:url))
                            importLegacy=true
                        } catch {message="Выберите исходный client.p12 из вашей сборки Beam 1.1"}
                    }
                    .confirmationDialog("Заменить ключ стика прежним ключом?",isPresented:$importLegacy,titleVisibility:.visible){
                        Button("Заменить ключ",role:.destructive){
                            guard let id=legacyIdentity else{return}
                            do {
                                _=try id.install()
                                try Vault.write(JSONEncoder().encode(id),"identity")
                                message="Ключ стика восстановлен";home.connect()
                            } catch {message=error.localizedDescription}
                            legacyIdentity=nil
                        }
                    }
            } footer:{Text("Только для перехода с версии 1.1. Используйте свой файл из папки прежней сборки. Не отправляйте его другим людям.")}
            Text(message)
        }.navigationTitle("Резервная копия")
        .fileExporter(isPresented:$exporting,document:document,contentType:.data,defaultFilename:"Beam.beam"){result in
            do {_=try result.get();message="Копия сохранена";password=""}catch{message=error.localizedDescription}
        }
        .fileImporter(isPresented:$importing,allowedContentTypes:[.data]){ result in
            do{
                let url=try result.get()
                let scoped=url.startAccessingSecurityScopedResource()
                defer{if scoped{url.stopAccessingSecurityScopedResource()}}
                guard (try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0)<16_000_000 else{throw TVIdentity.failure}
                pending=try Backup.open(Data(contentsOf:url),password);confirm=true
            } catch {message="Не удалось открыть копию. Проверьте пароль и файл."}
        }
        .confirmationDialog("Заменить текущие комнаты и сопряжения?",isPresented:$confirm,titleVisibility:.visible){
            Button("Восстановить",role:.destructive){
                guard let b=pending else{return}
                do {home.disconnect();try b.restore();home.house=b.house;home.connect();password="";pending=nil;message="Восстановлено"}
                catch{message=error.localizedDescription;home.connect()}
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
    @State private var icons:Bool
    @State private var client:StickADB?
    @State private var message=""
    @State private var passed=false
    @State private var failed=false

    init(home:Home,device:Device){
        self.home=home;self.device=device
        _host=State(initialValue:device.host)
        _port=State(initialValue:String(device.adbPort ?? 5555))
        _useAppSwitch=State(initialValue:device.useAppSwitch==true)
        _launcher=State(initialValue:device.preferProjectivyHDMI3==true)
        _icons=State(initialValue:device.adbIcons==true)
    }
    private var saved:Device? {
        home.house.rooms.flatMap(\.devices).first{$0.id==device.id && $0.kind == .projector}
    }
    private var configured:Device? {
        guard var p=saved,validIP(host),let number=UInt16(port),number>0 else{return nil}
        if p.host != host {p.service=""}
        p.useAppSwitch=useAppSwitch
        p.host=host;p.adbPort=number;p.preferProjectivyHDMI3=launcher;p.adbIcons=icons
        return p
    }
    private func reset(){
        client?.cancel();client=nil;message="";failed=false;passed=false
    }
    private func run(_ action:ProjectorCommand?=nil){
        guard let p=configured,client==nil else{return}
        failed=false
        let link:StickADB
        do {link=try StickADB(p)} catch {message=error.localizedDescription;failed=true;return}
        client=link
        message="Ожидание ответа. Если на проекторе появился запрос, разрешите подключение Beam."
        Task { @MainActor in
            defer {if client===link {client=nil}}
            do {
                if let action {try await link.projector(action)}
                else {try await link.verifyProjector()}
                guard client===link,saved != nil else{return}
                if action==nil {
                    home.house.edit(device.id){current in
                        current.useAppSwitch=p.useAppSwitch
                        current.host=p.host;current.service=p.service;current.adbPort=p.adbPort
                        current.preferProjectivyHDMI3=launcher;current.adbIcons=icons
                    }
                    home.sourceNotice=""
                    passed=true
                    message="ADB проектора подключён. Параметры сохранены."
                    if home.d.id==device.id && home.console==nil {home.connect()}
                } else {
                    message="Проектор принял команду. Проверьте результат на экране."
                }
            } catch {
                guard client===link else{return}
                failed=true;message=error.localizedDescription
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
                    Text("Включите сетевую отладку на самом проекторе в доверенной сети. Нужен классический ADB, обычно на порту 5555. Порт MiReCo 6095 оставьте без изменений.")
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
                Section {
                    Button{run()}label:{
                        HStack{
                            if client != nil {ProgressView()}
                            Text("Подключить и сохранить")
                        }
                    }.disabled(configured==nil || client != nil)
                    if configured==nil {Text("Проверьте локальный IPv4 и порт.").foregroundStyle(.red)}
                    if !message.isEmpty {
                        Text(message).font(.subheadline).foregroundStyle(failed ? Color.red:Color.primary)
                    }
                    if client != nil {Button("Отменить проверку"){reset()}}
                }
                if passed {
                    Section("Проверить на проекторе"){
                        Button("Удержание «Домой»"){run(.recent)}
                        Button("Удержание «Меню»"){run(.quickMenu)}
                        Button("Переключить на HDMI 3"){run(.hdmi3)}
                    }.disabled(client != nil)
                }
                Section {
                    Toggle("Иконки через ADB",isOn:$icons)
                } footer:{Text("Для иконок Beam временно запускает BeamCatalog без установки APK. Сохраните изменения кнопкой подключения.")}
                if saved?.projectorADB==true {
                    Button("Отключить ADB в Beam",role:.destructive){
                        reset()
                        home.house.edit(device.id){$0.adbPort=nil}
                        if home.d.id==device.id {home.connect()}
                        dismiss()
                    }
                }
            }
            .onChange(of:host){_,_ in reset()}
            .onChange(of:port){_,_ in reset()}
            .onChange(of:useAppSwitch){_,_ in reset()}
            .onChange(of:launcher){_,_ in reset()}
            .onChange(of:icons){_,_ in reset()}
            .onDisappear{reset()}
            .navigationTitle("ADB проектора").navigationBarTitleDisplayMode(.inline)
            .toolbar{ToolbarItem(placement:.confirmationAction){Button("Готово"){dismiss()}}}
        }
    }
}

struct StickIcons:View {
    @ObservedObject var home:Home
    var body:some View {
        Toggle("Иконки со стика",isOn:Binding(
            get:{home.d.adbIcons==true},set:{home.setStickIcons($0)}))
        Text("Для чтения иконок Beam временно запускает BeamCatalog через ADB без установки APK.")
            .font(.footnote).foregroundStyle(.secondary)
        if !home.adbStatus.isEmpty {Text(home.adbStatus).font(.footnote)}
    }
}
