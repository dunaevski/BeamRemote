import SwiftUI
import UIKit
import ImageIO
import CoreMotion
import AVFAudio
import MediaPlayer

// Holding the icon on the Home Screen offers the projector and its inputs.
@MainActor final class QuickActions:ObservableObject {
    static let shared=QuickActions()
    static let source="local.beam.source"
    // Waits until the scene is active, because connecting again would cancel the switch.
    @Published var pending:UUID?
    // Becoming active reconnects, which would cancel the switch that has just begun.
    var started=Date.distantPast
    var busy:Bool {pending != nil || started.timeIntervalSinceNow > -3}
    private static var last:[Device]?
    func accept(_ item:UIApplicationShortcutItem)->Bool {
        guard item.type==Self.source,let id=(item.userInfo?["device"] as? String).flatMap({UUID(uuidString:$0)}) else{return false}
        pending=id
        return true
    }
    static func update(_ room:Room) {
        let devices=Array(room.switchable.prefix(4))
        guard devices.map(\.id) != last?.map(\.id) || devices.map(\.name) != last?.map(\.name) || devices.map(\.input) != last?.map(\.input) else{return}
        last=devices
        UIApplication.shared.shortcutItems=devices.map{device in
            UIApplicationShortcutItem(type:source,localizedTitle:device.name,
                localizedSubtitle:device.kind == .projector ? "Вернуться на проектор":"HDMI "+String(device.input),
                icon:UIApplicationShortcutIcon(systemImageName:device.kind.symbol),
                userInfo:["device":device.id.uuidString as NSString])
        }
    }
}
final class BeamDelegate:NSObject,UIApplicationDelegate {
    func application(_ application:UIApplication,configurationForConnecting session:UISceneSession,options:UIScene.ConnectionOptions)->UISceneConfiguration {
        let configuration=UISceneConfiguration(name:nil,sessionRole:session.role)
        configuration.delegateClass=BeamScene.self
        return configuration
    }
}
// Notices that Beam is in use, and leaves every touch to the views.
final class TouchWatch:UIGestureRecognizer {
    override func touchesBegan(_ touches:Set<UITouch>,with event:UIEvent) {
        Home.shared.touched()
        state = .failed
    }
}
final class BeamScene:NSObject,UIWindowSceneDelegate {
    func sceneDidBecomeActive(_ scene:UIScene) {
        Home.shared.touched()
        for window in (scene as? UIWindowScene)?.windows ?? [] where window.gestureRecognizers?.contains(where:{$0 is TouchWatch}) != true {
            let watch=TouchWatch()
            watch.cancelsTouchesInView=false;watch.delaysTouchesEnded=false
            window.addGestureRecognizer(watch)
        }
    }
    func scene(_ scene:UIScene,willConnectTo session:UISceneSession,options:UIScene.ConnectionOptions) {
        if let item=options.shortcutItem {_=QuickActions.shared.accept(item)}
    }
    func windowScene(_ scene:UIWindowScene,performActionFor item:UIApplicationShortcutItem,completionHandler:@escaping(Bool)->Void) {
        completionHandler(QuickActions.shared.accept(item))
    }
}

@main struct BeamApp: App {
    @UIApplicationDelegateAdaptor(BeamDelegate.self) private var delegate
    var body: some Scene {
        WindowGroup { Console() }.commands { RemoteCommands() }
    }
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
        case .stick:defaults=[.patchwall,.back,.home]
        case .projector:defaults=[.home,.back,.menu]
        default:defaults=[.back,.home]
        }
        // The stick has no use for Menu. An order saved with it predates the current set.
        let saved=kind == .stick && buttonOrder?.contains("menu")==true ? nil:buttonOrder
        let order=(saved ?? []).compactMap{RemoteButton(rawValue:$0)}.filter{defaults.contains($0)}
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
    private var keys:some View {
        HStack(spacing:6) {
            ForEach(0..<4,id:\.self) { _ in
                BeamSkeleton(radius:28).frame(width:56,height:56).frame(maxWidth:.infinity)
            }
        }
    }
    var body:some View {
        VStack(spacing:14) {
            BeamSkeleton(radius:32).frame(height:padHeight)
            ForEach(sections,id:\.self) { section in
                switch section {
                case "Кнопки": keys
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

// The remote keeps the screen on. Face down, the proximity sensor turns it off at once
// and the usual auto-lock applies. Lifting the phone brings the remote back.
@MainActor final class ScreenRest {
    static let shared=ScreenRest()
    private let motion=CMMotionManager()
    private var posture=FacePosture()
    private var running=false
    // The screen faces the table, so nobody sees what the polls bring.
    private(set) var resting=false
    func start() {
        guard !running else{return}
        running=true;posture=FacePosture();apply()
        guard motion.isAccelerometerAvailable else{return}
        motion.accelerometerUpdateInterval=0.3
        motion.startAccelerometerUpdates(to:.main) { data,_ in
            guard let force=data?.acceleration else{return}
            MainActor.assumeIsolated {ScreenRest.shared.add(force.x,force.y,force.z)}
        }
    }
    func stop() {
        running=false;resting=false
        motion.stopAccelerometerUpdates()
        UIDevice.current.isProximityMonitoringEnabled=false
        UIApplication.shared.isIdleTimerDisabled=false
    }
    private func add(_ x:Double,_ y:Double,_ z:Double) {
        guard running else{return}
        posture.add(x,y,z);apply()
        if posture.moving {Home.shared.touched()}
    }
    private func apply() {
        let device=UIDevice.current,app=UIApplication.shared
        if device.isProximityMonitoringEnabled != posture.down {device.isProximityMonitoringEnabled=posture.down}
        let down=posture.resting(near:device.isProximityMonitoringEnabled && device.proximityState)
        if resting && !down {resting=false;Home.shared.touched()}
        resting=down
        let awake = !down
        if app.isIdleTimerDisabled != awake {app.isIdleTimerDisabled=awake}
    }
}

// The side keys of the iPhone change the volume of the TV while the remote is open.
// iOS reports only the phone's own level, so Beam puts it back after every press.
@MainActor final class VolumeKeys:ObservableObject {
    static let shared=VolumeKeys()
    // While this view is in the window, iOS does not draw its own volume indicator.
    let view=MPVolumeView(frame:CGRect(x:0,y:0,width:1,height:1))
    @Published private(set) var louder:Bool?
    @Published private(set) var presses=0
    private var watch:NSKeyValueObservation?
    private var route:NSObjectProtocol?
    private var steps:VolumeSteps?
    private var original:Float?
    private var press:((Bool)->Void)?
    private var turn=0
    private var hide:Task<Void,Never>?
    func start(_ press:@escaping (Bool)->Void)async {
        stop()
        let mine=turn
        let ready=await Task.detached {
            let session=AVAudioSession.sharedInstance()
            do {
                try session.setCategory(.ambient,options:.mixWithOthers)
                try session.setActive(true)
                return true
            } catch {return false}
        }.value
        guard ready,mine==turn,!Task.isCancelled else{return}
        let session=AVAudioSession.sharedInstance(),level=session.outputVolume
        let steps=VolumeSteps(level)
        self.steps=steps;self.press=press;original=level
        if steps.rest != level {set(steps.rest)}
        watch=session.observe(\.outputVolume,options:.new) { _,change in
            guard let value=change.newValue else{return}
            DispatchQueue.main.async {MainActor.assumeIsolated {VolumeKeys.shared.changed(value,mine)}}
        }
        // Headphones have a level of their own.
        route=NotificationCenter.default.addObserver(forName:AVAudioSession.routeChangeNotification,object:nil,queue:.main) { note in
            let reason=(note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap(AVAudioSession.RouteChangeReason.init)
            guard reason == .newDeviceAvailable || reason == .oldDeviceUnavailable else{return}
            MainActor.assumeIsolated {
                let keys=VolumeKeys.shared
                guard mine==keys.turn,let press=keys.press else{return}
                keys.original=nil
                Task {await keys.start(press)}
            }
        }
    }
    func stop() {
        turn+=1
        watch=nil;press=nil
        if let route {NotificationCenter.default.removeObserver(route)}
        route=nil
        if let original,let steps,original != steps.rest {set(original)}
        original=nil;steps=nil
    }
    private func changed(_ value:Float,_ mine:Int) {
        guard mine==turn,let up=steps?.change(value),let rest=steps?.rest else{return}
        set(rest)
        press?(up)
        louder=up;presses+=1
        hide?.cancel()
        hide=Task {
            try? await Task.sleep(nanoseconds:1_500_000_000)
            if !Task.isCancelled {louder=nil}
        }
    }
    private func set(_ value:Float) {
        view.subviews.compactMap{$0 as? UISlider}.first?.value=value
    }
}
private struct VolumeHost:UIViewRepresentable {
    func makeUIView(context:Context)->UIView {
        let box=UIView()
        box.addSubview(VolumeKeys.shared.view)
        return box
    }
    func updateUIView(_ view:UIView,context:Context){}
}
// Slides out next to the side keys and leans towards the pressed one.
private struct VolumeBanner:View {
    private struct Stretch {var width=1.0,height=1.0}
    @ObservedObject var home:Home
    @ObservedObject private var keys=VolumeKeys.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let edge:HorizontalEdge
    private var level:Double? {
        let parts=home.volume.split(separator:"/").compactMap{Double($0.trimmingCharacters(in:.whitespaces))}
        guard parts.count==2,parts[1]>0 else{return nil}
        return min(1,max(0,parts[0]/parts[1]))
    }
    private func pill(_ louder:Bool)->some View {
        ZStack(alignment:.bottom) {
            Color.black.opacity(0.78)
            if let level {
                Color.accentColor.frame(height:200*level)
                VStack {
                    Text(home.volume.split(separator:"/").first.map(String.init) ?? "").font(.footnote.weight(.bold)).monospacedDigit()
                        .contentTransition(.numericText())
                    Spacer()
                    Image(systemName:level==0 ? "speaker.slash.fill":"speaker.wave.2.fill",variableValue:level).font(.body.weight(.semibold))
                }.foregroundStyle(.white).padding(.vertical,16)
            } else {
                Image(systemName:louder ? "plus":"minus").font(.title2.weight(.bold)).foregroundStyle(.white)
                    .contentTransition(.symbolEffect(.replace)).frame(maxHeight:.infinity)
            }
        }
        .frame(width:54,height:level==nil ? 96:200)
        .clipShape(RoundedRectangle(cornerRadius:27,style:.continuous))
        .shadow(color:.black.opacity(0.25),radius:14,y:4)
        .animation(.spring(duration:0.3,bounce:0.25),value:home.volume)
        .keyframeAnimator(initialValue:Stretch(),trigger:reduceMotion ? 0:keys.presses) {content,value in
            content.scaleEffect(x:value.width,y:value.height,anchor:louder ? .bottom:.top)
        } keyframes:{_ in
            KeyframeTrack(\.height) {SpringKeyframe(1.09,duration:0.11);SpringKeyframe(1,duration:0.35,spring:.bouncy)}
            KeyframeTrack(\.width) {SpringKeyframe(0.93,duration:0.11);SpringKeyframe(1,duration:0.35,spring:.bouncy)}
        }
        .accessibilityElement(children:.ignore)
        .accessibilityLabel(home.volume.isEmpty ? (louder ? "Громче":"Тише"):"Громкость "+home.volume)
    }
    var body:some View {
        ZStack {
            if let louder=keys.louder {
                pill(louder).transition(reduceMotion ? .opacity:.move(edge:edge == .leading ? .leading:.trailing).combined(with:.opacity).combined(with:.scale(scale:0.7)))
            }
        }.padding(.horizontal,10).padding(.top,44)
        .animation(.spring(duration:0.35,bounce:0.3),value:keys.louder==nil).allowsHitTesting(false)
    }
}

// SwiftUI gestures do not report the number of fingers.
private final class PadFingers {var several=false}
private struct TwoFingerTap:UIViewRepresentable {
    let fingers:PadFingers
    let began:()->Void
    let tapped:()->Void
    final class Area:UIView {
        let watcher=Watcher()
        override func didMoveToWindow() {
            super.didMoveToWindow()
            watcher.view?.removeGestureRecognizer(watcher)
            guard window != nil else{return}
            // The page's own view: touches on a sheet above it do not get here.
            var next:UIResponder?=self
            while let item=next,!(item is UIViewController) {next=item.next}
            ((next as? UIViewController)?.view ?? superview)?.addGestureRecognizer(watcher)
        }
    }
    final class Watcher:UIGestureRecognizer {
        weak var area:UIView?
        var fingers:PadFingers?
        var began:()->Void={}
        var tapped:()->Void={}
        private var starts=[UITouch:CGPoint]()
        private var since:TimeInterval=0
        private var valid=true
        override func touchesBegan(_ touches:Set<UITouch>,with event:UIEvent) {
            guard let area else{return}
            for touch in touches where area.bounds.contains(touch.location(in:area)) {
                if starts.isEmpty {fingers?.several=false;valid=true;since=touch.timestamp}
                starts[touch]=touch.location(in:area)
            }
            if starts.count==2 {fingers?.several=true;began()}
            if starts.count>2 {valid=false}
        }
        override func touchesMoved(_ touches:Set<UITouch>,with event:UIEvent) {
            for touch in touches {
                guard let from=starts[touch] else{continue}
                let now=touch.location(in:area)
                if hypot(now.x-from.x,now.y-from.y)>24 {valid=false}
            }
        }
        override func touchesEnded(_ touches:Set<UITouch>,with event:UIEvent) {finish(touches,true)}
        override func touchesCancelled(_ touches:Set<UITouch>,with event:UIEvent) {finish(touches,false)}
        private func finish(_ touches:Set<UITouch>,_ ended:Bool) {
            let known=touches.filter{starts[$0] != nil}
            guard !known.isEmpty else{if starts.isEmpty {state = .failed};return}
            if !ended {valid=false}
            let last=known.map(\.timestamp).max() ?? 0
            known.forEach{starts[$0]=nil}
            guard starts.isEmpty else{return}
            if fingers?.several==true,valid,last-since<0.45 {tapped()}
            state = .failed
        }
        override func reset() {super.reset();starts=[:]}
    }
    func makeUIView(context:Context)->Area {
        let area=Area()
        area.isUserInteractionEnabled=false
        area.watcher.area=area
        area.watcher.cancelsTouchesInView=false
        area.watcher.delaysTouchesEnded=false
        return area
    }
    func updateUIView(_ area:Area,context:Context) {
        area.watcher.fingers=fingers;area.watcher.began=began;area.watcher.tapped=tapped
    }
    static func dismantleUIView(_ area:Area,coordinator:()) {area.watcher.view?.removeGestureRecognizer(area.watcher)}
}

struct Console:View {
    @StateObject private var home=Home.shared
    @Environment(\.scenePhase) private var phase
    @Namespace private var selection
    @ObservedObject private var panels=Panels.shared
    @ObservedObject private var quick=QuickActions.shared
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var keyboardActive:Bool
    @State private var finger:CGPoint?
    @State private var swiped:String?
    @State private var tilt:String?
    @GestureState private var touching=false
    @State private var padTask:Task<Void,Never>?
    @State private var padID:UUID?
    @State private var padHeld=false
    @State private var moved=false
    @State private var origin=CGSize.zero
    @State private var padWidth:CGFloat=0
    @State private var fingers=PadFingers()
    @State private var sideTap:(key:String,at:Date,skipping:Bool)?
    @State private var waitingOK:Task<Void,Never>?
    @State private var flash:(key:String,seconds:Int)?
    @State private var flashID=0
    private var surface:Color {Color(uiColor:.secondarySystemGroupedBackground)}
    private var touch:Bool {home.d.touch}
    private func press(_ cmd:String,_ feel:Haptics.Feel = .key){Haptics.play(feel);home.press(cmd)}
    private var wide:Bool {width == .regular}
    private var idle:Bool {phase == .active && !panels.settings && !panels.general && !home.showLibrary}
    private var layout:some View {
        Group {
            if wide {
                NavigationSplitView {
                    Sidebar(home:home).navigationSplitViewColumnWidth(min:240,ideal:290,max:340)
                } detail:{
                    NavigationStack {remote}
                        .focusable().focusEffectDisabled().focused($keyboardActive)
                        .onKeyPress(keys:[.upArrow,.downArrow,.leftArrow,.rightArrow],phases:[.down,.repeat]){key in
                            hardwareKey(key.key == .upArrow ? "up":key.key == .downArrow ? "down":key.key == .leftArrow ? "left":"right")
                        }
                        .onKeyPress(.return){hardwareKey("enter")}
                        .onKeyPress(.space){hardwareKey("play")}
                        .onKeyPress(.escape){hardwareKey("back")}
                        .onAppear{keyboardActive=true}
                }.navigationSplitViewStyle(.balanced)
            } else {
                NavigationStack {remote.safeAreaInset(edge:.bottom){dock}}
            }
        }
    }
    private func hardwareKey(_ command:String)->SwiftUI.KeyPress.Result {
        guard idle,home.console==nil,home.inputPanel==nil,!panels.open else{return .ignored}
        home.press(command);return .handled
    }
    private var remote:some View {
        GeometryReader { geo in
            ScrollView {
                VStack(spacing:16){
                    if !home.showWakeButton && !home.sourceNotice.isEmpty {sourceMessage}
                    content(geo.size)
                }.frame(maxWidth:columns(geo.size) ? 1180:wide ? 720:510).padding(.horizontal,wide ? 28:18)
                .padding(.top,wide ? 16:6).padding(.bottom,20).frame(maxWidth:.infinity)
            }.scrollBounceBehavior(.basedOnSize)
        }
        .background(Backdrop(home:home).ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline).toolbar{toolbar}
        // The keys are on the left of an iPhone and near the right corner of an iPad.
        .overlay(alignment:wide ? .topTrailing:.topLeading){VolumeBanner(home:home,edge:wide ? .trailing:.leading)}
    }
    // Recording needs the audio session for itself. Without a device the keys belong to the phone.
    private var sideKeys:Bool {
        idle && home.inputPanel==nil && (home.console != nil || home.ready || home.d.kind == .projector && !home.projectorOffline && validIP(home.d.host))
    }
    // On a wide iPad the remote stands on the right, under the thumb. In portrait it takes the lower half.
    private func columns(_ size:CGSize)->Bool {wide && size.width>=680 && size.width>size.height}
    private func remoteWidth(_ size:CGSize)->CGFloat {min(460,max(320,size.width*0.43))}
    private func message(_ title:String,_ text:String,_ size:CGSize,settings:Bool=false)->some View {
        ContentUnavailableView {
            Label(title,systemImage:"wifi.slash")
        } description:{Text(text)} actions:{
            Button("Повторить подключение"){home.connect()}.buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
            if settings {Button("Параметры стика"){panels.settings=true}}
        }.frame(minHeight:max(240,size.height-30))
    }
    @ViewBuilder private func content(_ size:CGSize)->some View {
        if let console=home.console {
            gameSession(console).frame(maxWidth:510)
        } else if home.projectorWaiting || home.stickConnecting {
            RemoteSkeleton(sections:home.d.sections.filter{!home.d.disabled.contains($0)},padHeight:padHeight(size))
                .frame(maxWidth:columns(size) ? remoteWidth(size):wide ? 720:510)
                .frame(maxWidth:.infinity,alignment:columns(size) ? .trailing:.center)
        } else if home.d.kind == .stick && !home.ready {
            message("Стик не подключён",home.status,size,settings:true)
        } else if home.showWakeButton {
            wakeButton.frame(maxWidth:.infinity,minHeight:max(240,size.height-30))
        } else if home.projectorOffline && home.d.kind == .projector {
            message("Проектор недоступен","Проверьте питание проектора и подключение к Wi-Fi.",size)
        } else if columns(size) {
            HStack(alignment:.top,spacing:32) {
                VStack(spacing:24) {
                    if home.media != nil {PlayerCard(home:home)}
                    sections(grid:true){$0=="Приложения"}
                }.frame(maxWidth:.infinity)
                VStack(spacing:20) {
                    connection;pad.frame(height:padHeight(size))
                    if !keysShown {voiceKey}
                    sections{$0 != "Приложения"}
                }.frame(width:remoteWidth(size))
            }
        } else if wide {
            connection
            if home.media != nil {PlayerCard(home:home)}
            sections{$0=="Приложения"}
            pad.frame(height:padHeight(size))
            if !keysShown {voiceKey}
            sections{$0 != "Приложения"}
        } else {
            connection
            if home.media != nil {NowPlayingCard(home:home){panels.player=true}}
            pad.frame(height:padHeight(size))
            if !keysShown {voiceKey}
            sections{_ in true}
        }
    }
    private func padHeight(_ size:CGSize)->CGFloat {
        if columns(size) {return min(760,max(300,size.height-132))}
        if wide {return min(640,max(320,size.height-(home.media==nil ? 306:home.artwork==nil ? 636:660)))}
        return min(440,max(340,size.height-(home.media==nil ? 250:344)))
    }
    @ViewBuilder private func sections(grid:Bool=false,_ include:@escaping (String)->Bool)->some View {
        ForEach(home.d.sections.filter{include($0) && !home.d.disabled.contains($0)},id:\.self){section in
            switch section {
            case "Приложения":if grid {appGrid} else {strip}
            case "Кнопки":actions
            default:EmptyView()
            }
        }
    }
    @ViewBuilder private var connection:some View {
        if !home.ready && !(home.d.kind == .projector && validIP(home.d.host)) {
            Button{panels.settings=true}label:{
                Label(home.status == "Подключение…" ? home.status:"Настроить подключение",systemImage:"network")
                    .font(.subheadline.weight(.medium)).frame(maxWidth:.infinity,minHeight:46)
            }.buttonStyle(KeyStyle(shape:Capsule()))
        }
    }
    var body:some View {
        layout
        .onAppear{Haptics.prepare();if phase == .active {ScreenRest.shared.start()};if !home.ready && home.wakeStatus.isEmpty && home.inputPanel==nil {home.connect()}}
        .background(VolumeHost().frame(width:1,height:1).opacity(0.01).allowsHitTesting(false).accessibilityHidden(true))
        .task(id:sideKeys) {
            guard sideKeys else{VolumeKeys.shared.stop();return}
            try? await Task.sleep(nanoseconds:400_000_000)
            guard !Task.isCancelled else{return}
            await VolumeKeys.shared.start {up in Haptics.play(.key);home.press(up ? "volumeup":"volumedown")}
        }
        .task(id:phase == .active ? quick.pending:nil) {
            guard phase == .active,let id=quick.pending else{return}
            quick.started=Date();quick.pending=nil
            panels.close();home.showLibrary=false;home.closeInput()
            if let device=home.dockDevices.first(where:{$0.id==id}) {home.activate(device)}
            else if !home.ready {home.connect()}
        }
        .task(id:idle) {
            if idle {await home.followProjector()}
        }
        .onDisappear{ScreenRest.shared.stop()}
        .onChange(of:phase){_,value in
            if value == .active {ScreenRest.shared.start()}
            if value == .background {ScreenRest.shared.stop()}
            if value != .active {home.endHold()}
            if value == .background {quick.started = .distantPast}
            if value == .active && !quick.busy && !panels.settings && !panels.general && !home.ready && home.wakeStatus.isEmpty && home.inputPanel==nil {home.connect()}
            if value == .background {home.leaveForeground()}
        }
        .onOpenURL { url in
            if url.isFileURL {
                let file=try? CopyFile(url)
                panels.close();home.showLibrary=false
                // The previous sheet has to leave first.
                Task {try? await Task.sleep(nanoseconds:600_000_000);panels.copy=file}
                return
            }
            guard url.scheme=="beamremote" else{return}
            if url.host=="remote" {
                home.showLibrary=false;panels.close();home.closeInput()
                return
            }
            if url.host=="projector",let host=Snapshot.localHost(url.lastPathComponent),
               let device=home.dockDevices.first(where:{$0.kind == .projector && $0.host==host}) {
                panels.general=false;panels.settings=false;home.showLibrary=false;show(device.id)
                return
            }
            guard url.host=="room",let id=UUID(uuidString:url.lastPathComponent),
                  let device=home.house.rooms.first(where:{$0.id==id})?.active else{return}
            panels.general=false;panels.settings=false;home.showLibrary=false;show(device.id)
        }
        .onChange(of:home.d.host){_,_ in APKTransfer.shared.reset()}
        .onChange(of:home.d.adbPort){_,_ in APKTransfer.shared.reset()}
        .onChange(of:home.d.id){_,_ in home.checkPlayerDevice();APKTransfer.shared.reset()}
        .onChange(of:home.consoleID){_,_ in home.checkPlayerDevice();APKTransfer.shared.reset()}
        .onChange(of:home.keyboardRequest){_,_ in
            if home.d.kind.automaticKeyboard && home.consoleID==nil && idle && home.inputPanel==nil {
                home.openPanel(.keyboard)
            }
        }
        .sheet(item:$home.inputPanel){panel in
            if panel == .stickVoice {
                StickVoiceSheet(home:home).presentationDetents([.medium])
            } else if panel == .siriVoice {
                SiriSheet(home:home).presentationDetents([.medium])
            } else {
                InputSheet(home:home,panel:panel)
            }
        }
        .sheet(isPresented:$panels.player){ExpandedPlayer(home:home).presentationDetents(home.artwork==nil ? [.medium,.large]:[.large])}
        .sheet(isPresented:$panels.sleep){SleepPanel(home:home,device:home.d).presentationDetents([.height(430),.large])}
        .sheet(isPresented:$panels.general){SettingsScreen(home:home)}
        .sheet(item:$panels.copy){RestoreScreen(home:home,file:$0)}
        .sheet(isPresented:$panels.settings){
            if let console=home.console {DeviceEditor(home:home,value:console)}
            else {RemoteSettings(home:home)}
        }
        .sheet(isPresented:$home.showLibrary){Library(home:home)}
        .onChange(of:home.warning){_,text in if !text.isEmpty {Haptics.play(.failure)}}
        .alert("Beam",isPresented:Binding(get:{!home.warning.isEmpty},set:{if !$0{home.warning=""}})){
            Button("Закрыть",role:.cancel){home.warning=""}
        } message:{Text(home.warning)}
    }
    // Selecting the same remote again would interrupt a projector that is being switched on.
    private func show(_ id:UUID){
        if home.d.id != id || home.wakeStatus.isEmpty {home.select(id)}
    }
    private var wakeButton:some View {
        Button {home.wakeProjector()} label:{
            VStack(spacing:20){
                Image(systemName:"power").font(.system(size:52,weight:.medium)).foregroundStyle(Color.accentColor)
                    .frame(width:136,height:136).keyFace(Circle())
                Text("Включить проектор").font(.title3.weight(.semibold))
            }
        }.buttonStyle(TileStyle()).accessibilityHint("Через Apple TV")
        .simultaneousGesture(TapGesture().onEnded{Haptics.play(.hold)})
    }
    private var voiceTitle:String {
        switch home.d.kind {
        case .stick:return "Google Ассистент"
        case .apple:return "Siri"
        case .projector:return "Поиск в SmartTube"
        default:return "Голосовой поиск"
        }
    }
    private var voiceKey:some View {
        Button{home.assistant()}label:{
            Image(systemName:"mic.fill").font((wide ? Font.title2:.title3).weight(.semibold)).frame(width:wide ? 70:56,height:wide ? 70:56)
        }.buttonStyle(KeyStyle(shape:Circle())).accessibilityLabel(voiceTitle)
            .contextMenu{
                if home.d.kind == .stick || home.d.kind == .apple {
                    Button{home.openPanel(.search)}label:{Label("Поиск диктовкой",systemImage:"magnifyingglass")}
                } else if home.d.kind == .projector {
                    Button{home.openPanel(.search)}label:{Label("Поиск в Google",systemImage:"magnifyingglass")}
                }
                // The keyboard opens by itself. This is the way in when the TV stays silent.
                Button{home.openPanel(.keyboard)}label:{Label("Клавиатура",systemImage:"keyboard")}
            }
    }
    private var keysShown:Bool {home.d.sections.contains("Кнопки") && !home.d.disabled.contains("Кнопки")}
    private var sourceMessage:some View {
        HStack(spacing:12){
            Image(systemName:"info.circle.fill").foregroundStyle(Color.accentColor)
            Text(home.sourceNotice).font(.footnote).fixedSize(horizontal:false,vertical:true)
                .frame(maxWidth:.infinity,alignment:.leading)
            Button{withAnimation{home.sourceNotice=""}}label:{Image(systemName:"xmark").font(.footnote.bold()).frame(width:36,height:36)}
                .buttonStyle(TileStyle()).foregroundStyle(.secondary).accessibilityLabel("Закрыть")
        }.padding(.leading,16).padding(.trailing,8).padding(.vertical,6)
        .background(surface,in:RoundedRectangle(cornerRadius:20,style:.continuous))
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
    private var subtitle:String {
        if let console=home.console {return home.room.name+" · HDMI "+String(console.input)}
        if home.stickConnecting {return "Подключаюсь к стику…"}
        if home.projectorWaiting {return home.wakeStatus.isEmpty ? "Подключаюсь к проектору…":home.wakeStatus}
        guard home.ready else{return home.room.name}
        return home.room.name+" · "+(home.current.isEmpty ? "Подключено":home.current)
    }
    @ToolbarContentBuilder private var toolbar:some ToolbarContent {
        // On iPad the leading edge belongs to the sidebar button.
        ToolbarItem(placement:wide ? .topBarTrailing:.topBarLeading) {
            Button{panels.general=true}label:{Label("Общие настройки",systemImage:"gearshape")}
        }
        #if compiler(>=6.2)
        if #available(iOS 26.0,*),wide {ToolbarSpacer(.fixed,placement:.topBarTrailing)}
        #endif
        ToolbarItem(placement:.principal) {
            Button{panels.settings=true}label:{
                VStack(spacing:1) {
                    HStack(spacing:4) {
                        Text(home.console?.name ?? home.d.name).font(.headline)
                        Image(systemName:"chevron.down").font(.caption2.bold()).foregroundStyle(.secondary)
                    }
                    Text(subtitle).font(.caption).foregroundStyle(.secondary).contentTransition(.opacity)
                }.lineLimit(1).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityHint("Настройки устройства")
        }
        ToolbarItem(placement:.topBarTrailing) {
            if home.console==nil && !home.projectorWaiting && !home.stickConnecting && !home.showWakeButton {
                if home.d.kind == .ya {
                    Button{home.connect()}label:{Label("Обновить",systemImage:"arrow.clockwise")}
                } else {
                    Button{panels.power=true}label:{Label("Питание",systemImage:"power")}.tint(.red)
                        .confirmationDialog("Питание · "+home.d.name,isPresented:$panels.power,titleVisibility:.visible){
                            if home.d.kind == .apple {Button("Разбудить"){press("wake",.confirm)}}
                            if home.d.projectorADB {Button("Таймер сна"){panels.sleep=true}}
                            Button(home.d.kind == .apple ? "Режим сна":"Переключить питание",role:.destructive){press("power",.hold)}
                            Button("Отмена",role:.cancel){}
                        }
                }
            }
        }
    }
    private func resetPad(){
        padTask?.cancel();padTask=nil
        if let id=padID {home.endHold(id)}
        padID=nil;padHeld=false;moved=false;origin = .zero;finger=nil
    }
    private func startPad(){
        guard padTask==nil,!moved,home.d.kind == .apple || home.d.kind == .stick else{return}
        let id=UUID()
        padID=id
        padTask=Task { @MainActor in
            try? await Task.sleep(nanoseconds:420_000_000)
            guard !Task.isCancelled,padID==id else{return}
            Haptics.play(.hold);padHeld=true
            home.beginHold("enter",id:id)
        }
    }
    // At the sides OK waits for a second tap, but only while a video can be rewound.
    private func padTap(_ x:CGFloat){
        let key=home.canSkip && home.media != nil && padWidth>0 ? (x<padWidth*0.3 ? "backward":x>padWidth*0.7 ? "forward":nil):nil
        if let key,let last=sideTap,last.key==key,last.at.timeIntervalSinceNow > (last.skipping ? -0.7:-0.3) {
            waitingOK?.cancel();waitingOK=nil
            sideTap=(key,Date(),true)
            let more=flash?.key==key ? flash?.seconds ?? 0:0
            show(key,more+10)
            Haptics.play(.swipe)
            Task {try? await home.playerInput(key)}
            return
        }
        sendOK()
        guard let key else{sideTap=nil;press("enter",.confirm);return}
        sideTap=(key,Date(),false)
        waitingOK=Task { @MainActor in
            try? await Task.sleep(nanoseconds:300_000_000)
            if !Task.isCancelled {sendOK()}
        }
    }
    private func sendOK(){
        guard let task=waitingOK else{return}
        task.cancel();waitingOK=nil
        press("enter",.confirm)
    }
    private func twoFingerTap(){
        guard !padHeld,home.console==nil else{return}
        show("play",0)
        press("play",.confirm)
    }
    private func show(_ key:String,_ seconds:Int){
        flashID+=1
        let mine=flashID
        withAnimation(.snappy(duration:0.18)){flash=(key,seconds)}
        Task { @MainActor in
            try? await Task.sleep(nanoseconds:750_000_000)
            if flashID==mine {withAnimation(.easeOut(duration:0.25)){flash=nil}}
        }
    }
    @ViewBuilder private var flashView:some View {
        if let flash {
            VStack(spacing:6) {
                Image(systemName:flash.key=="play" ? "playpause.fill":flash.key=="forward" ? "goforward":"gobackward").font(.title.weight(.semibold))
                if flash.seconds>0 {
                    Text(String(flash.seconds)+" с").font(.subheadline.weight(.semibold)).monospacedDigit().contentTransition(.numericText())
                }
            }.foregroundStyle(Color.accentColor).frame(width:92,height:92)
            .background(Color.accentColor.opacity(0.14),in:Circle())
            .frame(maxWidth:.infinity,alignment:flash.key=="play" ? .center:flash.key=="forward" ? .trailing:.leading)
            .padding(.horizontal,44).transition(.scale(scale:0.7).combined(with:.opacity)).allowsHitTesting(false)
        }
    }
    private func edge(_ key:String)->some View {
        Image(systemName:"chevron.compact."+key)
            .foregroundStyle(swiped==key ? AnyShapeStyle(Color.accentColor):AnyShapeStyle(.tertiary))
            .scaleEffect(swiped==key ? 1.5:1).animation(.snappy(duration:0.18),value:swiped)
    }
    private func swipe(_ key:String){
        press(key,.swipe);swiped=key
        Task { @MainActor in
            try? await Task.sleep(for:.milliseconds(160))
            if swiped==key {swiped=nil}
        }
    }
    private var trackpad:some View {
        ZStack {
            VStack {
                edge("up");Spacer()
                HStack {edge("left");Spacer();edge("right")}
                Spacer();edge("down")
            }.font(.title).padding(16)
            VStack(spacing:6) {
                Text(padHeld ? "Удержание OK":"Касание — OK").font(.caption)
                if home.canSkip && home.media != nil && !padHeld {
                    Text("Дважды сбоку — 10 секунд\nДвумя пальцами — пауза").font(.caption2).multilineTextAlignment(.center)
                }
            }.foregroundStyle(.tertiary).opacity((finger==nil || padHeld) && flash==nil ? 1:0)
            flashView
            GeometryReader { _ in
                if let finger {
                    Circle().fill(RadialGradient(colors:[Color.accentColor.opacity(padHeld ? 0.6:0.38),.clear],center:.center,startRadius:0,endRadius:64))
                        .frame(width:128,height:128).scaleEffect(padHeld ? 1.3:1).position(finger).transition(.opacity)
                }
            }.allowsHitTesting(false).animation(.easeOut(duration:0.18),value:finger==nil).animation(.snappy,value:padHeld)
        }
        .modifier(PanelFill(radius:36))
        .clipShape(RoundedRectangle(cornerRadius:36,style:.continuous))
        .shadow(color:.black.opacity(0.06),radius:5,y:2)
        .contentShape(Rectangle())
        .background(TwoFingerTap(fingers:fingers,began:{padTask?.cancel()},tapped:twoFingerTap))
        .onGeometryChange(for:CGFloat.self){$0.size.width} action:{padWidth=$0}
        .highPriorityGesture(DragGesture(minimumDistance:0,coordinateSpace:.local)
            .updating($touching){_,state,_ in state=true}
            .onChanged { v in
                finger=v.location
                startPad()
                guard !padHeld,!fingers.several else{return}
                if max(abs(v.translation.width),abs(v.translation.height)) >= 14 {padTask?.cancel()}
                let x = v.translation.width - origin.width
                let y = v.translation.height - origin.height
                if max(abs(x),abs(y)) >= 35 {
                    sendOK()
                    moved = true; origin = v.translation
                    swipe(abs(x) > abs(y) ? (x > 0 ? "right":"left") : (y > 0 ? "down":"up"))
                }
            }.onEnded { v in
                if !padHeld && !moved && !fingers.several && max(abs(v.translation.width),abs(v.translation.height)) < 14 {padTap(v.location.x)}
                resetPad()
            })
        .onChange(of:touching){_,active in if !active {resetPad()}}
        .onChange(of:home.d.id){_,_ in waitingOK?.cancel();waitingOK=nil;sideTap=nil;resetPad()}
        .onChange(of:phase){_,state in if state != .active {resetPad()}}
        .onDisappear{resetPad()}
        .accessibilityElement(children:.ignore).accessibilityLabel("Тачпад")
        .accessibilityAddTraits(.isButton).accessibilityAction {press("enter",.confirm)}
        .accessibilityHint("Для навигации выберите стрелки")
    }
    private var ring:some View {
        GeometryReader { geo in
            let side=min(geo.size.width,geo.size.height),shift=side*0.36
            ZStack {
                Color.clear.keyFace(Circle())
                direction("up","Вверх",0)
                direction("right","Вправо",1)
                direction("down","Вниз",2)
                direction("left","Влево",3)
                ForEach(["up","right","down","left"],id:\.self){key in
                    Image(systemName:"chevron."+key).font(.title2.weight(.semibold))
                        .foregroundStyle(tilt==key ? Color.accentColor:Color.primary)
                        .offset(x:key=="left" ? -shift:key=="right" ? shift:0,y:key=="up" ? -shift:key=="down" ? shift:0)
                }.allowsHitTesting(false).accessibilityHidden(true)
                RemoteKey(key:"enter",title:"OK",home:home,shape:Circle(),feel:.confirm){lit in
                    Text("OK").font(.title3.weight(.semibold))
                        .frame(width:side*Wedge.hole*0.9,height:side*Wedge.hole*0.9).keyFace(Circle(),lit:lit,raised:true)
                }
            }
            .frame(width:side,height:side)
            .rotation3DEffect(.degrees(tilt==nil || reduceMotion ? 0:7),
                axis:(x:tilt=="up" ? 1:tilt=="down" ? -1:0,y:tilt=="left" ? -1:tilt=="right" ? 1:0,z:0),perspective:0.5)
            .animation(.spring(duration:0.3,bounce:0.35),value:tilt)
            .frame(maxWidth:.infinity,maxHeight:.infinity)
        }
    }
    private var pad:some View {
        ZStack(alignment:.topTrailing) {
            if touch {trackpad} else {ring}
            Button {
                Haptics.play(.choose)
                withAnimation(.snappy){home.edit{$0.touch.toggle()}}
                moved=false;origin = .zero
            } label:{
                Image(systemName:touch ? "dpad":"hand.draw").font(.title3).foregroundStyle(.secondary)
                    .frame(width:48,height:48).contentShape(Rectangle()).contentTransition(.symbolEffect(.replace))
            }.buttonStyle(TileStyle()).padding(4).accessibilityLabel(touch ? "Показать стрелки":"Показать тачпад")
        }
    }
    private func direction(_ key:String,_ title:String,_ turn:Double)->some View {
        RemoteKey(key:key,title:title,home:home,shape:Wedge(turn:turn),onPress:{down in
            if down {tilt=key} else if tilt==key {tilt=nil}
        }){lit in Wedge(turn:turn).fill(Color.accentColor.opacity(lit ? 0.32:0))}
    }
    private func roundKey(_ key:String,_ symbol:String,_ title:String,_ compact:CGFloat=56)->some View {
        let size=wide ? compact+14:compact
        return RemoteKey(key:key,title:title,home:home,shape:Circle()){lit in
            Image(systemName:symbol).font((wide ? Font.title2:.title3).weight(.semibold)).frame(width:size,height:size).keyFace(Circle(),lit:lit)
        }
    }
    private var actions:some View {
        HStack(spacing:6){
            ForEach(home.d.buttons.filter{!home.d.disabled.contains($0.rawValue)}){key in
                if key == .patchwall {
                    Button{home.patchWall()}label:{
                        Image(systemName:key.symbol).font((wide ? Font.title2:.title3).weight(.semibold)).frame(width:wide ? 70:56,height:wide ? 70:56)
                    }.buttonStyle(KeyStyle(shape:Circle())).foregroundStyle(Color.orange)
                    .frame(maxWidth:.infinity).accessibilityLabel(key.title)
                } else {
                    roundKey(key.id,home.d.kind == .apple && key == .home ? "tv":key.symbol,key.title).frame(maxWidth:.infinity)
                }
            }
            voiceKey.frame(maxWidth:.infinity)
        }
    }
    private var volumeLevel:Double? {
        let parts=home.volume.split(separator:"/").compactMap{Double($0.trimmingCharacters(in:.whitespaces))}
        guard parts.count==2,parts[1]>0 else{return nil}
        return min(1,max(0,parts[0]/parts[1]))
    }
    // The iPhone keys work here too. The Switch screen has room for keys of its own.
    private var audio:some View {
        HStack(spacing:12){
            roundKey("volumedown","minus","Тише",48)
            if home.waitingForVolume && home.volume.isEmpty {
                BeamSkeleton(radius:3).frame(height:6).accessibilityLabel("Загрузка громкости")
            } else if let volumeLevel {
                Image(systemName:"speaker.wave.2.fill",variableValue:volumeLevel).foregroundStyle(.secondary).accessibilityHidden(true)
                GeometryReader {area in
                    ZStack(alignment:.leading) {
                        Capsule().fill(Color.primary.opacity(0.12))
                        Capsule().fill(Color.accentColor).frame(width:area.size.width*volumeLevel)
                    }
                }.frame(height:6).accessibilityHidden(true)
                Text(home.volume).font(.subheadline.weight(.semibold)).monospacedDigit().contentTransition(.numericText()).fixedSize()
                    .accessibilityLabel("Громкость "+home.volume)
            } else {
                Text(home.volume.isEmpty ? "Громкость":home.volume).font(.subheadline.weight(.semibold)).monospacedDigit()
                    .frame(maxWidth:.infinity)
            }
            roundKey("volumeup","plus","Громче",48)
        }.animation(.snappy,value:home.volume)
        .padding(4).background(Color.primary.opacity(0.05),in:Capsule())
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
                Button{Haptics.play(.choose);home.activate(item)}label:{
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
                }.buttonStyle(TileStyle()).id(item.id)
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
    private func open(_ tile:Tile){Haptics.play(.key);home.launch(tile)}
    private var appsLoading:Bool {home.loading && (home.visibleTiles.isEmpty || (home.d.kind == .stick && home.apps.isEmpty))}
    private var appGrid:some View {
        VStack(alignment:.leading,spacing:12){
            appHeader
            LazyVGrid(columns:[GridItem(.adaptive(minimum:92,maximum:120),spacing:12)],spacing:18) {
                if appsLoading {
                    ForEach(0..<12,id:\.self){_ in BeamSkeleton(radius:17).frame(width:78,height:78)}
                }
                ForEach(appsLoading ? []:home.visibleTiles){tile in
                    Button{open(tile)}label:{
                        VStack(spacing:6) {
                            AppArt(device:home.d,tile:tile,width:78)
                            Text(tile.name).font(.caption).lineLimit(1).foregroundStyle(.primary)
                        }.frame(maxWidth:.infinity)
                    }.buttonStyle(TileStyle()).hoverEffect(.lift)
                    .contextMenu{
                        Button{withAnimation{home.toggleVisibility(tile)}}label:{Label("Скрыть с пульта",systemImage:"eye.slash")}
                    }
                }
            }
        }
    }
    @ViewBuilder private var appHeader:some View {
        let waiting=appsLoading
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
                Button("Только недавние · подключить список"){panels.settings=true}.font(.footnote)
            } else if home.tiles.isEmpty && !waiting {
                Text(home.d.kind == .stick ? "Откройте приложение на стике или подключите Beam TV.":"Список пока пуст").font(.footnote).foregroundStyle(.secondary)
            }
            if !waiting && !home.tiles.isEmpty && home.visibleTiles.isEmpty {
                Button("Все приложения скрыты · показать список"){home.showLibrary=true}.font(.footnote)
            }
    }
    private var strip:some View {
        let waiting=appsLoading
        return VStack(alignment:.leading,spacing:4){
            appHeader
            ScrollView(.horizontal,showsIndicators:false){
                LazyHStack(spacing:12){
                    if waiting {AppStripSkeleton()}
                    ForEach(waiting ? []:home.visibleTiles){tile in
                        Button {open(tile)} label:{
                            AppArt(device:home.d,tile:tile,width:69)
                        }.buttonStyle(TileStyle()).accessibilityLabel(tile.name)
                        .contextMenu{
                            Button{withAnimation{home.toggleVisibility(tile)}}label:{Label("Скрыть с пульта",systemImage:"eye.slash")}
                        }
                    }
                }
            }.contentMargins(.horizontal,18,for:.scrollContent).padding(.horizontal,-18)
        }
    }
}

enum AppThumbnail {
    static func side(_ data:Data)->Int {
        guard let source=CGImageSourceCreateWithData(data as CFData,nil),
              let info=CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any] else{return 0}
        return max(info[kCGImagePropertyPixelWidth] as? Int ?? 0,info[kCGImagePropertyPixelHeight] as? Int ?? 0)
    }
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
    let loaded:((UIImage)->Void)?
    init(device:Device,tile:Tile,width:CGFloat=54,loaded:((UIImage)->Void)?=nil){
        self.device=device;self.tile=tile;self.width=width;self.loaded=loaded
    }
    @ObservedObject private var imageSource=Home.shared
    @State private var image:UIImage?
    @State private var fetchingID:String?
    @State private var shownID=""
    private static let cache:NSCache<NSString,UIImage> = {
        let images=NSCache<NSString,UIImage>()
        images.countLimit=140
        return images
    }()
    private var placeholderColor:Color {
        let colors:[Color]=[.blue,.orange,.teal,.indigo,.green,.pink,.purple,.red]
        let index=tile.id.utf8.reduce(0){($0 &* 31 &+ Int($1)) % colors.count}
        return colors[index]
    }
    private var imageID:String {device.id.uuidString+tile.id+(tile.icon ?? "")+imageSource.artRevision}
    var body:some View {
        Group {
            if let image {
                ZStack {
                    // Extend wide TV artwork to the corners without cropping its logo.
                    if image.size.width > image.size.height*1.15 {
                        Image(uiImage:image).resizable().scaledToFill()
                            .frame(width:width,height:width).blur(radius:width*0.12,opaque:true)
                    }
                    Image(uiImage:image).resizable().interpolation(.high).scaledToFit()
                }.frame(width:width,height:width)
                    .clipShape(RoundedRectangle(cornerRadius:width*0.22,style:.continuous))
            } else if device.kind == .apple,let art=SystemAppArt(tile.id) {
                art
            } else if fetchingID==imageID || (device.kind == .projector && imageSource.loadingCovers && tile.icon?.isEmpty != false) {
                BeamSkeleton(radius:width*0.22).frame(width:width,height:width)
            } else {
                Image(systemName:AppIconFetcher.builtInSymbols[tile.id] ?? Shortcut.observed(tile.id).symbol)
                    .font(.system(size:width*0.42,weight:.semibold)).foregroundStyle(.white)
                    .frame(width:width,height:width)
                    .background(placeholderColor.gradient,in:RoundedRectangle(cornerRadius:width*0.22,style:.continuous))
            }
        }.frame(width:width,height:width).contentShape(Rectangle())
        .onChange(of:image,initial:true){_,image in if let image {loaded?(image);imageSource.keepIcon(image,tile.id,device.id)}}
        .task(id:imageID){
            let request=imageID
            let key=request as NSString
            // A newer picture of the same app replaces the old one without a flash.
            let subject=device.id.uuidString+tile.id
            if let ready=Self.cache.object(forKey:key) {image=ready;shownID=subject;return}
            if shownID != subject {image=nil}
            fetchingID=request
            defer {if !Task.isCancelled && fetchingID==request {fetchingID=nil}}
            let data=await Self.data(device,tile,imageSource)
            if !Task.isCancelled,let data,data.count<2_000_000,let pic=AppThumbnail.thumbnail(data){Self.cache.setObject(pic,forKey:key);image=pic;shownID=subject}
            if !Task.isCancelled,image==nil,device.kind == .apple,let pic=Self.system(tile) {imageSource.keepIcon(pic,tile.id,device.id)}
        }
    }
    @MainActor private static func data(_ device:Device,_ tile:Tile,_ home:Home)async->Data? {
        if device.kind == .apple {
            return await withCheckedContinuation{continuation in
                AppIconFetcher.fetchIconData(bundleID:tile.id,name:tile.name){continuation.resume(returning:$0)}
            }
        }
        if device.id==home.d.id,let icon=home.appImages[tile.id] {return icon}
        if device.helper,!device.usesADB,let code=try? Vault.read(device.id.uuidString) {
            return try? await BridgeClient.send(device.host,code,"icon",tile.id).icon
        }
        guard device.kind == .projector,let icon=tile.icon,let u=URL(string:icon),
              validIP(device.host),u.scheme=="http",u.host==device.host,u.port==6095,
              u.path=="/request",u.query?.hasPrefix("action=getResource&")==true else{return nil}
        let data=try? await URLSession.shared.data(from:u,delegate:Xiaomi.shared).0
        if device.projectorADB,let data,AppThumbnail.side(data)<150 {home.sharpenCovers()}
        return data
    }
    // The widget cannot draw this art itself.
    @MainActor private static func system(_ tile:Tile)->UIImage? {
        guard let art=SystemAppArt(tile.id) else{return nil}
        let renderer=ImageRenderer(content:art.frame(width:60,height:60))
        renderer.scale=2
        return renderer.uiImage
    }
    /// The same picture without a view, for a widget tap while Beam is in the background.
    @MainActor static func picture(_ device:Device,_ tile:Tile,_ home:Home)async->UIImage? {
        if let data=await Self.data(device,tile,home),data.count<2_000_000,let image=AppThumbnail.thumbnail(data) {return image}
        return device.kind == .apple ? system(tile):nil
    }
}

struct Library:View {
    @ObservedObject var home:Home
    @Environment(\.dismiss) private var dismiss
    @State private var query=""
    @State private var manual=""
    @State private var mode=EditMode.inactive
    @State private var confirmSort=false
    private var editing:Bool {mode.isEditing}
    private var listOnTV:Bool {home.d.kind == .stick && !home.d.usesADB && (try? Vault.read(home.d.id.uuidString))==nil}
    private func label(_ tile:Tile,hidden:Bool)->some View {
        HStack(spacing:14) {
            AppArt(device:home.d,tile:tile,width:44).opacity(hidden ? 0.5:1)
            Text(tile.name).lineLimit(1).foregroundStyle(hidden ? .secondary:.primary)
            Spacer(minLength:0)
        }.contentShape(Rectangle())
    }
    @ViewBuilder private func row(_ tile:Tile,hidden:Bool)->some View {
        let title=hidden ? "Показать на пульте":"Скрыть с пульта"
        let toggle={Haptics.play(.choose);withAnimation{home.toggleVisibility(tile)}}
        if editing {
            HStack(spacing:14) {
                Button(action:toggle) {
                    Image(systemName:hidden ? "plus.circle.fill":"minus.circle.fill").font(.title2)
                        .symbolRenderingMode(.palette).foregroundStyle(.white,hidden ? Color.green:Color.red)
                }.buttonStyle(.borderless).accessibilityLabel(title+", "+tile.name)
                label(tile,hidden:hidden)
            }
        } else {
            Button{Haptics.play(.key);home.launch(tile);dismiss()}label:{label(tile,hidden:hidden)}.buttonStyle(.plain)
                .swipeActions(edge:.trailing,allowsFullSwipe:true) {
                    Button(hidden ? "Показать":"Скрыть",systemImage:hidden ? "eye":"eye.slash",action:toggle).tint(hidden ? .green:.orange)
                }
                .contextMenu{Button(title,systemImage:hidden ? "eye":"eye.slash",action:toggle)}
        }
    }
    private var menu:some View {
        Menu {
            Button(listOnTV ? "Все приложения на ТВ":"Обновить список",systemImage:"arrow.clockwise"){home.reload()}
            Button("Упорядочить по алфавиту",systemImage:"textformat.abc"){confirmSort=true}.disabled(home.tiles.count<2)
            if home.d.kind == .stick {
                Button("Очистить недавние",systemImage:"clock.badge.xmark",role:.destructive){home.edit{$0.recent=[]}}
            }
        } label:{Label("Ещё",systemImage:"ellipsis")}
    }
    var body:some View {
        let matches=home.tiles.filter{query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || $0.id.localizedCaseInsensitiveContains(query)}
        let rows=home.d.shown(matches)
        let hidden=home.d.hiddenApps(matches)
        NavigationStack {
            List {
                if home.loading && home.tiles.isEmpty {
                    Section {
                        ForEach(0..<6,id:\.self) {index in
                            HStack(spacing:14) {
                                BeamSkeleton(radius:10).frame(width:44,height:44)
                                BeamSkeleton().frame(width:index.isMultiple(of:2) ? 148:104,height:14)
                            }.accessibilityHidden(true)
                        }
                    }
                }
                if !rows.isEmpty {
                    Section {
                        // Search results are only a part of the list, so they keep their places.
                        ForEach(rows){row($0,hidden:false)}
                            .onMove{from,to in home.reorder(from,to,rows:rows)}
                            .moveDisabled(!query.isEmpty)
                    } header:{Text("На пульте")} footer:{
                        if editing {Text("Перетаскивайте за полоски справа. Минус убирает приложение с пульта, на телевизоре оно останется.")}
                    }
                }
                if !hidden.isEmpty {
                    Section("Скрытые"){ForEach(hidden){row($0,hidden:true)}}
                }
                if !editing && query.isEmpty && (home.d.kind == .stick || home.d.kind == .projector) {
                    Section {
                        APKButton(home:home)
                        APKStatus(home:home)
                        HStack {
                            TextField(home.d.kind == .stick ? "Пакет или ссылка https://":"Имя пакета",text:$manual)
                                .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                            if !manual.isEmpty {Button("Открыть"){home.launch(Tile(manual,manual));dismiss()}.buttonStyle(.borderless)}
                        }
                    } header:{Text("Установить или открыть другое")}
                }
            }
            .environment(\.editMode,$mode)
            .overlay {
                if matches.isEmpty && !query.isEmpty {ContentUnavailableView.search(text:query)}
            }
            .refreshable {
                home.reload()
                while home.loading,!Task.isCancelled {try? await Task.sleep(nanoseconds:200_000_000)}
            }
            .searchable(text:$query,prompt:"Поиск приложений")
            .navigationTitle("Приложения").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !editing {
                    ToolbarItem(placement:.cancellationAction){CloseButton{dismiss()}}
                    ToolbarItem(placement:.topBarTrailing){menu}
                }
                ToolbarItem(placement:.primaryAction) {
                    Button(editing ? "Готово":"Изменить"){withAnimation{mode=editing ? .inactive:.active}}
                        .fontWeight(editing ? .semibold:.regular).disabled(home.tiles.isEmpty)
                }
            }
            .confirmationDialog("Упорядочить по алфавиту? Ваш порядок будет заменён.",isPresented:$confirmSort,titleVisibility:.visible) {
                Button("Упорядочить"){withAnimation{home.sortByName()}}
            }
        }
    }
}

/// A key with its own hold action. SwiftUI buttons only report a finished tap.
private struct RemoteKey<S:Shape,Content:View>:View {
    let key:String
    let title:String
    @ObservedObject var home:Home
    let shape:S
    var feel=Haptics.Feel.key
    var onPress:(Bool)->Void={_ in}
    @ViewBuilder let content:(Bool)->Content
    @GestureState private var down=false
    @State private var token:UUID?
    @State private var held=false
    @State private var task:Task<Void,Never>?
    @State private var prepared:StickADB?
    @Environment(\.scenePhase) private var phase
    func finish(tap:Bool=false){
        task?.cancel()
        guard let id=token else{return}
        token=nil
        let connection=prepared
        prepared=nil
        if held {home.endHold(id)}
        else if tap && key=="home" && home.console==nil {home.press(key,prepared:connection)}
        else {
            connection?.cancel()
            if tap {home.press(key)}
        }
        held=false
    }
    var body:some View {
        Lit(pressed:down,content:content).contentShape(shape)
            .onChange(of:down){_,now in
                if now {Haptics.play(feel)}
                onPress(now)
            }
            .gesture(DragGesture(minimumDistance:0)
                .updating($down){_,state,_ in state=true}
                .onChanged{_ in
                    guard token==nil else{return}
                    let id=UUID()
                    token=id
                    task=Task { @MainActor in
                        let device=home.d
                        if device.projectorADB && (key=="home" || key=="menu") {
                            // Home always goes through ADB, so the connection starts with the touch.
                            // A tap on Menu does not need it.
                            if key=="menu" {try? await Task.sleep(nanoseconds:140_000_000)}
                            guard !Task.isCancelled,token==id else{return}
                            prepared=try? StickADB(device)
                            prepared?.prepareHold()
                            try? await Task.sleep(nanoseconds:key=="menu" ? 150_000_000:290_000_000)
                        } else {
                            try? await Task.sleep(nanoseconds:330_000_000)
                        }
                        guard !Task.isCancelled,token==id,device.id==home.d.id else{return}
                        let connection=prepared
                        prepared=nil
                        held=true;Haptics.play(.hold)
                        home.beginHold(key,id:id,prepared:connection)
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

/// What is playing, with the same controls as the system player.
// The cover with the app in its corner. Without a cover the app icon takes its place.
private struct PlayerArt:View {
    @ObservedObject var home:Home
    let width:CGFloat
    var body:some View {
        Group {
            if let art=home.artwork {
                Image(uiImage:art).resizable().scaledToFill().frame(width:width,height:width)
                    .clipShape(RoundedRectangle(cornerRadius:width*0.22,style:.continuous))
                    .overlay(alignment:.bottomTrailing) {
                        if let tile=home.playerTile {
                            AppArt(device:home.d,tile:tile,width:width*0.42){home.playerIcon=$0}
                                .shadow(color:.black.opacity(0.35),radius:2,y:1).offset(x:width*0.08,y:width*0.08)
                        }
                    }
            } else if let tile=home.playerTile {
                AppArt(device:home.d,tile:tile,width:width){home.playerIcon=$0}
            } else {
                Image(systemName:"play.rectangle.fill").font(.system(size:width*0.44)).foregroundStyle(Color.accentColor)
                    .frame(width:width,height:width).background(Color.accentColor.opacity(0.14),in:RoundedRectangle(cornerRadius:width*0.22,style:.continuous))
            }
        }.accessibilityHidden(true)
    }
}
private struct NowPlayingCard:View {
    @ObservedObject var home:Home
    let open:()->Void
    private func times(_ clock:PlaybackClock,_ date:Date)->some View {
        VStack(alignment:.leading,spacing:4) {
            if let total=clock.duration,total>0,let now=clock.position(at:date) {ProgressView(value:min(total,max(0,now)),total:total)}
            Text(clock.label(at:date)).font(.caption2).monospacedDigit().foregroundStyle(.secondary)
        }
    }
    var body:some View {
        let side:CGFloat=48
        HStack(spacing:12) {
            Button(action:open){
                HStack(spacing:12) {
                    PlayerArt(home:home,width:side)
                    VStack(alignment:.leading,spacing:4) {
                        Text(home.media ?? "").font(.subheadline.weight(.semibold)).lineLimit(1)
                        if let clock=home.playbackClock {
                            TimelineView(.periodic(from:.now,by:1)){times(clock,$0.date)}
                        } else {Text(home.playerTile?.name ?? home.d.name).font(.caption).foregroundStyle(.secondary)}
                    }.frame(maxWidth:.infinity,alignment:.leading)
                }.contentShape(Rectangle())
            }.buttonStyle(TileDim()).accessibilityHint("Открыть плеер")
            Button{home.press("play")}label:{
                Image(systemName:home.playing==true ? "pause.fill":"play.fill").font(.title3)
                    .contentTransition(.symbolEffect(.replace)).frame(width:44,height:44)
            }.buttonStyle(KeyStyle(shape:Circle(),raised:true)).accessibilityLabel(home.playing==true ? "Пауза":"Продолжить")
        }.padding(10)
        .modifier(PanelFill(radius:24))
    }
}
private struct TileDim:ButtonStyle {
    func makeBody(configuration:Configuration)->some View {configuration.label.opacity(configuration.isPressed ? 0.55:1)}
}

// On iOS 27 the system slider does not always report the end of a drag, so the
// position was never sent. This bar follows the finger itself, like the Music player.
private struct PositionBar:View {
    let clock:PlaybackClock
    let enabled:Bool
    let seek:(Double)->Void
    @GestureState private var held=false
    @State private var start:Double?
    @State private var draft:Double?
    @State private var width:CGFloat=1
    @State private var now=Date()
    private let tick=Timer.publish(every:1,on:.main,in:.common).autoconnect()
    var body:some View {
        Group {
            if let total=clock.duration,let elapsed=clock.position(at:max(now,clock.stamp)) {
                let position=min(total,draft ?? elapsed)
                VStack(spacing:2) {
                    bar(position,total)
                    HStack {Text(PlaybackClock.format(position));Spacer();Text(PlaybackClock.format(total))}
                        .font(.caption.monospacedDigit()).foregroundStyle(draft==nil ? .secondary:.primary)
                }
            } else {Text(clock.label(at:max(now,clock.stamp))).monospacedDigit().foregroundStyle(.secondary)}
        }.onReceive(tick) {date in if draft==nil {now=date}}
    }
    private func bar(_ position:Double,_ total:Double)->some View {
        Capsule().fill(Color.primary.opacity(0.12))
            .overlay(alignment:.leading) {
                Rectangle().fill(Color.accentColor).frame(width:width*CGFloat(position/total))
            }
            .clipShape(Capsule())
            .frame(height:held ? 14:7)
            .animation(.snappy(duration:0.2),value:held)
            .frame(maxWidth:.infinity,minHeight:44)
            .background(GeometryReader {area in
                Color.clear.onAppear{width=max(1,area.size.width)}.onChange(of:area.size.width){_,new in width=max(1,new)}
            })
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance:4).updating($held){_,state,_ in state=true}.onChanged{drag in
                let from=start ?? position
                start=from
                draft=min(total,max(0,from+Double(drag.translation.width/width)*total))
            },including:enabled ? .all:.subviews)
            .onChange(of:held){_,active in
                // Also runs when the system cancels the gesture.
                if !active,let draft {finish(draft)}
            }
            .accessibilityElement().accessibilityLabel("Позиция видео")
            .accessibilityValue(PlaybackClock.format(position)+" из "+PlaybackClock.format(total))
            .accessibilityAdjustableAction {direction in
                guard enabled else{return}
                finish(min(total,max(0,position+(direction == .increment ? 30:-30))))
            }
    }
    private func finish(_ target:Double){
        start=nil
        draft=target
        seek(target)
        // The clock takes the new position over a moment later.
        Task { @MainActor in
            try? await Task.sleep(nanoseconds:150_000_000)
            if !held {draft=nil;now=Date()}
        }
    }
}

// The same controls serve the sheet on iPhone and the card on iPad.
private struct PlayerControls:View {
    @ObservedObject var home:Home
    var volume=false
    @State private var message=""
    @State private var busy=false
    private func send(_ action:String,_ value:Double=0){
        guard !busy else{return}
        // A new position is shown at once, so the buttons stay available.
        let wait = !["seek","forward","backward"].contains(action)
        message="";busy=wait
        Task {
            defer {if wait {busy=false}}
            do {try await home.playerInput(action,value:value)}
            catch {message=error.localizedDescription}
        }
    }
    var body:some View {
        GlassGroup {VStack(spacing:volume ? 26:20) {
            if let clock=home.playbackClock {
                PositionBar(clock:clock,enabled:home.canScrub && !busy) {send("seek",$0)}
            }
            HStack(spacing:28) {
                Button {send("backward")} label:{Image(systemName:home.canSkip ? "gobackward.10":"backward.fill").frame(width:64,height:64)}
                    .accessibilityLabel("Назад")
                Button {home.press("play")} label:{
                    Image(systemName:home.playing==true ? "pause.fill":"play.fill")
                        .font(.largeTitle).contentTransition(.symbolEffect(.replace)).frame(width:76,height:76)
                }.accessibilityLabel(home.playing==true ? "Пауза":"Продолжить")
                Button {send("forward")} label:{Image(systemName:home.canSkip ? "goforward.10":"forward.fill").frame(width:64,height:64)}
                    .accessibilityLabel("Вперёд")
            }.font(.title2).playerKeys(glass:volume,Circle()).disabled(busy || home.media==nil)
            if volume {
                HStack {
                    Button {home.press("volumedown")} label:{Image(systemName:"speaker.minus.fill").frame(width:84,height:50)}.accessibilityLabel("Тише")
                    Spacer()
                    Text(home.volume.isEmpty ? "Громкость":home.volume).font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
                    Spacer()
                    Button {home.press("volumeup")} label:{Image(systemName:"speaker.plus.fill").frame(width:84,height:50)}.accessibilityLabel("Громче")
                }.playerKeys(glass:true,Capsule())
            }
            if !home.availableRates.isEmpty || home.d.projectorADB || home.d.usesADB {
                HStack {
                    if !home.availableRates.isEmpty {
                        Menu {
                            ForEach(home.availableRates,id:\.self){rate in
                                Button(String(format:"%g×",Double(rate))){send("rate",Double(rate))}
                            }
                        } label:{Label("Скорость",systemImage:"gauge.with.dots.needle.67percent")}
                    }
                    if home.d.projectorADB || home.d.usesADB {
                        Button{send("captions")}label:{Label("Субтитры",systemImage:"captions.bubble")}.accessibilityHint("Кнопка субтитров Android, если поддерживается плеером")
                    }
                }.playerExtras(glass:volume).disabled(busy)
            }
            if busy {ProgressView()}
            if !message.isEmpty {Text(message).font(.footnote)}
        }}.onChange(of:home.d.id){_,_ in message=""}
    }
}

private extension View {
    // The card on the iPad's main screen keeps plain buttons.
    @ViewBuilder func playerExtras(glass:Bool)->some View {
        if glass {self.glassButton()} else {self.labelStyle(.titleOnly).buttonStyle(.bordered).buttonBorderShape(.capsule)}
    }
    @ViewBuilder func playerKeys(glass:Bool,_ shape:some Shape)->some View {
        if glass {self.buttonStyle(GlassKeyStyle(shape:shape))} else {self.buttonStyle(KeyStyle(shape:shape,raised:true))}
    }
}

private struct PlayerCard:View {
    @ObservedObject var home:Home
    var body:some View {
        VStack(spacing:16) {
            HStack(spacing:14) {
                PlayerArt(home:home,width:home.artwork==nil ? 64:88)
                VStack(alignment:.leading,spacing:4) {
                    Text(home.media ?? "").font(.title3.weight(.semibold)).lineLimit(2)
                    Text(home.playerTile?.name ?? home.d.name).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }.frame(maxWidth:.infinity,alignment:.leading)
            }
            PlayerControls(home:home)
        }.padding(20)
        .modifier(PanelFill(radius:32))
    }
}

private struct ExpandedPlayer:View {
    @ObservedObject var home:Home
    @Environment(\.dismiss) private var dismiss
    @ViewBuilder private var title:some View {
        Text(home.media ?? "Воспроизведение завершено").font(.title3.bold())
        if let app=home.playerTile {Text(app.name).font(.subheadline).foregroundStyle(.secondary)}
    }
    var body:some View {
        NavigationStack {
            ScrollView {
                VStack(spacing:20) {
                    if let art=home.artwork {
                        Image(uiImage:art).resizable().scaledToFit().frame(maxHeight:300)
                            .clipShape(RoundedRectangle(cornerRadius:20,style:.continuous))
                            .shadow(color:.black.opacity(0.2),radius:14,y:6).accessibilityHidden(true)
                        VStack(spacing:4) {title}.multilineTextAlignment(.center)
                    } else {
                        HStack(spacing:14) {
                            PlayerArt(home:home,width:56)
                            VStack(alignment:.leading,spacing:4) {title}.frame(maxWidth:.infinity,alignment:.leading)
                        }
                    }
                    PlayerControls(home:home,volume:true)
                }.padding(.horizontal,26).padding(.vertical,12)
            }
            .navigationTitle(home.d.name).navigationBarTitleDisplayMode(.inline)
            .toolbar{ToolbarItem(placement:.cancellationAction){CloseButton{dismiss()}}}
            .background(Backdrop(home:home,clear:home.artwork==nil).ignoresSafeArea())
        }.onChange(of:home.d.id){_,_ in dismiss()}.onChange(of:home.media){_,title in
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
    private func choice(_ minutes:Int)->some View {
        Button{set(minutes)}label:{
            VStack(spacing:2) {
                Text(String(minutes)).font(.system(.largeTitle,design:.rounded).weight(.semibold)).monospacedDigit()
                Text("мин").font(.footnote).foregroundStyle(.secondary)
            }.frame(width:94,height:94)
        }.buttonStyle(GlassKeyStyle(shape:Circle())).accessibilityLabel("Через "+String(minutes)+" минут")
    }
    var body:some View {
        NavigationStack {
            ScrollView {
                GlassGroup {
                    VStack(spacing:20) {
                        HStack(spacing:16) {choice(15);choice(30);choice(60)}
                        if let end=home.filmEnd {
                            Button{set(0,end:end)}label:{Label("После окончания видео",systemImage:"film").frame(maxWidth:.infinity,minHeight:36)}.glassButton()
                        }
                        Button("Отменить таймер",role:.destructive){set(0)}.glassButton()
                        if busy {ProgressView()} else if !status.isEmpty {Text(status).font(.headline).multilineTextAlignment(.center)}
                        Text("Новый таймер заменяет прежний."+(home.filmEnd==nil ? " Для таймера до конца видео нужны SmartTube и скорость 1×.":""))
                            .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }.disabled(busy).padding(.horizontal,24).padding(.top,12)
                }.frame(maxWidth:.infinity)
            }.navigationTitle("Таймер сна").navigationBarTitleDisplayMode(.inline)
            .toolbar {ToolbarItem(placement:.cancellationAction){CloseButton{dismiss()}}}
        }.task {
            let current=try? await StickADB(device,background:true).timerStatus()
            if !busy && status.isEmpty {status=current ?? ""}
        }.onChange(of:home.d.id){_,_ in dismiss()}
    }
}
