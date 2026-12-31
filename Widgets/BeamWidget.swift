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
        return Entry(date:Date(),data:chosen ?? (configuration.room == nil ? rooms.first:nil) ?? .empty)
    }
    func timeline(for configuration:SelectRoom,in context:Context)async->Timeline<Entry>{
        let row=await snapshot(for:configuration,in:context)
        return Timeline(entries:[row],policy:.after(Date().addingTimeInterval(1800)))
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
                VStack(alignment:.leading){Label(s.name,systemImage:"av.remote.fill");Text(s.media ?? s.device).font(.caption).privacySensitive()}
            } else {
                VStack(alignment:.leading,spacing:6){
                    HStack {
                        Text(s.device).font(.headline).lineLimit(1)
                        Spacer(minLength:2)
                        Button(intent:BeamAction(s,"open")){
                            Image(systemName:"arrow.up.forward.app").frame(width:28,height:28)
                        }.buttonStyle(.plain).accessibilityLabel("Открыть Beam")
                    }
                    if let date=s.updated {
                        Text(s.media ?? (s.status.isEmpty ? s.name:s.status))
                            .font(.subheadline).lineLimit(1).privacySensitive()
                        HStack{
                            if family != .systemSmall {Text(s.name).lineLimit(1);Spacer()}
                            Text(date,style:.relative).lineLimit(1)
                        }.font(.caption2).foregroundStyle(.secondary)
                    } else {Text("Через Beam").font(.caption).foregroundStyle(.secondary)}
                    if s.target != nil || Snapshot.rooms.isEmpty {
                        HStack(spacing:4){
                            if family != .systemSmall && (s.canPlay || s.target==nil) {quick("home","house.fill","Домой")}
                            quick("volumedown","minus","Тише")
                            if s.canPlay || s.target==nil {
                                quick("play",s.playing.map{$0 ? "pause.fill":"play.fill"} ?? "playpause.fill","Пауза или воспроизведение")
                            } else {quick("home","house.fill","Домой")}
                            quick("volumeup","plus","Громче")
                        }.buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.small)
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
        Button(intent:BeamRemoteAction(s,cmd)){Image(systemName:icon).frame(maxWidth:.infinity,minHeight:28)}.accessibilityLabel(label)
    }
}
struct RemoteWidget:Widget {
    var body:some WidgetConfiguration {
        AppIntentConfiguration(kind:"BeamRoom",intent:SelectRoom.self,provider:Provider()){entry in Dashboard(s:entry.data)}
            .configurationDisplayName("Пульт комнаты").description("Последнее состояние и команды с открытием Beam")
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
