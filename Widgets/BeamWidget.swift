import ActivityKit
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
        ProjectorVolume.post(address,louder ? "volumeup":"volumedown")
        UserDefaults.standard.set(Date(),forKey:Self.tapped)
        return .result()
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

struct Entry:TimelineEntry {
    var date:Date
    let data:Snapshot
}
struct Provider:TimelineProvider {
    func placeholder(in context:Context)->Entry{Entry(date:Date(),data:.empty)}
    private func current()->Entry {
        let now=Date()
        let id=Snapshot.store.string(forKey:"lastRoom")
        let row=Snapshot.selection(Snapshot.rooms,id:id,pinned:false) ?? .empty
        return Entry(date:now,data:row.fresh(at:now))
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
            let direct = !running && !tapped && !context.isPreview && Snapshot.shared != nil && row.data.projectorPort != nil
            if direct {
                let data=await DirectMedia.update(row.data)
                // A slow ADB reply must not replace a newly selected remote.
                let latest=current()
                if latest.data.target==row.data.target && latest.data.updated==row.data.updated {
                    row=Entry(date:Date(),data:data)
                } else {row=latest}
            }
            var entries=[row]
            if !tapped,let expiry=row.data.mediaExpiry,expiry>row.date,row.data.media != nil || row.data.playing != nil {
                entries.append(Entry(date:expiry,data:row.data.fresh(at:expiry)))
            }
            completion(Timeline(entries:entries,policy:.after(row.date.addingTimeInterval(direct ? 300:900))))
        }
    }
}
struct Dashboard:View {
    @Environment(\.widgetFamily) var family
    let s:Snapshot
    private var small:Bool {family == .systemSmall}
    private var connected:Bool {s.target != nil || s.projectorHost != nil}
    private var art:String {
        if s.device.localizedCaseInsensitiveContains("apple") {return "appletv.fill"}
        if s.projectorHost != nil {return "videoprojector.fill"}
        return s.canPlay || s.target==nil ? "tv.fill":"gamecontroller.fill"
    }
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
                    Label(s.device,systemImage:"av.remote.fill").font(.headline).lineLimit(1).widgetAccentable()
                    Text(s.media ?? s.name).font(.caption).lineLimit(1).privacySensitive()
                    progress
                }.frame(maxWidth:.infinity,alignment:.leading)
            default:home
            }
        }
        .widgetURL(s.target==nil ? URL(string:"beamremote://remote"):s.url())
        .containerBackground(for:.widget){Color(uiColor:.secondarySystemGroupedBackground)}
    }
    private var home:some View {
        VStack(alignment:.leading,spacing:0) {
            header
            Spacer(minLength:6)
            if s.media != nil {
                progress
                Spacer(minLength:6)
            }
            controls
            if family == .systemLarge && s.target != nil {
                Spacer(minLength:10)
                extras
            }
        }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
    }
    private var header:some View {
        HStack(alignment:.top,spacing:10) {
            if !small {
                Image(systemName:art).font(.system(size:19,weight:.medium)).foregroundStyle(Color.accentColor)
                    .frame(width:42,height:42)
                    .background(Color.accentColor.opacity(0.14),in:RoundedRectangle(cornerRadius:10,style:.continuous))
                    .widgetAccentable().accessibilityHidden(true)
            }
            VStack(alignment:.leading,spacing:2) {
                Text(small || s.name==s.device ? s.device:s.device+" · "+s.name)
                    .font(.caption.weight(.medium)).foregroundStyle(.secondary).lineLimit(1)
                Text(headline).font(small ? .subheadline.weight(.semibold):.headline)
                    .lineLimit(small || family == .systemLarge ? 2:1)
                    .foregroundStyle(s.media==nil ? .secondary:.primary).privacySensitive()
            }.frame(maxWidth:.infinity,alignment:.leading)
            if !small && s.target != nil && s.canPlay {
                Button(intent:BeamRemoteAction(s,"refresh")) {
                    Image(systemName:"arrow.clockwise").font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary).frame(width:34,height:34).contentShape(Rectangle())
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
                    }.progressViewStyle(.linear).labelsHidden()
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
                        key("av.remote.fill",tint:true)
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
        VStack(spacing:8) {
            if !s.sources.isEmpty {
                HStack(spacing:8) {
                    ForEach(s.sources){t in tile(t,"source")}
                }
            }
            if (s.shortcuts ?? []).isEmpty {
                if s.canPlay {Text("Откройте список приложений в Beam").font(.footnote).foregroundStyle(.secondary)}
            } else {
                LazyVGrid(columns:[GridItem(.flexible(),spacing:8),GridItem(.flexible())],spacing:8) {
                    ForEach((s.shortcuts ?? []).prefix(4)){t in tile(t,"launch")}
                }
            }
        }.buttonStyle(.plain)
    }
    private func tile(_ t:Tile,_ action:String)->some View {
        Button(intent:BeamRemoteAction(s,action,t.id)) {
            Text(t.name).font(.footnote.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
                .padding(.horizontal,8).frame(maxWidth:.infinity,minHeight:40)
                .background(.quaternary.opacity(0.6),in:RoundedRectangle(cornerRadius:12,style:.continuous))
        }
    }
    private func key(_ icon:String,tint:Bool=false)->some View {
        Image(systemName:icon).font(.system(size:16,weight:.semibold))
            .foregroundStyle(tint ? Color.accentColor:Color.primary)
            .frame(maxWidth:.infinity,minHeight:38)
            .background(tint ? AnyShapeStyle(Color.accentColor.opacity(0.14)):AnyShapeStyle(.quaternary.opacity(0.6)),in:Capsule())
            .contentShape(Capsule())
    }
    @ViewBuilder func quick(_ cmd:String,_ icon:String,_ label:String)->some View {
        if cmd=="play",let playing=s.playing {
            Toggle(isOn:playing,intent:BeamRemoteAction(s,cmd,s.target==nil ? s.projectorHost ?? "none":"none")){EmptyView()}
                .toggleStyle(PlayToggle{key($0 ? "pause.fill":"play.fill")})
        } else if s.projectorHost != nil && (cmd=="volumeup" || cmd=="volumedown") {
            Button(intent:XiaomiVolumeIntent(s,cmd=="volumeup")){key(icon)}.accessibilityLabel(label)
        } else {
            Button(intent:BeamRemoteAction(s,cmd,s.target==nil ? s.projectorHost ?? "none":"none")){key(icon)}.accessibilityLabel(label)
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

    var source:some View {
        Image(systemName:apple ? "appletv.fill":"play.rectangle.fill")
            .font(.system(size:20,weight:.medium))
            .foregroundStyle(.white)
            .frame(width:40,height:38)
            .accessibilityLabel(context.attributes.deviceName)
    }
    var close:some View {
        Button(intent:PlayerAction(context.attributes,"close")) {
            Image(systemName:"xmark")
                .font(.system(size:13,weight:.bold))
                .frame(width:27,height:27)
                .background(.white.opacity(0.14),in:Circle())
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
        Image(systemName:icon)
            .font(.system(size:command=="play" ? 29:(apple ? 23:20),weight:.semibold))
            .frame(maxWidth:56,minHeight:44)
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
        VStack(spacing:6) {
            HStack(spacing:10) {
                source.background(.white.opacity(0.10),in:RoundedRectangle(cornerRadius:10))
                VStack(alignment:.leading,spacing:2) {
                    Text(context.attributes.deviceName)
                        .font(.caption).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
                    title
                }
                Spacer(minLength:0)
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
            PlayerPanel(context:context).padding(.horizontal,16).padding(.vertical,10)
                .activityBackgroundTint(Color(white:0.07))
                .activitySystemActionForegroundColor(.white)
                .widgetURL(URL(string:"beamremote://remote"))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    PlayerPanel(context:context).source
                }
                DynamicIslandExpandedRegion(.trailing) {
                    PlayerPanel(context:context).close
                }
                DynamicIslandExpandedRegion(.bottom) {
                    PlayerPanel(context:context).island
                }
            } compactLeading: {
                Image(systemName:context.attributes.apple ? "appletv.fill":"play.rectangle.fill").foregroundStyle(.white)
            } compactTrailing: {
                Image(systemName:context.isStale ? "av.remote.fill":(context.state.playing ? "waveform":"pause.fill"))
                    .foregroundStyle(.white)
            } minimal: {
                Image(systemName:context.attributes.apple ? "appletv.fill":"play.rectangle.fill").foregroundStyle(.white)
            }.widgetURL(URL(string:"beamremote://remote"))
        }
    }
}
