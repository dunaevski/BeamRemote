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
                VStack(alignment:.leading){Label(s.name,systemImage:"av.remote.fill");Text(s.device).font(.caption)}
            } else {
                VStack(alignment:.leading,spacing:6){
                    Label(s.name,systemImage:"av.remote.fill").font(.headline).lineLimit(1)
                    Text(s.device).font(.subheadline).lineLimit(1)
                    if let date=s.updated {
                        HStack{
                            Text(s.status).lineLimit(1).privacySensitive()
                            Spacer()
                            Text(date,style:.relative)
                        }.font(.caption2).foregroundStyle(.secondary)
                        if family != .systemSmall {
                            HStack {
                                quick("volumedown","minus","Тише")
                                if s.canPlay {quick("play","playpause.fill","Пауза")}
                                quick("volumeup","plus","Громче")
                            }
                        }
                        if family == .systemLarge {
                            if !s.sources.isEmpty {
                                HStack{
                                    ForEach(s.sources){t in Button(intent:BeamAction(s,"source",t.id)){Text(t.name).font(.caption).lineLimit(2)}}
                                }
                            }
                            if s.favorites.isEmpty { Text("Закрепите приложения в Beam").font(.footnote) }
                            LazyVGrid(columns:[GridItem(.flexible()),GridItem(.flexible())]){
                                ForEach(s.favorites.prefix(4)){t in
                                    Button(intent:BeamAction(s,"launch",t.id)){Text(t.name).font(.caption).lineLimit(1).frame(maxWidth:.infinity)}
                                }
                            }
                        }
                    } else {Text("Коснитесь для запуска").font(.caption).foregroundStyle(.secondary)}
                }.frame(maxWidth:.infinity,alignment:.leading)
            }
        }.widgetURL(s.url()).containerBackground(for:.widget){Color(uiColor:.secondarySystemGroupedBackground)}
    }
    func quick(_ cmd:String,_ icon:String,_ label:String)->some View {
        Button(intent:BeamAction(s,cmd)){Image(systemName:icon).frame(maxWidth:.infinity,minHeight:28)}.accessibilityLabel(label)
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
@main struct BeamWidgets:WidgetBundle {
    var body:some Widget {
        RemoteWidget()
        if #available(iOSApplicationExtension 18.0, *) {RemoteControl()}
    }
}
