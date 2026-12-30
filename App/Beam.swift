import SwiftUI

@main struct BeamApp: App {
    var body: some Scene { WindowGroup { Console() } }
}

struct Shortcut: Identifiable {
    let name: String
    let id: String
    init(_ title: String, _ target: String) { name = title; id = target }
}

struct Console: View {
    @State private var stick = false
    @State private var page = 0
    @State private var touch = true
    @State private var message = "Укажи адреса в настройках"
    @State private var projector = ""
    @State private var box = ""
    @State private var pin = ""
    @State private var apps: [Shortcut] = []
    @State private var target = ""
    @State private var origin = CGSize.zero
    @State private var moved = false
    @State private var confirm = false
    let mint = Color(red: 0.49, green: 0.95, blue: 0.80)
    let panel = Color(red: 0.115, green: 0.14, blue: 0.18)
    var links: [Shortcut] {
        stick ? [Shortcut("YouTube","https://www.youtube.com/"),Shortcut("Netflix","https://www.netflix.com/title")] : apps
    }
    var body: some View {
        ZStack {
            Color(red: 0.045, green: 0.06, blue: 0.085).ignoresSafeArea()
            ScrollView {
                VStack(spacing: 16) {
                    HStack {
                        Text("Beam").font(.largeTitle.bold())
                        Spacer()
                        Button("Настройки") { page = 2 }.foregroundColor(mint)
                    }
                    HStack {
                        chip("Проектор", !stick) { select(false) }
                        chip("TV Stick 4K", stick) { select(true) }
                    }
                    Text(message).font(.footnote).foregroundColor(mint).frame(minHeight: 28)
                    if page == 0 { controls }
                    else if page == 1 { library }
                    else { settings }
                    HStack {
                        chip("Пульт", page == 0) { page = 0 }
                        chip("Приложения", page == 1) { page = 1 }
                    }
                }.padding(20).frame(maxWidth: 480)
            }
        }.foregroundColor(.white).buttonStyle(.plain)
        .onAppear {
            #if os(iOS)
            projector = UserDefaults.standard.string(forKey:"projector") ?? ""
            box = UserDefaults.standard.string(forKey:"stick") ?? ""
            if !projector.isEmpty { message = "Проектор · " + projector }
            #else
            message = "Демо · без подключения к сети"
            #endif
        }
    }

    func chip(_ title: String, _ active: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.headline).frame(maxWidth: .infinity).frame(height: 50)
                .foregroundColor(active ? .black : .white)
                .background(active ? mint : panel).cornerRadius(17)
        }
    }
    var controls: some View {
        Group {
            HStack {
                Button(touch ? "Тачпад  ▾" : "Стрелки  ▾") { touch.toggle() }
                Spacer()
                Button(confirm ? "Подтвердить питание" : "Питание") {
                    if confirm { press("power") }
                    confirm.toggle()
                }.foregroundColor(.orange)
            }.frame(height: 40)
            if touch {
                ZStack {
                    RoundedRectangle(cornerRadius: 34).fill(panel)
                    VStack(spacing: 15) {
                        Text("⌃").font(.title)
                        Text("‹       OK       ›").font(.title.bold()).foregroundColor(mint)
                        Text("⌄").font(.title)
                        Text("Свайп для движения · касание для OK").font(.caption)
                    }
                }.frame(height: 230).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                    let x = v.translation.width - origin.width
                    let y = v.translation.height - origin.height
                    if max(abs(x),abs(y)) >= 35 {
                        moved = true
                        origin = v.translation
                        press(abs(x) > abs(y) ? (x > 0 ? "right":"left") : (y > 0 ? "down":"up"))
                    }
                }.onEnded { v in
                    if !moved && max(abs(v.translation.width),abs(v.translation.height)) < 14 { press("enter") }
                    origin = .zero
                    moved = false
                })
            } else {
                VStack(spacing: 12) {
                    chip("↑") { press("up") }
                    HStack {
                        chip("←") { press("left") }
                        chip("OK",true) { press("enter") }
                        chip("→") { press("right") }
                    }
                    chip("↓") { press("down") }
                }.frame(height:230)
            }
            HStack {
                chip("Назад") { press("back") }
                chip("Домой") { press("home") }
                chip("Меню") { press("menu") }
            }
            HStack {
                chip("−") { press("volumedown") }
                Text("Звук проектора").font(.footnote)
                chip("+") { press("volumeup") }
            }
            HStack {
                chip("HDMI 1") { mi("hdmi1") }
                chip("HDMI 2") { mi("hdmi2") }
                if stick { chip("▶ / II") { press("play") } }
                else { chip("Projectivy") { mi("com.spocky.projengmenu", launch:true) } }
            }
        }
    }
    func field(_ title: String, _ value: Binding<String>) -> some View {
        VStack(alignment:.leading) {
            Text(title).font(.footnote).foregroundColor(mint)
            TextField(title,text:value).padding().background(panel).cornerRadius(14)
            #if os(iOS)
                .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.asciiCapable)
            #endif
        }
    }
    var library: some View {
        VStack(spacing:12) {
            if stick {
                Text("Быстрые ссылки · откроются, если приложение поддерживает ссылку.").font(.footnote)
            } else {
                chip("Загрузить с проектора",true) { mi("list") }
            }
            field(stick ? "Ссылка https://" : "Имя пакета Android", $target)
            chip("Открыть") { launch(target) }
            ForEach(links) { item in
                chip(item.name) { launch(item.id) }
            }
        }
    }
    var settings: some View {
        VStack(spacing:12) {
            field("IP проектора · как в MiReco",$projector)
            field("IP стика · Android TV",$box)
            chip("Сохранить адреса",true) {
                #if os(iOS)
                guard (projector.isEmpty || validIP(projector)) && (box.isEmpty || validIP(box)) else {
                    message = "Проверь IPv4-адреса домашней сети"; return
                }
                UserDefaults.standard.set(projector,forKey:"projector")
                UserDefaults.standard.set(box,forKey:"stick")
                apps = []
                message = "Адреса сохранены"
                #else
                message = "Демо · адреса введены"
                #endif
            }
            chip("Новое сопряжение со стиком") {
                stick = true
                #if os(iOS)
                connect(true)
                #else
                message = "Демо · ввод кода"
                #endif
            }
            field("6 знаков с экрана ТВ",$pin)
            chip("Отправить код") {
                #if os(iOS)
                guard pin.utf8.count == 6 && pin.allSatisfy({ $0.isHexDigit }) else {
                    message = "Нужны 6 знаков от 0 до 9 или A–F"; return
                }
                Stick.shared.code(pin.uppercased(),box)
                pin = ""
                #endif
            }
            chip("Подключить ранее сопряжённый стик") { select(true) }
        }
    }
    func select(_ value: Bool) {
        stick = value
        target = ""
        confirm = false
        message = value ? "TV Stick 4K" : "Проектор · " + projector
        #if os(iOS)
        if value { connect(false) }
        #endif
    }
    func press(_ key:String) {
        confirm = false
        if !stick || key.hasPrefix("volume") { mi(key); return }
        #if os(iOS)
        message = Stick.shared.send(key,box) ? "TV Stick · команда отправлена" : "Подключи стик в настройках"
        #else
        message = "Демо · TV Stick · " + key
        #endif
    }
    func launch(_ id:String) {
        if !stick { mi(id,launch:true); return }
        #if os(iOS)
        guard id.hasPrefix("https://"), let url = URL(string:id), url.host != nil else {
            message = "Введи ссылку https://"; return
        }
        message = Stick.shared.send(url.absoluteString,box) ? "Ссылка отправлена" : "Подключи стик"
        #else
        message = "Демо · " + id
        #endif
    }
    func mi(_ key:String,launch:Bool = false) {
        #if os(iOS)
        let host = projector
        guard validIP(host) else { message = "Укажи IP проектора в настройках"; return }
        message = "Запрос к проектору…"
        Xiaomi.shared.request(host,key,launch) { info, list in
            guard host == projector else { return }
            message = info
            if let list = list { apps = list }
        }
        #else
        message = "Демо · Проектор · " + key
        if key == "list" { apps = [Shortcut("Projectivy","com.spocky.projengmenu"),Shortcut("YouTube","com.google.android.youtube.tv")] }
        #endif
    }
    #if os(iOS)
    func connect(_ pair:Bool) {
        guard validIP(box) else { message = "Укажи IP стика в настройках"; return }
        message = "Подключение…"
        Stick.shared.start(box,pair) { info in
            if stick { message = info }
        }
    }
    #endif
}
