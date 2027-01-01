import SwiftUI
import WidgetKit
import AppIntents

struct Entry:TimelineEntry {
    var date:Date
    let data:Snapshot
}
struct Provider:AppIntentTimelineProvider {
    func placeholder(in context:Context)->Entry{Entry(date:Date(),data:.empty)}
    func snapshot(for configuration:SelectRoom,in context:Context)async->Entry {
        let rooms=Snapshot.rooms
        let id=configuration.room?.id ?? Snapshot.shared?.string(forKey:"lastRoom")
        let chosen=rooms.first{$0.id.uuidString==id}
        let now=Date()
        let data=chosen ?? (configuration.room == nil ? rooms.first:nil) ?? .empty
        return Entry(date:now,data:data.fresh(at:now))
    }
    func timeline(for configuration:SelectRoom,in context:Context)async->Timeline<Entry>{
        let row=await snapshot(for:configuration,in:context)
        var entries=[row]
        if let expiry=row.data.mediaExpiry,expiry>row.date,row.data.media != nil || row.data.playing != nil {
            entries.append(Entry(date:expiry,data:row.data.fresh(at:expiry)))
        }
        return Timeline(entries:entries,policy:.after(row.date.addingTimeInterval(900)))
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
                    }
                    if let date=s.updated {
                        Text(s.media ?? (s.status.isEmpty ? s.name:s.status))
                            .font(.subheadline).lineLimit(2).privacySensitive()
                        Text(date,style:.relative).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    } else {Text("Через Beam").font(.caption).foregroundStyle(.secondary)}
                    if s.target != nil || Snapshot.rooms.isEmpty {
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
    func quick(_ cmd:String,_ icon:String,_ label:String)->some View {
        Button(intent:BeamRemoteAction(s,cmd)){Image(systemName:icon).frame(maxWidth:.infinity,minHeight:32).background(.quaternary,in:Capsule())}.accessibilityLabel(label)
    }
}
struct RemoteWidget:Widget {
    var body:some WidgetConfiguration {
        AppIntentConfiguration(kind:"BeamRoom",intent:SelectRoom.self,provider:Provider()){entry in Dashboard(s:entry.data)}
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
