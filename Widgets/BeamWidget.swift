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
        try await ProjectorVolume.send(address,louder ? "volumeup":"volumedown")
        return .result()
    }
}

struct ReadProjectorMedia:AppIntent {
    static var title:LocalizedStringResource="Обновить название и время"
    static var isDiscoverable:Bool=false
    static var openAppWhenRun:Bool=false
    @Parameter(title:"Адрес") var address:String
    init(){}
    init(_ host:String){address=host}
    func perform()async throws->some IntentResult {
        if let host=Snapshot.localHost(address) {UserDefaults.standard.set(Date(),forKey:"refresh."+host)}
        return .result()
    }
}

private enum DirectMedia {
    static func update(_ row:Snapshot)async->Snapshot {
        guard let host=Snapshot.localHost(row.projectorHost),let port=row.projectorPort,port>0,row.canPlay else{return row}
        let cache=UserDefaults.standard
        let key="refresh."+host
        let refreshed=cache.object(forKey:key) as? Date
        if let stamp=row.mediaUpdated ?? row.updated,stamp.timeIntervalSinceNow > -12,stamp > (refreshed ?? .distantPast) {
            return row
        }
        let readPanel=(refreshed?.timeIntervalSinceNow ?? -60) > -30
        cache.removeObject(forKey:key)
        var result=row
        var device=Device(.projector,host:host)
        device.adbPort=port
        do {
            var item=try await StickADB(device,background:true).nowPlaying(readPanel:readPanel)
            if item==nil {
                try await Task.sleep(nanoseconds:1_000_000_000)
                item=try await StickADB(device,background:true).nowPlaying()
            }
            // Only reuse a duration after a fresh session confirms the title and device.
            if let previous=Snapshot.rooms.first(where:{$0.target==row.target && $0.projectorHost==host && $0.projectorPort==port}) {
                item?.reuseDuration(title:previous.media,clock:previous.playbackClock)
            }
            result.media=item?.title;result.playing=item?.playing
            result.playbackClock=item?.clock
            result.status=item==nil ? "Ничего не воспроизводится":"Обновите данные"
        } catch {
            result.media=nil;result.playing=nil;result.playbackClock=nil
            result.status="Нет доступа ADB"
        }
        result.updated=Date()
        result.mediaUpdated=result.updated
        return result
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
        let id=Snapshot.shared?.string(forKey:"lastRoom")
        let row=Snapshot.selection(Snapshot.rooms,id:id,pinned:false) ?? .empty
        return Entry(date:now,data:row.fresh(at:now))
    }
    func getSnapshot(in context:Context,completion:@escaping (Entry)->Void) {
        completion(current())
    }
    func getTimeline(in context:Context,completion:@escaping (Timeline<Entry>)->Void) {
        Task {
            var row=current()
            if !context.isPreview,row.data.projectorPort != nil {
                let data=await DirectMedia.update(row.data)
                // A slow ADB reply must not replace a newly selected remote.
                let latest=current()
                if latest.data.target==row.data.target && latest.data.updated==row.data.updated {
                    row=Entry(date:Date(),data:data)
                } else {row=latest}
            }
            var entries=[row]
            if let expiry=row.data.mediaExpiry,expiry>row.date,row.data.media != nil || row.data.playing != nil {
                entries.append(Entry(date:expiry,data:row.data.fresh(at:expiry)))
            }
            completion(Timeline(entries:entries,policy:.after(row.date.addingTimeInterval(row.data.projectorPort != nil ? 45:900))))
        }
    }
}
struct Dashboard:View {
    @Environment(\.widgetFamily) var family
    let s:Snapshot
    var body:some View {
        Group {
            if family == .accessoryCircular {
                Image(systemName:"av.remote.fill").font(.title2).accessibilityLabel(s.name)
            } else if family == .accessoryRectangular {
                VStack(alignment:.leading){Label(s.device,systemImage:"av.remote.fill").lineLimit(1);Text(s.media ?? s.name).font(.caption).privacySensitive()}
            } else {
                VStack(alignment:.leading,spacing:6){
                    HStack {
                        Text(s.device).font(.headline).lineLimit(1)
                        Spacer(minLength:2)
                        if family != .systemSmall {Text(s.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)}
                        if s.projectorPort != nil,let host=s.projectorHost {
                            Button(intent:ReadProjectorMedia(host)){
                                Image(systemName:"arrow.clockwise").frame(width:30,height:28)
                            }.buttonStyle(.plain).accessibilityLabel("Обновить название и время")
                        }
                    }
                    if let date=s.updated {
                        Text(s.media ?? (s.status.isEmpty ? s.name:s.status))
                            .font(.subheadline).lineLimit(2).privacySensitive()
                        if let clock=s.playbackClock {
                            HStack(spacing:4) {
                                if let playing=s.playing {Image(systemName:playing ? "play.fill":"pause.fill")}
                                if let elapsed=clock.elapsed,clock.rate==1,let expiry=s.mediaExpiry {
                                    let start=clock.stamp.addingTimeInterval(-elapsed)
                                    let end=min(expiry,clock.duration.map{start.addingTimeInterval($0)} ?? expiry)
                                    if end>start {
                                        Text(timerInterval:start...end,countsDown:false)
                                            .frame(width:elapsed>=3600 ? 62:42,alignment:.leading)
                                    }
                                    if let duration=clock.duration {Text("/ "+PlaybackClock.format(duration))}
                                } else {
                                    Text(clock.label(at:date))
                                }
                            }.font(.caption2).monospacedDigit().foregroundStyle(.secondary).lineLimit(1).privacySensitive()
                        } else if s.projectorHost==nil {
                            Text(date,style:.relative).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }
                    } else {Text(Snapshot.shared==nil ? "Кнопки управляют выбранным пультом через Beam":"Откройте Beam и выберите пульт").font(.caption).foregroundStyle(.secondary).lineLimit(2)}
                    if s.target != nil || s.projectorHost != nil || (s.updated==nil && Snapshot.rooms.isEmpty) {
                        HStack(spacing:4){
                            Link(destination:s.url()){
                                Image(systemName:"av.remote.fill").frame(maxWidth:.infinity,minHeight:32)
                                    .background(Color.accentColor.opacity(0.16),in:Capsule())
                            }.accessibilityLabel("Открыть пульт Beam")
                            quick("volumedown","minus","Тише")
                            if s.canPlay || s.target==nil {
                                quick("play",s.playing.map{$0 ? "pause.fill":"play.fill"} ?? "playpause.fill","Пауза или воспроизведение")
                            }
                            quick("volumeup","plus","Громче")
                        }.buttonStyle(.plain)
                        if family == .systemLarge && s.target != nil {
                            if !s.sources.isEmpty {
                                HStack{
                                    ForEach(s.sources){t in Button(intent:BeamRemoteAction(s,"source",t.id)){Text(t.name).font(.caption).lineLimit(2)}}
                                }
                            }
                            if (s.shortcuts ?? []).isEmpty { Text("Откройте список приложений в Beam").font(.footnote) }
                            LazyVGrid(columns:[GridItem(.flexible()),GridItem(.flexible())]){
                                ForEach((s.shortcuts ?? []).prefix(4)){t in
                                    Button(intent:BeamRemoteAction(s,"launch",t.id)){Text(t.name).font(.caption).lineLimit(1).frame(maxWidth:.infinity)}
                                }
                            }
                        }
                    } else {Text("Откройте Beam").font(.caption).foregroundStyle(.secondary)}
                }.frame(maxWidth:.infinity,alignment:.leading)
            }
        }.widgetURL(family == .accessoryCircular || family == .accessoryRectangular ? s.url():nil).containerBackground(for:.widget){Color(uiColor:.secondarySystemGroupedBackground)}
    }
    @ViewBuilder func quick(_ cmd:String,_ icon:String,_ label:String)->some View {
        let art=Image(systemName:icon).frame(maxWidth:.infinity,minHeight:32).background(.quaternary,in:Capsule())
        if s.projectorHost != nil && (cmd=="volumeup" || cmd=="volumedown") {
            Button(intent:XiaomiVolumeIntent(s,cmd=="volumeup")){art}.accessibilityLabel(label)
        } else {
            Button(intent:BeamRemoteAction(s,cmd,s.target==nil ? s.projectorHost ?? "none":"none")){art}.accessibilityLabel(label)
        }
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
                Label("Голосовая команда",systemImage:"mic.fill")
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
    private func control(_ command:String,_ icon:String,_ label:String)->some View {
        Button(intent:PlayerAction(context.attributes,command)) {
            Image(systemName:icon)
                .font(.system(size:command=="play" ? 22:19,weight:.semibold))
                .frame(width:command=="play" ? 64:44,height:44)
                .foregroundStyle(command=="play" ? Color.black:Color.white)
                .background(command=="play" ? Color.mint:Color.white.opacity(0.10),in:Capsule())
        }.buttonStyle(.plain).accessibilityLabel(label)
    }
    var close:some View {control("close","xmark","Закрыть мини-плеер")}
    @ViewBuilder var islandTime:some View {
        if !context.isStale,let clock=state.clock,let elapsed=clock.elapsed {
            HStack(spacing:3) {
                if clock.rate==1 {
                    let start=clock.stamp.addingTimeInterval(-elapsed)
                    if let duration=clock.duration {
                        Text(timerInterval:start...start.addingTimeInterval(duration),countsDown:false)
                    } else {Text(start,style:.timer)}
                } else {Text(PlaybackClock.format(elapsed))}
            }.font(.caption.monospacedDigit()).foregroundStyle(.mint)
                .frame(width:68,height:40,alignment:.leading).lineLimit(1)
        } else {
            Image(systemName:"av.remote.fill").foregroundStyle(.mint).frame(height:40)
        }
    }
    var controls:some View {
        HStack(spacing:20) {
            if context.isStale {
                control("refresh","arrow.clockwise","Обновить воспроизведение")
            } else {
                let apple=context.attributes.apple
                let seekable = !apple || state.clock?.elapsed != nil
                if seekable {control("backward",apple ? "gobackward.10":"backward.fill",apple ? "Назад на 10 секунд":"Перемотать назад")}
                control("play",state.playing ? "pause.fill":"play.fill",state.playing ? "Пауза":"Продолжить")
                if seekable {control("forward",apple ? "goforward.10":"forward.fill",apple ? "Вперёд на 10 секунд":"Перемотать вперёд")}
            }
        }
    }
    var island:some View {
        VStack(spacing:5) {
            HStack(spacing:6) {
                Text(context.isStale ? "Обновить данные":state.title)
                    .font(.subheadline.weight(.semibold)).lineLimit(1).privacySensitive()
                if !context.isStale,let total=state.clock?.duration {
                    Text("· "+PlaybackClock.format(total)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            controls
        }.foregroundStyle(.white).dynamicTypeSize(...DynamicTypeSize.large)
            .padding(.horizontal,8).padding(.bottom,5)
    }
    var body:some View {
        VStack(spacing:8) {
            HStack(spacing:10) {
                Image(systemName:context.attributes.apple ? "appletv.fill":"play.rectangle.fill")
                    .font(.title2).foregroundStyle(.mint)
                VStack(alignment:.leading,spacing:2) {
                    Text(context.attributes.deviceName).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    Text(context.isStale ? "Обновите воспроизведение":state.title)
                        .font(.subheadline.weight(.semibold)).lineLimit(1).privacySensitive()
                }
                Spacer(minLength:0)
                close
            }
            if !context.isStale,let clock=state.clock,let elapsed=clock.elapsed {
                HStack(spacing:8) {
                    if clock.rate==1 {
                        let start=clock.stamp.addingTimeInterval(-elapsed)
                        if let duration=clock.duration {
                            Text(timerInterval:start...start.addingTimeInterval(duration),countsDown:false)
                                .frame(width:64,alignment:.leading)
                            ProgressView(timerInterval:start...start.addingTimeInterval(duration),countsDown:false)
                                .labelsHidden().tint(.mint)
                            Text(PlaybackClock.format(duration))
                        } else {
                            Text(start,style:.timer)
                        }
                    } else {
                        Text(clock.label(at:clock.stamp))
                        Spacer()
                    }
                }.monospacedDigit().font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            controls
        }.foregroundStyle(.white)
    }
}

struct BeamPlayerWidget:Widget {
    var body:some WidgetConfiguration {
        ActivityConfiguration(for:BeamPlayer.self) { context in
            PlayerPanel(context:context).padding(.horizontal,16).padding(.vertical,10)
                .activityBackgroundTint(Color(red:0.06,green:0.08,blue:0.11))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    PlayerPanel(context:context).islandTime
                }
                DynamicIslandExpandedRegion(.trailing) {
                    PlayerPanel(context:context).close
                }
                DynamicIslandExpandedRegion(.bottom) {
                    PlayerPanel(context:context).island
                }
            } compactLeading: {
                Image(systemName:"av.remote.fill").foregroundStyle(.mint)
            } compactTrailing: {
                Image(systemName:context.isStale ? "arrow.clockwise":(context.state.playing ? "waveform":"pause.fill"))
                    .foregroundStyle(.mint)
            } minimal: {
                Image(systemName:"av.remote.fill").foregroundStyle(.mint)
            }
        }
    }
}
