import SwiftUI
import UIKit
import ImageIO

@main struct BeamApp: App {
    var body: some Scene { WindowGroup { Console() } }
}

struct Shortcut: Identifiable {
    let name: String
    let id: String
    init(_ title:String,_ package:String) { name = title; id = package }
    static let known = [
        "com.mitv.tvhome.atv":"PatchWall","com.mitv.tvhome":"PatchWall",
        "ru.ivi.client":"Иви","ru.okko.tv":"Okko","com.liskovsoft.smarttubetv.beta":"SmartTube",
        "com.liskovsoft.smarttubetv":"SmartTube","ru.rutube.app":"RUTUBE","com.vk.tv":"VK Видео",
        "com.google.android.youtube.tv":"YouTube", "com.netflix.ninja":"Netflix",
        "com.spocky.projengmenu":"Projectivy", "com.spotify.tv.android":"Spotify",
        "com.amazon.amazonvideo.livingroom":"Prime Video", "org.videolan.vlc":"VLC",
        "com.plexapp.android":"Plex", "org.xbmc.kodi":"Kodi",
        "com.apple.atve.androidtv.appletv":"Apple TV", "com.google.android.videos":"Google TV",
        "com.google.android.tvlauncher":"Android TV","com.google.android.tv.settings":"Настройки",
        "ru.kinopoisk.tv":"Кинопоиск","com.disney.disneyplus":"Disney+"
    ]
    static func validPackage(_ id:String)->Bool {
        id.contains(".") && !["com.android.systemui","com.google.android.inputmethod.latin","com.google.android.tv.remote.service"].contains(id)
        && id.utf8.count<256 && id.allSatisfy{$0.isLetter || $0.isNumber || "._".contains($0)}
    }
    static func observed(_ id:String) -> Shortcut {
        let generic:Set<String> = ["com","org","ru","android","tv","androidtv","app","client","leanback","player","mobile"]
        let part=id.components(separatedBy:".").last{!generic.contains($0.lowercased())}
        return Shortcut(known[id] ?? part?.capitalized ?? id,id)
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
    case back,home,menu,play,patchwall
    var id:String{rawValue}
    var title:String {
        switch self {
        case .back:return "Назад"
        case .home:return "Домой"
        case .menu:return "Меню"
        case .play:return "Пауза или воспроизведение"
        case .patchwall:return "PatchWall"
        }
    }
    var symbol:String {
        switch self {
        case .back:return "chevron.backward"
        case .home:return "house.fill"
        case .menu:return "line.3.horizontal"
        case .play:return "playpause.fill"
        case .patchwall:return "rectangle.3.group.fill"
        }
    }
}
extension Device {
    var buttons:[RemoteButton] {
        let defaults:[RemoteButton]
        switch kind {
        case .stick:defaults=[.back,.home,.menu,.patchwall]
        case .projector:defaults=[.home,.back,.menu]
        default:defaults=[.back,.home]
        }
        let order=(buttonOrder ?? []).compactMap{RemoteButton(rawValue:$0)}.filter{defaults.contains($0)}
        return order+defaults.filter{!order.contains($0)}
    }
}

// Keep the shimmer local to placeholders so the remote stays interactive.
struct BeamSkeleton:View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    @State private var moving=false
    var radius:CGFloat=6

    var body:some View {
        let shape=RoundedRectangle(cornerRadius:radius,style:.continuous)
        shape.fill(Color.secondary.opacity(0.16))
            .overlay {
                if !reduceMotion && phase == .active {
                    GeometryReader { geo in
                        LinearGradient(colors:[.clear,Color.primary.opacity(0.09),.clear],
                                       startPoint:.leading,endPoint:.trailing)
                            .frame(width:geo.size.width*0.75)
                            .offset(x:geo.size.width*(moving ? 1 : -0.75))
                            .animation(.linear(duration:1.45).repeatForever(autoreverses:false),value:moving)
                    }
                    .onAppear {moving=true}
                    .onDisappear {moving=false}
                }
            }
            .clipShape(shape)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct AppStripSkeleton:View {
    var body:some View {
        HStack(spacing:12) {
            ForEach(0..<7,id:\.self) { _ in
                BeamSkeleton(radius:69*0.22).frame(width:69,height:69)
            }
        }
        .accessibilityElement(children:.ignore)
        .accessibilityLabel("Загрузка приложений")
    }
}

private struct RemoteSkeleton:View {
    let sections:[String]
    let padHeight:CGFloat
    private func keys(_ count:Int)->some View {
        HStack(spacing:10) {
            ForEach(0..<count,id:\.self) { _ in
                BeamSkeleton(radius:24).frame(height:46)
            }
        }
    }
    var body:some View {
        VStack(spacing:14) {
            keys(3)
            BeamSkeleton(radius:32).frame(height:padHeight)
            ForEach(sections,id:\.self) { section in
                switch section {
                case "Громкость": BeamSkeleton(radius:28).frame(height:56)
                case "Кнопки": keys(3)
                case "Приложения":
                    VStack(alignment:.leading,spacing:4) {
                        BeamSkeleton().frame(width:124,height:16).frame(height:44)
                        ScrollView(.horizontal,showsIndicators:false){AppStripSkeleton()}
                    }
                default: EmptyView()
                }
            }
        }.accessibilityHidden(true).allowsHitTesting(false)
    }
}

struct Console:View {
    @StateObject private var home=Home.shared
    @Environment(\.scenePhase) private var phase
    @Namespace private var selection
    @State private var power=false
    @State private var playerSheet=false
    @State private var sleepSheet=false
    @State private var general=false
    @State private var settings=false
    @State private var feedback=0
    @GestureState private var touching=false
    @State private var padTask:Task<Void,Never>?
    @State private var padID:UUID?
    @State private var padHeld=false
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
                        if !home.showWakeButton && !home.sourceNotice.isEmpty {sourceMessage}
                        if let console=home.console {
                            gameSession(console)
                        } else if home.projectorWaiting || home.stickConnecting {
                            RemoteSkeleton(sections:home.d.sections.filter{!home.d.disabled.contains($0)},
                                           padHeight:min(320,max(178,geo.size.height-380)))
                        } else if home.d.kind == .stick && !home.ready {
                            ContentUnavailableView {
                                Label("Стик не подключён",systemImage:"wifi.slash")
                            } description:{Text(home.status)} actions:{
                                Button("Повторить подключение"){home.connect()}
                                Button("Параметры стика"){settings=true}
                            }.frame(minHeight:max(240,geo.size.height-30))
                        } else if home.showWakeButton {
                            wakeButton.frame(maxWidth:.infinity,minHeight:max(240,geo.size.height-30))
                        } else if home.projectorOffline && home.d.kind == .projector {
                            ContentUnavailableView {
                                Label("Проектор недоступен",systemImage:"wifi.slash")
                            } description:{
                                Text("Проверьте питание проектора и подключение к Wi-Fi.")
                            } actions:{
                                Button("Повторить подключение"){home.connect()}
                            }.frame(minHeight:max(240,geo.size.height-30))
                        } else {
                            if !home.ready && !(home.d.kind == .projector && validIP(home.d.host)) {
                                Button { settings=true } label:{
                                    Label(home.status == "Подключение…" ? home.status:"Настроить подключение",systemImage:"network").font(.subheadline)
                                        .frame(maxWidth:.infinity,minHeight:44).background(surface,in:Capsule())
                                }
                            }
                            inputTools
                            pad.frame(height:min(320,max(178,geo.size.height - 380)))
                            ForEach(home.d.sections,id:\.self){section in
                                if !home.d.disabled.contains(section) {
                                    switch section {
                                    case "Громкость":audio
                                    case "Приложения":strip
                                    case "Кнопки":actions
                                    default:EmptyView()
                                    }
                                }
                            }
                        }
                    }.frame(maxWidth:510).padding(.horizontal,18).padding(.bottom,20).frame(maxWidth:.infinity)
                }.scrollBounceBehavior(.basedOnSize)
            }
        }
        .background(Color(uiColor:.systemGroupedBackground).ignoresSafeArea())
        .safeAreaInset(edge:.bottom){dock}
        .sensoryFeedback(.selection,trigger:feedback)
        .onAppear{UIApplication.shared.isIdleTimerDisabled = phase == .active;if !home.ready && home.wakeStatus.isEmpty && home.inputPanel==nil {home.connect()}}
        .task(id:phase == .active && !settings && !general && !home.showLibrary) {
            if phase == .active && !settings && !general && !home.showLibrary {await home.followProjector()}
        }
        .onDisappear{UIApplication.shared.isIdleTimerDisabled=false}
        .onChange(of:phase){_,value in
            UIApplication.shared.isIdleTimerDisabled = value == .active
            if value != .active {home.endHold()}
            if value == .active && !settings && !general && !home.ready && home.wakeStatus.isEmpty && home.inputPanel==nil {home.connect()}
            if value == .background {home.leaveForeground()}
        }
        .onOpenURL { url in
            guard url.scheme=="beamremote" else{return}
            if url.host=="remote" {
                home.showLibrary=false;general=false;settings=false;playerSheet=false;sleepSheet=false;home.closeInput()
                return
            }
            if url.host=="projector",let host=Snapshot.localHost(url.lastPathComponent),
               let device=home.dockDevices.first(where:{$0.kind == .projector && $0.host==host}) {
                general=false;settings=false;home.showLibrary=false;home.select(device.id)
                return
            }
            guard url.host=="room",let id=UUID(uuidString:url.lastPathComponent),
                  let device=home.house.rooms.first(where:{$0.id==id})?.active else{return}
            general=false;settings=false;home.showLibrary=false;home.select(device.id)
        }
        .onChange(of:home.d.host){_,_ in APKTransfer.shared.reset()}
        .onChange(of:home.d.adbPort){_,_ in APKTransfer.shared.reset()}
        .onChange(of:home.d.id){_,_ in home.checkPlayerDevice();APKTransfer.shared.reset()}
        .onChange(of:home.consoleID){_,_ in home.checkPlayerDevice();APKTransfer.shared.reset()}
        .onChange(of:home.keyboardRequest){_,_ in
            if home.d.kind.automaticKeyboard && home.consoleID==nil && phase == .active && !settings && !general && !home.showLibrary && home.inputPanel==nil {
                home.openPanel(.keyboard)
            }
        }
        .sheet(item:$home.inputPanel){panel in
            if panel == .stickVoice {
                StickVoiceSheet(home:home).presentationDetents([.medium])
            } else {
                InputSheet(home:home,panel:panel)
                    .presentationDetents(panel == .keyboard ? [.height(180),.large]:[.medium,.large])
            }
        }
        .sheet(isPresented:$playerSheet){ExpandedPlayer(home:home).presentationDetents([.medium,.large])}
        .sheet(isPresented:$sleepSheet){SleepPanel(home:home,device:home.d).presentationDetents([.medium,.large])}
        .sheet(isPresented:$general){SettingsScreen(home:home)}
        .sheet(isPresented:$settings){
            if let console=home.console {DeviceEditor(home:home,value:console)}
            else {RemoteSettings(home:home)}
        }
        .sheet(isPresented:$home.showLibrary){Library(home:home)}
        .confirmationDialog("Питание · "+home.d.name,isPresented:$power,titleVisibility:.visible){
            if home.d.kind == .apple { Button("Разбудить"){press("wake")} }
            if home.d.projectorADB {Button("Таймер сна"){sleepSheet=true}}
            Button(home.d.kind == .apple ? "Режим сна":"Переключить питание",role:.destructive){press("power")}
            Button("Отмена",role:.cancel){}
        }
        .alert("Beam",isPresented:Binding(get:{!home.warning.isEmpty},set:{if !$0{home.warning=""}})){
            Button("Закрыть",role:.cancel){home.warning=""}
        } message:{Text(home.warning)}
    }
    private var wakeButton:some View {
        Button {
            feedback += 1
            home.wakeProjector()
        } label:{
            VStack(spacing:20){
                ZStack {
                    Circle().fill(Color.accentColor.opacity(0.12))
                    Image(systemName:"power").font(.system(size:52,weight:.medium))
                }.frame(width:128,height:128).background(.regularMaterial,in:Circle())
                Text("Включить проектор").font(.title3.weight(.semibold))
            }
        }.accessibilityHint("Через Apple TV")
    }
    private var inputTools:some View {
        HStack(spacing:10){
            tool("keyboard","Клавиатура"){home.openPanel(.keyboard)}
            tool("playpause.fill","Пауза или продолжение"){press("play")}
            tool("mic.fill","Голосовой поиск"){home.assistant()}
                .contextMenu{
                    Button{home.openPanel(.voice)}label:{Label("Голосовые команды Beam",systemImage:"waveform")}
                    if home.d.kind == .apple {
                        Button{home.nativeAssistant()}label:{Label("Кнопка Siri",systemImage:"waveform.circle")}
                        Text("Команда Siri не передаёт звук с iPhone.")
                    } else if home.d.kind == .stick {
                        Button{home.nativeAssistant()}label:{Label("Google Ассистент",systemImage:"waveform.circle")}
                    } else if home.d.kind == .projector {
                        Button{home.openPanel(.smartTube)}label:{Label("Поиск в SmartTube",systemImage:"play.rectangle")}
                        Button{home.nativeAssistant()}label:{Label("Помощник проектора",systemImage:"mic.fill")}
                    }
                }
        }
    }
    private func tool(_ icon:String,_ label:String,_ action:@escaping ()->Void)->some View {
        Button(action:action){
            Image(systemName:icon).font(.title3.weight(.medium))
                .frame(maxWidth:.infinity,minHeight:46).background(surface,in:Capsule())
        }.buttonStyle(.plain).accessibilityLabel(label)
    }
    private var sourceMessage:some View {
        HStack(alignment:.top){
            VStack(alignment:.leading,spacing:6){
                Text(home.sourceNotice).font(.footnote).fixedSize(horizontal:false,vertical:true)
            }
            Spacer()
            Button{home.sourceNotice=""}label:{Image(systemName:"xmark.circle.fill").frame(width:36,height:36)}
                .accessibilityLabel("Закрыть")
        }.padding(12).background(surface,in:RoundedRectangle(cornerRadius:16))
    }
    private func gameSession(_ console:Device)->some View {
        VStack(spacing:18){
            VStack(spacing:16){
                Image(systemName:"gamecontroller.fill")
                    .font(.system(size:72,weight:.medium))
                    .foregroundStyle(LinearGradient(colors:[.cyan,.indigo,.pink],startPoint:.leading,endPoint:.trailing))
                    .accessibilityHidden(true)
                Text("HDMI "+String(console.input)).font(.headline)
                if let start=home.consoleStarted {
                    VStack(spacing:4){
                        Text(start,style:.timer).font(.system(size:36,weight:.medium,design:.rounded))
                            .monospacedDigit().multilineTextAlignment(.center)
                        Text("Время с выбора входа").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }.frame(maxWidth:.infinity).padding(.vertical,28).background(surface,in:RoundedRectangle(cornerRadius:30))
            audio
            Button{home.returnToProjector(home.d)}label:{
                Label("Вернуться на проектор",systemImage:"arrow.uturn.backward")
                    .frame(maxWidth:.infinity,minHeight:40)
            }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
        }
    }
    private var header:some View {
        HStack {
            Button{general=true}label:{Image(systemName:"gearshape.fill").frame(width:44,height:44)}
                .buttonStyle(.plain).accessibilityLabel("Общие настройки")
            VStack(spacing:3){
                Button{settings=true}label:{
                    VStack(spacing:3){
                    Text(home.room.name).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    HStack(spacing:5){
                        Text(home.console?.name ?? home.d.name).font(.headline).lineLimit(1)
                        Image(systemName:"chevron.down").font(.caption2.bold()).foregroundStyle(.secondary)
                    }
                    }.frame(maxWidth:.infinity).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityHint("Настройки устройства")
                VStack(spacing:3) {
                    if home.projectorWaiting || home.stickConnecting {
                        Text(home.stickConnecting ? "Подключаюсь к стику…":(home.wakeStatus.isEmpty ? "Подключаюсь к проектору…":home.wakeStatus))
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    } else if home.console==nil && !home.ready && home.loading {
                        BeamSkeleton().frame(width:104,height:10).padding(.vertical,2)
                    } else if home.console==nil && home.ready {
                        Text(home.media ?? home.projectorMediaStatus ?? (home.current.isEmpty ? "Подключено":home.current))
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        if let clock=home.playbackClock {
                            TimelineView(.periodic(from:.now,by:1)){tick in
                                Text(clock.label(at:tick.date)).monospacedDigit()
                                    .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                    }
                }.contentShape(Rectangle()).onTapGesture {
                    if home.media != nil && home.console==nil {playerSheet=true} else {settings=true}
                }
            }.frame(maxWidth:.infinity,minHeight:48)
            if home.console != nil {
                Button{home.openPanel(.voice)}label:{Image(systemName:"mic.fill").frame(width:44,height:44)}
                    .accessibilityLabel("Голосовая команда")
            } else if home.projectorWaiting || home.stickConnecting {
                BeamSkeleton(radius:18).frame(width:36,height:36).padding(4)
            } else if home.showWakeButton {
                Color.clear.frame(width:44,height:44)
            } else if home.d.kind != .ya {
                Button {power=true} label:{Image(systemName:"power").foregroundStyle(.red).frame(width:44,height:44)}
                    .accessibilityLabel("Питание")
            } else {
                Button {home.connect()} label:{Image(systemName:"arrow.clockwise").frame(width:44,height:44)}
                    .accessibilityLabel("Обновить")
            }
        }.font(.title3).padding(.horizontal,12).padding(.vertical,8)
    }
    private func resetPad(){
        padTask?.cancel();padTask=nil
        if let id=padID {home.endHold(id)}
        padID=nil;padHeld=false;moved=false;origin = .zero
    }
    private func startPad(){
        guard padTask==nil,!moved,home.d.kind == .apple || home.d.kind == .stick else{return}
        let id=UUID()
        padID=id
        padTask=Task { @MainActor in
            try? await Task.sleep(nanoseconds:420_000_000)
            guard !Task.isCancelled,padID==id else{return}
            feedback += 1;padHeld=true
            home.beginHold("enter",id:id)
        }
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
                        Text(padHeld ? "Удержание OK":"Касание для OK").font(.caption).foregroundStyle(.secondary)
                    }.padding(.bottom,42)
                }.contentShape(Rectangle())
                .highPriorityGesture(DragGesture(minimumDistance:0,coordinateSpace:.local)
                    .updating($touching){_,state,_ in state=true}
                    .onChanged { v in
                        startPad()
                        guard !padHeld else{return}
                        if max(abs(v.translation.width),abs(v.translation.height)) >= 14 {padTask?.cancel()}
                        let x = v.translation.width - origin.width
                        let y = v.translation.height - origin.height
                        if max(abs(x),abs(y)) >= 35 {
                            moved = true; origin = v.translation
                            press(abs(x) > abs(y) ? (x > 0 ? "right":"left") : (y > 0 ? "down":"up"))
                        }
                    }.onEnded { v in
                        if !padHeld && !moved && max(abs(v.translation.width),abs(v.translation.height)) < 14 { press("enter") }
                        resetPad()
                    })
                .onChange(of:touching){_,active in if !active {resetPad()}}
                .onChange(of:home.d.id){_,_ in resetPad()}
                .onChange(of:phase){_,state in if state != .active {resetPad()}}
                .onDisappear{resetPad()}
                .accessibilityElement(children:.ignore).accessibilityLabel("Тачпад")
                .accessibilityAddTraits(.isButton).accessibilityAction { press("enter") }
                .accessibilityHint("Для навигации выберите стрелки")
            } else {
                Circle().fill(Color.primary.opacity(0.07)).frame(width:200,height:200)
                VStack(spacing:4) {
                    direction("up","Вверх")
                    HStack(spacing:10) {
                        direction("left","Влево")
                        Text("OK").font(.headline)
                            .frame(width:64,height:64).background(surface,in:Circle()).shadow(color:.black.opacity(0.12),radius:3,y:2).remoteKey("enter","OK",home)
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
        Image(systemName:"chevron."+key).font(.title2.bold()).frame(width:58,height:48).remoteKey(key,title,home)
    }
    private func keyButton(_ key:String,_ symbol:String,_ title:String) -> some View {
        Image(systemName:symbol).font(.title3.weight(.medium))
            .frame(maxWidth:.infinity,minHeight:52).background(surface,in:Capsule())
            .remoteKey(key,title,home)
    }
    private var actions:some View {
        HStack(spacing:6){
            ForEach(home.d.buttons.filter{!home.d.disabled.contains($0.rawValue)}){key in
                if key == .patchwall {
                    Button {home.patchWall()} label:{
                        Image(systemName:key.symbol).font(.title3.weight(.semibold))
                            .foregroundStyle(Color.orange)
                            .frame(width:50,height:50).background(surface,in:Circle()).frame(maxWidth:.infinity)
                    }.accessibilityLabel(key.title)
                } else {
                    if home.d.kind == .stick || home.d.kind == .projector {
                        Image(systemName:key.symbol).font(.title3.weight(.semibold))
                            .frame(width:50,height:50).background(surface,in:Circle())
                            .remoteKey(key.id,key.title,home).frame(maxWidth:.infinity)
                    } else {
                        keyButton(key.id,home.d.kind == .apple && key == .home ? "tv":key.symbol,key.title)
                    }
                }
            }
        }
    }
    private var audio:some View {
        HStack{
            keyButton("volumedown","minus","Тише")
            VStack(spacing:2){
                if home.waitingForVolume && home.volume.isEmpty {
                    BeamSkeleton().frame(width:110,height:14).accessibilityLabel("Загрузка громкости")
                } else {
                    Text(home.volume.isEmpty ? "Громкость":"Громкость · "+home.volume).font(.subheadline.weight(.semibold))
                }
                Text(home.d.name).font(.caption).foregroundStyle(.secondary)
            }.layoutPriority(1)
            keyButton("volumeup","plus","Громче")
        }.padding(.horizontal,6).background(surface,in:Capsule())
    }
    private var dock:some View {
        let items=home.dockDevices
        let active=home.consoleID ?? home.d.id
        let pinned=items.first?.kind == .projector ? 1:0
        let others=Array(items.dropFirst(pinned))
        return HStack(spacing:0){
            if pinned==1 {dockRow([items[0]],active,compact:true).frame(width:74)}
            if !others.isEmpty {
                ViewThatFits(in:.horizontal){
                    dockRow(others,active,compact:false)
                    ScrollViewReader{proxy in
                        ScrollView(.horizontal,showsIndicators:false){
                            dockRow(others,active,compact:true)
                        }.onAppear{proxy.scrollTo(active,anchor:.center)}
                        .onChange(of:active){_,id in withAnimation{proxy.scrollTo(id,anchor:.center)}}
                    }
                }
            }
        }.animation(.snappy,value:active)
        .padding(5).frame(maxWidth:560).beamGlass().padding(.horizontal,10).padding(.vertical,4)
    }
    private func dockRow(_ items:[Device],_ active:UUID,compact:Bool)->some View {
        HStack(spacing:0){
            ForEach(items){item in
                Button{home.activate(item)}label:{
                    VStack(spacing:1){
                        SourceIcon(kind:item.kind,returning:item.kind == .projector && active != item.id)
                            .scaleEffect(0.86).frame(height:29)
                        Text(item.shortTitle(returning:active != item.id))
                            .font(item.kind == .projector ? .system(size:9,weight:.medium):.caption2.weight(.medium))
                            .lineLimit(1).minimumScaleFactor(0.7).allowsTightening(true)
                            .frame(width:item.kind == .projector ? 44:nil)
                            .padding(.horizontal,4)
                    }
                    .foregroundStyle(active==item.id ? Color.accentColor:Color.primary)
                    .frame(minWidth:item.kind == .projector ? 68:54,maxWidth:compact ? 68:.infinity,minHeight:52)
                    .background{
                        if active==item.id {
                            selectedSurface.matchedGeometryEffect(id:"source",in:selection)
                        }
                    }.contentShape(Capsule())
                }.buttonStyle(.plain).id(item.id)
                .accessibilityLabel(item.kind == .projector && active != item.id ? "Вернуться на проектор":item.name+(item.input>0 ? ", HDMI "+String(item.input):""))
                .accessibilityAddTraits(active==item.id ? .isSelected:[])
            }
        }.animation(.snappy,value:active)
    }
    @ViewBuilder private var selectedSurface:some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0,*) {
            Capsule().fill(Color.accentColor.opacity(0.13))
                .glassEffect(.regular.tint(Color.accentColor.opacity(0.18)).interactive(),in:Capsule())
        } else {Capsule().fill(Color.accentColor.opacity(0.2))}
        #else
        Capsule().fill(Color.accentColor.opacity(0.2))
        #endif
    }
    private var strip:some View {
        let waiting=home.loading && (home.visibleTiles.isEmpty || (home.d.kind == .stick && home.apps.isEmpty))
        return VStack(alignment:.leading,spacing:4){
            HStack(spacing:16){
                Text("Приложения").font(.headline)
                Spacer()
                if home.loading && !waiting {BeamSkeleton().frame(width:40,height:10)}
                if home.d.kind == .stick || home.d.kind == .projector {APKButton(home:home,compact:true)}
                Button{home.showLibrary=true}label:{
                    HStack(spacing:4){
                        Text("Все").font(.subheadline)
                        Image(systemName:"chevron.right").font(.caption.bold())
                    }.frame(minHeight:44)
                }
            }
            APKStatus(home:home)
            if home.d.kind == .stick && !home.d.usesADB && (try? Vault.read(home.d.id.uuidString))==nil {
                Button("Только недавние · подключить список"){settings=true}.font(.footnote)
            } else if home.tiles.isEmpty && !waiting {
                Text(home.d.kind == .stick ? "Откройте приложение на стике или подключите Beam TV.":"Список пока пуст").font(.footnote).foregroundStyle(.secondary)
            }
            if !waiting && !home.tiles.isEmpty && home.visibleTiles.isEmpty {
                Button("Все приложения скрыты · показать список"){home.showLibrary=true}.font(.footnote)
            }
            ScrollView(.horizontal,showsIndicators:false){
                LazyHStack(spacing:12){
                    if waiting {AppStripSkeleton()} else if home.loading {BeamSkeleton(radius:15).frame(width:69,height:69)}
                    ForEach(waiting ? []:home.visibleTiles){tile in
                        Button {home.launch(tile)} label:{
                            AppArt(device:home.d,tile:tile,width:69)
                        }.buttonStyle(.plain).accessibilityLabel(tile.name)
                        .contextMenu{
                            Button{withAnimation{home.toggleVisibility(tile)}}label:{Label("Скрыть с пульта",systemImage:"eye.slash")}
                        }
                    }
                }
            }
        }
    }
}

private enum AppThumbnail {
    static func thumbnail(_ data:Data)->UIImage? {
        guard let source=CGImageSourceCreateWithData(data as CFData,nil) else{return nil}
        let options:[CFString:Any]=[kCGImageSourceCreateThumbnailFromImageAlways:true,
            kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:256]
        guard let cg=CGImageSourceCreateThumbnailAtIndex(source,0,options as CFDictionary) else{return nil}
        let w=cg.width,h=cg.height
        guard let ctx=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,
            space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue),
            let pixels=ctx.data?.assumingMemoryBound(to:UInt8.self) else{return UIImage(cgImage:cg)}
        let bounds=CGRect(x:0,y:0,width:w,height:h)
        ctx.clear(bounds)
        ctx.draw(cg,in:bounds)
        // Android adaptive icons often include large transparent margins.
        var left=w,right = -1,top=h,bottom = -1
        for y in 0..<h {
            for x in 0..<w where pixels[(y*w+x)*4+3]>12 {
                left=min(left,x);right=max(right,x)
                top=min(top,y);bottom=max(bottom,y)
            }
        }
        guard right>=left,bottom>=top else{return nil}
        let content=CGRect(x:left,y:top,width:right-left+1,height:bottom-top+1)
        return UIImage(cgImage:cg.cropping(to:content) ?? cg)
    }
}

struct AppArt:View {
    let device:Device
    let tile:Tile
    let width:CGFloat
    init(device:Device,tile:Tile,width:CGFloat=54){
        self.device=device;self.tile=tile;self.width=width
    }
    @ObservedObject private var imageSource=Home.shared
    @State private var image:UIImage?
    @State private var fetchingID:String?
    private static let cache:NSCache<NSString,UIImage> = {
        let images=NSCache<NSString,UIImage>()
        images.countLimit=140
        return images
    }()
    private var placeholderColor:Color {
        guard device.kind == .stick else{return .secondary}
        let colors:[Color]=[.blue,.orange,.teal,.indigo,.green,.pink,.purple,.red]
        let index=tile.id.utf8.reduce(0){($0 &* 31 &+ Int($1)) % colors.count}
        return colors[index]
    }
    private var imageID:String {device.id.uuidString+tile.id+(tile.icon ?? "")+imageSource.artRevision}
    var body:some View {
        Group {
            if device.kind == .apple,let art=SystemAppArt(tile.id) {
                art
            } else if let image {
                ZStack {
                    // Extend wide TV artwork to the corners without cropping its logo.
                    if image.size.width > image.size.height*1.15 {
                        Image(uiImage:image).resizable().scaledToFill()
                            .frame(width:width,height:width).blur(radius:width*0.12,opaque:true)
                    }
                    Image(uiImage:image).resizable().scaledToFit()
                }.frame(width:width,height:width)
                    .clipShape(RoundedRectangle(cornerRadius:width*0.22,style:.continuous))
            } else if fetchingID==imageID || (device.kind == .projector && imageSource.loadingCovers && tile.icon?.isEmpty != false) {
                BeamSkeleton(radius:width*0.22).frame(width:width,height:width)
            } else {
                Image(systemName:AppIconFetcher.builtInSymbols[tile.id] ?? Shortcut.observed(tile.id).symbol)
                    .font(.system(size:width*0.6)).foregroundStyle(placeholderColor)
            }
        }.frame(width:width,height:width).contentShape(Rectangle())
        .task(id:imageID){
            if device.kind == .apple && SystemAppArt(tile.id) != nil {return}
            let request=imageID
            let key=request as NSString
            image=Self.cache.object(forKey:key)
            guard image==nil else{return}
            fetchingID=request
            defer {if !Task.isCancelled && fetchingID==request {fetchingID=nil}}
            var data:Data?
            if device.kind == .apple {
                data=await withCheckedContinuation{continuation in
                    AppIconFetcher.fetchIconData(bundleID:tile.id,name:tile.name){continuation.resume(returning:$0)}
                }
            }else if device.id==imageSource.d.id,let icon=imageSource.appImages[tile.id] {
                data=icon
            }else if device.helper,!device.usesADB,let code=try? Vault.read(device.id.uuidString){
                data=try? await BridgeClient.send(device.host,code,"icon",tile.id).icon
            }else if device.kind == .projector,let icon=tile.icon,let u=URL(string:icon),
                     validIP(device.host),u.scheme=="http",u.host==device.host,u.port==6095,
                     u.path=="/request",u.query?.hasPrefix("action=getResource&")==true {
                data=try? await URLSession.shared.data(from:u,delegate:Xiaomi.shared).0
            }
            if !Task.isCancelled,let data,data.count<2_000_000,let pic=AppThumbnail.thumbnail(data){Self.cache.setObject(pic,forKey:key);image=pic}
        }
    }
}

struct Library:View {
    @ObservedObject var home:Home
    @Environment(\.dismiss) private var dismiss
    @State private var query=""
    @State private var manual=""
    @GestureState private var drag:(id:String,dy:CGFloat)? = nil
    @ScaledMetric(relativeTo:.body) private var labelHeight:CGFloat=24
    private var rowHeight:CGFloat {max(66,labelHeight+12)}
    private func destination(_ i:Int,_ dy:CGFloat,_ count:Int)->Int {
        min(count-1,max(0,i+Int((dy/rowHeight).rounded())))
    }
    private func move(_ from:Int,_ to:Int,_ rows:[Tile]){
        guard rows.indices.contains(to),from != to else{return}
        withAnimation(.snappy){home.reorder(IndexSet(integer:from),to>from ? to+1:to,rows:rows)}
    }
    private func grip(_ tile:Tile,_ index:Int,_ rows:[Tile])->some View {
        Image(systemName:"line.3.horizontal")
            .font(.body.weight(.medium)).foregroundStyle(.secondary)
            .frame(width:44,height:rowHeight).contentShape(Rectangle())
            .highPriorityGesture(DragGesture(minimumDistance:2,coordinateSpace:.global)
                .updating($drag){gesture,state,_ in state=(tile.id,gesture.translation.height)}
                .onEnded{gesture in
                    move(index,destination(index,gesture.translation.height,rows.count),rows)
                })
            .accessibilityLabel("Позиция "+tile.name)
            .accessibilityAdjustableAction{direction in
                switch direction {
                case .increment:move(index,index+1,rows)
                case .decrement:move(index,index-1,rows)
                @unknown default:break
                }
            }
    }
    private func appRow(_ tile:Tile,_ rows:[Tile]=[])->some View {
        let index=rows.firstIndex{$0.id==tile.id}
        let start=rows.firstIndex{$0.id==drag?.id}
        let target=start.map{destination($0,drag?.dy ?? 0,rows.count)}
        return HStack(spacing:6){
            if let index {grip(tile,index,rows)}
            Button {home.launch(tile);dismiss()} label:{
                HStack{
                    AppArt(device:home.d,tile:tile)
                    Text(tile.name).lineLimit(1)
                    Spacer()
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            Button{withAnimation{home.toggleVisibility(tile)}}label:{
                Image(systemName:home.d.isHidden(tile.id) ? "eye.slash.fill":"eye.fill")
                    .font(.title3).foregroundStyle(home.d.isHidden(tile.id) ? Color.orange:Color.accentColor)
                    .frame(width:44,height:44)
            }.buttonStyle(.borderless)
            .accessibilityLabel(home.d.isHidden(tile.id) ? "Показать на пульте":"Скрыть с пульта")
        }
        .frame(height:rowHeight).contentShape(Rectangle())
        .listRowInsets(EdgeInsets(top:0,leading:index==nil ? 16:4,bottom:0,trailing:8))
        .listRowBackground(drag?.id==tile.id ? Color.accentColor.opacity(0.12):Color(uiColor:.secondarySystemGroupedBackground))
        .overlay(alignment:(target ?? 0)<(start ?? 0) ? .top:.bottom){
            if let index,index==target,index != start {
                Capsule().fill(Color.accentColor).frame(height:3)
            }
        }
    }
    var body:some View {
        let matches=home.tiles.filter{query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || $0.id.localizedCaseInsensitiveContains(query)}
        let rows=home.d.shown(matches)
        let hidden=home.d.hiddenApps(matches)
        return NavigationStack{
            List{
                Section{

                    Button(home.d.kind == .stick && !home.d.usesADB && (try? Vault.read(home.d.id.uuidString))==nil ? "Все приложения на ТВ":"Обновить список"){home.reload()}
                    if home.d.kind == .stick || home.d.kind == .projector {
                        APKButton(home:home)
                        APKStatus(home:home)
                        TextField(home.d.kind == .stick ? "Пакет или ссылка https://":"Имя пакета",text:$manual)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        Button("Открыть"){home.launch(Tile(manual,manual));dismiss()}.disabled(manual.isEmpty)
                    }
                    if home.d.kind == .stick {
                        Button("Очистить недавние",role:.destructive){home.edit{$0.recent=[]}}
                    }
                }
                if home.loading {
                    Section("Загрузка приложений") {
                        ForEach(0..<(home.tiles.isEmpty ? 5:1),id:\.self) { index in
                            HStack(spacing:10) {
                                BeamSkeleton(radius:12).frame(width:54,height:54)
                                BeamSkeleton().frame(maxWidth:index.isMultiple(of:2) ? 148:104).frame(height:14)
                                Spacer(minLength:0)
                            }
                            .frame(height:rowHeight)
                            .listRowInsets(EdgeInsets(top:0,leading:54,bottom:0,trailing:16))
                            .accessibilityHidden(true)
                        }
                    }
                }
                if !rows.isEmpty {
                    Section("На пульте") {
                        ForEach(rows){tile in appRow(tile,rows)}
                            .onMove{from,to in home.reorder(from,to,rows:rows)}
                    }
                }
                if !hidden.isEmpty {
                    Section("Скрыто") {
                        ForEach(hidden){tile in appRow(tile).moveDisabled(true)}
                    }
                }
            }
            .searchable(text:$query).navigationTitle("Приложения")
            .toolbar{
                ToolbarItem(placement:.confirmationAction){Button("Готово"){dismiss()}}
            }
        }
    }
}

extension View {
    @ViewBuilder func beamGlass()->some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0,*) {self.glassEffect(.regular,in:Capsule())}
        else {self.background(.ultraThinMaterial,in:Capsule())}
        #else
        self.background(.ultraThinMaterial,in:Capsule())
        #endif
    }
    fileprivate func remoteKey(_ key:String,_ title:String,_ home:Home)->some View {
        modifier(KeyGesture(key:key,title:title,home:home))
    }
}

private struct KeyGesture:ViewModifier {
    let key:String
    let title:String
    @ObservedObject var home:Home
    @GestureState private var down=false
    @State private var token:UUID?
    @State private var held=false
    @State private var task:Task<Void,Never>?
    @Environment(\.scenePhase) private var phase
    func finish(tap:Bool=false){
        task?.cancel()
        guard let id=token else{return}
        token=nil
        if held {home.endHold(id)}
        else if tap {home.press(key)}
        held=false
    }
    func body(content:Content)->some View {
        content.contentShape(Rectangle()).scaleEffect(down ? 0.9:1)
            .foregroundStyle(down ? Color.accentColor:Color.primary)
            .sensoryFeedback(.selection,trigger:down){_,new in new}
            .gesture(DragGesture(minimumDistance:0)
                .updating($down){_,state,_ in state=true}
                .onChanged{_ in
                    guard token==nil else{return}
                    let id=UUID()
                    token=id
                    task=Task { @MainActor in
                        let device=home.d
                        var prepared:StickADB?
                        if device.projectorADB && (key=="home" || key=="menu") {
                            try? await Task.sleep(nanoseconds:140_000_000)
                            guard !Task.isCancelled,token==id else{return}
                            prepared=try? StickADB(device)
                            prepared?.prepareHold()
                            try? await Task.sleep(nanoseconds:150_000_000)
                        } else {
                            try? await Task.sleep(nanoseconds:330_000_000)
                        }
                        guard !Task.isCancelled,token==id,device.id==home.d.id else{
                            prepared?.cancel()
                            return
                        }
                        held=true
                        home.beginHold(key,id:id,prepared:prepared)
                    }
                }
                .onEnded{_ in finish(tap:true)})
            .onChange(of:down){_,active in if !active {finish()}}
            .onChange(of:phase){_,active in if active != .active {finish()}}
            .onChange(of:home.d.id){_,_ in finish()}
            .onDisappear{finish()}
            .accessibilityElement(children:.ignore).accessibilityLabel(title)
            .accessibilityAddTraits(.isButton).accessibilityAction{home.press(key)}
    }
}

struct SourceIcon:View {
    let kind:Kind
    var returning=false
    private var symbol:String {
        if returning {return "arrow.uturn.backward"}
        switch kind {
        case .projector:return "videoprojector"
        case .console:return "gamecontroller"
        case .stick:return "av.remote"
        case .apple:return "appletv"
        case .ya:return "tv"
        }
    }
    var body:some View {
        Image(systemName:symbol).symbolRenderingMode(.monochrome)
            .font(.system(size:23,weight:.medium)).frame(width:44,height:44)
            .contentTransition(.symbolEffect(.replace)).accessibilityHidden(true)
    }
}

@MainActor private final class APKTransfer:ObservableObject {
    static let shared=APKTransfer()
    private var home:Home {Home.shared}
    @Published var device:Device?
    @Published var preparing=false
    @Published var file:APKFile?
    private var transfer:Task<Void,Never>?
    @Published private var client:StickADB?
    @Published var progress=0.0
    @Published var message=""
    @Published var installed=false
    var sending:Bool {client != nil}
    var busy:Bool {preparing || sending}
    var sameDevice:Bool {
        guard let device else{return false}
        return home.consoleID==nil && home.d.id==device.id && home.d.host==device.host && home.d.adbPort==device.adbPort
    }
    func reset(){
        if sending {cancel()}
        file=nil;message="";device=nil
    }
    func choose(_ result:Swift.Result<URL,Error>,for device:Device){
        guard !busy,device.id==home.d.id else{return}
        self.device=device
        file=nil;installed=false
        guard case let .success(url)=result else{
            if case let .failure(error)=result {message=error.localizedDescription}
            return
        }
        preparing=true;message=""
        Task {
            defer {preparing=false}
            do {
                let apk=try await Task.detached(priority:.userInitiated){
                    let scoped=url.startAccessingSecurityScopedResource()
                    defer {if scoped {url.stopAccessingSecurityScopedResource()}}
                    var readError:NSError?
                    var copy:Swift.Result<APKFile,Error>?
                    NSFileCoordinator(filePresenter:nil).coordinate(readingItemAt:url,options:.withoutChanges,error:&readError){source in
                        copy=Swift.Result{try APKFile(copying:source)}
                    }
                    if let readError {throw readError}
                    guard let copy else{throw APKError.changed}
                    return try copy.get()
                }.value
                if sameDevice {file=apk}
            } catch {message=error.localizedDescription}
        }
    }
    func cancel(){
        transfer?.cancel();client?.cancel()
        transfer=nil;client=nil
        message="Передача остановлена. Если APK уже получен, проверьте установку на устройстве."
    }
    func install(){
        guard let device,let file,sameDevice,client==nil else{return}
        let link:StickADB
        do {link=try StickADB(device)} catch {message=error.localizedDescription;return}
        client=link;progress=0;message=""
        transfer=Task { @MainActor in
            defer {if client===link {client=nil;transfer=nil}}
            do {
                try Task.checkCancellation()
                try await link.install(file){[weak self] fraction in
                    Task { @MainActor in
                        if let self,self.client===link {self.progress=max(self.progress,fraction)}
                    }
                }
                guard client===link,!Task.isCancelled else{return}
                installed=true;self.file=nil
                message="Android подтвердил установку на «"+device.name+"»."
                if sameDevice {home.reload()}
            } catch {
                if client===link {message=error.localizedDescription}
            }
        }
    }
    var progressText:String {
        if progress>=1 {return "Ожидаю подтверждения Android…"}
        if progress<=0 {return "Подключаюсь по ADB…"}
        return "Передано \(Int(progress*100)) %"
    }
}

@MainActor private struct APKButton:View {
    @ObservedObject var home:Home
    @ObservedObject private var job=APKTransfer.shared
    @State private var picking=false
    @State private var target:Device?
    var compact=false
    var body:some View {
        Button {
            guard home.d.usesADB || home.d.projectorADB else{
                job.device=home.d;job.message="Включите ADB в параметрах устройства.";job.installed=false
                return
            }
            target=home.d;picking=true
        } label:{
            Label(compact ? "APK":"Установить APK",systemImage:"square.and.arrow.down")
                .font(compact ? .subheadline:.body).frame(minHeight:44)
        }.buttonStyle(.borderless).accessibilityLabel("Установить APK")
        .disabled(job.busy)
        .fileImporter(isPresented:$picking,allowedContentTypes:[UTType.data]){result in
            guard let target else{return}
            if case .failure(let error)=result,(error as NSError).code==NSUserCancelledError {return}
            job.choose(result,for:target)
        }
    }
}

@MainActor private struct APKStatus:View {
    @ObservedObject var home:Home
    @ObservedObject private var job=APKTransfer.shared
    var body:some View {
        if job.sameDevice {
            VStack(alignment:.leading,spacing:8) {
                if job.preparing {ProgressView("Проверяю APK…")}
                if let file=job.file {
                    Text(file.name).font(.subheadline.bold()).lineLimit(2)
                    Text(ByteCountFormatter.string(fromByteCount:Int64(file.size),countStyle:.file)+" · "+home.d.host)
                        .font(.caption).foregroundStyle(.secondary)
                }
                if job.sending {
                    ProgressView(value:job.progress)
                    HStack{
                        Text(job.progressText).font(.footnote)
                        Spacer()
                        Button("Остановить"){job.cancel()}.buttonStyle(.borderless)
                    }
                } else if job.file != nil {
                    Text("Устанавливайте только доверенные APK. Существующее приложение может обновиться.")
                        .font(.caption).foregroundStyle(.secondary)
                    HStack{
                        Button("Установить на «"+home.d.name+"»"){job.install()}.buttonStyle(.borderedProminent)
                        Button("Отмена"){job.reset()}.buttonStyle(.borderless)
                    }
                }
                if !job.message.isEmpty {
                    HStack{
                        Text(job.message).font(.footnote).foregroundStyle(job.installed ? Color.green:Color.primary)
                        Spacer()
                        Button{job.reset()}label:{Image(systemName:"xmark.circle.fill")}
                            .buttonStyle(.borderless).accessibilityLabel("Закрыть")
                    }
                }
            }.padding(.vertical,4)
        }
    }
}

private struct ExpandedPlayer:View {
    @ObservedObject var home:Home
    @Environment(\.dismiss) private var dismiss
    @State private var draft:Double?
    @State private var message=""
    @State private var busy=false
    private func send(_ action:String,_ value:Double=0){
        guard !busy else{return}
        message="";busy=true
        Task {
            defer {busy=false;draft=nil}
            do {try await home.playerInput(action,value:value)}
            catch {message=error.localizedDescription}
        }
    }
    @ViewBuilder private func time(_ clock:PlaybackClock,_ date:Date)->some View {
        if let total=clock.duration,let elapsed=clock.position(at:date) {
            let position=min(total,draft ?? elapsed)
            VStack(spacing:4) {
                if home.canScrub {
                    Slider(value:Binding(get:{position},set:{draft=$0}),in:0...total,onEditingChanged:{editing in
                        if !editing,let draft {send("seek",draft)}
                    }).disabled(busy).accessibilityLabel("Позиция видео")
                } else {ProgressView(value:position,total:total)}
                HStack {Text(PlaybackClock.format(position));Spacer();Text(PlaybackClock.format(total))}
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
        } else {Text(clock.label(at:date)).monospacedDigit().foregroundStyle(.secondary)}
    }
    var body:some View {
        NavigationStack {
            ScrollView {
                VStack(spacing:20) {
                    Text(home.media ?? "Воспроизведение завершено").font(.title3.bold()).multilineTextAlignment(.center)
                    if let clock=home.playbackClock {
                        TimelineView(.periodic(from:.now,by:1)){tick in time(clock,tick.date)}
                    }
                    HStack(spacing:28) {
                        Button {send("backward")} label:{Image(systemName:home.d.kind == .apple ? "gobackward.10":"backward.fill").frame(width:48,height:48)}
                            .accessibilityLabel("Назад")
                        Button {home.press("play")} label:{
                            Image(systemName:home.playing==true ? "pause.fill":"play.fill")
                                .font(.largeTitle).frame(width:68,height:68).background(.quaternary,in:Circle())
                        }.accessibilityLabel(home.playing==true ? "Пауза":"Продолжить")
                        Button {send("forward")} label:{Image(systemName:home.d.kind == .apple ? "goforward.10":"forward.fill").frame(width:48,height:48)}
                            .accessibilityLabel("Вперёд")
                    }.font(.title2).buttonStyle(.plain).disabled(busy || home.media==nil)
                    HStack {
                        Button {home.press("volumedown")} label:{Image(systemName:"minus").frame(width:52,height:44)}
                        Spacer()
                        Text(home.volume.isEmpty ? "Громкость":home.volume).font(.subheadline)
                        Spacer()
                        Button {home.press("volumeup")} label:{Image(systemName:"plus").frame(width:52,height:44)}
                    }.background(.quaternary,in:Capsule()).buttonStyle(.plain)
                    HStack {
                        if !home.availableRates.isEmpty {
                            Menu("Скорость") {
                                ForEach(home.availableRates,id:\.self){rate in
                                    Button(String(format:"%g×",Double(rate))){send("rate",Double(rate))}
                                }
                            }
                        }
                        if home.d.projectorADB || home.d.usesADB {
                            Button("Субтитры"){send("captions")}.accessibilityHint("Кнопка субтитров Android, если поддерживается плеером")
                        }
                    }.buttonStyle(.bordered).disabled(busy)
                    if busy {ProgressView()}
                    if !message.isEmpty {Text(message).font(.footnote)}
                }.padding(.horizontal,26).padding(.vertical,12)
            }
            .navigationTitle(home.d.name).navigationBarTitleDisplayMode(.inline)
            .toolbar{Button("Готово"){dismiss()}}
        }.onChange(of:home.d.id){_,_ in dismiss()}.onChange(of:home.media){_,title in
            draft=nil
            if title==nil {dismiss()}
        }
    }
}

private struct SleepPanel:View {
    @ObservedObject var home:Home
    let device:Device
    @Environment(\.dismiss) private var dismiss
    @State private var busy=false
    @State private var status=""
    private func set(_ minutes:Int,end:Int?=nil){
        let title=home.media
        busy=true
        Task {
            defer {busy=false}
            do {
                try await StickADB(device).sleepTimer(minutes:minutes,end:end,title:title)
                status=end != nil ? "Режим сна в конце видео":minutes==0 ? "Таймер отменён":"Режим сна через "+String(minutes)+" мин"
            } catch {status=error.localizedDescription}
        }
    }
    private var choices:some View {
        Section {
            Button("Через 15 мин"){set(15)}
            Button("Через 30 мин"){set(30)}
            Button("Через 60 мин"){set(60)}
            if let end=home.filmEnd {
                Button("После окончания видео"){set(0,end:end)}
            }
            Button("Отменить таймер",role:.destructive){set(0)}
        } header:{
            Text(device.name)
        } footer:{
            Text("Проектор получит команду сна по ADB. Новый таймер заменяет предыдущий. Для завершения по ролику нужны SmartTube, известная длительность и скорость 1×.")
        }
    }
    var body:some View {
        NavigationStack {
            List {
                choices
                if busy {ProgressView()} else if !status.isEmpty {Text(status)}
            }.disabled(busy).navigationTitle("Таймер сна").navigationBarTitleDisplayMode(.inline)
            .toolbar {ToolbarItem(placement:.confirmationAction){Button("Готово"){dismiss()}}}
        }.task {
            let current=try? await StickADB(device,background:true).timerStatus()
            if !busy && status.isEmpty {status=current ?? ""}
        }.onChange(of:home.d.id){_,_ in dismiss()}
    }
}
