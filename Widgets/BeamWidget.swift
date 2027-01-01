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
    static func update(_ row:Snapshot,port:Int)async->Snapshot {
        guard let host=row.projectorHost,let number=UInt16(exactly:port),number>0 else{
            var invalid=row;invalid.status="Проверьте порт ADB";return invalid
        }
        let cache=UserDefaults.standard,key="media."+host
        let refreshKey="refresh."+host
        let readPanel=((cache.object(forKey:refreshKey) as? Date)?.timeIntervalSinceNow ?? -60) > -30
        cache.removeObject(forKey:refreshKey)
        let saved=cache.data(forKey:key).flatMap{try? JSONDecoder().decode(Snapshot.self,from:$0)}
        let previous=saved?.projectorHost==host && cache.integer(forKey:"port."+host)==port ? saved:nil
        if !readPanel,let previous,previous.media != nil,let stamp=previous.updated,stamp.timeIntervalSinceNow > -60 {
            return previous
        }
        var result=row
        var device=Device(.projector,host:host)
        device.adbPort=number
        do {
            var item=try await StickADB(device,background:true).nowPlaying(readPanel:readPanel)
            if item==nil {
                try await Task.sleep(nanoseconds:1_000_000_000)
                item=try await StickADB(device,background:true).nowPlaying()
            }
            item?.reuseDuration(title:previous?.media,clock:previous?.playbackClock)
            result.media=item?.title;result.playing=item?.playing
            result.playbackClock=item?.clock
            result.status=item==nil ? "Ничего не воспроизводится":"Обновите данные"
        } catch {result.status="Проверьте доступ ADB на проекторе"}
        result.updated=Date()
        guard result.media != nil else{cache.removeObject(forKey:key);return result}
        cache.set(port,forKey:"port."+host)
        cache.set(try? JSONEncoder().encode(result),forKey:key)
        return result
    }
}

struct Entry:TimelineEntry {
    var date:Date
    let data:Snapshot
    var manualMedia=false
}
struct Provider:AppIntentTimelineProvider {
    func placeholder(in context:Context)->Entry{Entry(date:Date(),data:.empty)}
    func snapshot(for configuration:SelectRoom,in context:Context)async->Entry {
        let rooms=Snapshot.rooms
        let id=configuration.room?.id ?? Snapshot.shared?.string(forKey:"lastRoom")
        if let selected=Snapshot.selection(rooms,id:id,pinned:configuration.room != nil) {
            let now=Date()
            return Entry(date:now,data:selected.fresh(at:now))
        }
        if let ip=configuration.projectorIP?.trimmingCharacters(in:.whitespacesAndNewlines),!ip.isEmpty {
            var manual=Snapshot.manualProjector(ip)
            manual.status=manual.projectorHost==nil ? "Проверьте IP в настройках виджета":"Прямое управление"
            manual.updated=Date()
            return Entry(date:Date(),data:manual)
        }
        return Entry(date:Date(),data:.empty)
    }
    func timeline(for configuration:SelectRoom,in context:Context)async->Timeline<Entry>{
        var row=await snapshot(for:configuration,in:context)
        if !context.isPreview,row.data.target==nil,row.data.projectorHost != nil,let port=configuration.mediaPort,port != 0 {
            let data=await DirectMedia.update(row.data,port:port)
            row=Entry(date:Date(),data:data,manualMedia:true)
        }
        var entries=[row]
        if let expiry=row.data.mediaExpiry,expiry>row.date,row.data.media != nil || row.data.playing != nil {
            entries.append(Entry(date:expiry,data:row.data.fresh(at:expiry),manualMedia:row.manualMedia))
        }
        return Timeline(entries:entries,policy:.after(row.date.addingTimeInterval(row.manualMedia ? 300:900)))
    }
}
struct Dashboard:View {
    @Environment(\.widgetFamily) var family
    let s:Snapshot
    let manualMedia:Bool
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
                        if manualMedia,let host=s.projectorHost {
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
                                if let elapsed=clock.elapsed,clock.rate==1 {
                                    let start=clock.stamp.addingTimeInterval(-elapsed)
                                    if let duration=clock.duration {
                                        Text(timerInterval:start...start.addingTimeInterval(duration),countsDown:false)
                                            .multilineTextAlignment(.trailing)
                                        Text("/ "+PlaybackClock.format(duration))
                                    } else {
                                        Text(start,style:.timer)
                                        Text("/ —")
                                    }
                                } else {
                                    Text(clock.label(at:date)+(clock.duration==nil ? " / —":""))
                                }
                            }.font(.caption2).monospacedDigit().foregroundStyle(.secondary).lineLimit(1).privacySensitive()
                        } else if s.media != nil {
                            Text("Время недоступно").font(.caption2).foregroundStyle(.secondary)
                        } else {
                            Text(date,style:.relative).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }
                    } else {Text("Укажите IP Xiaomi в настройках виджета").font(.caption).foregroundStyle(.secondary).lineLimit(2)}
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
                    } else {Text("Выберите комнату").font(.caption).foregroundStyle(.secondary)}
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
        AppIntentConfiguration(kind:"BeamRoom",intent:SelectRoom.self,provider:Provider()){entry in Dashboard(s:entry.data,manualMedia:entry.manualMedia)}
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
        if #available(iOSApplicationExtension 18.0, *) {RemoteControl();PlaybackControl();VoiceControl();KeyboardControl()}
    }
}
