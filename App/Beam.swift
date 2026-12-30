import SwiftUI
import UIKit
import PhotosUI
import CryptoKit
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
    case back,home,menu,play,projectivy,patchwall
    var id:String{rawValue}
    var title:String {
        switch self {
        case .back:return "Назад"
        case .home:return "Домой"
        case .menu:return "Меню"
        case .play:return "Пауза или воспроизведение"
        case .projectivy:return "Все приложения"
        case .patchwall:return "PatchWall"
        }
    }
    var symbol:String {
        switch self {
        case .back:return "chevron.backward"
        case .home:return "house.fill"
        case .menu:return "line.3.horizontal"
        case .play:return "playpause.fill"
        case .projectivy:return "square.grid.2x2.fill"
        case .patchwall:return "rectangle.3.group.fill"
        }
    }
}
extension Device {
    var buttons:[RemoteButton] {
        let defaults:[RemoteButton]
        switch kind {
        case .stick:defaults=[.back,.home,.menu,.play,.patchwall]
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
    @Namespace private var selection
    @State private var power=false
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
                        if !home.sourceNotice.isEmpty {
                            Button {home.sourceNotice=""} label:{
                                HStack{
                                    Text(home.sourceNotice).font(.footnote).multilineTextAlignment(.leading)
                                    Spacer()
                                    Image(systemName:"xmark.circle.fill")
                                }.padding(12).background(surface,in:RoundedRectangle(cornerRadius:16))
                            }.buttonStyle(.plain)
                        }
                        if !home.ready {
                            Button { settings=true } label:{
                                Label(home.status,systemImage:"network").font(.subheadline)
                                    .frame(maxWidth:.infinity,minHeight:44).background(surface,in:Capsule())
                            }
                        }
                        pad.frame(height:min(350,max(200,geo.size.height - 320)))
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
                    }.frame(maxWidth:510).padding(.horizontal,18).padding(.bottom,20).frame(maxWidth:.infinity)
                }.scrollBounceBehavior(.basedOnSize)
            }
        }
        .background(Color(uiColor:.systemGroupedBackground).ignoresSafeArea())
        .safeAreaInset(edge:.bottom){dock}
        .sensoryFeedback(.selection,trigger:feedback)
        .onAppear{UIApplication.shared.isIdleTimerDisabled = phase == .active;home.connect()}
        .onDisappear{UIApplication.shared.isIdleTimerDisabled=false}
        .onChange(of:phase){_,value in
            UIApplication.shared.isIdleTimerDisabled = value == .active
            if value != .active {home.endHold()}
            if value == .active && !settings && !home.ready {home.connect()}
            if value == .background {home.disconnect()}
        }
        .onOpenURL { url in
            guard url.scheme=="beamremote", url.host=="room",let id=UUID(uuidString:url.lastPathComponent),
                  let device=home.house.rooms.first(where:{$0.id==id})?.active else{return}
            settings=false;home.showLibrary=false;home.select(device.id)
        }
        .sheet(isPresented:$settings){SettingsScreen(home:home)}
        .sheet(isPresented:$home.showLibrary){Library(home:home)}
        .confirmationDialog("Питание · "+home.d.name,isPresented:$power,titleVisibility:.visible){
            if home.d.kind == .apple { Button("Разбудить"){press("wake")} }
            Button(home.d.kind == .apple ? "Режим сна":"Переключить питание",role:.destructive){press("power")}
            Button("Отмена",role:.cancel){}
        }
        .alert("Beam",isPresented:Binding(get:{!home.warning.isEmpty},set:{if !$0{home.warning=""}})){
            Button("Закрыть",role:.cancel){home.warning=""}
        } message:{Text(home.warning)}
    }
    private var header:some View {
        HStack {
            Button{settings=true}label:{Image(systemName:"gearshape.fill").frame(width:44,height:44)}
                .buttonStyle(.plain).accessibilityLabel("Настройки")
            VStack(spacing:3){
                Text(home.room.name).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                Text(home.d.name).font(.headline).lineLimit(1)
                if home.ready {
                    Text(home.media ?? (home.current.isEmpty ? home.status:home.current))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }.frame(maxWidth:.infinity,minHeight:48)
            if home.d.kind != .ya {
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
                if key == .projectivy || key == .patchwall {
                    Button {
                        if key == .projectivy {home.showLibrary=true}
                        else {home.patchWall()}
                    } label:{
                        Image(systemName:key.symbol).font(.title3.weight(.semibold))
                            .foregroundStyle(key == .patchwall ? Color.orange:Color.accentColor)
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
                Text(home.volume.isEmpty ? "Громкость":"Громкость · "+home.volume).font(.subheadline.weight(.semibold))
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
            if pinned==1 {dockRow([items[0]],active,compact:true).frame(width:70)}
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
                    SourceIcon(kind:item.kind,returning:item.kind == .projector && active != item.id)
                        .foregroundStyle(active==item.id ? Color.accentColor:Color.primary)
                        .frame(minWidth:48,maxWidth:compact ? 64:.infinity,minHeight:50)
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
        VStack(alignment:.leading,spacing:4){
            Button{home.showLibrary=true} label:{
                HStack{
                    if home.d.orderedFavorites.isEmpty {
                        Text("Приложения").font(.headline).foregroundStyle(Color.primary)
                    } else {
                        Label("Избранное",systemImage:"star.fill").font(.headline).foregroundStyle(Color.orange)
                    }
                    Spacer()
                    if home.loading{ProgressView()}
                    Text("Все").font(.subheadline)
                    Image(systemName:"chevron.right").font(.caption.bold())
                }.frame(minHeight:44)
            }
            if home.d.kind == .stick && !home.d.usesADB && (try? Vault.read(home.d.id.uuidString))==nil {
                Button("Только недавние · подключить список"){settings=true}.font(.footnote)
            } else if home.d.usesADB {
                Button{settings=true}label:{
                    Label(home.adbStatus,systemImage:"info.circle").font(.footnote)
                }
            } else if home.visible.isEmpty {
                Text(home.d.kind == .stick ? "Откройте приложение на стике или подключите Beam TV.":"Список пока пуст").font(.footnote).foregroundStyle(.secondary)
            }
            ScrollView(.horizontal,showsIndicators:false){
                LazyHStack(spacing:12){
                    ForEach(home.visible){tile in
                        Button {home.launch(tile)} label:{
                            AppArt(device:home.d,tile:tile,width:144)
                        }.buttonStyle(.plain).accessibilityLabel(tile.name)
                        .modifier(CoverMenu(device:home.d,tile:tile))
                    }
                }
            }
        }
    }
}

@MainActor private final class CoverStore:ObservableObject {
    static let shared=CoverStore()
    @Published var revision=0
    private let folder=URL.applicationSupportDirectory.appendingPathComponent("BeamCovers",isDirectory:true)
    func url(_ device:Device,_ tile:Tile)->URL {
        let digest=SHA256.hash(data:Data((device.id.uuidString+tile.id).utf8))
        return folder.appendingPathComponent(digest.map{String(format:"%02x",$0)}.joined()+".jpg")
    }
    func update(_ data:Data?,device:Device,tile:Tile)throws {
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let file=url(device,tile)
        if let data {
            guard let image=Self.thumbnail(data),let jpeg=image.jpegData(compressionQuality:0.9) else{
                throw BeamError.message("Не удалось прочитать изображение")
            }
            try jpeg.write(to:file,options:.atomic)
        } else if FileManager.default.fileExists(atPath:file.path) {
            try FileManager.default.removeItem(at:file)
        }
        revision += 1
    }
    static func thumbnail(_ data:Data)->UIImage? {
        guard let source=CGImageSourceCreateWithData(data as CFData,nil) else{return nil}
        let options:[CFString:Any]=[kCGImageSourceCreateThumbnailFromImageAlways:true,
            kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:768]
        guard let cg=CGImageSourceCreateThumbnailAtIndex(source,0,options as CFDictionary) else{return nil}
        return UIImage(cgImage:cg)
    }
}

private struct CoverMenu:ViewModifier {
    let device:Device
    let tile:Tile
    init(device:Device,tile:Tile){self.device=device;self.tile=tile}
    @ObservedObject private var store=CoverStore.shared
    @State private var choosing=false
    @State private var selection:PhotosPickerItem?
    @State private var error=""
    func body(content:Content)->some View {
        content.contextMenu{
            Button{choosing=true}label:{Label("Выбрать обложку",systemImage:"photo")}
            if FileManager.default.fileExists(atPath:store.url(device,tile).path){
                Button{
                    do {try CoverStore.shared.update(nil,device:device,tile:tile)}
                    catch {self.error=error.localizedDescription}
                }label:{Label("Вернуть исходную",systemImage:"arrow.counterclockwise")}
            }
        }
        .photosPicker(isPresented:$choosing,selection:$selection,matching:.images)
        .onChange(of:selection){_,item in
            guard let item else{return}
            let original=device
            Task { @MainActor in
                defer {selection=nil}
                do {
                    guard let bytes=try await item.loadTransferable(type:Data.self) else{throw BeamError.message("Фото недоступно")}
                    try CoverStore.shared.update(bytes,device:original,tile:tile)
                } catch {self.error=error.localizedDescription}
            }
        }
        .alert("Обложка",isPresented:Binding(get:{!error.isEmpty},set:{if !$0{error=""}})){
            Button("ОК"){error=""}
        }message:{Text(error)}
    }
}

struct AppArt:View {
    let device:Device
    let tile:Tile
    let width:CGFloat
    init(device:Device,tile:Tile,width:CGFloat=72){
        self.device=device;self.tile=tile;self.width=width
    }
    @ObservedObject private var covers=CoverStore.shared
    @ObservedObject private var imageSource=Home.shared
    @State private var image:UIImage?
    @State private var custom=false
    private static let cache:NSCache<NSString,UIImage> = {
        let images=NSCache<NSString,UIImage>()
        images.countLimit=140
        return images
    }()
    private var imageID:String {device.id.uuidString+tile.id+(tile.icon ?? "")+imageSource.artRevision+String(covers.revision)}
    private var tint:Color {
        let hue=tile.id.utf8.reduce(0){($0*31+Int($1))%360}
        return Color(hue:Double(hue)/360,saturation:0.68,brightness:0.55)
    }
    var body:some View {
        ZStack{
            LinearGradient(colors:[tint,tint.opacity(0.65),.black.opacity(0.9)],startPoint:.topLeading,endPoint:.bottomTrailing)
                .background(.black)
            if let image,custom || image.size.width>image.size.height*1.2 {
                Image(uiImage:image).resizable().scaledToFill().frame(width:width,height:width*9/16).clipped()
            } else {
                VStack(spacing:4) {
                    if let image,width>100 {
                        Image(uiImage:image).resizable().scaledToFit().frame(width:34,height:34).clipShape(RoundedRectangle(cornerRadius:7))
                    }
                    Text(tile.name).font(width>100 ? .subheadline.bold():.caption2.bold())
                        .lineLimit(2).minimumScaleFactor(0.7).foregroundStyle(.white).multilineTextAlignment(.center)
                }.padding(.horizontal,5)
            }
        }.frame(width:width,height:width*9/16).clipShape(RoundedRectangle(cornerRadius:width/11,style:.continuous))
        .task(id:imageID){
            let key=imageID as NSString
            custom=false
            if let saved=UIImage(contentsOfFile:covers.url(device,tile).path) {
                custom=true;image=saved;return
            }
            image=Self.cache.object(forKey:key)
            guard image==nil else{return}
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
            if !Task.isCancelled,let data,data.count<2_000_000,let pic=CoverStore.thumbnail(data){Self.cache.setObject(pic,forKey:key);image=pic}
        }
    }
}

struct Library:View {
    @ObservedObject var home:Home
    @Environment(\.dismiss) private var dismiss
    @State private var query=""
    @State private var dragging:String?
    @State private var manual=""
    private func appRow(_ tile:Tile)->some View {
        HStack(spacing:2){
            Image(systemName:"line.3.horizontal").foregroundStyle(.secondary)
                .frame(width:34,height:50).contentShape(Rectangle())
                .onDrag{dragging=tile.id;return NSItemProvider(object:tile.id as NSString)}
                .accessibilityLabel("Позиция "+tile.name)
                .accessibilityAdjustableAction{direction in
                    let ids=home.tiles.map(\.id)
                    guard let i=ids.firstIndex(of:tile.id) else{return}
                    switch direction {
                    case .increment where i+1<ids.count:home.reorder(IndexSet(integer:i),i+2)
                    case .decrement where i>0:home.reorder(IndexSet(integer:i),i-1)
                    default:break
                    }
                }
            Button {home.launch(tile);dismiss()} label:{
                HStack{
                    AppArt(device:home.d,tile:tile)
                    VStack(alignment:.leading){
                        Text(tile.name)
                        Text(tile.id).foregroundStyle(.secondary).font(.caption).lineLimit(1)
                    }
                }
            }.buttonStyle(.plain).modifier(CoverMenu(device:home.d,tile:tile))
            Spacer()
            Button {
                let homeOrder=home.tiles.map(\.id)
                home.edit{d in
                    if d.appOrder==nil {d.appOrder=homeOrder}
                    if d.favorites.contains(where:{$0.id==tile.id}) {d.favorites.removeAll{$0.id==tile.id}}
                    else {d.favorites.append(tile);d.hidden.remove(tile.id)}
                };home.snapshot(home.ready)
            }label:{Image(systemName:home.d.favorites.contains(where:{$0.id==tile.id}) ? "star.fill":"star").foregroundStyle(Color.orange).font(.title3.bold()).frame(width:44,height:44)}
                .accessibilityLabel("Избранное").buttonStyle(.borderless)
            Button {
                home.edit{d in if !d.hidden.insert(tile.id).inserted {d.hidden.remove(tile.id)}}
                home.snapshot(home.ready)
            }label:{Image(systemName:home.d.hidden.contains(tile.id) ? "eye.slash.fill":"eye.fill").foregroundStyle(home.d.hidden.contains(tile.id) ? Color.red:Color.blue).font(.title3).frame(width:44,height:44)}
                .accessibilityLabel(home.d.hidden.contains(tile.id) ? "Показать на пульте":"Скрыть с пульта").buttonStyle(.borderless)
        }.contentShape(Rectangle())
        .onDrop(of:[UTType.plainText],delegate:AppPosition(home:home,dragging:$dragging,target:tile.id))
    }
    var body:some View {
        NavigationStack{
            List{
                Section{
                    if home.d.usesADB || !home.adbStatus.isEmpty {Text(home.adbStatus).font(.footnote)}
                    Button(home.d.kind == .stick && !home.d.usesADB && (try? Vault.read(home.d.id.uuidString))==nil ? "Все приложения на ТВ":"Обновить список"){home.reload()}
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
                Section("Звезда оставляет на пульте только избранное. Удерживайте обложку для замены."){
                    ForEach(home.tiles.filter{query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || $0.id.localizedCaseInsensitiveContains(query)}){tile in
                        appRow(tile)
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

private struct AppPosition:DropDelegate {
    let home:Home
    @Binding var dragging:String?
    let target:String
    func dropUpdated(info:DropInfo)->DropProposal? { DropProposal(operation:.move) }
    func performDrop(info:DropInfo)->Bool {
        guard let source=dragging,source != target else{return false}
        dragging=nil
        Task { @MainActor in
            let ids=home.tiles.map(\.id)
            guard let from=ids.firstIndex(of:source),let to=ids.firstIndex(of:target) else{return}
            withAnimation{home.reorder(IndexSet(integer:from),to>from ? to+1:to)}
        }
        return true
    }
}

private extension View {
    @ViewBuilder func beamGlass()->some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0,*) {self.glassEffect(.regular,in:Capsule())}
        else {self.background(.ultraThinMaterial,in:Capsule())}
        #else
        self.background(.ultraThinMaterial,in:Capsule())
        #endif
    }
    func remoteKey(_ key:String,_ title:String,_ home:Home)->some View {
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
                        try? await Task.sleep(nanoseconds:330_000_000)
                        guard !Task.isCancelled,token==id else{return}
                        held=true
                        home.beginHold(key,id:id)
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
