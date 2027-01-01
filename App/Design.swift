import SwiftUI
import UIKit

/// Vibration for remote keys. Generators stay prepared, so a key responds without a delay.
@MainActor enum Haptics {
    enum Feel {case key,confirm,hold,swipe,choose,success,failure}
    static let setting="haptics"
    static let device=UIDevice.current.userInterfaceIdiom == .pad ? "iPad":"iPhone"
    static let supported=UIDevice.current.userInterfaceIdiom == .phone
    static var enabled:Bool {supported && (UserDefaults.standard.object(forKey:setting) as? Bool ?? true)}
    private static let medium=UIImpactFeedbackGenerator(style:.medium)
    private static let rigid=UIImpactFeedbackGenerator(style:.rigid)
    private static let heavy=UIImpactFeedbackGenerator(style:.heavy)
    private static let light=UIImpactFeedbackGenerator(style:.light)
    private static let selection=UISelectionFeedbackGenerator()
    private static let notice=UINotificationFeedbackGenerator()
    static func prepare(){
        guard enabled else{return}
        medium.prepare();rigid.prepare();light.prepare()
    }
    static func play(_ feel:Feel){
        guard enabled else{return}
        switch feel {
        case .key:medium.impactOccurred();medium.prepare()
        case .confirm:rigid.impactOccurred();rigid.prepare()
        case .hold:heavy.impactOccurred()
        case .swipe:light.impactOccurred();light.prepare()
        case .choose:selection.selectionChanged()
        case .success:notice.notificationOccurred(.success)
        case .failure:notice.notificationOccurred(.error)
        }
    }
}

/// Keeps a key lit long enough to notice even after a very short tap.
struct Lit<Content:View>:View {
    let pressed:Bool
    @ViewBuilder let content:(Bool)->Content
    @State private var lit=false
    @State private var since=Date.distantPast
    @State private var fade:Task<Void,Never>?
    var body:some View {
        content(lit)
            .animation(lit ? .easeOut(duration:0.05):.spring(duration:0.35,bounce:0.4),value:lit)
            .onChange(of:pressed){_,now in
                fade?.cancel()
                if now {since=Date();lit=true;return}
                let rest=0.12+since.timeIntervalSinceNow
                fade=Task { @MainActor in
                    if rest>0 {try? await Task.sleep(for:.seconds(rest))}
                    if !Task.isCancelled {lit=false}
                }
            }
    }
}

private struct KeyFace<S:Shape>:ViewModifier {
    let shape:S
    let lit:Bool
    let raised:Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func body(content:Content)->some View {
        content
            .foregroundStyle(lit ? AnyShapeStyle(Color.accentColor):AnyShapeStyle(.foreground))
            .background {
                shape.fill(Color(uiColor:raised ? .tertiarySystemGroupedBackground:.secondarySystemGroupedBackground))
                    .overlay(shape.fill(Color.accentColor.opacity(lit ? 0.3:0)))
                    .overlay(shape.stroke(Color.primary.opacity(lit ? 0:0.05),lineWidth:0.5))
                    .shadow(color:.black.opacity(lit || raised ? 0:0.06),radius:5,y:2)
            }
            .scaleEffect(lit && !reduceMotion ? 0.92:1)
    }
}

/// The same look for every key which sends a command.
struct KeyStyle<S:Shape>:ButtonStyle {
    let shape:S
    var feel=Haptics.Feel.key
    /// For a key which lies on a card or on another key.
    var raised=false
    func makeBody(configuration:Configuration)->some View {
        Lit(pressed:configuration.isPressed){configuration.label.keyFace(shape,lit:$0,raised:raised)}
            .contentShape(shape)
            .onChange(of:configuration.isPressed){_,down in if down {Haptics.play(feel)}}
    }
}

/// Artwork shrinks under the finger. Scrolling a row must not vibrate, so the action does it.
struct TileStyle:ButtonStyle {
    func makeBody(configuration:Configuration)->some View {
        Lit(pressed:configuration.isPressed){lit in
            configuration.label.brightness(lit ? -0.12:0).scaleEffect(lit ? 0.9:1)
        }
    }
}

extension View {
    func keyFace(_ shape:some Shape,lit:Bool=false,raised:Bool=false)->some View {modifier(KeyFace(shape:shape,lit:lit,raised:raised))}
    @ViewBuilder func beamGlass()->some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0,*) {self.glassEffect(.regular,in:Capsule())}
        else {self.background(.ultraThinMaterial,in:Capsule())}
        #else
        self.background(.ultraThinMaterial,in:Capsule())
        #endif
    }
}

/// One quarter of the direction ring. Turn 0 points up, then clockwise.
struct Wedge:Shape {
    let turn:Double
    static let hole=0.44
    func path(in rect:CGRect)->Path {
        let center=CGPoint(x:rect.midX,y:rect.midY),radius=min(rect.width,rect.height)/2
        let start=Angle.degrees(-135+90*turn),end=Angle.degrees(-45+90*turn)
        var path=Path()
        path.addArc(center:center,radius:radius,startAngle:start,endAngle:end,clockwise:false)
        path.addArc(center:center,radius:radius*Self.hole,startAngle:end,endAngle:start,clockwise:true)
        path.closeSubpath()
        return path
    }
}

/// Sheets that the iPad menu can open from outside the remote.
@MainActor final class Panels:ObservableObject {
    static let shared=Panels()
    @Published var general=false
    @Published var settings=false
    @Published var player=false
    @Published var sleep=false
    @Published var power=false
    var open:Bool {general || settings || player || sleep || power}
    func close(){general=false;settings=false;player=false;sleep=false;power=false}
}
