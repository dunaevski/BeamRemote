import SwiftUI

@main struct BeamApp: App {
    var body: some Scene { WindowGroup { Console() } }
}

struct Shortcut: Identifiable {
    let name: String
    let id: String
    init(_ title:String,_ package:String) { name = title; id = package }
    static let known = [
        "com.google.android.youtube.tv":"YouTube", "com.netflix.ninja":"Netflix",
        "com.spocky.projengmenu":"Projectivy", "com.spotify.tv.android":"Spotify",
        "com.amazon.amazonvideo.livingroom":"Prime Video", "org.videolan.vlc":"VLC",
        "com.plexapp.android":"Plex", "org.xbmc.kodi":"Kodi",
        "com.apple.atve.androidtv.appletv":"Apple TV", "com.google.android.videos":"Google TV",
        "com.google.android.tvlauncher":"Android TV","com.google.android.tv.settings":"Настройки",
        "ru.kinopoisk.tv":"Кинопоиск","com.disney.disneyplus":"Disney+"
    ]
    static func observed(_ id:String) -> Shortcut {
        Shortcut(known[id] ?? id.split(separator:".").last.map { String($0).capitalized } ?? id,id)
    }
    var symbol:String {
        switch name {
        case "YouTube": return "play.rectangle.fill"
        case "Spotify": return "music.note"
        case "Projectivy": return "house.fill"
        case "Apple TV": return "appletv.fill"
        case "Настройки": return "gearshape.fill"
        default: return "play.square.stack.fill"
        }
    }
}

struct Console: View {
    @State private var stick = false
    @State private var touch = true
    @State private var projector = ""
    @State private var box = ""
    @State private var pin = ""
    @State private var target = ""
    @State private var apps: [Shortcut] = []
    @State private var recent: [Shortcut] = []
    @State private var projectorStatus = "Укажи адрес в настройках"
    @State private var stickStatus = "Укажи адрес в настройках"
    @State private var listStatus = ""
    @State private var projectorVolume = ""
    @State private var stickVolume = ""
    @State private var origin = CGSize.zero
    @State private var moved = false
    @State private var settings = false
    @State private var library = false
    @State private var power = false
    @State private var query = ""
    @State private var address = ""
    @State private var stickAddress = ""
    @State private var problem = ""
    @State private var revision = 0
    @State private var volumeRevision = 0
    @State private var feedback = 0
    @Environment(\.scenePhase) private var phase

    private var device:String { stick ? "Xiaomi TV Stick" : "Проектор" }
    private var status:String { stick ? stickStatus : projectorStatus }
    private var volume:String { stick ? stickVolume : projectorVolume }
    private var shortcuts:[Shortcut] { stick ? recent : apps }
    private var surface:Color { Color(uiColor:.secondarySystemGroupedBackground) }
    private var background:Color { Color(uiColor:.systemGroupedBackground) }

    var body: some View {
        VStack(spacing:0) {
            header
            GeometryReader { geo in
                let h = min(340,max(190,geo.size.height - 400))
                ScrollView {
                    VStack(spacing:14) {
                        pad.frame(height:h)
                        actions
                        audio
                        inputs
                        appStrip
                    }.padding(.horizontal,18).padding(.bottom,12)
                }.scrollBounceBehavior(.basedOnSize)
            }
        }
        .background(background.ignoresSafeArea())
        #if os(iOS)
        .sensoryFeedback(.selection,trigger:feedback)
        #endif
        .onAppear { restore() }
        .onChange(of:phase) { _, value in
            if value == .active && !settings { activate() }
        }
        .sheet(isPresented:$settings) { setup }
        .sheet(isPresented:$library) { catalog }
        .confirmationDialog("Питание · " + device,isPresented:$power,titleVisibility:.visible) {
            Button("Переключить питание",role:.destructive) { press("power") }
            Button("Отмена",role:.cancel) {}
        }
    }

    private var header:some View {
        HStack {
            Button {
                address = projector; stickAddress = box; pin = ""; problem = ""; settings = true
            } label: { Image(systemName:"gearshape").frame(width:44,height:44) }
            .accessibilityLabel("Настройки")
            Spacer(minLength:0)
            Menu {
                Button { choose(false) } label: {
                    Label("Проектор",systemImage:stick ? "videoprojector":"checkmark")
                }
                Button { choose(true) } label: {
                    Label("Xiaomi TV Stick",systemImage:stick ? "checkmark":"tv")
                }
            } label: {
                VStack(spacing:3) {
                    HStack(spacing:6) {
                        Text(device).font(.headline)
                        Image(systemName:"chevron.down.circle.fill").font(.subheadline).foregroundStyle(.secondary)
                    }
                    #if !os(iOS)
                    Text("Демо · без сети").font(.caption)
                    #else
                    Text(status).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    #endif
                }.frame(minHeight:48)
            }.accessibilityHint("Выбрать устройство")
            Spacer(minLength:0)
            Button { power = true } label: {
                Image(systemName:"power").foregroundStyle(.red).frame(width:44,height:44)
            }.accessibilityLabel("Питание")
        }.font(.title3).foregroundStyle(.primary).padding(.horizontal,12).padding(.vertical,8)
    }

    private var pad:some View {
        ZStack {
            RoundedRectangle(cornerRadius:32,style:.continuous).fill(surface)
            if touch {
                ZStack {
                    VStack {
                        Image(systemName:"chevron.compact.up")
                        Spacer()
                        HStack {
                            Image(systemName:"chevron.compact.left")
                            Spacer()
                            Image(systemName:"hand.draw").font(.largeTitle).foregroundStyle(Color.accentColor)
                            Spacer()
                            Image(systemName:"chevron.compact.right")
                        }
                        Spacer()
                        Image(systemName:"chevron.compact.down")
                    }.font(.title2).foregroundStyle(.secondary).padding(16)
                    VStack {
                        Spacer()
                        Text("Касание для OK").font(.caption).foregroundStyle(.secondary)
                    }.padding(.bottom,42)
                }.contentShape(Rectangle())
                .highPriorityGesture(DragGesture(minimumDistance:0,coordinateSpace:.local)
                    .onChanged { v in
                        let x = v.translation.width - origin.width
                        let y = v.translation.height - origin.height
                        if max(abs(x),abs(y)) >= 35 {
                            moved = true; origin = v.translation
                            press(abs(x) > abs(y) ? (x > 0 ? "right":"left") : (y > 0 ? "down":"up"))
                        }
                    }.onEnded { v in
                        if !moved && max(abs(v.translation.width),abs(v.translation.height)) < 14 { press("enter") }
                        origin = .zero; moved = false
                    })
                .accessibilityElement(children:.ignore).accessibilityLabel("Тачпад")
                .accessibilityAddTraits(.isButton).accessibilityAction { press("enter") }
                .accessibilityHint("Для навигации выберите стрелки")
            } else {
                VStack(spacing:4) {
                    direction("up","Вверх")
                    HStack(spacing:28) {
                        direction("left","Влево")
                        Button("OK") { press("enter") }.font(.headline)
                            .frame(width:64,height:64).background(Color.accentColor,in:Circle()).foregroundStyle(.white)
                        direction("right","Вправо")
                    }
                    direction("down","Вниз")
                }
            }
            VStack {
                HStack {
                    Spacer()
                    Button { touch.toggle(); moved = false; origin = .zero } label: {
                        #if os(iOS)
                        Image(systemName:touch ? "dpad":"hand.draw").font(.title3).frame(width:48,height:48)
                        #else
                        Text(touch ? "Стрелки":"Тачпад").font(.caption).padding(10)
                        #endif
                    }.accessibilityLabel(touch ? "Показать стрелки":"Показать тачпад")
                }
                Spacer()
            }.padding(4)
        }
    }
    private func direction(_ key:String,_ title:String) -> some View {
        Button { press(key) } label: {
            Image(systemName:"chevron."+key).font(.title2.bold()).frame(width:58,height:48)
        }.accessibilityLabel(title)
    }
    private func keyButton(_ key:String,_ symbol:String,_ title:String) -> some View {
        Button { press(key) } label: {
            Image(systemName:symbol).font(.title3.weight(.medium))
                .frame(maxWidth:.infinity,minHeight:52).background(surface,in:Capsule())
        }.foregroundStyle(.primary).accessibilityLabel(title)
    }
    private var actions:some View {
        HStack(spacing:10) {
            keyButton("back","chevron.backward","Назад")
            keyButton("home","house.fill","Домой")
            keyButton("menu","line.3.horizontal","Меню")
            if stick { keyButton("play","playpause.fill","Пауза или воспроизведение") }
            else {
                Button { launch("com.spocky.projengmenu") } label: {
                    Image(systemName:"square.grid.2x2.fill").font(.title3)
                        .frame(maxWidth:.infinity,minHeight:52).background(surface,in:Capsule())
                }.accessibilityLabel("Открыть Projectivy")
            }
        }
    }
    private var audio:some View {
        HStack(spacing:2) {
            keyButton("volumedown","minus","Тише")
            VStack(spacing:2) {
                Text(volume.isEmpty ? "Громкость" : "Громкость · " + volume).font(.subheadline.weight(.semibold))
                Text(device).font(.caption).foregroundStyle(.secondary)
            }.frame(maxWidth:.infinity).layoutPriority(1)
            keyButton("volumeup","plus","Громче")
        }.padding(.horizontal,6).background(surface,in:Capsule())
    }
    private var inputs:some View {
        HStack(alignment:.top,spacing:9) {
            source(1,"TV Stick","tv",.blue)
            source(2,"Nintendo Switch","gamecontroller.fill",.red)
            source(3,"Apple TV","appletv.fill",.primary)
        }
    }
    private func source(_ n:Int,_ name:String,_ symbol:String,_ tint:Color) -> some View {
        Button {
            feedback += 1
            mi("hdmi" + String(n),source:n)
        } label: {
            VStack(spacing:4) {
                #if os(iOS)
                Image(systemName:symbol).font(.title2).foregroundStyle(tint).frame(height:28)
                #else
                Image(systemName:n == 2 ? symbol : "play.fill").font(.title2).foregroundStyle(tint).frame(height:28)
                #endif
                Text(name).font(.caption.weight(.semibold)).foregroundStyle(.primary)
                    .minimumScaleFactor(0.82).lineLimit(2).frame(minHeight:30)
                Text("HDMI " + String(n)).font(.caption2).foregroundStyle(.secondary)
            }.frame(maxWidth:.infinity).padding(.vertical,9).background(surface,in:RoundedRectangle(cornerRadius:19))
        }.buttonStyle(.plain).accessibilityHint("Переключить вход проектора")
    }
    private var appStrip:some View {
        VStack(alignment:.leading,spacing:2) {
            Button { query = ""; target = ""; problem = ""; library = true } label: {
                HStack {
                    Text(stick ? "Недавние" : "Приложения").font(.headline).foregroundStyle(Color.primary)
                    Spacer()
                    Text("Все").font(.subheadline)
                    Image(systemName:"chevron.right").font(.caption.bold())
                }.frame(minHeight:44)
            }
            if shortcuts.isEmpty {
                Text(stick ? "Открой приложение на стике, и оно появится здесь." : listStatus)
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                ScrollView(.horizontal,showsIndicators:false) {
                    HStack(spacing:8) {
                        ForEach(shortcuts.prefix(12)) { item in
                            Button { launch(item.id) } label: {
                                Label(item.name,systemImage:item.symbol).font(.subheadline.weight(.medium))
                                    .padding(.horizontal,14).frame(minHeight:48).background(surface,in:Capsule())
                            }
                        }
                    }
                }
            }
        }
    }
    private var catalog:some View {
        NavigationStack {
            List {
                if stick {
                    Section {
                        Button("Все приложения на экране ТВ") { press("apps"); library = false }
                        Button("YouTube") { launch("https://www.youtube.com/") }
                        Button("Netflix") { launch("https://www.netflix.com/title") }
                    } footer: {
                        Text("Стик сообщает открытые приложения. Их история остаётся на iPhone. Запуск зависит от поддержки ссылок на стике.")
                    }
                } else {
                    Section {
                        Button("Обновить список") { loadApps() }
                        Text(listStatus).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Section("Открыть вручную") {
                    TextField(stick ? "Ссылка https:// или пакет":"Имя пакета Android",text:$target)
                        .autocorrectionDisabled().textInputAutocapitalization(.never).keyboardType(.asciiCapable)
                    Button("Открыть") { launch(target) }.disabled(target.isEmpty)
                    if !problem.isEmpty { Text(problem).foregroundStyle(.red) }
                }
                Section(stick ? "Недавние на стике":"На проекторе") {
                    ForEach(shortcuts.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || $0.id.localizedCaseInsensitiveContains(query) }) { item in
                        Button { launch(item.id) } label: {
                            Label {
                                VStack(alignment:.leading) {
                                    Text(item.name).foregroundStyle(Color.primary)
                                    Text(item.id).font(.caption).foregroundStyle(.secondary)
                                }
                            } icon: { Image(systemName:item.symbol) }
                        }
                    }
                    if stick && !recent.isEmpty {
                        Button("Очистить историю",role:.destructive) {
                            recent = []
                            UserDefaults.standard.removeObject(forKey:"recent." + box)
                        }
                    }
                }
            }
            .searchable(text:$query,prompt:"Название или пакет")
            .navigationTitle(stick ? "TV Stick":"Приложения")
            .toolbar { ToolbarItem(placement:.confirmationAction) { Button("Готово") { library = false } } }
        }
    }
    private var setup:some View {
        NavigationStack {
            Form {
                Section {
                    TextField("IP проектора",text:$address).keyboardType(.decimalPad)
                    TextField("IP стика",text:$stickAddress).keyboardType(.decimalPad)
                    if !problem.isEmpty { Text(problem).foregroundStyle(.red) }
                } header: { Text("Адреса устройств") } footer: {
                    Text("Для проектора укажи адрес из MiReco. Оба устройства должны быть в одной сети с iPhone.")
                }
                Section("Android TV") {
                    Text(stickStatus).font(.subheadline)
                    Button("Подключить стик") { configure(false) }
                    Button("Новое сопряжение") { configure(true) }
                    TextField("Код с экрана ТВ",text:$pin).keyboardType(.asciiCapable)
                        .autocorrectionDisabled().textInputAutocapitalization(.characters)
                    Button("Отправить код") { Stick.shared.code(pin.uppercased(),box); pin = "" }
                        .disabled(pin.utf8.count != 6 || !pin.allSatisfy { $0.isHexDigit } || box != stickAddress)
                }
                Section("Управление") {
                    Toggle("Тачпад",isOn:$touch)
                    Text("Громкость меняется на выбранном устройстве. HDMI всегда переключает вход проектора.").font(.footnote)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Настройки").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("Закрыть") { settings = false } }
                ToolbarItem(placement:.confirmationAction) {
                    Button("Готово") {
                        if save() { settings = false; activate() }
                    }
                }
            }
        }
    }
    private func restore() {
        let defaults = UserDefaults.standard
        projector = defaults.string(forKey:"projector") ?? ""
        box = defaults.string(forKey:"stick") ?? ""
        #if !os(iOS)
        box = "TV Stick"
        projector = "MiReco"
        #endif
        stick = defaults.bool(forKey:"selectedStick")
        restoreRecent()
        Stick.shared.onState = { ip, package, level, maximum in
            guard ip == box else { return }
            if let level, let maximum { stickVolume = "\(level)/\(maximum)" }
            if let package, validPackage(package) {
                recent.removeAll { $0.id == package }
                recent.insert(Shortcut.observed(package),at:0)
                recent = Array(recent.prefix(30))
                UserDefaults.standard.set(recent.map(\.id),forKey:"recent." + ip)
            }
        }
        activate()
    }
    private func restoreRecent() {
        recent = (UserDefaults.standard.stringArray(forKey:"recent." + box) ?? []).map(Shortcut.observed)
    }
    private func save() -> Bool {
        guard (address.isEmpty || validIP(address)),(stickAddress.isEmpty || validIP(stickAddress)) else {
            problem = "Проверь IPv4-адреса домашней сети"; return false
        }
        problem = ""
        if box != stickAddress {
            box = stickAddress; stickVolume = ""; stickStatus = "Нет подключения"; restoreRecent()
        }
        if projector != address {
            projector = address; projectorVolume = ""; apps = []; revision += 1
        }
        UserDefaults.standard.set(projector,forKey:"projector")
        UserDefaults.standard.set(box,forKey:"stick")
        return true
    }
    private func configure(_ pair:Bool) {
        guard save() else { return }
        guard !box.isEmpty else { problem = "Укажи IP стика"; return }
        stick = true
        UserDefaults.standard.set(true,forKey:"selectedStick")
        connect(pair)
    }
    private func choose(_ value:Bool) {
        stick = value
        UserDefaults.standard.set(value,forKey:"selectedStick")
        problem = ""; target = ""; power = false; origin = .zero; moved = false
        activate()
    }
    private func activate() {
        if stick {
            if box.isEmpty { stickStatus = "Укажи IP стика в настройках" }
            else if Stick.shared.connected(box) { stickStatus = "Подключён" }
            else { connect(false) }
        } else {
            loadApps()
            readVolume()
        }
    }
    private func connect(_ pair:Bool) {
        let ip = box
        stickVolume = ""; stickStatus = "Подключение…"
        Stick.shared.start(ip,pair) { info in
            if box == ip { stickStatus = info }
        }
    }
    private func readVolume() {
        let ip = projector
        volumeRevision += 1
        let token = volumeRevision
        Xiaomi.shared.volume(ip) { level in
            if ip == projector && token == volumeRevision { projectorVolume = level.map { String($0) } ?? "" }
        }
    }
    private func loadApps() {
        let ip = projector
        guard validIP(ip) else {
            projectorStatus = "Укажи IP в настройках"; listStatus = "Сначала добавь проектор в настройках."; return
        }
        revision += 1
        let token = revision
        listStatus = "Загружаю приложения…"
        projectorStatus = "Подключение…"
        Xiaomi.shared.request(ip,"list",false) { info, list in
            guard token == revision, ip == projector else { return }
            listStatus = info
            if let list {
                apps = list
                projectorStatus = "Подключён"
            } else { projectorStatus = "Список недоступен" }
        }
    }
    private func press(_ key:String) {
        feedback += 1
        if stick {
            stickStatus = Stick.shared.send(key,box) ? "Подключён":"Подключи стик в настройках"
        } else { mi(key) }
    }
    private func mi(_ key:String,launch:Bool = false,source:Int? = nil) {
        let ip = projector
        guard validIP(ip) else {
            if stick { stickStatus = "Для HDMI укажи IP проектора" }
            else { projectorStatus = "Укажи IP в настройках" }
            return
        }
        Xiaomi.shared.request(ip,key,launch) { info,_ in
            guard ip == projector else { return }
            let success = info == "Проектор · запрос отправлен"
            projectorStatus = success ? "Подключён":info
            if let source {
                if success { choose(source == 1) }
                else if stick { stickStatus = "Проектор не переключил HDMI" }
            }
            if key.hasPrefix("volume") { readVolume() }
        }
    }
    private func validPackage(_ id:String) -> Bool {
        id.range(of:"^[A-Za-z0-9_]+([.][A-Za-z0-9_]+)+$",options:.regularExpression) != nil
    }
    private func launch(_ id:String) {
        problem = ""
        if stick {
            let links = ["com.google.android.youtube.tv":"https://www.youtube.com/",
                         "com.netflix.ninja":"https://www.netflix.com/title",
                         "com.spotify.tv.android":"https://open.spotify.com/"]
            let raw = validPackage(id) ? (links[id] ?? "market://details?id=" + id) : id
            guard let url = URL(string:raw),url.host != nil,
                  url.scheme == "https" || (validPackage(id) && url.scheme == "market") else {
                problem = "Укажи ссылку https:// или имя пакета"; return
            }
            stickStatus = Stick.shared.send(url.absoluteString,box) ? "Ссылка отправлена":"Проверь подключение и ссылку"
        } else {
            guard validPackage(id) else { problem = "Проверь имя пакета"; return }
            mi(id,launch:true)
        }
        library = false
    }
}

#if !os(iOS)
// The WebAssembly preview has no access to the user's home network.
func validIP(_ host:String) -> Bool { true }
final class Xiaomi {
    static let shared = Xiaomi()
    var level = 24
    func volume(_ host:String, done:@escaping (Int?) -> Void) { done(level) }
    func request(_ host:String,_ key:String,_ launch:Bool, done:@escaping (String,[Shortcut]?) -> Void) {
        if key == "volumeup" { level = min(100,level+1) }
        if key == "volumedown" { level = max(0,level-1) }
        done("Проектор · запрос отправлен",key == "list" ?
            ["com.spocky.projengmenu","com.google.android.youtube.tv","org.videolan.vlc"].map(Shortcut.observed) : nil)
    }
}
final class Stick {
    static let shared = Stick()
    var onState: ((String,String?,Int?,Int?) -> Void)?
    var level = 8
    func connected(_ ip:String) -> Bool { false }
    func start(_ ip:String,_ pair:Bool,_ update:@escaping (String)->Void) {
        update("Демо · без подключения")
        onState?(ip,"com.netflix.ninja",level,15)
        onState?(ip,"com.spotify.tv.android",level,15)
    }
    func send(_ key:String,_ ip:String) -> Bool {
        if key == "volumeup" { level = min(15,level+1) }
        if key == "volumedown" { level = max(0,level-1) }
        onState?(ip,nil,level,15)
        return true
    }
    func code(_ pin:String,_ ip:String) {}
}
#endif
