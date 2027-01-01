import SwiftUI

/// Rooms and devices on iPad. It replaces the dock of the iPhone layout.
struct Sidebar:View {
    @ObservedObject var home:Home
    @ObservedObject private var panels=Panels.shared
    private var active:UUID {home.consoleID ?? home.d.id}
    private func devices(_ room:Room)->[Device] {
        room.devices.filter{$0.kind != .console || $0.input>0}
            .sorted{($0.kind == .projector ? 0:$0.input>0 ? $0.input:9)<($1.kind == .projector ? 0:$1.input>0 ? $1.input:9)}
    }
    private func open(_ id:UUID){
        guard id != active,let device=home.house.rooms.flatMap(\.devices).first(where:{$0.id==id}) else{return}
        home.activate(device)
    }
    var body:some View {
        List(selection:Binding<UUID?>(get:{active},set:{if let id=$0 {open(id)}})) {
            ForEach(home.house.rooms){room in
                Section(room.name) {
                    ForEach(devices(room)){device in
                        Label {
                            HStack {
                                VStack(alignment:.leading,spacing:1) {
                                    Text(device.name).lineLimit(1)
                                    if device.input>0 {Text("HDMI "+String(device.input)).font(.caption).foregroundStyle(.secondary)}
                                }
                                Spacer(minLength:4)
                                if device.id==home.d.id && home.consoleID==nil && home.ready {
                                    Circle().fill(.green).frame(width:7,height:7).accessibilityLabel("Подключено")
                                }
                            }
                        } icon:{Image(systemName:device.kind.symbol)}
                        .tag(device.id)
                        .contextMenu {
                            if device.kind != .console {
                                Button{open(device.id);panels.settings=true}label:{Label("Настройки устройства",systemImage:"slider.horizontal.3")}
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.sidebar).navigationTitle("Beam")
    }
}

/// The iPad menu bar and hardware keyboard shortcuts.
struct RemoteCommands:Commands {
    @ObservedObject private var home=Home.shared
    @ObservedObject private var panels=Panels.shared
    private var blocked:Bool {panels.open || home.showLibrary || home.inputPanel != nil}
    private func key(_ title:String,_ symbol:String,_ command:String,_ shortcut:KeyEquivalent,_ modifiers:EventModifiers = .command)->some View {
        Button{home.press(command)}label:{Label(title,systemImage:symbol)}
            .keyboardShortcut(shortcut,modifiers:modifiers).disabled(blocked || home.console != nil)
    }
    var body:some Commands {
        CommandGroup(replacing:.newItem){}
        CommandGroup(replacing:.printItem){}
        CommandGroup(replacing:.appSettings) {
            Button{panels.general=true}label:{Label("Общие настройки…",systemImage:"gearshape")}
                .keyboardShortcut(",").disabled(blocked)
            Button{panels.settings=true}label:{Label("Настройки устройства…",systemImage:"slider.horizontal.3")}
                .keyboardShortcut("i").disabled(blocked)
        }
        CommandMenu("Пульт") {
            key("Пауза или продолжение","playpause","play","p")
            Divider()
            key("Домой","house","home","h",[.command,.shift])
            key("Назад","chevron.backward","back","[")
            if home.d.buttons.contains(.menu) {key("Меню","line.3.horizontal","menu","m",[.command,.shift])}
            Divider()
            key("Громче","speaker.plus","volumeup",.upArrow)
            key("Тише","speaker.minus","volumedown",.downArrow)
            Divider()
            Button{home.assistant()}label:{Label("Голос",systemImage:"mic")}
                .keyboardShortcut("f").disabled(blocked || home.console != nil)
            Button{home.openPanel(.keyboard)}label:{Label("Клавиатура",systemImage:"keyboard")}
                .keyboardShortcut("k").disabled(blocked || home.console != nil)
            Button{home.showLibrary=true}label:{Label("Все приложения",systemImage:"square.grid.2x2")}
                .keyboardShortcut("l").disabled(blocked || home.console != nil)
        }
        CommandMenu("Устройства") {
            ForEach(Array(home.dockDevices.prefix(9).enumerated()),id:\.element.id){index,device in
                Button{home.activate(device)}label:{Label(device.name,systemImage:device.kind.symbol)}
                    .keyboardShortcut(KeyEquivalent(Character(String(index+1)))).disabled(blocked)
            }
            Divider()
            Button{home.connect()}label:{Label("Подключить заново",systemImage:"arrow.clockwise")}
                .keyboardShortcut("r").disabled(blocked)
        }
    }
}
