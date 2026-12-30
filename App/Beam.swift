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

import ItsytvCore
import UniformTypeIdentifiers

enum RemoteButton:String,Identifiable,CaseIterable {
    case back,home,menu,play,projectivy
    var id:String{rawValue}
    var title:String {
        switch self {
        case .back:return "Назад"
        case .home:return "Домой"
        case .menu:return "Меню"
        case .play:return "Пауза или воспроизведение"
        case .projectivy:return "Projectivy"
        }
    }
    var symbol:String {
        switch self {
        case .back:return "chevron.backward"
        case .home:return "house.fill"
        case .menu:return "line.3.horizontal"
        case .play:return "playpause.fill"
        case .projectivy:return "square.grid.2x2.fill"
        }
    }
}
extension Device {
    var buttons:[RemoteButton] {
        let defaults:[RemoteButton]
        switch kind {
        case .stick:defaults=[.back,.home,.menu,.play]
        case .projector:defaults=[.back,.home,.menu,.projectivy]
        default:defaults=[.back,.home,.play]
        }
        let order=(buttonOrder ?? []).compactMap{RemoteButton(rawValue:$0)}.filter{defaults.contains($0)}
        return order+defaults.filter{!order.contains($0)}
    }
}

struct Console:View {
    @StateObject private var home=Home.shared
    @Environment(\.scenePhase) private var phase
    @State private var power=false
    @State private var settings=false
    @State private var library=false
    @State private var feedback=0
    @State private var moved=false
    @State private var origin=CGSize.zero
    private var surface:Color {Color(uiColor:.secondarySystemGroupedBackground)}
    private var touch:Bool {home.d.touch}
    private func press(_ cmd:String){feedback += 1;home.press(cmd)}
    var body:some View {
        VStack(spacing:0){
            header
            GeometryReader { geo in
                ScrollView {
                    VStack(spacing:14){
                        if !home.ready {
                            Button { settings=true } label:{
                                Label(home.status,systemImage:"network").font(.subheadline)
                                    .frame(maxWidth:.infinity,minHeight:44).background(surface,in:Capsule())
                            }
                        }
                        pad.frame(height:min(350,max(200,geo.size.height - 430)))
                        ForEach(home.d.sections,id:\.self){section in
                            if !home.d.disabled.contains(section) {
                                switch section {
                                case "Громкость":audio
                                case "Входы":inputs
                                case "Приложения":strip
                                case "Кнопки":actions
                                default:EmptyView()
                                }
                            }
                        }
                    }.frame(maxWidth:510).padding(.horizontal,18).padding(.bottom,20).frame(maxWidth:.infinity)
                }.scrollBounceBehavior(.basedOnSize)
            }
        }
        .background(Color(uiColor:.systemGroupedBackground).ignoresSafeArea())
        .sensoryFeedback(.selection,trigger:feedback)
        .onAppear{home.connect()}
        .onChange(of:phase){_,value in
            if value == .active && !settings {home.connect()}
            if value == .background {home.disconnect()}
        }
        .onOpenURL { url in
            guard url.scheme=="beamremote", url.host=="room",let id=UUID(uuidString:url.lastPathComponent),
                  let device=home.house.rooms.first(where:{$0.id==id})?.active else{return}
            settings=false;library=false;home.select(device.id)
        }
        .sheet(isPresented:$settings){SettingsScreen(home:home)}
        .sheet(isPresented:$library){Library(home:home)}
        .confirmationDialog("Питание · "+home.d.name,isPresented:$power,titleVisibility:.visible){
            if home.d.kind == .apple { Button("Разбудить"){press("wake")} }
            Button(home.d.kind == .apple ? "Режим сна":"Переключить питание",role:.destructive){press("power")}
            Button("Отмена",role:.cancel){}
        }
        .alert("Beam",isPresented:Binding(get:{!home.warning.isEmpty},set:{if !$0{home.warning=""}})){
            Button("OK"){home.warning=""}
        } message:{Text(home.warning)}
    }
    private var header:some View {
        HStack {
            Button {settings=true} label:{ Image(systemName:"gearshape").frame(width:44,height:44) }.accessibilityLabel("Настройки")
            Spacer(minLength:0)
            Menu {
                ForEach(home.house.rooms){r in
                    Section(r.name){
                        ForEach(r.devices.filter{$0.kind != .console}){d in
                            Button {home.select(d.id)} label:{Label(d.name,systemImage:d.id==home.d.id ? "checkmark":d.kind.symbol)}
                        }
                    }
                }
            } label:{
                VStack(spacing:3){
                    Text(home.room.name).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    HStack(spacing:6){
                        Text(home.d.name).font(.headline)
                        Image(systemName:"chevron.down.circle.fill").font(.subheadline).foregroundStyle(.secondary)
                    }
                    if home.ready {
                        Text(home.current.isEmpty || home.status != "Подключено" ? home.status:home.current)
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }.frame(minHeight:48).foregroundStyle(.primary)
            }
            Spacer(minLength:0)
            if home.d.kind != .ya {
                Button {power=true} label:{Image(systemName:"power").foregroundStyle(.red).frame(width:44,height:44)}
                    .accessibilityLabel("Питание")
            } else {
                Button {home.connect()} label:{Image(systemName:"arrow.clockwise").frame(width:44,height:44)}
                    .accessibilityLabel("Обновить")
            }
        }.font(.title3).padding(.horizontal,12).padding(.vertical,8)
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
                    Button { home.edit { $0.touch.toggle() }; moved = false; origin = .zero } label: {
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
        HStack(spacing:10){
            ForEach(home.d.buttons.filter{!home.d.disabled.contains($0.rawValue)}){key in
                Button {
                    if key == .projectivy {home.launch(Tile("Projectivy","com.spocky.projengmenu"))}
                    else {press(key.rawValue)}
                } label:{
                    Image(systemName:key.symbol).font(.title3.weight(.medium)).frame(maxWidth:.infinity,minHeight:52).background(surface,in:Capsule())
                }.foregroundStyle(.primary).accessibilityLabel(key.title)
            }
        }
    }
    private var audio:some View {
        HStack{
            keyButton("volumedown","minus","Тише")
            VStack(spacing:2){
                Text(home.volume.isEmpty ? "Громкость":"Громкость · "+home.volume).font(.subheadline.weight(.semibold))
                Text(home.d.name).font(.caption).foregroundStyle(.secondary)
            }.layoutPriority(1)
            keyButton("volumeup","plus","Громче")
        }.padding(.horizontal,6).background(surface,in:Capsule())
    }
    @ViewBuilder private var inputs:some View {
        if !home.sources.isEmpty {
            HStack(spacing:10){
                ForEach(home.sources){d in
                    Button {home.input(d.id)} label:{
                        VStack(spacing:5){
                            Image(systemName:d.kind.symbol).font(.title2).foregroundStyle(d.kind == .console ? Color.red:d.kind == .apple ? Color.primary:Color.accentColor)
                            Text(d.name).font(.caption.bold()).lineLimit(2,reservesSpace:true).minimumScaleFactor(0.8)
                            Text("HDMI "+String(d.input)).font(.caption2).foregroundStyle(.secondary)
                        }.padding(.vertical,10).frame(maxWidth:.infinity).background(surface,in:RoundedRectangle(cornerRadius:20))
                    }.buttonStyle(.plain)
                }
            }
        }
    }
    private var strip:some View {
        VStack(alignment:.leading,spacing:4){
            Button{library=true} label:{
                HStack{
                    Text("Приложения").font(.headline).foregroundStyle(Color.primary)
                    Spacer()
                    if home.loading{ProgressView()}
                    Text("Все").font(.subheadline)
                    Image(systemName:"chevron.right").font(.caption.bold())
                }.frame(minHeight:44)
            }
            if home.visible.isEmpty {
                Text(home.d.kind == .stick ? "Откройте приложение на стике или подключите Beam TV.":"Список пока пуст").font(.footnote).foregroundStyle(.secondary)
            }
            ScrollView(.horizontal,showsIndicators:false){
                LazyHStack(spacing:12){
                    ForEach(home.visible.prefix(20)){tile in
                        Button {home.launch(tile)} label:{
                            VStack{
                                AppArt(device:home.d,tile:tile)
                                Text(tile.name).font(.caption).lineLimit(1)
                            }.frame(width:78)
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

struct AppArt:View {
    let device:Device
    let tile:Tile
    @State private var image:UIImage?
    private static let cache=NSCache<NSString,UIImage>()
    var body:some View {
        ZStack {
            if let image {Image(uiImage:image).resizable().scaledToFit()}
            else {
                Color.accentColor.opacity(0.12)
                Image(systemName:AppIconFetcher.builtInSymbols[tile.id] ?? Shortcut.observed(tile.id).symbol)
                    .font(.title2).foregroundStyle(Color.accentColor)
            }
        }.frame(width:50,height:50).clipShape(RoundedRectangle(cornerRadius:13))
        .task(id:device.id.uuidString+tile.id){
            let key=(device.id.uuidString+tile.id) as NSString
            image=Self.cache.object(forKey:key)
            guard image==nil else{return}
            var data:Data?
            if device.kind == .apple {
                data=await withCheckedContinuation{continuation in
                    AppIconFetcher.fetchIconData(bundleID:tile.id,name:tile.name){continuation.resume(returning:$0)}
                }
            }else if device.helper,let code=try? Vault.read(device.id.uuidString){
                data=try? await BridgeClient.send(device.host,code,"icon",tile.id).icon
            }else if device.kind == .projector,let icon=tile.icon,let u=URL(string:icon),
                     validIP(device.host),u.scheme=="http",u.host==device.host,u.port==6095,
                     u.path=="/request",u.query?.hasPrefix("action=getResource&")==true {
                data=try? await URLSession.shared.data(from:u,delegate:Xiaomi.shared).0
            }
            if !Task.isCancelled,let data,data.count<2_000_000,let pic=UIImage(data:data){Self.cache.setObject(pic,forKey:key);image=pic}
        }
    }
}

struct Library:View {
    @ObservedObject var home:Home
    @Environment(\.dismiss) private var dismiss
    @State private var query=""
    @State private var manual=""
    var body:some View {
        NavigationStack{
            List{
                Section{
                    Button(home.d.kind == .stick && (try? Vault.read(home.d.id.uuidString))==nil ? "Все приложения на ТВ":"Обновить список"){home.reload()}
                    if home.d.kind == .stick || home.d.kind == .projector {
                        TextField(home.d.kind == .stick ? "Пакет или ссылка https://":"Имя пакета",text:$manual)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        Button("Открыть"){home.launch(Tile(manual,manual));dismiss()}.disabled(manual.isEmpty)
                    }
                    if home.d.kind == .stick {
                        Button("YouTube"){home.launch(Tile("YouTube","com.google.android.youtube.tv"));dismiss()}
                        Button("Netflix"){home.launch(Tile("Netflix","com.netflix.ninja"));dismiss()}
                        Button("Очистить недавние",role:.destructive){home.edit{$0.recent=[]}}
                    }
                }
                Section("Звезда закрепляет, глаз скрывает с пульта"){
                    ForEach(home.tiles.filter{query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || $0.id.localizedCaseInsensitiveContains(query)}){tile in
                        HStack{
                            Button {home.launch(tile);dismiss()} label:{
                                HStack{
                                    AppArt(device:home.d,tile:tile)
                                    VStack(alignment:.leading){
                                        Text(tile.name)
                                        Text(tile.id).foregroundStyle(.secondary).font(.caption).lineLimit(1)
                                    }
                                }
                            }.buttonStyle(.plain)
                            Spacer()
                            Button {
                                home.edit{d in
                                    if d.favorites.contains(where:{$0.id==tile.id}) {d.favorites.removeAll{$0.id==tile.id}}
                                    else {d.favorites.append(tile);d.hidden.remove(tile.id)}
                                };home.snapshot(home.ready)
                            }label:{Image(systemName:home.d.favorites.contains(where:{$0.id==tile.id}) ? "star.fill":"star").frame(width:44,height:44)}
                                .accessibilityLabel("Избранное").buttonStyle(.borderless)
                            Button {
                                home.edit{d in if !d.hidden.insert(tile.id).inserted {d.hidden.remove(tile.id)}}
                                home.snapshot(home.ready)
                            }label:{Image(systemName:home.d.hidden.contains(tile.id) ? "eye.slash":"eye").frame(width:44,height:44)}
                                .accessibilityLabel("Показать на пульте").buttonStyle(.borderless)
                        }
                    }
                }
            }.searchable(text:$query).navigationTitle(home.d.name)
            .toolbar{Button("Готово"){dismiss()}}
        }
    }
}
