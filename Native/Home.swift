import ActivityKit
import SwiftUI
import UIKit
import WidgetKit
import ItsytvCore

@MainActor final class Home:ObservableObject {
    static let shared=Home()
    @Published var house:House { didSet { persist() } }
    @Published var consoleID:UUID? {
        didSet {if oldValue != consoleID {consoleStarted=consoleID==nil ? nil:Date()}}
    }
    private(set) var consoleStarted:Date?
    var dockDevices:[Device] {
        let devices=house.rooms.flatMap(\.devices)
        let projectors=devices.filter{$0.kind == .projector}
        let inputs=projectors.flatMap{p in devices.filter{$0.receiver==p.id && $0.input>0}.sorted{$0.input<$1.input}}
        let independent=devices.filter{item in
            guard item.kind != .projector,item.kind != .console,item.receiver==nil else{return false}
            return item.kind != .ya || (validIP(item.host) && (try? Vault.read(item.id.uuidString)) != nil)
        }
        return projectors + inputs + independent
    }
    func activate(_ item:Device){
        if item.kind == .projector {returnToProjector(item)}
        else if item.input>0 && item.receiver != nil {input(item.id)}
        else {select(item.id)}
    }
    @Published var status="Настройте подключение"
    @Published var volume=""
    @Published var apps=[Tile]()
    @Published var media:String?
    @Published private(set) var playbackClock:PlaybackClock?
    @Published private(set) var playing:Bool?
    private var activePackage:String?
    // The app that plays may differ from the one on screen.
    @Published private(set) var playerApp:String?
    @Published private(set) var artwork:UIImage?
    @Published var playerIcon:UIImage? {didSet{if playerIcon != nil && playerIcon !== oldValue {pictureChanged()}}}
    private var artworkData:Data?
    private func setArtwork(_ data:Data?){
        guard data != artworkData else{return}
        artworkData=data
        artwork=data.flatMap{$0.count<4_000_000 ? UIImage(data:$0):nil}
        if artwork != nil {pictureChanged()}
    }
    // Pictures the main screen has already loaded, reused by the widget and the mini player.
    private var tileImages=[String:UIImage]()
    private var tileArt=[String:(image:UIImage,data:Data)]()
    private var tileOwner:UUID?
    private var playerArt:(image:UIImage,glow:Bool,art:Data?,mini:Data?,colors:[Int]?)?
    private var pictureTask:Task<Void,Never>?
    func keepIcon(_ image:UIImage,_ id:String,_ device:UUID){
        guard device==d.id else{return}
        if tileOwner != device {tileOwner=device;tileImages=[:];tileArt=[:]}
        guard tileImages[id] !== image else{return}
        tileImages[id]=image
        if visibleTiles.prefix(4).contains(where:{$0.id==id}) || playerTile?.id==id {pictureChanged()}
    }
    // Several icons usually arrive together, so send them once.
    private func pictureChanged(){
        guard pictureTask==nil else{return}
        pictureTask=Task {
            try? await Task.sleep(nanoseconds:700_000_000)
            pictureTask=nil
            guard ready else{return}
            snapshot(true)
            if playerSession != nil {await syncPlayer()}
        }
    }
    private func iconData(_ id:String)->Data? {
        guard tileOwner==d.id,let image=tileImages[id] else{return nil}
        if let old=tileArt[id],old.image===image {return old.data}
        guard let data=WidgetArt.encode(image,side:156) else{return nil}
        tileArt[id]=(image,data)
        return data
    }
    private func updatePlayerArt(){
        let icon=playerTile.flatMap{tile in tileOwner==d.id ? tileImages[tile.id]:nil}
        guard media != nil,let image=artwork ?? playerIcon ?? icon else{playerArt=nil;return}
        let glow=UserDefaults.standard.object(forKey:CoverColors.setting) as? Bool ?? true
        if let playerArt,playerArt.image===image,playerArt.glow==glow {return}
        playerArt=(image,glow,WidgetArt.encode(image,side:216,cover:image===artwork),WidgetArt.mini(image,cover:image===artwork),glow ? WidgetArt.colors(image):[])
    }
    var playerTile:Tile? {
        guard let id=playerApp ?? activePackage else{return apps.first{$0.name==current}}
        return apps.first{$0.id==id} ?? (Shortcut.validPackage(id) ? Tile(Shortcut.observed(id).name,id):nil)
    }
    @Published var current=""
    @Published var nearby=[String:String]()
    @Published var ready=false
    @Published private(set) var stickConnecting=false
    private var stickTimeout:Task<Void,Never>?
    @Published private(set) var waitingForVolume=false
    @Published var appleDevices=[AppleTVDevice]()
    @Published var applePairing=false
    @Published var showLibrary=false
    @Published var inputPanel:InputPanel?
    @Published var keyboardRequest=UUID()
    private var keyboardFocused=false
    private var stickKeyboard=StickKeyboardGate()
    private var keyboardProbe:Task<Void,Never>?
    private var textClient:StickADB?
    private var warmInput:StickADB?
    private var warmExpiry:Task<Void,Never>?
    func prepareTyping(){
        guard d.projectorADB,inputPanel == .keyboard,textClient==nil else{return}
        if warmInput?.wasPreempted==true {releaseTyping()}
        if warmInput==nil {
            keyboardProbe?.cancel()
            warmInput=try? StickADB(d,background:true)
            warmInput?.prepareHold()
        }
        warmExpiry?.cancel()
        warmExpiry=Task {
            do {try await Task.sleep(nanoseconds:6_000_000_000)} catch {return}
            releaseTyping()
        }
    }
    func releaseTyping(){
        warmExpiry?.cancel();warmExpiry=nil
        warmInput?.cancel();warmInput=nil
    }
    private var lastKeyboardRequest=Date.distantPast
    private func requestKeyboard(){
        guard d.kind.automaticKeyboard,consoleID==nil,inputPanel==nil,Date().timeIntervalSince(lastKeyboardRequest)>1 else{return}
        lastKeyboardRequest=Date()
        keyboardRequest=UUID()
    }
    func closeInput(){
        releaseTyping()
        stickKeyboard=StickKeyboardGate()
        if inputPanel != nil {lastKeyboardRequest=Date();inputPanel=nil}
        textClient?.cancel();textClient=nil
        keyboardProbe?.cancel();keyboardProbe=nil
    }
    private func checkRemoteKeyboard(){
        let token=epoch,device=d
        guard consoleID==nil,inputPanel==nil,device.projectorADB || device.kind == .apple else{return}
        keyboardProbe?.cancel()
        keyboardProbe=Task {
            for delay in [400,850] {
                do {try await Task.sleep(nanoseconds:UInt64(delay)*1_000_000)} catch {return}
                guard token==epoch,inputPanel==nil,consoleID==nil else{return}
                if device.kind == .apple {
                    if !tv.keyboardFocused {tv.refreshKeyboardFocus()}
                    return
                }
                do {
                    let visible=try await StickADB(device,background:true).keyboardVisible()
                    guard !Task.isCancelled,token==epoch,consoleID==nil,inputPanel==nil else{return}
                    if visible {requestKeyboard();return}
                } catch {if Task.isCancelled {return}}
            }
        }
    }
    private func checkYandexKeyboard(){
        let token=epoch,device=d
        guard consoleID==nil,inputPanel==nil,device.kind == .ya else{return}
        keyboardProbe?.cancel()
        keyboardProbe=Task {
            for delay in [350,800,1500] {
                try? await Task.sleep(nanoseconds:UInt64(delay)*1_000_000)
                guard !Task.isCancelled,epoch==token,consoleID==nil,inputPanel==nil else{return}
                do {
                    guard let code=try Vault.read(device.id.uuidString) else{return}
                    let response=try await BridgeClient.send(device.host,code,"status")
                    guard let visible=response.keyboard else{return}
                    guard epoch==token,!Task.isCancelled else{return}
                    if visible {requestKeyboard();return}
                } catch {return}
            }
        }
    }
    @Published var sourceNotice=""
    private var wakeAfterSwitch:UUID?
    private var cecTask:Task<Void,Never>?
    private var manualSourceUntil=Date.distantPast
    @Published private(set) var checkingProjector=false
    var projectorWaiting:Bool {
        d.kind == .projector && consoleID==nil && (!wakeStatus.isEmpty || (!ready && !projectorOffline && (checkingProjector || loading)))
    }
    @Published private(set) var projectorOffline=false
    var showWakeButton:Bool {projectorOffline && consoleID==nil && cecAppleTV != nil && validIP(d.host)}
    @Published private(set) var wakeStatus=""
    private var projectorClient:StickADB?
    private var projectorError=""
    private var projectorBusy=false
    private var switching=UUID()
    private var projectorGesture=false
    @Published var warning=""
    @Published var loading=false
    @Published private(set) var loadingCovers=false
    private let finder=Discovery()
    private let tv=AppleTVManager()
    private var timer:Task<Void,Never>?
    private var epoch=0
    private var widgetData=[UUID:Snapshot]()
    @Published var adbStatus=""
    private var adb:StickADB?
    @Published private(set) var artRevision=""
    private var coversEpoch = -1
    private(set) var appImages=[String:Data]()
    private var components=[String:String]()
    private var commandQueue:Task<Void,Never>?
    var d:Device {house.selected}
    var room:Room {house.current}
    var console:Device? {room.devices.first{$0.id==consoleID && $0.kind == .console && $0.receiver==d.id}}
    var visibleTiles:[Tile] {d.shown(tiles)}
    func toggleVisibility(_ tile:Tile){
        edit{$0.toggleVisibility(tile.id)}
        snapshot(ready)
    }
    var sources:[Device] { Self.inputs(room) }
    static func inputs(_ room:Room)->[Device] {
        guard let device=room.active else{return []}
        let receiver=device.kind == .projector ? device.id:device.receiver
        guard let receiver else{return []}
        return room.devices.filter{$0.receiver==receiver && $0.input>0}.sorted{$0.input<$1.input}
    }
    var tiles:[Tile] {
        let sorted=d.orderedApps(apps)
        guard d.kind == .stick else{return sorted}
        let live=Set(apps.map(\.id))
        return sorted.filter{Shortcut.validPackage($0.id) || $0.id.hasPrefix("https://")}.map{tile in
            live.contains(tile.id) ? tile:Tile(Shortcut.observed(tile.id).name,tile.id)
        }
    }
    func reorder(_ offsets:IndexSet,_ position:Int,rows:[Tile]){
        guard !offsets.isEmpty,offsets.allSatisfy(rows.indices.contains),(0...rows.count).contains(position) else{return}
        var ids=rows.map(\.id)
        ids.move(fromOffsets:offsets,toOffset:position)
        let all=tiles
        edit{$0.applyOrder(ids,to:all)}
        snapshot(ready)
    }
    func sortByName(){
        let all=tiles
        edit{$0.applyOrder(all.sorted{$0.name.localizedStandardCompare($1.name) == .orderedAscending}.map(\.id),to:all)}
        snapshot(ready)
    }
    func returnToProjector(_ p:Device){
        guard p.kind == .projector else{return}
        // Select locally even if the projector is asleep. Only the physical
        // exit from HDMI depends on the network.
        select(p.id)
        guard validIP(p.host) else{return}
        let token=epoch,request=switching
        Xiaomi.shared.request(p.host,"home",false){info,_ in
            guard token==self.epoch,request==self.switching,self.d.id==p.id else{return}
            if info != "Проектор · запрос отправлен" && self.ready {
                self.sourceNotice="Пульт проектора выбран. Для выхода из HDMI нажмите «Домой»."
            }
        }
    }
    func widgetShortcut(_ deviceID:UUID,_ id:String)->Tile? {
        guard d.id==deviceID,!d.isHidden(id) else{return nil}
        if let item=tiles.first(where:{$0.id==id}) {return item}
        guard let last=widgetData[room.id],last.target==deviceID else{return nil}
        return last.shortcuts?.first{$0.id==id}
    }
    // Return the intent as soon as iOS grants execution time. Keep every
    // volume tap in order, and share a single transport during a burst.
    private var volumeQueue=[(Device,String)]()
    private var volumeWorker:Task<Void,Never>?
    private var volumeLease=UIBackgroundTaskIdentifier.invalid
    private func endVolumeLease(){
        if volumeLease != .invalid {
            UIApplication.shared.endBackgroundTask(volumeLease)
            volumeLease = .invalid
        }
    }
    func widgetVolume(_ device:Device,_ action:String)async throws {
        if device.kind == .projector {
            let lease=UIApplication.shared.beginBackgroundTask(withName:"Beam volume")
            ProjectorVolume.post(device.host,action) { sent in
                Task { @MainActor in
                    if !sent {BeamLog.add("widget: volume failed")}
                    UIApplication.shared.endBackgroundTask(lease)
                }
            }
            scheduleWidgetMedia(device)
            return
        }
        volumeQueue.append((device,action))
        if volumeWorker==nil {
            volumeLease=UIApplication.shared.beginBackgroundTask(withName:"Beam volume"){ [weak self] in
                Task { @MainActor in
                    self?.volumeWorker?.cancel()
                    self?.volumeQueue.removeAll()
                    self?.endVolumeLease()
                }
            }
            volumeWorker=Task {
                defer {volumeWorker=nil;endVolumeLease()}
                while !volumeQueue.isEmpty && !Task.isCancelled {
                    let (target,key)=volumeQueue.removeFirst()
                    guard house.rooms.contains(where:{$0.active?.id==target.id && $0.active?.host==target.host}) else{continue}
                    do {
                        try await widgetCommand(target,key,"none")
                        if volumeQueue.isEmpty {scheduleWidgetMedia(target)}
                    }
                    catch {volumeQueue.removeAll{$0.0.id==target.id};BeamLog.add("widget: volume failed")}
                }
            }
        }
        if volumeLease == .invalid {await volumeWorker?.value}
    }

    // Keep the intent alive through the network operation. Never roll a stale
    // widget back to a device which has since been replaced in its room.
    func widgetCommand(_ device:Device,_ action:String,_ value:String)async throws {
        if action=="source" {
            guard let id=UUID(uuidString:value),let r=house.rooms.first(where:{$0.active?.id==device.id}),
                  Self.inputs(r).contains(where:{$0.id==id}) else{return}
            await input(id)?.value
            return
        }
        if action=="refresh" {
            await widgetRefresh(device)
            return
        }
        let launch=action=="launch"
        guard launch || ["volumeup","volumedown","play","home","forward","backward"].contains(action) else{return}
        let changed=device.id != d.id
        if changed {select(device.id)}
        if action=="forward" || action=="backward" {
            try await widgetSkip(device,action)
            return
        }
        let tile=launch ? widgetShortcut(device.id,value):nil
        guard !launch || tile != nil else{return}
        if device.kind == .projector {
            if action=="play" {
                try await togglePlayback(device,background:true)
            } else if action=="home" && device.projectorADB {
                try await StickADB(device).projector(.home)
            } else {
                let info:String=await withCheckedContinuation{continuation in
                    Xiaomi.shared.request(device.host,tile?.id ?? action,launch){info,_ in
                        continuation.resume(returning:info)
                    }
                }
                guard info=="Проектор · запрос отправлен" else{throw BeamError.message(info)}
            }
            return
        }
        if device.kind == .ya || (device.kind == .stick && launch && !device.usesADB && (try? Vault.read(device.id.uuidString)) != nil) {
            helper(action,tile?.id ?? "")
            await commandQueue?.value
            return
        }
        if let tile,device.usesADB,Shortcut.validPackage(tile.id) {
            var component=components[tile.id]
            if component==nil {component=try await StickADB(device).catalog(icons:false).components[tile.id]}
            guard let component,d.id==device.id else{return}
            try await StickADB(device).launch(component)
            return
        }
        // ADB answers sooner than a new remote connection.
        if action=="play",device.usesADB {
            try await togglePlayback(device,background:true)
            return
        }
        if !ready && !changed {connect()}
        for _ in 0..<32 {
            if ready || d.id != device.id {break}
            try await Task.sleep(nanoseconds:200_000_000)
        }
        guard d.id==device.id,ready else{throw BeamError.message("Откройте Beam и проверьте подключение.")}
        if let tile {self.launch(tile)} else {press(action)}
        if action=="play" {scheduleWidgetMedia(device)}
        // Companion schedules the matching key-up after key-down.
        if action=="volumeup" || action=="volumedown" {
            try await Task.sleep(nanoseconds:device.kind == .apple ? 150_000_000:50_000_000)
        } else {try await Task.sleep(nanoseconds:350_000_000)}
    }
    private func widgetSkip(_ device:Device,_ action:String)async throws {
        guard d.id==device.id,consoleID==nil else{return}
        if device.projectorADB || device.usesADB {
            adoptWidgetMedia()
            let lease=UIApplication.shared.beginBackgroundTask(withName:"Beam seek")
            let work=Task {
                defer {if lease != .invalid {UIApplication.shared.endBackgroundTask(lease)}}
                try await skip(device,action)
            }
            if lease == .invalid {try await work.value}
            await WidgetFeed.settled()
            return
        }
        guard device.kind == .apple else{return}
        if !ready {connect()}
        for _ in 0..<32 {
            if d.id != device.id || (ready && tv.mrpManager.nowPlaying != nil) {break}
            try await Task.sleep(nanoseconds:200_000_000)
        }
        guard d.id==device.id,ready,let now=tv.mrpManager.nowPlaying else{throw BeamError.message("Откройте Beam и проверьте подключение.")}
        // Quick taps add up on the position already shown.
        let clock=expected?.seek==true ? playbackClock:PlaybackClock(elapsed:now.elapsedTime,duration:now.duration,rate:Double(now.playbackRate),stamp:now.timestamp)
        guard let target=clock?.seekTarget(forward:action=="forward",at:Date()) else{return}
        seekApple(target)
        try await Task.sleep(nanoseconds:350_000_000)
        await WidgetFeed.settled()
    }
    private init(){
        let cached=UserDefaults.standard.data(forKey:"house2") ?? (try? Vault.read("house2"))
        if let cached,let h=try? JSONDecoder().decode(House.self,from:cached),h.valid {house=h}
        else {house=House.migrated()}
        for s in Snapshot.rooms {widgetData[s.id]=s}
        let players=Activity<BeamPlayer>.activities.filter{$0.activityState == .active || $0.activityState == .stale}
        if let existing=players.first(where:{$0.attributes.deviceID==d.id}) ?? players.first {
            // A crash can leave more than one player. Only one of them receives updates.
            for extra in players where extra.id != existing.id {Task {await extra.end(nil,dismissalPolicy:.immediate)}}
            observePlayer(existing)
            checkPlayerDevice()
        }
        finder.found = { [weak self] type,name,ip in
            guard let self else{return}
            let key=type+"|"+name
            self.nearby[key]=ip
            let devices=self.house.rooms.flatMap(\.devices)
            for device in devices where device.service==key && device.host != ip {
                self.house.edit(device.id){$0.host=ip}
                if self.d.id==device.id {Task { @MainActor in self.connect() }}
            }
        }
        persist()
    }
    private func persist(){
        guard house.valid,let data=try? JSONEncoder().encode(house) else{return}
        UserDefaults.standard.set(data,forKey:"house2")
        do {try Vault.write(data,"house2")} catch {warning=error.localizedDescription}
    }
    @Published private(set) var automaticPlayer=UserDefaults.standard.object(forKey:"automaticPlayer") as? Bool ?? true
    private var autostart=PlayerAutostart()
    private var playerSession:UUID?
    private var playerObserver:Task<Void,Never>?
    private var playerMissingSince:Date?
    private var playerBusy=false
    private var finalRefresh:Task<Void,Never>?
    func leaveForeground(){
        disconnect()
        guard player != nil,d.projectorADB || d.usesADB else{return}
        let device=d,token=epoch
        let lease=UIApplication.shared.beginBackgroundTask(withName:"Beam playback"){[weak self] in
            Task { @MainActor in self?.finalRefresh?.cancel() }
        }
        guard lease != .invalid else{return}
        finalRefresh=Task {
            defer {UIApplication.shared.endBackgroundTask(lease)}
            for delay in [1,6,9] {
                do {try await Task.sleep(nanoseconds:UInt64(delay)*1_000_000_000)} catch {return}
                guard token==epoch,player != nil,!Task.isCancelled else{return}
                if !playerBusy {_=await refreshPlayback(device,token)}
            }
        }
    }
    // The app holds the approved keys, so the widget never asks the TV for access by itself.
    private func widgetRefresh(_ device:Device)async {
        if d.id != device.id {select(device.id)}
        guard d.id==device.id,consoleID==nil else{return}
        if device.projectorADB || device.usesADB {
            for _ in 0..<10 {
                if mediaClient==nil && adb==nil {break}
                try? await Task.sleep(nanoseconds:200_000_000)
            }
            guard d.id==device.id else{return}
            _=await refreshPlayback(device,epoch,readPanel:needsDuration)
        } else {
            if !ready {connect()}
            for _ in 0..<32 {
                if d.id != device.id || (ready && (device.kind != .apple || media != nil)) {break}
                try? await Task.sleep(nanoseconds:200_000_000)
            }
        }
        if d.id==device.id {snapshot(ready || media != nil)}
    }
    private var mediaTimer:Task<Void,Never>?
    private var mediaClient:StickADB?
    private var mediaDate:Date?
    private var lastTube:(device:UUID,host:String,title:String,clock:PlaybackClock)?
    @Published private var mediaControls=0
    private var smartTubePlaying=false
    private var needsDuration=false
    private var lastPanelRead=Date.distantPast
    @Published private(set) var projectorMediaStatus:String?
    // Refresh after the last tap, outside the volume queue. iOS may decline
    // extra execution time, in which case the dated snapshot remains visible.
    private var widgetMedia:Task<Void,Never>?
    private func scheduleWidgetMedia(_ device:Device,readPanel:Bool=false){
        guard device.id==d.id,consoleID==nil,
              device.projectorADB || device.usesADB else{return}
        widgetMedia?.cancel()
        let token=epoch
        let lease=UIApplication.shared.beginBackgroundTask(withName:"Beam media"){ [weak self] in
            Task { @MainActor in self?.widgetMedia?.cancel() }
        }
        guard lease != .invalid || UIApplication.shared.applicationState == .active else{return}
        widgetMedia=Task {
            defer {if lease != .invalid {UIApplication.shared.endBackgroundTask(lease)}}
            do {try await Task.sleep(nanoseconds:readPanel ? 150_000_000:350_000_000)} catch {return}
            // The projector has a single ADB slot. Let a running poll finish while the controls are visible.
            if readPanel {
                for _ in 0..<8 {
                    guard token==epoch,!Task.isCancelled else{return}
                    if mediaClient==nil && adb==nil && volumeQueue.isEmpty {break}
                    do {try await Task.sleep(nanoseconds:150_000_000)} catch {return}
                }
            }
            guard token==epoch,!Task.isCancelled,volumeQueue.isEmpty else{return}
            _=await refreshPlayback(device,token,readPanel:readPanel && (needsDuration || media==nil))
            // The player needs a moment to report the new state.
            for _ in 0..<10 where expected != nil {
                do {try await Task.sleep(nanoseconds:700_000_000)} catch {return}
                guard token==epoch,!Task.isCancelled,volumeQueue.isEmpty else{return}
                _=await refreshPlayback(device,token)
            }
        }
    }
    // The screen, widget and mini player show a pause or a new position at once.
    // Replies with the previous state are ignored until the player catches up.
    private struct Expected {let title:String?,playing:Bool,seek:Bool;var until:Date}
    private var expected:Expected?
    private var bufferingSince:Date?
    private var lastReply=Date.distantPast
    private func expect(playing next:Bool,position:Double?=nil){
        let now=Date()
        expected=Expected(title:media,playing:next,seek:position != nil,until:now.addingTimeInterval(20))
        playing=next
        if let clock=playbackClock {
            playbackClock=PlaybackClock(elapsed:position ?? clock.position(at:now),duration:clock.duration,
                                        rate:next ? (clock.rate>0 ? clock.rate:1):0,stamp:now)
        }
        if d.kind != .apple {mediaDate=now}
        snapshot(true)
        Task {await syncPlayer(force:true)}
    }
    private func seekApple(_ target:Double){
        tv.mrpManager.seekToPosition(target)
        expect(playing:playing==true,position:target)
        settle()
    }
    private func settle(){expected?.until=Date().addingTimeInterval(4)}
    private func stillWaiting(_ title:String?,_ running:Bool?,_ clock:PlaybackClock?)->Bool {
        guard let wait=expected else{return false}
        let now=Date()
        var match=title != nil && title != wait.title
        if running==wait.playing {
            match=match || !wait.seek
            if let shown=playbackClock?.position(at:now),let real=clock?.position(at:now) {match=match || abs(shown-real)<6}
        }
        if match || now>=wait.until {expected=nil;return false}
        return true
    }
    // iOS may have restarted Beam for this tap. The widget still shows the last reply.
    private func adoptWidgetMedia(){
        guard playing==nil,mediaDate==nil,projectorMediaStatus==nil,let old=widgetData[room.id],old.target==d.id,
              old.playing != nil,let expiry=old.mediaExpiry,expiry>Date() else{return}
        media=old.media;playing=old.playing;playbackClock=old.playbackClock
        if old.skip==true,d.kind != .apple {mediaControls|=1}
    }
    private var toggling:Task<Void,Error>?
    // A widget gets its answer at once. The command itself runs in the background, in order.
    private func togglePlayback(_ device:Device,background:Bool=false)async throws {
        guard device.id==d.id else{return}
        adoptWidgetMedia()
        let token=epoch,before=(playing,playbackClock)
        let wanted=playing.map{!$0}
        if let wanted {expect(playing:wanted)}
        let previous=toggling
        let lease=background ? UIApplication.shared.beginBackgroundTask(withName:"Beam playback"):.invalid
        let work=Task {
            defer {if lease != .invalid {UIApplication.shared.endBackgroundTask(lease)}}
            _=await previous?.result
            guard token==epoch else{return}
            try await sendToggle(device,wanted,before,token)
        }
        toggling=work
        guard background else{try await work.value;return}
        if lease == .invalid {try await work.value}
        await WidgetFeed.settled()
    }
    private func sendToggle(_ device:Device,_ wanted:Bool?,_ before:(Bool?,PlaybackClock?),_ token:Int)async throws {
        do {
            if device.kind == .projector {try await projectorPlayback(device,playing:wanted)}
            else {
                do {try await StickADB(device).mediaKey("play")}
                catch {
                    guard token==epoch,!(error is StickADB.Timeout),Stick.shared.send("play",device.host) else{throw error}
                }
            }
        } catch {
            if token==epoch,expected != nil {
                expected=nil;playing=before.0;playbackClock=before.1
                snapshot(true);await syncPlayer(force:true)
            }
            throw error
        }
        guard token==epoch else{return}
        settle()
        scheduleWidgetMedia(device,readPanel:needsDuration)
    }
    // Quick taps add up. Only one command runs at a time.
    private var seeking=false
    private var pendingShift=0.0
    private var pendingTarget:Double?
    private func seekAndroid(_ device:Device,to target:Double)async throws {
        guard device.id==d.id,canSkip,let title=media,let from=playbackClock?.position(at:Date()) else{return}
        // Stop short of the end, otherwise the player opens the next video.
        let end=playbackClock?.duration.map{max(0,$0-5)} ?? .greatestFiniteMagnitude
        let goal=min(end,max(0,target))
        if device.kind == .projector {
            guard let shift=SessionKey.Shift(goal-from) else{return}
            pendingShift+=shift.seconds
            expect(playing:playing==true,position:max(0,from+shift.seconds))
        } else {
            pendingTarget=goal
            expect(playing:playing==true,position:goal)
        }
        guard !seeking else{return}
        seeking=true
        defer {seeking=false;pendingShift=0;pendingTarget=nil}
        let token=epoch
        do {
            while token==epoch {
                if let shift=SessionKey.Shift(pendingShift) {
                    pendingShift=0
                    try await StickADB(device).shift(shift)
                } else if let position=pendingTarget {
                    pendingTarget=nil
                    try await StickADB(device).adjust(Int(position*1000),rate:false,title:title)
                } else {break}
            }
        } catch {
            if token==epoch {expected=nil;scheduleWidgetMedia(device)}
            throw error
        }
        guard token==epoch else{return}
        settle()
        scheduleWidgetMedia(device,readPanel:needsDuration)
    }
    private func refreshPlayback(_ device:Device,_ token:Int,retry:Bool=true,readPanel:Bool=false)async->UInt64 {
        guard mediaClient==nil,adb==nil,inputPanel==nil,consoleID==nil,
              let client=try? StickADB(device,background:true) else{return 5}
        mediaClient=client
        if readPanel {lastPanelRead=Date()}
        defer {if mediaClient===client {mediaClient=nil}}
        do {
            var item=try await client.nowPlaying(readPanel:readPanel)
            guard token==epoch,consoleID==nil,!Task.isCancelled else{return 15}
            lastReply=Date()
            // A buffering player does not say whether it is paused. Keep what is on screen for a while.
            if let item,item.buffering,item.title==media,playing==true {
                if bufferingSince==nil {bufferingSince=Date()}
                if (bufferingSince?.timeIntervalSinceNow ?? 0) > -15 {return 1}
            } else {bufferingSince=nil}
            if stillWaiting(item?.title,item?.playing,item?.clock) {return 1}
            // Keep the last frame during a session handoff. Release ADB before retrying.
            if device.projectorADB && item==nil && retry && projectorMediaStatus != "Ничего не воспроизводится" {
                mediaClient=nil
                try await Task.sleep(nanoseconds:1_000_000_000)
                guard token==epoch,!Task.isCancelled else{return 15}
                return await refreshPlayback(device,token,retry:false)
            }
            if device.projectorADB || device.usesADB {
                if let lastTube,lastTube.device==device.id,lastTube.host==device.host {
                    item?.reuseDuration(title:lastTube.title,clock:lastTube.clock)
                }
                lastTube=nil
                if let item,item.smartTube || item.youtube,let clock=item.clock,clock.duration != nil {
                    lastTube=(device.id,device.host,item.title,clock)
                }
            }
            smartTubePlaying=item?.smartTube==true
            mediaControls=item?.controls ?? 0
            needsDuration=(item?.smartTube==true || item?.youtube==true) && item?.clock?.duration==nil
            let capture=needsDuration && (item?.title != media || (playing != item?.playing && lastPanelRead.timeIntervalSinceNow < -3))
            let message:String?=device.projectorADB && item==nil ? "Ничего не воспроизводится":nil
            let statusChanged=projectorMediaStatus != message
            projectorMediaStatus=message
            let now=Date()
            let previous=playbackClock?.position(at:now) ?? -1
            let position=item?.clock?.position(at:now) ?? -1
            let clockChanged=playbackClock?.rate != item?.clock?.rate || playbackClock?.duration != item?.clock?.duration
                || abs(previous-position) > (item?.playing==true ? 4:1)
            let changed=statusChanged || clockChanged || media != item?.title || playing != item?.playing || widgetData[room.id]?.media != item?.title
            let app=item.flatMap{Shortcut.validPackage($0.package) ? $0.package:nil}
            if playerApp != app {playerApp=app;playerIcon=nil}
            media=item?.title;playing=item?.playing;playbackClock=item?.clock
            if changed || widgetData[room.id]?.skip != (canSkip && playbackClock?.elapsed != nil) || (item != nil && (mediaDate?.timeIntervalSinceNow ?? -90) < (device.projectorADB ? -25:-60)) {
                mediaDate=Date()
                snapshot(true)
            }
            await syncPlayer(force:playerBusy)
            if capture,token==epoch,!Task.isCancelled,!readPanel {
                // Capture once on a new title or pause. Never dump UI on every poll.
                mediaClient=nil
                return await refreshPlayback(device,token,readPanel:true)
            }
            return device.projectorADB ? 5:10
        } catch {
            if readPanel || client.wasPreempted || Task.isCancelled || epoch != token {return 3}
            if device.projectorADB && consoleID==nil {
                media=nil;playing=nil;playbackClock=nil;needsDuration=false
                projectorMediaStatus="Нет доступа ADB"
                mediaDate=Date()
                snapshot(true)
            }
            return device.projectorADB ? 10:30
        }
    }
    private func monitorPlayback(_ device:Device,_ token:Int){
        guard device.projectorADB || device.usesADB else{return}
        mediaTimer=Task { [weak self] in
            var delay:UInt64=2
            var micAttempts=device.projectorADB ? 3:0
            while !Task.isCancelled {
                do {try await Task.sleep(nanoseconds:delay*1_000_000_000)} catch {return}
                guard let self,token==self.epoch else{return}
                delay=self.ready ? await self.refreshPlayback(device,token):2
                if device.projectorADB && !self.ready {micAttempts=3}
                if micAttempts>0,self.ready,delay==5 {
                    micAttempts=await self.startRemoteMic(device,token) ? 0:micAttempts-1
                }
            }
        }
    }
    // A projector restart stops the helper of the remote's microphone key.
    private func startRemoteMic(_ device:Device,_ token:Int)async->Bool {
        guard token==epoch,mediaClient==nil,adb==nil,inputPanel==nil,consoleID==nil,
              let client=try? StickADB(device,background:true) else{return false}
        mediaClient=client
        defer {if mediaClient===client {mediaClient=nil}}
        do {try await client.startRemoteMic();return true} catch {return false}
    }
    private var widgetReload:Task<Void,Never>?
    func snapshot(_ online:Bool=false){
        let prefs=Snapshot.shared ?? .standard
        updatePlayerArt()
        let list=house.rooms.compactMap { r -> Snapshot? in
            guard let device=r.active else{return nil}
            let previous=widgetData[r.id]
            var shortcuts=previous?.target==device.id ? previous?.shortcuts?.filter{!device.isHidden($0.id)}:nil
            if device.id==d.id && (!apps.isEmpty || !d.recent.isEmpty) {
                shortcuts=visibleTiles.prefix(4).map{Tile($0.name,$0.id)}
            }
            let game=r.id==room.id ? console:nil
            if game != nil {shortcuts=[]}
            var s=Snapshot(id:r.id,name:r.name,device:game?.name ?? device.name,status:"Нет данных",shortcuts:shortcuts,sources:Self.inputs(r).map{Tile($0.name,$0.id.uuidString,$0.kind.rawValue)},canPlay:game==nil,target:device.id)
            s.kind=game?.kind ?? device.kind
            let known=previous?.target==device.id ? previous?.icons:nil
            s.icons=Dictionary((shortcuts ?? []).compactMap{tile in
                ((device.id==d.id ? iconData(tile.id):nil) ?? known?[tile.id]).map{(tile.id,$0)}
            },uniquingKeysWith:{first,_ in first})
            if device.kind == .projector {
                s.projectorHost=Snapshot.localHost(device.host)
                if game==nil && device.projectorADB {s.projectorPort=device.adbPort}
            }
            if r.id==room.id {
                s.status=online ? [current,volume].filter{!$0.isEmpty}.joined(separator:" · "):status
                if s.status.isEmpty {s.status=status}
                s.updated=Date()
                // An ADB player has not answered yet, for example right after connecting.
                let waiting=media==nil && mediaDate==nil && projectorMediaStatus==nil && (device.projectorADB || device.usesADB)
                if online && game==nil && !waiting {
                    s.media=media;s.playing=playing
                    s.playbackClock=playbackClock;s.skip=canSkip && playbackClock?.elapsed != nil
                    if device.projectorADB {
                        if let projectorMediaStatus {s.status=projectorMediaStatus}
                    }
                    s.mediaUpdated=device.kind == .apple ? s.updated:mediaDate
                    if media != nil {s.art=playerArt?.art;s.colors=playerArt?.colors}
                } else if game==nil && !projectorOffline,let old=previous,old.target==device.id,old.projectorHost==s.projectorHost {
                    // Reconnecting must not erase the title from the widget.
                    s.media=old.media;s.playing=old.playing
                    s.mediaUpdated=old.mediaUpdated ?? old.updated;s.playbackClock=old.playbackClock;s.skip=old.skip
                }
            } else if let old=widgetData[r.id],old.target==device.id,old.projectorHost==s.projectorHost,old.projectorPort==s.projectorPort {
                s.status=old.status;s.updated=old.updated
                s.media=old.media;s.playing=old.playing
                s.mediaUpdated=old.mediaUpdated;s.playbackClock=old.playbackClock;s.skip=old.skip
            }
            // The picture may load after the title, or be known from the last launch.
            s.keepArt(previous)
            widgetData[r.id]=s
            return s
        }
        prefs.set(try? JSONEncoder().encode(list),forKey:"snapshots")
        prefs.set(room.id.uuidString,forKey:"lastRoom")
        WidgetFeed.publish(WidgetState(rooms:list,room:room.id.uuidString))
        // Coalesce rapid volume changes so reloading the widget does not interrupt taps.
        if !online || volumeWorker==nil {
            WidgetFeed.reload()
        } else if widgetReload==nil {
            widgetReload=Task {
                try? await Task.sleep(nanoseconds:450_000_000)
                WidgetFeed.reload()
                widgetReload=nil
            }
        }
    }
    // The observer only changes the local remote. Never send Home, CEC wake or a source command here.
    func followProjector()async {
        var missed:UUID?
        var localFocus:UUID?
        while !Task.isCancelled {
            if let p=room.projector(for:d),validIP(p.host),Date()>=manualSourceUntil,
               wakeStatus.isEmpty,inputPanel==nil,!projectorBusy {
                let token=epoch
                let online:Bool
                if d.id==p.id && consoleID==nil {online=ready}
                else {online=await Xiaomi.shared.responds(p.host)}
                var port:Int?
                if online {
                    missed=nil
                    if p.projectorADB,adb==nil,mediaClient==nil,
                       let client=try? StickADB(p,background:true) {
                        port=try? await client.activeInput()
                    }
                } else {
                    if missed==p.id {port=0}
                    missed=p.id
                }
                if !Task.isCancelled,epoch==token,Date()>=manualSourceUntil,wakeStatus.isEmpty,inputPanel==nil,!projectorBusy,
                   let port,room.projector(for:d)?.id==p.id {
                    if port>0 && sourceNotice.hasPrefix("HDMI "+String(port)+" ·") {sourceNotice=""}
                    let target=room.remote(for:p,input:port)
                    let remote=target.kind == .console ? p.id:target.id
                    let game=target.kind == .console ? target.id:nil
                    // Ignore a transient launcher frame while an external player opens.
                    if port != 0 || !online || localFocus==p.id {
                        if d.id != remote || consoleID != game {
                            closeInput();endHold();house.select(remote);consoleID=game
                            checkPlayerDevice();connect()
                        }
                    }
                    localFocus=port==0 ? p.id:nil
                }
            }
            do {try await Task.sleep(nanoseconds:5_000_000_000)} catch {return}
        }
    }
    func select(_ id:UUID){
        manualSourceUntil=Date().addingTimeInterval(12)
        closeInput();consoleID=nil;endHold();house.select(id);checkPlayerDevice();connect()
    }
    func edit(_ op:(inout Device)->Void) {
        let id=d.id;house.edit(id,op)
    }
    func disconnect(){
        stickTimeout?.cancel();stickConnecting=false;waitingForVolume=false
        finalRefresh?.cancel();finalRefresh=nil
        smartTubePlaying=false;expected=nil;bufferingSince=nil
        widgetMedia?.cancel();widgetMedia=nil
        mediaTimer?.cancel();mediaTimer=nil;mediaClient?.cancel();mediaClient=nil;mediaDate=nil;projectorMediaStatus=nil;needsDuration=false;lastPanelRead = .distantPast
        cecTask?.cancel();cecTask=nil;wakeStatus="";projectorOffline=false;checkingProjector=false
        closeInput();endHold();repeatPending=false
        sourceNotice="";wakeAfterSwitch=nil;switching=UUID()
        projectorClient?.cancel();projectorClient=nil
        epoch += 1; timer?.cancel();timer=nil;commandQueue?.cancel();commandQueue=nil
        adb?.cancel();adb=nil;adbStatus="";components=[:];appImages=[:];artRevision=""
        Stick.shared.stop();tv.disconnect();tv.stopScanning();finder.stop()
        keyboardFocused=false;applePairing=false;ready=false;loading=false;loadingCovers=false
    }
    func connect(pair:Bool=false){
        disconnect()
        let token=epoch, device=d
        mediaControls=0;lastReply = .distantPast
        media=nil;playbackClock=nil;playing=nil;activePackage=nil;playerApp=nil;playerIcon=nil;setArtwork(nil);apps=[];volume="";current="";appleDevices=[];nearby=[:]
        status="Подключение…"
        finder.start()
        snapshot()
        if device.kind == .apple {
            tv.startScanning()
            watch(token)
            return
        }
        guard validIP(device.host) else{status="Укажите IP в настройках";snapshot();return}
        monitorPlayback(device,token)
        switch device.kind {
        case .projector:
            checkingProjector=consoleID==nil
            project("list");readVolume()
            if consoleID==nil {monitorProjector(token,device.host)}
        case .stick:
            Stick.shared.onKeyboard={ [weak self] in
                guard let self,token==self.epoch,self.ready,self.stickKeyboard.consume() else{return}
                self.requestKeyboard()
            }
            Stick.shared.onState = { [weak self] host,pkg,n,maxLevel in
                guard let self,token==self.epoch,host==self.d.host else{return}
                if let n,let maxLevel {self.volume="\(n)/\(maxLevel)"}
                if let pkg,Shortcut.validPackage(pkg) {
                    self.activePackage=pkg
                    let item=self.apps.first{$0.id==pkg} ?? Tile(Shortcut.observed(pkg).name,pkg)
                    self.current=item.name
                    if self.d.recent.first?.id != pkg {
                        self.edit { $0.recent.removeAll{$0.id==pkg};$0.recent.insert(item,at:0);$0.recent=Array($0.recent.prefix(30)) }
                    }
                }
                self.snapshot(true)
            }
            stickConnecting=true
            stickTimeout=Task {
                do {try await Task.sleep(nanoseconds:12_000_000_000)} catch {return}
                guard token==epoch,!ready,stickConnecting else{return}
                stickConnecting=false
                status="Стик не ответил. Проверьте питание и Wi-Fi."
            }
            Stick.shared.start(device.host,pair){[weak self] info in
                guard let self,token==self.epoch else{return}
                let wasReady=self.ready
                self.status=info;self.ready=Stick.shared.connected(device.host)
                self.stickConnecting=info=="Код принят · подключение…"
                if self.ready && !wasReady {
                    self.scheduleWidgetMedia(device)
                    if self.volume.isEmpty {
                        self.waitingForVolume=true
                        Task {
                            try? await Task.sleep(nanoseconds:4_000_000_000)
                            if self.epoch==token {self.waitingForVolume=false}
                        }
                    }
                }
                self.snapshot(self.ready)
            }
            if device.usesADB {loadADB()}
            else if (try? Vault.read(device.id.uuidString)) != nil {helper("list")}
        case .ya:
            helper("list");watch(token)
        default: break
        }
    }
    private func monitorProjector(_ token:Int,_ host:String){
        timer=Task { [weak self] in
            var missed=false
            var delay:UInt64=1
            while !Task.isCancelled {
                do {try await Task.sleep(nanoseconds:delay*1_000_000_000)} catch {return}
                let responded=await Xiaomi.shared.responds(host)
                guard let self,!Task.isCancelled,self.epoch==token else{return}
                if responded {
                    self.checkingProjector=false
                    if self.projectorOffline {
                        self.projectorOffline=false
                        if !self.loading {self.project("list")}
                        self.readVolume()
                    }
                } else if missed && !self.projectorOffline {
                    self.checkingProjector=false
                    self.projectorOffline=true
                    self.ready=false
                    self.status="Проектор недоступен"
                    self.snapshot(false)
                }
                missed = !responded
                delay=responded ? 8:(self.projectorOffline ? 4:1)
            }
        }
    }
    func watch(_ token:Int){
        timer=Task { [weak self] in
            var attempt=false
            while !Task.isCancelled {
                guard let self,self.epoch==token else{return}
                if self.d.kind == .apple {
                    if self.tv.keyboardFocused && !self.keyboardFocused {self.requestKeyboard()}
                    self.keyboardFocused=self.tv.keyboardFocused
                    self.appleDevices=self.tv.discoveredDevices
                    self.applePairing=self.tv.connectionStatus == .pairing
                    self.ready=self.tv.connectionStatus == .connected
                    switch self.tv.connectionStatus {
                    case .disconnected:
                        self.status="Выберите Apple TV в параметрах устройства"
                        if !attempt,let item=self.appleDevices.first(where:{$0.id==self.d.appleID}){
                            attempt=true;self.tv.connect(to:item)
                        }
                    case .connecting:self.status="Подключение…"
                    case .localNetworkDenied:self.status="Разрешите локальную сеть"
                    case .error(let error):self.status=error
                    case .pairing:self.status="Введите PIN в параметрах устройства"
                    case .connected:
                        self.status="Подключено"
                        if self.wakeAfterSwitch==self.d.id {
                            self.wakeAfterSwitch=nil
                            self.tv.pressButton(.wake)
                        }
                        let list=self.tv.installedApps.map{Tile($0.name,$0.bundleID)}
                        if self.apps != list {self.apps=list;self.snapshot(true)}
                        let now=self.tv.mrpManager.nowPlaying
                        let title=now?.title.flatMap{$0.isEmpty ? nil:$0},running=now.map{$0.playbackRate > 0}
                        let clock=now.flatMap{PlaybackClock(elapsed:$0.elapsedTime,duration:$0.duration,rate:Double($0.playbackRate),stamp:$0.timestamp)}
                        if !self.stillWaiting(title,running,clock) {
                            self.media=title;self.playing=running;self.playbackClock=clock
                        }
                        self.setArtwork(title==nil ? nil:now?.artworkData)
                        let active=self.tv.mrpManager.activeAppBundleID
                        if self.playerApp != active {self.playerApp=active;self.playerIcon=nil}
                        self.current=list.first{$0.id==active}?.name ?? active ?? ""
                        await self.syncPlayer()
                    }
                } else if self.d.kind == .ya && self.ready {self.helper("status")}
                if self.d.kind == .apple {
                    let last=self.widgetData[self.room.id]
                    if self.ready && (last?.media != self.media || last?.playing != self.playing || last?.skips != (self.media != nil && self.playbackClock?.elapsed != nil) || last?.status != (self.current.isEmpty ? self.status:self.current) || (last?.updated?.timeIntervalSinceNow ?? -90) < -60) {
                        self.snapshot(self.ready)
                    }
                }
                try? await Task.sleep(nanoseconds:self.d.kind == .apple ? 1_000_000_000:15_000_000_000)
            }
        }
    }
    func apple(_ item:AppleTVDevice){
        edit{$0.appleID=item.id};tv.connect(to:item)
    }
    func pin(_ text:String){
        if d.kind == .apple {tv.submitPIN(text)}
        else {Stick.shared.code(text.uppercased(),d.host)}
    }
    func readVolume(){
        let token=epoch
        Xiaomi.shared.volume(d.host){n in
            guard token==self.epoch else{return}
            if n != nil {self.projectorOffline=false}
            self.volume=n.map{String($0)} ?? ""; self.snapshot(self.ready)
        }
    }
    func project(_ cmd:String,launch:Bool=false){
        let token=epoch
        if cmd=="list"{loading=true}
        Xiaomi.shared.request(d.host,cmd,launch){info,list in
            guard self.epoch==token else{return}
            if cmd=="list"{self.loading=false}
            if let list {
                self.apps=list
                if self.d.projectorADB && list.contains(where:{$0.icon?.isEmpty != false}) {
                    self.projectorCovers()
                }
            }
            self.ready=list != nil || info=="Проектор · запрос отправлен"
            if self.ready {self.projectorOffline=false}
            self.status=self.ready ? "Подключено":info
            if cmd.hasPrefix("volume"){self.readVolume()}
            if self.ready,self.d.projectorADB,self.lastPanelRead.timeIntervalSinceNow < -1.5,
               (self.needsDuration && ["enter","left","right"].contains(cmd)) || (cmd=="enter" && self.media==nil) {
                self.scheduleWidgetMedia(self.d,readPanel:true)
            }
            if cmd=="enter",self.ready,self.lastKeyboardRequest == .distantPast {self.checkRemoteKeyboard()}
            self.snapshot(self.ready)
        }
    }
    // Xiaomi may send small covers. The ones read over ADB are larger.
    func sharpenCovers(){
        guard !coversAsked,appImages.isEmpty,!loadingCovers,adb==nil else{return}
        coversAsked=true
        projectorCovers()
    }
    private var coversAsked:Bool {
        get {coversEpoch==epoch}
        set {coversEpoch=newValue ? epoch:-1}
    }
    private func projectorCovers(){
        guard d.projectorADB,let client=try? StickADB(d,background:true) else{return}
        adb?.cancel();adb=client
        loadingCovers=true
        adbStatus="Загрузка иконок · подтвердите ADB на проекторе"
        Task {
            defer {if adb===client {adb=nil;loadingCovers=false}}
            do {
                let result=try await client.catalog(icons:true)
                guard adb===client else{return}
                appImages=result.icons
                artRevision=UUID().uuidString
                adbStatus="Иконок с проектора — "+String(appImages.count)
            } catch {
                guard adb===client else{return}
                guard client.wasPreempted else{adbStatus=error.localizedDescription;return}
                // Let the remote key finish, then load the artwork again.
                try? await Task.sleep(nanoseconds:3_000_000_000)
                guard adb===client else{return}
                projectorCovers()
            }
        }
    }
    var cecAppleTV:Device? {
        guard d.kind == .projector else{return nil}
        return sources.first{$0.kind == .apple && !$0.appleID.isEmpty}
    }
    func wakeProjector(){
        guard let apple=cecAppleTV,cecTask==nil else{return}
        let token=epoch
        wakeStatus="Подключаюсь к Apple TV…"
        // A CEC wake is not a request to select an HDMI input. Keep the
        // projector selected, including in the widget and on next launch.
        cecTask=Task {
            defer {if token==epoch {wakeStatus="";cecTask=nil}}
            guard await sendWake(to:apple),!Task.isCancelled,token==epoch else{return}
            for _ in 0..<35 {
                guard !Task.isCancelled,token==epoch,!ready else{return}
                if !projectorOffline && !loading && validIP(d.host) {project("list")}
                try? await Task.sleep(nanoseconds:1_000_000_000)
            }
            if !Task.isCancelled,token==epoch,!ready {warning="Проектор пока не отвечает. Попробуйте ещё раз."}
        }
    }
    private func sendWake(to apple:Device)async->Bool {
        guard !Task.isCancelled else{return false}
        let companion=AppleTVManager()
        defer {companion.stopScanning();companion.disconnect()}
        companion.startScanning()
        var connecting=false
        for _ in 0..<60 {
            guard !Task.isCancelled else{return false}
            if !connecting,let target=companion.discoveredDevices.first(where:{$0.id==apple.appleID}) {
                connecting=true
                companion.connect(to:target)
            }
            switch companion.connectionStatus {
            case .connected:
                companion.pressButton(.wake)
                wakeStatus="Команда отправлена. Жду проектор…"
                try? await Task.sleep(nanoseconds:750_000_000)
                return true
            case .pairing:
                warning="Откройте пульт Apple TV и завершите сопряжение."
                return false
            case .localNetworkDenied:
                warning="Разрешите Beam доступ к локальной сети."
                return false
            case .error(let error):
                sourceNotice=error
                warning="Не удалось подключиться к Apple TV."
                return false
            default:break
            }
            try? await Task.sleep(nanoseconds:200_000_000)
        }
        if !Task.isCancelled {warning="Не удалось подключиться к Apple TV."}
        return false
    }
    @discardableResult func input(_ id:UUID)->Task<Void,Never>? {
        guard let r=house.rooms.first(where:{$0.devices.contains{$0.id==id}}),
              let item=r.devices.first(where:{$0.id==id && $0.input>0}),
              let p=r.devices.first(where:{$0.id==item.receiver && $0.kind == .projector}) else{return nil}
        cecTask?.cancel()
        manualSourceUntil=Date().addingTimeInterval(12)
        // Select the remote immediately. Projector HTTP and Companion are independent.
        closeInput()
        let remoteID=item.kind == .console ? p.id:item.id
        if d.id != remoteID || !ready {select(remoteID)}
        consoleID=item.kind == .console ? item.id:nil
        snapshot(ready)
        let request=UUID()
        switching=request
        projectorClient?.cancel();projectorClient=nil
        sourceNotice=""
        guard validIP(p.host) else{sourceNotice="Проверьте IP проектора";return nil}
        if item.kind == .apple {
            if ready {tv.pressButton(.wake)}
            else {wakeAfterSwitch=item.id}
        }
        return Task {
            guard switching==request else{return}
            if p.projectorADB {
                // Apple TV wakes in parallel. The HDMI 3 script checks the current input
                // itself, because a separate query costs one more ADB connection.
                if item.input != 3 {
                    if let client=try? StickADB(p),let port=try? await client.activeInput(),port==item.input {return}
                    guard switching==request else{return}
                } else {
                    let ok=await adbProjector(p,.hdmi3)
                    guard switching==request else{return}
                    if ok {return}
                }
            }
            let info:String=await withCheckedContinuation{continuation in
                Xiaomi.shared.request(p.host,"hdmi"+String(item.input),false){response,_ in
                    continuation.resume(returning:response)
                }
            }
            guard switching==request,info != "Проектор · запрос отправлен" else{return}
            if item.input==3 {
                let ok=await ProjectorKey.send(245,host:p.host,hold:false)
                guard switching==request,!ok else{return}
            }
            if p.projectorADB {
                try? await Task.sleep(nanoseconds:550_000_000)
                guard switching==request else{return}
                if let client=try? StickADB(p,background:true),let port=try? await client.activeInput(),port==item.input {return}
            }
            guard switching==request,d.id==remoteID else{return}
            sourceNotice="HDMI "+String(item.input)+" · "+p.name+" не подтвердил переключение входа. Пульт "+item.name+" выбран."
            try? await Task.sleep(nanoseconds:6_000_000_000)
            if switching==request,sourceNotice.hasPrefix("HDMI ") {sourceNotice=""}
        }
    }
    private func adbProjector(_ device:Device,_ command:ProjectorCommand,prepared:StickADB?=nil) async -> Bool {
        projectorError="";projectorBusy=false
        guard device.projectorADB else{return false}
        let client:StickADB
        do {client=try prepared ?? StickADB(device)} catch {projectorError=error.localizedDescription;return false}
        projectorClient?.cancel();projectorClient=client
        defer {if projectorClient===client {projectorClient=nil}}
        do {try await client.projector(command);return true}
        catch {
            if projectorClient===client {projectorError=error.localizedDescription;projectorBusy=error is StickADB.Busy}
            return false
        }
    }
    func helper(_ cmd:String,_ pkg:String=""){
        let device=d,token=epoch,previous=commandQueue
        if cmd=="list"{loading=true}
        commandQueue=Task {
            await previous?.value
            guard token==epoch,!Task.isCancelled else{return}
            defer {if token==epoch && cmd=="list"{loading=false}}
            do {
                guard let code=try Vault.read(device.id.uuidString) else{status="Укажите код Beam TV";return}
                let response=try await BridgeClient.send(device.host,code,cmd,pkg)
                guard token==epoch else{return}
                if let list=response.apps {apps=list.sorted{$0.name.localizedStandardCompare($1.name) == .orderedAscending}}
                if device.kind == .stick,let activePackage,let item=apps.first(where:{$0.id==activePackage}) {current=item.name}
                if device.kind == .ya {
                    if cmd=="enter" {checkYandexKeyboard()}
                    status="Подключено";ready=true
                    if let n=response.volume,let max=response.maximum{volume="\(n)/\(max)"}
                    current=apps.first{$0.id==response.current}?.name ?? ""
                }
                snapshot(ready)
            } catch {
                guard token==epoch else{return}
                status=(error as NSError).domain=="BeamTV" ? error.localizedDescription:"Проверьте Beam TV, IP и код"
                if device.kind == .ya && (error as NSError).domain != "BeamTV"{ready=false}
                snapshot()
            }
        }
    }
    private let buttons:[String:CompanionButton]=["up":.up,"down":.down,"left":.left,"right":.right,"enter":.select,"menu":.menu,"back":.menu,"home":.home,"play":.playPause,"power":.sleep,"wake":.wake,"volumeup":.volumeUp,"volumedown":.volumeDown]
    private var held:(id:UUID,key:String)?
    private var repeatPending=false
    private var repeating:Task<Void,Never>?
    func projectorHold(_ key:String,prepared:StickADB?=nil){
        BeamLog.add(key=="home" ? "hold: HOME":"hold: MENU")
        guard d.kind == .projector,!projectorGesture else{BeamLog.add("hold: busy");prepared?.cancel();return}
        let token=epoch,device=d
        sourceNotice=""
        projectorGesture=true
        Task {
            defer {projectorGesture=false}
            if device.projectorADB {
                BeamLog.add(prepared==nil ? "hold: ADB cold":"hold: ADB prepared")
                let ok=await adbProjector(device,key=="home" ? .recent:.quickMenu,prepared:prepared)
                guard epoch==token else{return}
                if ok {return}
            }
            // Match the physical remote. Xiaomi handles held HOME separately from APP_SWITCH.
            BeamLog.add("hold: MiLink fallback")
            let ok=await ProjectorKey.send(key=="home" ? 3:82,host:device.host,hold:true)
            // MiLink reports delivery, not a result. Do not hide the reason ADB was skipped.
            guard epoch==token,!ok || projectorBusy else{return}
            sourceNotice=device.projectorADB ? projectorError:"MiLink не ответил. Откройте настройки проектора и подключите ADB."
        }
    }
    func patchWall(){
        let ids=["com.mitv.tvhome.atv","com.mitv.tvhome","com.xiaomi.mitv.tvhome"]
        if let app=apps.first(where:{ids.contains($0.id) || $0.name.localizedCaseInsensitiveContains("PatchWall")}) {
            launch(app)
        } else if d.usesADB {
            if let id=ids.first(where:{components[$0] != nil}) {loadADB(launch:id)}
            else {loadADB(launch:ids[0])}
        } else {
            warning="Для запуска PatchWall подключите список приложений через ADB или Beam TV и обновите его."
        }
    }
    func beginHold(_ key:String,id:UUID,prepared:StickADB?=nil){
        if d.kind == .projector && (key=="home" || key=="menu") {
            endHold()
            projectorHold(key,prepared:prepared)
            return
        }
        guard ready else{return}
        endHold()
        switch d.kind {
        case .apple:
            guard let button=buttons[key] else{return}
            tv.pressDown(button)
        case .stick:
            guard Stick.shared.send(key,d.host,.START_LONG) else{return}
        case .projector:
            guard ["up","down","left","right","volumeup","volumedown"].contains(key) else{press(key);return}
            repeating=Task {
                while !Task.isCancelled {
                    if !repeatPending {
                        repeatPending=true
                        Xiaomi.shared.request(d.host,key,false){info,_ in
                            self.repeatPending=false
                            guard self.held?.id==id else{return}
                            if info != "Проектор · запрос отправлен" {self.endHold(id);self.sourceNotice=info}
                        }
                    }
                    try? await Task.sleep(nanoseconds:220_000_000)
                }
            }
        default:press(key);return
        }
        held=(id,key)
    }
    func endHold(_ id:UUID?=nil){
        guard let held,id==nil || held.id==id else{return}
        self.held=nil
        repeating?.cancel();repeating=nil
        if d.kind == .projector && held.key.hasPrefix("volume"){readVolume()}
        if d.kind == .apple,let button=buttons[held.key]{tv.release(button)}
        if d.kind == .stick{_ = Stick.shared.send(held.key,d.host,.END_LONG)}
    }
    func projectorPlayback(_ device:Device,playing:Bool?=nil)async throws {
        let route=device.projectorADB ? device.playbackRoute ?? .remote:.miLink
        BeamLog.add("playback: "+route.rawValue)
        if route != .miLink {
            do {try await StickADB(device).projector(route == .session ? .mediaSession:.playback,playing:playing);return}
            catch {
                guard device.id==d.id,!Task.isCancelled else{throw error}
                if error is StickADB.Timeout {throw error}
            }
        }
        BeamLog.add("playback: MiLink 85")
        if !(await ProjectorKey.send(85,host:device.host,hold:false)) {
            throw BeamError.message("Пауза недоступна. Проверьте ADB проектора.")
        }
    }
    func press(_ cmd:String){
        if cmd=="enter" {lastKeyboardRequest = .distantPast}
        if ["back","home","menu"].contains(cmd) {
            keyboardProbe?.cancel()
            lastKeyboardRequest=Date()
        }
        if cmd.hasPrefix("https://") || cmd.hasPrefix("market://") {
            guard d.kind == .stick else{return}
        }
        switch d.kind {
        case .projector:
            if cmd=="home",d.projectorADB,console==nil {
                let device=d,token=epoch
                Task {
                    let ok=await adbProjector(device,.home)
                    if !ok,token==epoch {project("home")}
                }
                return
            }
            guard cmd=="play" else{project(cmd);return}
            guard console==nil else{return}
            let device=d,token=epoch
            Task {
                do {try await togglePlayback(device)}
                catch {if token==epoch {sourceNotice=error.localizedDescription}}
            }
        case .ya:helper(cmd)
        case .stick:
            stickKeyboard.command(cmd)
            if !Stick.shared.send(cmd,d.host){status="Подключите стик";ready=false}
            else if d.usesADB && ["enter","left","right","play"].contains(cmd) &&
                (cmd=="play" || (needsDuration && lastPanelRead.timeIntervalSinceNow < -1.5)) {
                if cmd=="play",let playing {expect(playing:!playing);settle()}
                scheduleWidgetMedia(d,readPanel:needsDuration)
            }
        case .apple:

            if ready,let button=buttons[cmd]{
                tv.pressButton(button)
                if cmd=="play",let playing {expect(playing:!playing);settle()}
                if cmd=="enter" {checkRemoteKeyboard()}
            }else{status="Подключите Apple TV"}
        case .console:break
        }
    }
    func loadADB(launch package:String?=nil,plain:Bool=false){
        guard d.usesADB else{return}
        let device=d,token=epoch
        adb?.cancel()
        let client:StickADB
        do {client=try StickADB(device)} catch {adbStatus=error.localizedDescription;loading=false;return}
        adb=client
        // Launching an app is not loading the list: the row must stay still.
        loading=package==nil || apps.isEmpty
        adbStatus="ADB · подтвердите доступ на стике, если появится запрос"
        Task {
            defer {if adb===client {adb=nil;loading=false}}
            do {
                if let package,let component=components[package] {
                    try await client.launch(component)
                } else {
                    let result=try await client.catalog(icons:!plain && package==nil)
                    guard epoch==token,adb===client else{return}
                    components=result.components
                    if package==nil {
                        appImages=appImages.filter{result.components[$0.key] != nil}
                        appImages.merge(result.icons){_,new in new}
                        artRevision=UUID().uuidString
                    }
                    let revision=UUID().uuidString
                    // A launch reads the list without names and icons. Keep the full one on screen.
                    if package==nil || apps.isEmpty {
                        apps=components.keys.filter{Shortcut.validPackage($0)}.map{pkg in
                            Tile(result.names[pkg] ?? Shortcut.observed(pkg).name,pkg,result.icons[pkg]==nil ? nil:revision)
                        }.sorted{$0.name.localizedStandardCompare($1.name) == .orderedAscending}
                    }
                    if let package {
                        guard components[package] != nil else{throw BeamError.message("Приложение не найдено на стике")}
                        loadADB(launch:package)
                        return
                    }
                }
                guard epoch==token,adb===client else{return}
                snapshot(ready)
                adbStatus="ADB · приложений — "+String(apps.count)
                if package==nil {
                    if appImages.isEmpty {
                        adbStatus += plain ? " · ошибка загрузки иконок":" · Android не вернул иконки"
                    } else {adbStatus += " · иконок — "+String(appImages.count)}
                }
            } catch {
                guard epoch==token,adb===client else{return}
                if !plain && package==nil {
                    loadADB(plain:true)
                    return
                }
                adbStatus=error.localizedDescription
                if package != nil {warning="Не удалось открыть приложение на стике."}
            }
        }
    }
    func reload(){
        switch d.kind {
        case .apple:tv.fetchApps()
        case .projector:project("list")
        case .stick where d.usesADB:loadADB()
        case .stick where (try? Vault.read(d.id.uuidString)) == nil:press("apps")
        default:helper("list")
        }
    }
    func launch(_ item:Tile){
        switch d.kind {
        case .apple:tv.launchApp(bundleID:item.id)
        case .projector:project(item.id,launch:true)
        case .stick:
            if d.usesADB && Shortcut.validPackage(item.id) {loadADB(launch:item.id);return}
            let links=["com.google.android.youtube.tv":"https://www.youtube.com/","com.netflix.ninja":"https://www.netflix.com/title","com.spotify.tv.android":"https://open.spotify.com/"]
            if item.id.hasPrefix("https://") || links[item.id] != nil {press(links[item.id] ?? item.id)}
            else if (try? Vault.read(d.id.uuidString)) != nil {helper("launch",item.id)}
            else {press("market://details?id="+item.id)}
        case .ya:helper("launch",item.id)
        default:break
        }
    }
}

enum InputPanel:String,Identifiable {
    case keyboard,stickVoice,siriVoice,search,smartTube
    var isSearch:Bool {self == .search || self == .smartTube}
    var id:String {rawValue}
}
extension Home {
    func assistant(){
        BeamLog.add(d.kind.rawValue+" mic: opened")
        // The stick and Apple TV hear the iPhone directly. Firmware keeps the projector's
        // voice input closed to ADB, so it gets a dictated SmartTube search.
        switch d.kind {
        case .stick where console==nil,.apple where console==nil:nativeAssistant()
        case .projector:openPanel(.smartTube)
        default:openPanel(.search)
        }
    }
    func searchTV(_ text:String,smartTube:Bool=false)async throws {
        guard console==nil,let request=TVSearchRequest(text) else{throw BeamError.message("Проверьте длину запроса.")}
        let device=d,token=epoch
        if device.kind == .apple {
            guard ready else{throw BeamError.message("Подключите Apple TV.")}
            // MRP focus notifications can be absent while Companion text input works.
            tv.launchApp(bundleID:"com.apple.TVSearch")
            tv.resetTextInputState()
            // ItsytvCore only advances sentText after acquiring a text session.
            // Reuse the same target without resetting it on retries.
            for delay in [1200,900,1400] {
                try await Task.sleep(nanoseconds:UInt64(delay)*1_000_000)
                guard token==epoch,inputPanel == .search || inputPanel == .keyboard else{throw CancellationError()}
                guard ready else{throw BeamError.message("Apple TV отключился.")}
                tv.updateRemoteText(request.query)
                if tv.keyboardFocused {break}
            }
        } else if device.kind == .ya {
            try await typeText(request.query)
            try await Task.sleep(nanoseconds:350_000_000)
            guard token==epoch,inputPanel == .search || inputPanel == .keyboard else{throw CancellationError()}
            press("enter")
        } else {
            if device.kind == .stick,ready {
                let previous=Stick.shared.keyboardRevision
                if device.usesADB {
                    // ADB key 84 opened KeyboardSearchActivity during diagnostics.
                    try await StickADB(device).openStickSearch()
                } else {
                    _=Stick.shared.send("search",device.host)
                }
                for _ in 0..<20 {
                    try await Task.sleep(nanoseconds:150_000_000)
                    guard token==epoch,inputPanel == .search || inputPanel == .keyboard else{throw CancellationError()}
                    if Stick.shared.keyboardRevision != previous {
                        try await typeText(request.query)
                        try await Task.sleep(nanoseconds:400_000_000)
                        guard token==epoch,inputPanel == .search || inputPanel == .keyboard else{throw CancellationError()}
                        _=Stick.shared.send("submit",device.host)
                        return
                    }
                }
                if !device.usesADB {throw BeamError.message("Стик не показал клавиатуру. Откройте поле и нажмите «Ввести».")}
            }
            guard device.usesADB || device.projectorADB else{throw BeamError.message("Подключите ADB в параметрах устройства.")}
            let client=try StickADB(device)
            textClient?.cancel();textClient=client
            defer {if textClient===client {textClient=nil}}
            try await client.search(request,smartTube:smartTube)
        }
    }
    func nativeAssistant(){
        guard console==nil else{return}
        switch d.kind {
        case .stick:
            guard ready else{warning="Подключите пульт стика.";return}
            openPanel(.stickVoice)
        case .apple:
            guard ready else{warning="Подключите Apple TV.";return}
            openPanel(.siriVoice)
        default:break
        }
    }
    var siriEndpoints:Int {tv.siriEndpoints}
    func startSiri(_ done:@escaping (Bool)->Void){
        guard d.kind == .apple,ready,console==nil else{done(false);return}
        tv.startSiri(completion:done)
    }
    func sendSiri(_ packets:[Data]){tv.sendSiri(packets)}
    func stopSiri(){tv.stopSiri()}
    func openPanel(_ panel:InputPanel){
        guard console==nil else{return}
        inputPanel=panel
    }
    func typeText(_ text:String)async throws {
        guard console==nil,(1...512).contains(text.utf8.count) else{throw BeamError.message("Введите до 512 байт текста.")}
        let device=d
        switch device.kind {
        case .apple:
            guard ready else{throw BeamError.message("Подключите Apple TV.")}
            tv.resetTextInputState()
            tv.updateRemoteText(text)
        case .stick:
            guard Stick.shared.typeText(text,device.host) else{throw BeamError.message("Подключите пульт стика.")}
        case .projector:
            guard device.projectorADB else{throw BeamError.message("Включите ADB в параметрах проектора.")}
            let start=Date()
            let prepared=warmInput
            warmInput=nil;warmExpiry?.cancel()
            let client:StickADB
            if let prepared,!prepared.wasPreempted,await prepared.preparedForInput() {
                client=prepared
                BeamLog.add("input: warm connection")
            } else {
                prepared?.cancel()
                client=try StickADB(device)
            }
            guard !Task.isCancelled,d.id==device.id else{client.cancel();throw CancellationError()}
            textClient?.cancel();textClient=client
            defer {
                if textClient===client {textClient=nil}
                BeamLog.add("input: total ms "+String(Int(Date().timeIntervalSince(start)*1000)))
            }
            try await client.typeText(text)
        case .ya:
            guard let code=try Vault.read(device.id.uuidString) else{throw BeamError.message("Подключите Beam TV 3.0.")}
            _=try await BridgeClient.send(device.host,code,"text",text)
        case .console:throw BeamError.message("У Switch нет удалённого ввода.")
        }
    }
}

// Live Activities stay bound to the selected device, even after a cold launch.
extension Home {
    private var player:Activity<BeamPlayer>? {
        guard let playerSession else{return nil}
        return Activity<BeamPlayer>.activities.first{$0.attributes.session==playerSession}
    }
    func adopt(_ backup:Backup)throws {
        disconnect()
        defer {connect()}
        try backup.restore()
        house=backup.house
        if let value=backup.settings?["automaticPlayer"] {setAutomaticPlayer(value)}
    }
    func setAutomaticPlayer(_ enabled:Bool){
        automaticPlayer=enabled
        UserDefaults.standard.set(enabled,forKey:"automaticPlayer")
        autostart=PlayerAutostart()
        if enabled {startPlayerIfNeeded()}
        else {closePlayer()}
    }
    private func observePlayer(_ activity:Activity<BeamPlayer>){
        playerSession=activity.attributes.session
        playerObserver?.cancel()
        playerObserver=Task { [weak self] in
            for await state in activity.activityStateUpdates {
                guard !Task.isCancelled,self?.playerSession==activity.attributes.session else{return}
                if state == .dismissed || state == .ended {
                    self?.autostart.dismiss(device:activity.attributes.deviceID,title:activity.content.state.title)
                    self?.playerSession=nil
                    return
                }
            }
        }
    }
    private func closePlayer(){
        let previous=player
        playerSession=nil
        playerObserver?.cancel()
        playerObserver=nil
        playerMissingSince=nil
        if let previous {Task {await previous.end(nil,dismissalPolicy:.immediate)}}
    }
    func checkPlayerDevice(){
        if playerSession != nil && (player?.attributes.deviceID != d.id || consoleID != nil) {closePlayer()}
    }
    private func playerContent(_ state:BeamPlayer.ContentState)->ActivityContent<BeamPlayer.ContentState> {
        ActivityContent(state:state,staleDate:PlaybackClock.expiry(state.clock,playing:state.playing,from:Date()))
    }
    private func playerState(_ playing:Bool,_ attributes:BeamPlayer,_ old:BeamPlayer.ContentState?=nil)->BeamPlayer.ContentState {
        updatePlayerArt()
        var state=BeamPlayer.ContentState(title:playerTitle,playing:playing,clock:playbackClock,skip:canSkip)
        let last=old?.title==state.title ? old:nil
        state.art=playerArt?.mini ?? last?.art
        state.colors=playerArt?.colors ?? last?.colors
        if !attributes.fits(state) {state.art=nil}
        return state
    }
    private var playerTitle:String {String((media ?? "Воспроизведение").prefix(160))}
    private func startPlayerIfNeeded(){
        guard playerSession==nil,ready,consoleID==nil,
              d.kind == .apple || d.projectorADB || d.usesADB,
              autostart.shouldStart(device:d.id,title:playerTitle,playing:playing==true,
                                    enabled:automaticPlayer,foreground:UIApplication.shared.applicationState == .active),
              ActivityAuthorizationInfo().areActivitiesEnabled else{return}
        autostart=PlayerAutostart()
        let attributes=BeamPlayer(session:UUID(),deviceID:d.id,deviceName:d.name,apple:d.kind == .apple,kind:d.kind)
        let state=playerState(true,attributes)
        do {
            let activity=try Activity.request(attributes:attributes,content:playerContent(state),pushType:nil)
            observePlayer(activity)
        } catch {
            // Do not repeatedly prompt or retry on every metadata poll.
            autostart.dismiss(device:d.id,title:playerTitle)
            warning="Не удалось открыть мини-плеер. "+error.localizedDescription
        }
    }
    private func syncPlayer(force:Bool=false)async {
        guard let playing else {
            // MRP and Android briefly have no session between videos.
            if d.kind == .apple || UIApplication.shared.applicationState == .active {
                if playerMissingSince==nil {playerMissingSince=Date()}
                if (playerMissingSince?.timeIntervalSinceNow ?? 0) > -4 {return}
            }
            autostart=PlayerAutostart()
            if playerSession != nil {closePlayer()}
            return
        }
        playerMissingSince=nil
        guard let activity=player else{startPlayerIfNeeded();return}
        guard activity.attributes.deviceID==d.id,consoleID==nil else{closePlayer();return}
        let old=activity.content.state
        let state=playerState(playing,activity.attributes,old)
        let now=Date()
        let delta=abs((state.clock?.position(at:now) ?? -1)-(old.clock?.position(at:now) ?? -1))
        if force || state.title != old.title || state.art != old.art || state.colors != old.colors || state.skip != old.skip || state.playing != old.playing || state.clock?.rate != old.clock?.rate ||
            state.clock?.duration != old.clock?.duration || delta>2 || (activity.content.staleDate?.timeIntervalSinceNow ?? 0)<45 || activity.activityState == .stale {
            await activity.update(playerContent(state))
        }
    }
    func playerAction(_ session:UUID,_ command:String)async throws {
        guard let activity=player,activity.attributes.session==session else{
            // A player left by an earlier launch has no owner. Remove it instead of ignoring taps.
            for extra in Activity<BeamPlayer>.activities where extra.attributes.session==session {
                await extra.end(nil,dismissalPolicy:.immediate)
            }
            return
        }
        if command=="close" {
            autostart.dismiss(device:activity.attributes.deviceID,title:activity.content.state.title)
            closePlayer()
            return
        }
        guard activity.attributes.deviceID==d.id,consoleID==nil else{closePlayer();return}
        if command=="volumeup" || command=="volumedown" {
            try await widgetVolume(d,command)
            if d.projectorADB || d.usesADB {scheduleWidgetMedia(d)}
            return
        }
        guard ["play","forward","backward","refresh"].contains(command) else{return}
        // Serialize repeated taps so each seek uses the latest reported position.
        while playerBusy {
            try await Task.sleep(nanoseconds:80_000_000)
        }
        guard playerSession==session,activity.attributes.deviceID==d.id,consoleID==nil else{return}
        playerBusy=true
        defer {playerBusy=false}
        let device=d
        if device.kind == .apple {
            if !ready {connect()}
            for _ in 0..<32 {
                guard playerSession==session,d.id==device.id else{return}
                if ready && tv.mrpManager.nowPlaying != nil {break}
                try await Task.sleep(nanoseconds:200_000_000)
            }
            guard playerSession==session,d.id==device.id else{return}
            guard ready,let now=tv.mrpManager.nowPlaying else{throw BeamError.message("Откройте Beam для подключения к Apple TV.")}
            if command=="play" {press("play")}
            if command=="forward" || command=="backward" {
                let clock=PlaybackClock(elapsed:now.elapsedTime,duration:now.duration,rate:Double(now.playbackRate),stamp:now.timestamp)
                guard let target=clock?.seekTarget(forward:command=="forward",at:Date()) else{return}
                seekApple(target)
            }
            try await Task.sleep(nanoseconds:350_000_000)
            guard d.id==device.id,playerSession==session else{return}
            tv.mrpManager.refreshNowPlaying()
            for _ in 0..<11 where command=="refresh" || expected != nil {try await Task.sleep(nanoseconds:100_000_000)}
            guard d.id==device.id,playerSession==session else{return}
            await syncPlayer(force:true)
        } else if device.projectorADB || device.usesADB {
            let token=epoch
            if command != "refresh" {
                if command=="play" {try await togglePlayback(device,background:true)}
                else {try await skip(device,command)}
                return
            }
            guard d.id==device.id,token==epoch,playerSession==session else{return}
            for _ in 0..<10 {
                if mediaClient==nil && adb==nil {break}
                try await Task.sleep(nanoseconds:120_000_000)
            }
            guard d.id==device.id,token==epoch,playerSession==session else{return}
            _=await refreshPlayback(device,token)
        }
    }
}

extension Home {
    var canScrub:Bool {
        guard playbackClock?.duration != nil,playbackClock?.elapsed != nil else{return false}
        return d.kind == .apple ? tv.mrpManager.supportedCommands.contains(.seekToPlaybackPosition):mediaControls & 1 != 0
    }
    // SmartTube accepts relative steps even when the total time is unknown.
    var canSkip:Bool {
        if d.kind == .projector {return mediaControls & 1 != 0 && playbackClock?.elapsed != nil}
        return d.kind == .apple || canScrub
    }
    private func skip(_ device:Device,_ command:String)async throws {
        // The stick jumps to an absolute position. Ask for the real one after a long sleep,
        // the video may have been paused with another remote.
        if device.usesADB,lastReply.timeIntervalSinceNow < -30,expected==nil {
            for _ in 0..<10 {
                if mediaClient==nil && adb==nil {break}
                try await Task.sleep(nanoseconds:120_000_000)
            }
            _=await refreshPlayback(device,epoch)
            guard device.id==d.id else{return}
        }
        if canSkip,let target=playbackClock?.seekTarget(forward:command=="forward",at:Date()) {
            try await seekAndroid(device,to:target)
        } else {
            try await StickADB(device).mediaKey(command)
            scheduleWidgetMedia(device,readPanel:needsDuration)
        }
    }
    var availableRates:[Float] {
        if d.kind == .apple {return tv.mrpManager.playbackRates}
        return mediaControls & 2 != 0 ? [0.5,0.75,1,1.25,1.5,1.75,2]:[]
    }
    var filmEnd:Int? {
        guard d.projectorADB,smartTubePlaying,let clock=playbackClock,clock.rate==1,
              let duration=clock.duration,duration<=604800,let elapsed=clock.position(at:Date()),duration>elapsed+3 else{return nil}
        return Int(duration.rounded(.up))
    }
    func playerInput(_ command:String,value:Double=0)async throws {
        let device=d,token=epoch
        guard value.isFinite,value>=0,value<=1e9,let title=media else{return}
        switch command {
        case "seek":
            guard canScrub,let total=playbackClock?.duration else{return}
            if device.kind == .apple {seekApple(min(total,value))}
            else {try await seekAndroid(device,to:value);return}
        case "rate":
            guard availableRates.contains(Float(value)) else{return}
            if device.kind == .apple {tv.mrpManager.setRate(Float(value))}
            else {try await StickADB(device).adjust(Int(value*100),rate:true,title:title)}
        case "captions":try await StickADB(device).mediaKey(command)
        case "forward","backward":
            if device.kind == .apple {
                if let target=playbackClock?.seekTarget(forward:command=="forward",at:Date()) {seekApple(target)}
            } else {try await skip(device,command);return}
        default:return
        }
        try await Task.sleep(nanoseconds:500_000_000)
        guard token==epoch else{return}
        if device.kind == .apple {tv.mrpManager.refreshNowPlaying()}
        else {_=await refreshPlayback(device,token)}
    }
}
