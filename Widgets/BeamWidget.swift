import ActivityKit
import ImageIO
import SwiftUI
import WidgetKit
import AppIntents

func validIP(_ host:String)->Bool {Snapshot.localHost(host)==host}

// This intent lives in the extension. Projector volume needs neither an app
// launch nor an ADB connection, even after third-party signing.
struct XiaomiVolumeIntent:AppIntent {
    static var title:LocalizedStringResource="Громкость проектора"
    static var isDiscoverable:Bool=false
    static var openAppWhenRun:Bool=false
    static let tapped="volumeTap"
    // Volume changes nothing on the widget, so its reload must not wait for the network.
    static var recent:Bool {
        let age=(UserDefaults.standard.object(forKey:tapped) as? Date)?.timeIntervalSinceNow ?? -60
        return age > -3 && age<=0
    }
    @Parameter(title:"Адрес") var address:String
    @Parameter(title:"Громче") var louder:Bool
    @Parameter(title:"Комната") var room:String
    @Parameter(title:"Устройство") var target:String
    init(){}
    init(_ snapshot:Snapshot,_ up:Bool){
        address=snapshot.projectorHost ?? "";louder=up
        room=snapshot.id.uuidString;target=snapshot.target?.uuidString ?? ""
    }
    func perform()async throws->some IntentResult {
        if !target.isEmpty {
            guard Snapshot.rooms.contains(where:{$0.id.uuidString==room && $0.target?.uuidString==target && $0.projectorHost==address}) else{return .result()}
        }
        let now=Date()
        ProjectorVolume.post(address,louder ? "volumeup":"volumedown")
        UserDefaults.standard.set(now,forKey:Self.tapped)
        if var row=Snapshot.rooms.first(where:{$0.projectorHost==address}) {
            row.takeVolume(Self.mark)
            if let next=row.volumeStep(louder) {Self.mark=VolumeMark(host:address,volume:next,stamp:now)}
        }
        Self.confirm(address,now)
        return .result()
    }
    static var mark:VolumeMark? {
        get {UserDefaults.standard.data(forKey:"volumeMark").flatMap{try? JSONDecoder().decode(VolumeMark.self,from:$0)}}
        set {UserDefaults.standard.set(try? JSONEncoder().encode(newValue),forKey:"volumeMark")}
    }
    // After the last tap the projector tells the real level. iOS may skip a redraw that
    // arrives while the previous one is still animating, so draw once more when it is quiet.
    private static func confirm(_ address:String,_ tap:Date){
        let finished=DispatchSemaphore(value:0)
        ProcessInfo.processInfo.performExpiringActivity(withReason:"Beam volume level") { expired in
            if !expired {_=finished.wait(timeout:.now()+6)}
        }
        Task {
            defer {finished.signal()}
            func last()->Bool {UserDefaults.standard.object(forKey:tapped) as? Date==tap}
            try? await Task.sleep(nanoseconds:1_200_000_000)
            guard last(),let level=await ProjectorVolume.read(address),last() else{return}
            mark=VolumeMark(host:address,volume:String(level))
            WidgetCenter.shared.reloadTimelines(ofKind:"BeamRoom")
        }
    }
}

private enum DirectMedia {
    // Only used while the app is closed and both parts share the group.
    static func update(_ row:Snapshot)async->Snapshot {
        guard let host=Snapshot.localHost(row.projectorHost),let port=row.projectorPort,port>0,row.canPlay,
              (row.mediaUpdated ?? row.updated ?? .distantPast).timeIntervalSinceNow < -12 else{return row}
        var device=Device(.projector,host:host)
        device.adbPort=port
        do {
            var item=try await StickADB(device,background:true).nowPlaying()
            if item==nil {
                try await Task.sleep(nanoseconds:1_000_000_000)
                item=try await StickADB(device,background:true).nowPlaying()
            }
            // Only reuse a duration after a fresh session confirms the title and device.
            if let previous=Snapshot.rooms.first(where:{$0.target==row.target && $0.projectorHost==host && $0.projectorPort==port}) {
                item?.reuseDuration(title:previous.media,clock:previous.playbackClock)
            }
            var result=row
            result.media=item?.title;result.playing=item?.playing
            if result.media != row.media {result.art=nil;result.colors=nil}
            result.playbackClock=item?.clock
            if item==nil {result.status="Ничего не воспроизводится"}
            result.updated=Date()
            result.mediaUpdated=result.updated
            return result
        } catch {
            // The last reply is still useful when the projector is busy or asleep.
            return row
        }
    }
}

private extension Snapshot {
    // The level belongs to the − and + keys, which give way to the ten-second steps.
    var showsVolume:Bool {off != true && !skips && (target != nil || projectorHost != nil)}
    var volumeText:String? {showsVolume ? volumeLevel.map{"Громкость "+String($0.now)}:nil}
}
struct Entry:TimelineEntry {
    var date:Date
    let data:Snapshot
}
struct Provider:TimelineProvider {
    func placeholder(in context:Context)->Entry{Entry(date:Date(),data:.empty)}
    // Once the projector has had time to start, show its keys again and ask it.
    private static func sleeping(_ row:Entry)->Timeline<Entry> {
        guard row.data.starting(at:row.date),let end=row.data.waking?.addingTimeInterval(Snapshot.startTime) else{
            return Timeline(entries:[row],policy:.after(row.date.addingTimeInterval(900)))
        }
        var awake=Snapshot.rooms.first{$0.id==row.data.id} ?? row.data
        awake.off=nil;awake.waking=nil
        awake.status="Проверяю проектор…"
        return Timeline(entries:[row,Entry(date:end,data:awake.fresh(at:end))],policy:.after(end))
    }
    private func current(alive:Bool?=nil)->Entry {
        let now=Date()
        let id=Snapshot.store.string(forKey:"lastRoom")
        var row=Snapshot.selection(Snapshot.rooms,id:id,pinned:false) ?? .empty
        row.takeVolume(XiaomiVolumeIntent.mark)
        if let alive {row.takeAnswer(alive,at:now)}
        return Entry(date:now,data:row.fresh(at:now).shown(at:now))
    }
    // A reply means that Beam is running and has newer data than any direct request.
    private func receive()async->Bool {
        guard let key=WidgetRelay.key(Bundle.main.bundleURL),let state=await WidgetRelay.fetch(key) else{return false}
        let cache=UserDefaults.standard
        let last=cache.object(forKey:"relayStamp") as? Date ?? .distantPast
        guard state.stamp>=last || last.timeIntervalSinceNow>0 else{return true}
        cache.set(try? JSONEncoder().encode(state.rooms),forKey:"snapshots")
        cache.set(state.room,forKey:"lastRoom")
        cache.set(state.stamp,forKey:"relayStamp")
        return true
    }
    func getSnapshot(in context:Context,completion:@escaping (Entry)->Void) {
        Task {
            _=await receive()
            completion(current())
        }
    }
    func getTimeline(in context:Context,completion:@escaping (Timeline<Entry>)->Void) {
        Task {
            let tapped=XiaomiVolumeIntent.recent
            let running=tapped ? false:await receive()
            var row=current()
            // The running app knows it already. Otherwise a projector that is off gets its power key.
            if !running && !tapped && !context.isPreview,let host=row.data.wakeHost {
                let alive=await ProjectorVolume.answers(host)
                row=current(alive:alive)
                if !alive {
                    completion(Self.sleeping(row))
                    return
                }
            } else if row.data.off==true {
                completion(Self.sleeping(row))
                return
            }
            let direct = !running && !tapped && !context.isPreview && Snapshot.shared != nil && row.data.projectorPort != nil
            if direct {
                let data=await DirectMedia.update(row.data)
                // A slow ADB reply must not replace a newly selected remote.
                let latest=current()
                if latest.data.target==row.data.target && latest.data.updated==row.data.updated {
                    row=Entry(date:Date(),data:data)
                } else {row=latest}
            }
            if !tapped && !context.isPreview,row.data.showsVolume,let host=row.data.projectorHost,
               let level=await ProjectorVolume.read(host) {
                // A tap during the request knows better.
                if !XiaomiVolumeIntent.recent {XiaomiVolumeIntent.mark=VolumeMark(host:host,volume:String(level))}
                var data=row.data
                data.takeVolume(XiaomiVolumeIntent.mark)
                row=Entry(date:row.date,data:data)
            }
            var entries=[row]
            if !tapped,let expiry=row.data.mediaExpiry,expiry>row.date,row.data.media != nil || row.data.playing != nil {
                entries.append(Entry(date:expiry,data:row.data.fresh(at:expiry)))
            }
            completion(Timeline(entries:entries,policy:.after(row.date.addingTimeInterval(direct ? 300:900))))
        }
    }
}
private extension Color {
    init(_ rgb:Int,dim:Double=1) {
        self.init(red:Double(rgb>>16 & 255)/255*dim,green:Double(rgb>>8 & 255)/255*dim,blue:Double(rgb & 255)/255*dim)
    }
}
/// The cover or the app that plays. Without a picture the device gets its colored tile.
private struct ArtTile:View {
    var data:Data?=nil
    var symbol:String
    var color:Color
    let side:CGFloat
    @Environment(\.widgetRenderingMode) private var mode
    @Environment(\.displayScale) private var scale
    // iOS does not draw a Live Activity at all when one of its images is larger than its place.
    private func fitted(_ data:Data)->UIImage? {
        let scale=max(1,scale),pixels=Int((side*scale).rounded(.down))
        guard let source=CGImageSourceCreateWithData(data as CFData,nil),
              let cg=CGImageSourceCreateThumbnailAtIndex(source,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,
                  kCGImageSourceThumbnailMaxPixelSize:pixels] as CFDictionary),
              let canvas=CGContext(data:nil,width:cg.width,height:cg.height,bitsPerComponent:8,bytesPerRow:0,
                  space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else{return nil}
        canvas.draw(cg,in:CGRect(x:0,y:0,width:cg.width,height:cg.height))
        // A picture that could not be decoded draws nothing. The colored tile is better than a hole.
        guard let bytes=canvas.data?.assumingMemoryBound(to:UInt8.self),
              stride(from:3,to:canvas.bytesPerRow*cg.height,by:4).contains(where:{bytes[$0]>0}) else{return nil}
        return canvas.makeImage().map{UIImage(cgImage:$0,scale:scale,orientation:.up)}
    }
    private func picture(_ image:UIImage)->some View {
        let base=Image(uiImage:image).resizable()
        return Group {
            // Clear and tinted Home Screens would turn a picture into a white square.
            if mode != .fullColor,#available(iOSApplicationExtension 18.0,*) {base.widgetAccentedRenderingMode(.fullColor)} else {base}
        }.scaledToFill()
    }
    var body:some View {
        let shape=RoundedRectangle(cornerRadius:side*0.22,style:.continuous)
        Group {
            if let image=data.flatMap(fitted) {picture(image)}
            else {
                Image(systemName:symbol).font(.system(size:side*0.44,weight:.semibold)).foregroundStyle(.white)
                    .frame(width:side,height:side)
                    .background(mode == .fullColor ? AnyShapeStyle(color.gradient):AnyShapeStyle(.white.opacity(0.18)),in:shape)
            }
        }.frame(width:side,height:side).clipShape(shape)
            .overlay{shape.strokeBorder(.white.opacity(0.14),lineWidth:0.5)}
            .accessibilityHidden(true)
    }
}
struct Dashboard:View {
    @Environment(\.widgetFamily) var family
    let s:Snapshot
    private var small:Bool {family == .systemSmall}
    private var large:Bool {family == .systemLarge}
    private var connected:Bool {s.target != nil || s.projectorHost != nil}
    private var headline:String {
        if let media=s.media {return media}
        if s.updated==nil {return "Откройте Beam и выберите пульт"}
        return s.status.isEmpty ? s.name:s.status
    }
    var body:some View {
        Group {
            switch family {
            case .accessoryCircular:
                ZStack {
                    AccessoryWidgetBackground()
                    Image(systemName:"av.remote.fill").font(.title2)
                }.accessibilityElement(children:.ignore).accessibilityLabel("Пульт "+s.device)
            case .accessoryRectangular:
                VStack(alignment:.leading,spacing:1) {
                    Label(s.device,systemImage:s.kind?.symbol ?? "av.remote.fill").font(.headline).lineLimit(1).widgetAccentable()
                    Text(s.media ?? (s.off==true ? s.status:s.name)).font(.caption).lineLimit(1).privacySensitive()
                    progress
                }.frame(maxWidth:.infinity,alignment:.leading)
            default:home
            }
        }
        .widgetURL(s.target==nil ? URL(string:"beamremote://remote"):s.url())
        .containerBackground(for:.widget){backdrop}
    }
    // The colors of the cover, as on the remote itself.
    private var backdrop:some View {
        ZStack {
            Color(uiColor:.secondarySystemGroupedBackground)
            if s.media != nil,let colors=s.colors,let first=colors.first,let last=colors.last {
                LinearGradient(colors:[Color(first).opacity(0.42),Color(last).opacity(0.28)],startPoint:.topLeading,endPoint:.bottomTrailing)
            }
        }
    }
    private func art(_ side:CGFloat)->some View {
        ArtTile(data:s.media==nil ? nil:s.art,symbol:s.kind?.symbol ?? "av.remote.fill",color:s.kind?.color ?? .accentColor,side:side)
            .privacySensitive(s.media != nil && s.art != nil)
    }
    private var home:some View {
        VStack(alignment:.leading,spacing:0) {
            if small {compactHeader} else {header}
            Spacer(minLength:6)
            if s.off==true {wake} else {remote}
        }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
    }
    // The only key that makes sense while the projector is off.
    private var wake:some View {
        let starting=s.waking != nil
        return Toggle(isOn:starting,intent:BeamRemoteAction(s,"wake")){EmptyView()}
            .toggleStyle(WakeToggle(small:small,large:large)).disabled(starting)
    }
    private var remote:some View {
        VStack(alignment:.leading,spacing:0) {
            if s.media != nil {
                progress
                Spacer(minLength:6)
            } else if !small,s.volumeText != nil {
                level
                Spacer(minLength:6)
            }
            controls
            if large && s.target != nil {
                Spacer(minLength:12)
                extras
            }
        }
    }
    private var level:some View {
        HStack(spacing:8) {
            Label(s.volumeText ?? "",systemImage:"speaker.wave.2.fill").contentTransition(.numericText())
            if let level=s.volumeLevel,let top=level.top {
                ProgressView(value:Double(min(level.now,top)),total:Double(top))
                    .progressViewStyle(.linear).labelsHidden().tint(.primary.opacity(0.8))
            }
        }.font(.caption.weight(.medium).monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
            .accessibilityElement(children:.ignore).accessibilityLabel(s.volumeText ?? "")
    }
    private var compactHeader:some View {
        VStack(alignment:.leading,spacing:6) {
            HStack(spacing:8) {
                art(34)
                VStack(alignment:.leading,spacing:1) {
                    Text(s.device).font(.caption.weight(.medium)).lineLimit(s.volumeText==nil ? 2:1)
                    if let text=s.volumeText {Text(text).font(.caption2.monospacedDigit()).lineLimit(1).contentTransition(.numericText())}
                }.foregroundStyle(.secondary).minimumScaleFactor(0.8)
            }
            Text(headline).font(.subheadline.weight(.semibold)).lineLimit(s.media==nil ? 2:1)
                .foregroundStyle(s.media==nil ? .secondary:.primary).privacySensitive()
        }
    }
    private var header:some View {
        HStack(spacing:12) {
            art(large ? 64:48)
            VStack(alignment:.leading,spacing:2) {
                Text([s.device,s.name==s.device ? nil:s.name,s.media==nil ? nil:s.volumeText?.lowercased()].compactMap{$0}.joined(separator:" · "))
                    .font(.caption.weight(.medium)).foregroundStyle(.secondary).lineLimit(1)
                Text(headline).font(.headline).lineLimit(large ? 2:1).minimumScaleFactor(s.media==nil ? 0.75:1)
                    .foregroundStyle(s.media==nil ? .secondary:.primary).privacySensitive()
            }.frame(maxWidth:.infinity,alignment:.leading)
            if s.target != nil && s.canPlay && s.off != true {
                Button(intent:BeamRemoteAction(s,"refresh")) {
                    Image(systemName:"arrow.clockwise").font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary).frame(width:34,height:34)
                        .background(.primary.opacity(0.07),in:Circle()).contentShape(Circle())
                }.buttonStyle(.plain).accessibilityLabel("Обновить название и время")
            }
        }
    }
    // WidgetKit advances the time and the bar from the same interval.
    @ViewBuilder private var progress:some View {
        if let clock=s.playbackClock,let elapsed=clock.elapsed,let date=s.mediaUpdated ?? s.updated {
            let running=s.playing==true && clock.rate==1
            let start=clock.stamp.addingTimeInterval(-min(elapsed,clock.duration ?? elapsed))
            let width:CGFloat=max(elapsed,clock.duration ?? 0)>=3600 ? 48:34
            HStack(spacing:8) {
                if let total=clock.duration {
                    let interval=start...start.addingTimeInterval(total)
                    let position=clock.position(at:date) ?? 0
                    if !small && family != .accessoryRectangular {
                        Group {
                            if running {Text(timerInterval:interval,countsDown:false)}
                            else {Text(PlaybackClock.format(position))}
                        }.frame(width:width,alignment:.leading)
                    }
                    Group {
                        if running {ProgressView(timerInterval:interval,countsDown:false)}
                        else {ProgressView(value:min(position,total),total:total)}
                    }.progressViewStyle(.linear).labelsHidden().tint(.primary.opacity(0.8))
                    if !small && family != .accessoryRectangular {
                        Text(PlaybackClock.format(total)).frame(width:width,alignment:.trailing)
                    }
                } else if running,let expiry=s.mediaExpiry,expiry>start {
                    Text(timerInterval:start...expiry,countsDown:false)
                } else {
                    Text(clock.label(at:date))
                }
            }
            .font(.caption2.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
            .privacySensitive().accessibilityElement(children:.combine)
        }
    }
    @ViewBuilder private var controls:some View {
        if connected || (s.updated==nil && Snapshot.rooms.isEmpty) {
            HStack(spacing:small ? 6:8) {
                if !small {
                    Link(destination:s.target==nil ? URL(string:"beamremote://remote")!:s.url()) {
                        key("av.remote.fill")
                    }.accessibilityLabel("Открыть пульт Beam")
                }
                if s.skips {quick("backward","gobackward.10","Назад на 10 секунд")}
                else {quick("volumedown","minus","Тише")}
                if s.canPlay || s.target==nil {
                    quick("play",s.playing.map{$0 ? "pause.fill":"play.fill"} ?? "playpause.fill",
                          s.playing==true ? "Пауза":"Воспроизведение")
                }
                if s.skips {quick("forward","goforward.10","Вперёд на 10 секунд")}
                else {quick("volumeup","plus","Громче")}
            }.buttonStyle(.plain)
        }
    }
    @ViewBuilder private var extras:some View {
        let apps=(s.shortcuts ?? []).prefix(4)
        VStack(spacing:14) {
            if apps.isEmpty {
                if s.canPlay {Text("Откройте список приложений в Beam").font(.footnote).foregroundStyle(.secondary)}
            } else {
                HStack(alignment:.top,spacing:8) {
                    ForEach(apps) {t in
                        Button(intent:BeamRemoteAction(s,"launch",t.id)) {
                            VStack(spacing:5) {
                                ArtTile(data:s.icons?[t.id],symbol:"play.square.stack.fill",color:placeholder(t.id),side:52)
                                Text(t.name).font(.caption2).lineLimit(1).foregroundStyle(.secondary)
                            }.frame(maxWidth:.infinity).contentShape(Rectangle())
                        }.accessibilityLabel(t.name)
                    }
                    // A short row keeps the same spacing as a full one.
                    ForEach(0..<(4-apps.count),id:\.self) {_ in Color.clear.frame(maxWidth:.infinity,maxHeight:1)}
                }
            }
            if !s.sources.isEmpty {
                HStack(spacing:8) {
                    ForEach(s.sources){source($0)}
                }
            }
        }.buttonStyle(.plain)
    }
    // The same placeholder color as in the app.
    private func placeholder(_ id:String)->Color {
        let colors:[Color]=[.blue,.orange,.teal,.indigo,.green,.pink,.purple,.red]
        return colors[id.utf8.reduce(0){($0 &* 31 &+ Int($1)) % colors.count}]
    }
    private func source(_ t:Tile)->some View {
        let kind=t.icon.flatMap(Kind.init(rawValue:))
        let current=s.kind == .console ? kind == .console:t.id==s.target?.uuidString
        // Four places are too narrow for a name next to the picture.
        let tall=s.sources.count>3
        let shape=RoundedRectangle(cornerRadius:tall ? 16:20,style:.continuous)
        let layout=tall ? AnyLayout(VStackLayout(spacing:3)):AnyLayout(HStackLayout(spacing:6))
        return Button(intent:BeamRemoteAction(s,"source",t.id)) {
            layout {
                if let kind {ArtTile(symbol:kind.symbol,color:kind.color,side:24)}
                Text(tall ? kind?.shortName ?? t.name:t.name).font(.caption2.weight(.semibold))
                    .lineLimit(tall ? 1:2).minimumScaleFactor(0.8).multilineTextAlignment(.leading)
            }
            .padding(.horizontal,tall ? 4:8).frame(maxWidth:.infinity,minHeight:tall ? 50:40)
            .background(.primary.opacity(current ? 0.18:0.07),in:shape).contentShape(shape)
        }.accessibilityLabel(kind == .projector ? "Вернуться на проектор":t.name)
            .accessibilityAddTraits(current ? .isSelected:[])
    }
    private func key(_ icon:String,tint:Bool=false)->some View {
        Image(systemName:icon).font(.system(size:16,weight:.semibold))
            .contentTransition(.symbolEffect(.replace))
            .frame(maxWidth:.infinity,minHeight:38)
            .background(.primary.opacity(tint ? 0.16:0.07),in:Capsule())
            .overlay{Capsule().strokeBorder(.white.opacity(0.12),lineWidth:0.5)}
            .contentShape(Capsule())
    }
    @ViewBuilder func quick(_ cmd:String,_ icon:String,_ label:String)->some View {
        if cmd=="play",let playing=s.playing {
            Toggle(isOn:playing,intent:BeamRemoteAction(s,cmd,s.target==nil ? s.projectorHost ?? "none":"none")){EmptyView()}
                .toggleStyle(PlayToggle{key($0 ? "pause.fill":"play.fill",tint:true)})
        } else if s.projectorHost != nil && (cmd=="volumeup" || cmd=="volumedown") {
            Button(intent:XiaomiVolumeIntent(s,cmd=="volumeup")){key(icon)}.accessibilityLabel(label)
        } else {
            Button(intent:BeamRemoteAction(s,cmd,s.target==nil ? s.projectorHost ?? "none":"none")){key(icon,tint:cmd=="play")}.accessibilityLabel(label)
        }
    }
}
// The system flips a toggle under the finger, before the intent has finished.
private struct PlayToggle<Icon:View>:ToggleStyle {
    @ViewBuilder let icon:(Bool)->Icon
    func makeBody(configuration:Configuration)->some View {
        icon(configuration.isOn).accessibilityLabel(configuration.isOn ? "Пауза":"Продолжить")
    }
}
private struct WakeToggle:ToggleStyle {
    let small:Bool
    let large:Bool
    func makeBody(configuration:Configuration)->some View {
        let starting=configuration.isOn
        // iOS flips a toggle with the views it already has, so both texts are present.
        let title=ZStack {
            Text(small ? "Включить":"Включить проектор").opacity(starting ? 0:1)
            Text("Включается…").opacity(starting ? 1:0)
        }
        Group {
            if large {
                VStack(spacing:14) {
                    Image(systemName:"power").font(.system(size:42,weight:.medium)).frame(width:108,height:108)
                        .background(.primary.opacity(0.07),in:Circle())
                    title.font(.headline)
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
                Label{title}icon:{Image(systemName:"power")}.font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                    .frame(maxWidth:.infinity,minHeight:small ? 42:46)
                    .background(.primary.opacity(0.1),in:Capsule())
            }
        }.contentShape(Rectangle()).opacity(starting ? 0.55:1)
            .accessibilityLabel(starting ? "Проектор включается":"Включить проектор")
    }
}
struct RemoteWidget:Widget {
    var body:some WidgetConfiguration {
        StaticConfiguration(kind:"BeamRoom",provider:Provider()){entry in Dashboard(s:entry.data)}
            .configurationDisplayName("Пульт комнаты").description("Выбранный пульт, воспроизведение и громкость")
            .supportedFamilies([.systemSmall,.systemMedium,.systemLarge,.accessoryCircular,.accessoryRectangular])
    }
}
@available(iOSApplicationExtension 18.0, *)
struct RemoteControl:ControlWidget {
    var body:some ControlWidgetConfiguration {
        StaticControlConfiguration(kind:"BeamQuick"){
            ControlWidgetButton(action:BeamAction(.empty,"open")){
                Label("Открыть Beam",systemImage:"av.remote.fill")
            }
        }.displayName("Пульт Beam")
    }
}
@available(iOSApplicationExtension 18.0, *)
struct PlaybackControl:ControlWidget {
    var body:some ControlWidgetConfiguration {
        StaticControlConfiguration(kind:"BeamPlayback"){
            ControlWidgetButton(action:BeamRemoteAction(.empty,"play")){
                Label("Пауза или воспроизведение",systemImage:"playpause.fill")
            }
        }.displayName("Воспроизведение Beam")
    }
}
@available(iOSApplicationExtension 18.0, *)
struct VoiceControl:ControlWidget {
    var body:some ControlWidgetConfiguration {
        StaticControlConfiguration(kind:"BeamVoice"){
            ControlWidgetButton(action:BeamAction(.empty,"voice")){
                Label("Голосовой поиск",systemImage:"mic.fill")
            }
        }.displayName("Микрофон Beam")
    }
}
@available(iOSApplicationExtension 18.0, *)
struct KeyboardControl:ControlWidget {
    var body:some ControlWidgetConfiguration {
        StaticControlConfiguration(kind:"BeamKeyboard"){
            ControlWidgetButton(action:BeamAction(.empty,"keyboard")){
                Label("Клавиатура",systemImage:"keyboard")
            }
        }.displayName("Клавиатура Beam")
    }
}
@main struct BeamWidgets:WidgetBundle {
    var body:some Widget {
        RemoteWidget()
        BeamPlayerWidget()
        if #available(iOSApplicationExtension 18.0, *) {RemoteControl();PlaybackControl();VoiceControl();KeyboardControl()}
    }
}

private struct PlayerPanel:View {
    let context:ActivityViewContext<BeamPlayer>
    private var state:BeamPlayer.ContentState {context.state}
    private var apple:Bool {context.attributes.apple}
    private var tens:Bool {apple || state.skip==true}

    private var kind:Kind {context.attributes.kind ?? (apple ? .apple:.stick)}
    func art(_ side:CGFloat)->some View {
        ArtTile(data:state.art,symbol:kind.symbol,color:kind.color,side:side).privacySensitive(state.art != nil)
    }
    /// A bright color of the cover for small marks on black.
    var accent:Color {state.colors?.first.map{Color($0)} ?? .white}
    var background:Color {
        state.colors?.first.map{Color($0,dim:0.3).opacity(0.82)} ?? .black.opacity(0.6)
    }
    var close:some View {
        Button(intent:PlayerAction(context.attributes,"close")) {
            Image(systemName:"xmark")
                .font(.system(size:12,weight:.bold))
                .frame(width:28,height:28)
                .background(.white.opacity(0.16),in:Circle())
                .frame(width:44,height:38)
                .contentShape(Rectangle())
        }.buttonStyle(.plain).foregroundStyle(.white).accessibilityLabel("Закрыть мини-плеер")
    }
    private var title:some View {
        Text(state.title)
            .font(.subheadline.weight(.semibold))
            .lineLimit(1).truncationMode(.tail).privacySensitive()
    }
    private func symbol(_ command:String,_ icon:String)->some View {
        let play=command=="play"
        return Image(systemName:icon)
            .font(.system(size:play ? 23:(tens ? 22:19),weight:.semibold))
            .contentTransition(.symbolEffect(.replace))
            .frame(width:play ? 42:nil,height:play ? 42:nil)
            .background(.white.opacity(play ? 0.18:0),in:Circle())
            .frame(maxWidth:.infinity,minHeight:44)
            .foregroundStyle(command.hasPrefix("volume") ? Color.white.opacity(0.7):Color.white)
            .contentShape(Rectangle())
    }
    private func transport(_ command:String,_ icon:String,_ label:String)->some View {
        Button(intent:PlayerAction(context.attributes,command)) {symbol(command,icon)}
            .buttonStyle(.plain).accessibilityLabel(label)
    }
    @ViewBuilder private var controls:some View {
        let seekable = !apple || state.clock?.elapsed != nil
        HStack(spacing:0) {
            transport("volumedown","minus","Тише")
            if seekable {
                transport("backward",tens ? "gobackward.10":"backward.fill",
                          tens ? "Назад на 10 секунд":"Перемотать назад")
            }
            Toggle(isOn:state.playing,intent:PlayerAction(context.attributes,"play")){EmptyView()}
                .toggleStyle(PlayToggle{symbol("play",$0 ? "pause.fill":"play.fill")})
            if seekable {
                transport("forward",tens ? "goforward.10":"forward.fill",
                          tens ? "Вперёд на 10 секунд":"Перемотать вперёд")
            }
            transport("volumeup","plus","Громче")
        }
    }

    // WidgetKit animates both timer views from the same interval without per-second app updates.
    @ViewBuilder private var timeline:some View {
        if !context.isStale,let clock=state.clock,let elapsed=clock.elapsed {
            HStack(spacing:9) {
                if let total=clock.duration {
                    let width:CGFloat=total>=3600 ? 56:40
                    if state.playing && clock.rate==1 {
                        let start=clock.stamp.addingTimeInterval(-min(elapsed,total))
                        let interval=start...start.addingTimeInterval(total)
                        Text(timerInterval:interval,countsDown:false)
                            .frame(width:width,alignment:.leading)
                        ProgressView(timerInterval:interval,countsDown:false)
                            .progressViewStyle(.linear).labelsHidden()
                    } else {
                        Text(PlaybackClock.format(min(elapsed,total)))
                            .frame(width:width,alignment:.leading)
                        ProgressView(value:min(elapsed,total),total:total)
                            .progressViewStyle(.linear).labelsHidden()
                    }
                    Text(PlaybackClock.format(total))
                        .frame(width:width,alignment:.trailing)
                        .foregroundStyle(.white.opacity(0.68))
                } else {
                    Text("Прошло").foregroundStyle(.white.opacity(0.68))
                    if state.playing && clock.rate==1 {
                        Text(clock.stamp.addingTimeInterval(-elapsed),style:.timer)
                            .frame(width:60,alignment:.leading)
                    } else {Text(PlaybackClock.format(elapsed))}
                }
            }
            .font(.caption.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.8)
            .tint(.white).accessibilityElement(children:.combine)
        }
    }

    private var heading:some View {
        VStack(alignment:.leading,spacing:2) {
            Text(context.attributes.deviceName)
                .font(.caption).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
            title
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
    var island:some View {
        VStack(spacing:4) {
            title
            timeline
            controls
        }
        .foregroundStyle(.white).dynamicTypeSize(...DynamicTypeSize.large)
        .padding(.horizontal,12).padding(.bottom,3)
    }
    var body:some View {
        VStack(spacing:8) {
            HStack(spacing:12) {
                art(48)
                heading
                close
            }
            timeline
            controls
        }.foregroundStyle(.white).dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
}

struct BeamPlayerWidget:Widget {
    var body:some WidgetConfiguration {
        ActivityConfiguration(for:BeamPlayer.self) { context in
            let panel=PlayerPanel(context:context)
            panel.padding(.horizontal,16).padding(.vertical,12)
                .activityBackgroundTint(panel.background)
                .activitySystemActionForegroundColor(.white)
                .widgetURL(URL(string:"beamremote://remote"))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    PlayerPanel(context:context).art(36).padding(.leading,6).padding(.top,4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    PlayerPanel(context:context).close
                }
                DynamicIslandExpandedRegion(.bottom) {
                    PlayerPanel(context:context).island
                }
            } compactLeading: {
                PlayerPanel(context:context).art(24)
            } compactTrailing: {
                Image(systemName:context.isStale ? "av.remote.fill":(context.state.playing ? "waveform":"pause.fill"))
                    .foregroundStyle(PlayerPanel(context:context).accent)
            } minimal: {
                PlayerPanel(context:context).art(22)
            }.widgetURL(URL(string:"beamremote://remote"))
        }
    }
}
