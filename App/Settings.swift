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
                Section("Подключение"){
                    Button{draft=home.d}label:{
                        HStack{
                            SourceIcon(kind:home.d.kind)
                            VStack(alignment:.leading,spacing:4){
                                Text("Параметры устройства").font(.headline)
                                Text(home.d.host.isEmpty ? home.room.name : home.room.name+" · "+home.d.host)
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
                }
                Section("Персонализация"){
                    NavigationLink{LayoutEditor(home:home)}label:{Label("Вид пульта",systemImage:"slider.horizontal.3")}
                    Button{library=true}label:{Label("Приложения и порядок",systemImage:"square.grid.2x2.fill")}
                }
            }
            .navigationTitle(home.d.name)
            .toolbar{ToolbarItem(placement:.confirmationAction){Button("Готово"){dismiss()}}}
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
                    LabeledContent("Общая группа",value:Snapshot.shared==nil ? "Недоступна":"Доступна Beam")
                    ForEach(home.dockDevices.filter{$0.kind == .projector && validIP($0.host)}){projector in
                        LabeledContent(projector.name,value:projector.host).textSelection(.enabled)
                        if let port=projector.adbPort,port>0 {
                            LabeledContent("Порт ADB",value:String(port))
                        }
                    }
                } header:{Text("Виджеты")} footer:{
                    Text("Если виджет не видит пульт, удержите его на экране «Домой» и выберите «Изменить виджет». Укажите IP Xiaomi. Для названия видео добавьте порт ADB и подтвердите доступ на проекторе. Очистите IP для автоматического выбора через общую группу.")
                }
                Section {
                    NavigationLink{BeamDiagnostics(home:home)}label:{
                        Label(home.d.kind == .projector ? "Диагностика и HDMI-CEC":"Диагностика",systemImage:"stethoscope")
                    }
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
                if home.appleDevices.isEmpty {ProgressView("Поиск в локальной сети")}
                if choosingApple {Button("Отменить выбор"){choosingApple=false}}
            } else {
                Button("Сменить Apple TV"){choosingApple=true}
            }
        } header:{Label("Сопряжение",systemImage:"appletv")} footer:{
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
        } header:{Label("Сопряжение пульта",systemImage:"appletvremote.gen4")} footer:{
            Text("Для кнопок и тачпада нужен шестизначный код с экрана стика.")
        }
    }
    private var projectorConnection:some View {
        Section {
            Button{originalHost=home.d.host;projector=value}label:{
                HStack{
                    Label("ADB проектора",systemImage:"network")
                    Spacer()
                    Text(value.projectorADB ? "Настроено":"Подключить").font(.subheadline)
                    Image(systemName:"chevron.right").font(.caption)
                }
            }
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
                    TextField("Название",text:$value.name)
                    if value.kind != .apple && value.kind != .console {
                        TextField("Локальный IPv4",text:$value.host).keyboardType(.numbersAndPunctuation)
                            .onChange(of:value.host){_,ip in if home.nearby[value.service] != ip {value.service=""}}
                        ForEach(nearbyChoices,id:\.self){key in
                            Button((key.split(separator:"|").last.map(String.init) ?? key)+" · "+(home.nearby[key] ?? "")){
                                value.host=home.nearby[key] ?? "";value.service=key
                            }
                        }
                    }
                } header:{Label("Устройство",systemImage:value.kind.symbol)} footer:{
                    Text("Комната «"+room.name+"». Название отображается в пульте и виджетах.")
                }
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
                    } header:{Label("Приложения и иконки",systemImage:"square.grid.2x2")} footer:{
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
                    } header:{Label("Вход проектора",systemImage:"cable.connector")} footer:{
                        Text("При выборе устройства Beam переключит проектор на указанный HDMI.")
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
                    if home.consoleID==value.id {home.consoleID=nil}
                    home.house=h;home.connect();dismiss()
                }
            }
            .sheet(item:$projector,onDismiss:syncProjector){p in ProjectorSetup(home:home,device:p)}
            .onChange(of:home.ready){_,ready in if ready {pairing=false;pin=""}}
            .navigationTitle(value.kind.title).navigationBarTitleDisplayMode(.inline)
            .toolbar{
                ToolbarItem(placement:.cancellationAction){Button("Отмена"){dismiss()}}
                ToolbarItem(placement:.confirmationAction){Button("Сохранить"){save()}}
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
                Section {
                    Button{connect()}label:{
                        HStack{
                            if client != nil {ProgressView()}
                            Text(saved?.projectorADB==true ? "Сохранить":"Подключить")
                        }
                    }.disabled(configured==nil || client != nil)
                    if configured==nil {Text("Проверьте локальный IPv4 и порт.").foregroundStyle(.red)}
                    if !message.isEmpty {
                        Text(message).font(.subheadline).foregroundStyle(client==nil ? Color.red:Color.primary)
                    }
                    if client != nil {Button("Отменить подключение"){reset()}}
                }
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
            .onDisappear{reset()}
            .navigationTitle("ADB проектора").navigationBarTitleDisplayMode(.inline)
            .toolbar{ToolbarItem(placement:.confirmationAction){Button("Закрыть"){dismiss()}}}
        }
    }
}


private struct BeamDiagnostics:View {
    @ObservedObject var home:Home
    @State private var running=false
    @State private var result=""
    @State private var report=BeamLog.report
    @State private var copied=false
    @State private var pending:Task<Void,Never>?
    private func test(_ label:String,_ run:@escaping (Device)async throws->String){
        guard !running else{return}
        let device=home.d
        copied=false;running=true;result=""
        BeamLog.add("test: "+label)
        pending=Task { @MainActor in
            defer {running=false;report=BeamLog.report}
            do {
                guard !Task.isCancelled,device.id==home.d.id else{return}
                result=try await run(device)
                BeamLog.add("test: reply")
            } catch {
                BeamLog.add("test: failed")
                result=error.localizedDescription
            }
        }
    }
    private func sendSample(_ text:String){
        test(text=="Beam123" ? "latin":"unicode"){_ in
            try await home.typeText(text)
            return "Проверьте текст в поле на проекторе."
        }
    }
    var body:some View {
        List {
            Section(home.d.name){
                Text(home.status)
                if !home.sourceNotice.isEmpty {Text(home.sourceNotice)}
                if !home.adbStatus.isEmpty {Text(home.adbStatus)}
            }
            if running {ProgressView("Проверяю…")}
            if !result.isEmpty {Text(result).font(.subheadline).textSelection(.enabled)}
            if home.d.kind == .projector {
                Section {
                    Button("Проверить ADB и HDMI-CEC"){
                        test("probe"){device in try await StickADB(device).inspectProjector()}
                    }
                    Button("Открыть настройки проектора"){
                        test("settings"){device in
                            try await StickADB(device).openDeviceSettings()
                            return "Проверьте меню настроек на проекторе."
                        }
                    }
                } header:{Text("HDMI-CEC")} footer:{
                    Text("Если открылись общие настройки, ищите HDMI Control или HDMI 控制 в разделах General (通用设置) и Inputs (输入源). «Нет данных» означает, что прошивка не сообщила статус. Beam не меняет эти параметры.")
                }.disabled(running || !home.d.projectorADB)
                if !home.d.projectorADB {Text("Сначала подключите ADB в параметрах проектора.")}
                Section {
                    Toggle("Латиница через поле Android",isOn:Binding(get:{home.d.textViaField==true},set:{v in home.edit{$0.textViaField=v}}))
                    Button("Ввести Beam123"){sendSample("Beam123")}
                    Button("Ввести «Привет»"){sendSample("Привет")}
                    Button("Найти Beam123 в Google"){
                        test("google"){_ in
                            try await home.searchTV("Beam123")
                            return "Google открыт. Проверьте запрос на экране."
                        }
                    }
                    Button("Найти Beam123 в SmartTube"){
                        test("smarttube"){_ in
                            try await home.searchTV("Beam123",smartTube:true)
                            return "Окно поиска открыто. Проверьте запрос на экране."
                        }
                    }
                } header:{Text("Ввод и поиск")} footer:{
                    Text("Выберите пустое поле на проекторе. Пример может заменить текст и буфер обмена. Если Beam123 не появился, включите другой способ ввода латиницы и повторите тест.")
                }.disabled(running || !home.d.projectorADB)
                Section {
                    Button("Удержание «Домой»"){
                        test("hold HOME direct"){device in
                            try await StickADB(device).projector(.recent)
                            return "Проверьте, открылся ли список недавних приложений."
                        }
                    }
                    Button("Удержание «Меню»"){
                        test("hold MENU direct"){device in
                            try await StickADB(device).projector(.quickMenu)
                            return "Проверьте, появилось ли меню фокуса и 3D."
                        }
                    }
                } header:{Text("Прямые команды ADB")} footer:{
                    Text("Для сравнения с удержанием на пульте. Нажмите один раз.")
                }.disabled(running || !home.d.projectorADB)
                Section {
                    Picker("Способ",selection:Binding(get:{home.d.playbackRoute ?? .remote},set:{v in home.edit{$0.playbackRoute=v}})){
                        ForEach(PlaybackRoute.allCases,id:\.self){route in Text(route.rawValue).tag(route)}
                    }
                    Button("Пауза / продолжить"){
                        test("playback"){device in
                            try await home.projectorPlayback(device)
                            return "Команда отправлена. Проверьте воспроизведение."
                        }
                    }
                } header:{Text("Плеер")} footer:{
                    Text("Запустите видео. Выбранный способ сохраняется для пульта и виджета. Без ADB доступен только MiLink.")
                }.disabled(running)
            }
            Section {
                Button(copied ? "Скопировано":"Скопировать отчёт"){
                    report=BeamLog.report
                    UIPasteboard.general.string=report
                    copied=true
                }
                Text(report).font(.caption.monospaced()).textSelection(.enabled)
                Button("Очистить",role:.destructive){BeamLog.clear();report=BeamLog.report;copied=false;result=""}
            } header:{Text("Последние команды")} footer:{
                Text("Хранятся в памяти до перезапуска. Без IP, голосовых записей и текста запросов.")
            }
        }.navigationTitle("Диагностика").navigationBarTitleDisplayMode(.inline)
        .onDisappear{pending?.cancel()}
    }
}
