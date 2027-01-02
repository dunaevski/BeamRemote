import ImageIO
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

/// Two main colors of a cover or an app icon. Empty for a gray picture.
enum CoverColors {
    static let setting="coverGlow"
    static func pick(_ image:UIImage)->[Color] {
        let side=24
        guard let cg=image.cgImage,
              let ctx=CGContext(data:nil,width:side,height:side,bitsPerComponent:8,bytesPerRow:side*4,space:CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo:CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue),
              let pixels=ctx.data?.assumingMemoryBound(to:UInt8.self) else{return []}
        ctx.clear(CGRect(x:0,y:0,width:side,height:side))
        ctx.draw(cg,in:CGRect(x:0,y:0,width:side,height:side))
        var bins=[(weight:CGFloat,r:CGFloat,g:CGFloat,b:CGFloat)](repeating:(0,0,0,0),count:12)
        for i in 0..<side*side where pixels[i*4+3]>200 {
            let r=CGFloat(pixels[i*4])/255,g=CGFloat(pixels[i*4+1])/255,b=CGFloat(pixels[i*4+2])/255
            var h:CGFloat=0,s:CGFloat=0,v:CGFloat=0
            guard UIColor(red:r,green:g,blue:b,alpha:1).getHue(&h,saturation:&s,brightness:&v,alpha:nil),s>0.2,v>0.15 else{continue}
            let n=min(11,Int(h*12)),weight=s*v
            bins[n].weight+=weight;bins[n].r+=r*weight;bins[n].g+=g*weight;bins[n].b+=b*weight
        }
        let order=bins.indices.sorted{bins[$0].weight>bins[$1].weight}
        guard let first=order.first,bins[first].weight>6 else{return []}
        // The second color has to differ, otherwise the first one is used twice.
        let second=order.dropFirst().first{let gap=abs($0-first);return min(gap,12-gap)>=2 && bins[$0].weight>bins[first].weight*0.15} ?? first
        return [first,second].map {n in
            let bin=bins[n]
            var h:CGFloat=0,s:CGFloat=0,v:CGFloat=0
            UIColor(red:bin.r/bin.weight,green:bin.g/bin.weight,blue:bin.b/bin.weight,alpha:1).getHue(&h,saturation:&s,brightness:&v,alpha:nil)
            return Color(hue:h,saturation:min(0.85,max(0.45,s)),brightness:max(0.6,v))
        }
    }
}

/// Small pictures for the widget and the mini player.
@MainActor enum WidgetArt {
    static func encode(_ image:UIImage,side:Int,quality:Double=0.7,cover:Bool=false,jpeg:Bool=false)->Data? {
        let size=image.size
        guard size.width>0,size.height>0 else{return nil}
        let box=CGRect(x:0,y:0,width:side,height:side)
        func rect(_ scale:CGFloat)->CGRect {
            let w=size.width*scale,h=size.height*scale
            return CGRect(x:(box.width-w)/2,y:(box.height-h)/2,width:w,height:h)
        }
        let fill=max(box.width/size.width,box.height/size.height),fit=min(box.width/size.width,box.height/size.height)
        let format=UIGraphicsImageRendererFormat()
        // A phone with a wide-color screen would otherwise use 16 bits per channel.
        format.scale=1;format.opaque=false;format.preferredRange = .standard
        let wide = !cover && size.width>size.height*1.15
        // A wide TV banner keeps its logo: a blurred copy fills the corners, as in the app.
        let small=wide ? UIGraphicsImageRenderer(size:CGSize(width:6,height:6),format:format).image{_ in image.draw(in:CGRect(x:0,y:0,width:6,height:6))}:nil
        let square=UIGraphicsImageRenderer(size:box.size,format:format).image {context in
            context.cgContext.interpolationQuality = .high
            // JPEG has no transparency, so an enlarged copy fills the rounded corners of an icon.
            if jpeg {UIColor.darkGray.setFill();context.fill(box);image.draw(in:rect(fill*1.5))}
            if let small {small.draw(in:box);image.draw(in:rect(fit))} else {image.draw(in:rect(fill))}
        }
        guard let cg=square.cgImage else{return nil}
        for type in jpeg ? ["public.jpeg"]:["public.heic","public.jpeg"] {
            let data=NSMutableData()
            guard let file=CGImageDestinationCreateWithData(data,type as CFString,1,nil) else{continue}
            CGImageDestinationAddImage(file,cg,[kCGImageDestinationLossyCompressionQuality:quality] as CFDictionary)
            if CGImageDestinationFinalize(file) {return data as Data}
        }
        return nil
    }
    /// The sharpest copy that leaves room for the title in a Live Activity.
    /// On a phone a tiny HEIC picture came out empty there, so this one is always JPEG.
    static func mini(_ image:UIImage,cover:Bool)->Data? {
        for (side,quality) in [(144,0.5),(108,0.6),(108,0.45),(96,0.45),(84,0.4),(72,0.4),(60,0.35),(48,0.3)] {
            if let data=encode(image,side:side,quality:quality,cover:cover,jpeg:true),data.count<=1900 {return data}
        }
        return nil
    }
    static func colors(_ image:UIImage)->[Int] {
        CoverColors.pick(image).map {color in
            var r:CGFloat=0,g:CGFloat=0,b:CGFloat=0
            UIColor(color).getRed(&r,green:&g,blue:&b,alpha:nil)
            func byte(_ value:CGFloat)->Int {Int((min(1,max(0,value))*255).rounded())}
            return byte(r)<<16 | byte(g)<<8 | byte(b)
        }
    }
}

/// The remote's background takes the colors of what is playing.
struct Backdrop:View {
    @ObservedObject var home:Home
    /// A small window keeps its own glass.
    var clear=false
    @AppStorage(CoverColors.setting) private var glow=true
    @State private var colors=[Color]()
    private var source:UIImage? {glow && home.media != nil ? home.artwork ?? home.playerIcon:nil}
    var body:some View {
        GeometryReader {area in
            ZStack {
                if !clear {Color(uiColor:.systemGroupedBackground)}
                if let first=colors.first,let last=colors.last {
                    ZStack {
                        RadialGradient(colors:[first.opacity(0.5),.clear],center:UnitPoint(x:0.12,y:0.06),startRadius:0,endRadius:area.size.height*0.6)
                        RadialGradient(colors:[last.opacity(0.42),.clear],center:UnitPoint(x:1,y:0.38),startRadius:0,endRadius:area.size.height*0.6)
                    }.transition(.opacity)
                }
            }
        }.onChange(of:source,initial:true) {_,image in
            let next=image.map(CoverColors.pick) ?? []
            withAnimation(.easeInOut(duration:0.6)){colors=next}
        }.accessibilityHidden(true)
    }
}
/// Panels let a little of the background through.
struct PanelFill:ViewModifier {
    let radius:CGFloat
    @AppStorage(CoverColors.setting) private var glow=true
    @Environment(\.accessibilityReduceTransparency) private var opaque
    func body(content:Content)->some View {
        content.background(Color(uiColor:.secondarySystemGroupedBackground).opacity(glow && !opaque ? 0.82:1),in:RoundedRectangle(cornerRadius:radius,style:.continuous))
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

// Glass belongs to controls and small windows. Lists and text stay on a plain background.
// Every helper has the former look for iOS 17–18.
extension View {
    @ViewBuilder func glassButton(prominent:Bool=false)->some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0,*) {
            if prominent {self.buttonStyle(.glassProminent)} else {self.buttonStyle(.glass)}
        } else if prominent {self.buttonStyle(.borderedProminent).buttonBorderShape(.capsule)}
        else {self.buttonStyle(.bordered).buttonBorderShape(.capsule)}
        #else
        if prominent {self.buttonStyle(.borderedProminent).buttonBorderShape(.capsule)}
        else {self.buttonStyle(.bordered).buttonBorderShape(.capsule)}
        #endif
    }
    @ViewBuilder fileprivate func glassKey(_ shape:some Shape,lit:Bool)->some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0,*) {self.glassEffect(.regular.interactive(),in:shape)}
        else {self.keyFace(shape,lit:lit,raised:true)}
        #else
        self.keyFace(shape,lit:lit,raised:true)
        #endif
    }
}
/// A remote key inside a window: glass with the same vibration as on the remote.
struct GlassKeyStyle<S:Shape>:ButtonStyle {
    let shape:S
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration:Configuration)->some View {
        configuration.label.opacity(enabled ? 1:0.35).glassKey(shape,lit:configuration.isPressed).contentShape(shape)
            .onChange(of:configuration.isPressed){_,down in if down {Haptics.play(.key)}}
    }
}
/// Neighbouring glass shapes have to share one container.
struct GlassGroup<Content:View>:View {
    var spacing:CGFloat=16
    @ViewBuilder let content:()->Content
    var body:some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0,*) {GlassEffectContainer(spacing:spacing){content()}} else {content()}
        #else
        content()
        #endif
    }
}
/// The standard window buttons: a cross and a check mark since iOS 26, words before it.
struct CloseButton:View {
    let action:()->Void
    var body:some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0,*) {Button(role:.close,action:action).accessibilityLabel("Закрыть")} else {Button("Закрыть",action:action)}
        #else
        Button("Закрыть",action:action)
        #endif
    }
}
struct SaveButton:View {
    let action:()->Void
    var body:some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0,*) {Button(role:.confirm,action:action).accessibilityLabel("Сохранить")} else {Button("Сохранить",action:action)}
        #else
        Button("Сохранить",action:action)
        #endif
    }
}
/// A white symbol on a colored tile, as in the system settings.
struct TileLabelStyle:LabelStyle {
    let color:Color
    @ScaledMetric(relativeTo:.body) private var side:CGFloat=30
    func makeBody(configuration:Configuration)->some View {
        HStack(spacing:14) {
            configuration.icon.font(.system(size:side*0.5,weight:.semibold)).foregroundStyle(.white)
                .frame(width:side,height:side)
                .background(color.gradient,in:RoundedRectangle(cornerRadius:side*0.26,style:.continuous)).accessibilityHidden(true)
            configuration.title.foregroundStyle(Color.primary)
        }
    }
}
extension LabelStyle where Self==TileLabelStyle {
    static func tile(_ color:Color)->TileLabelStyle {TileLabelStyle(color:color)}
}
/// The top of a device window.
struct DeviceHeader:View {
    let kind:Kind
    let title:String
    let detail:String
    var body:some View {
        VStack(spacing:10) {
            Image(systemName:kind.symbol).font(.system(size:34,weight:.medium)).foregroundStyle(.white)
                .frame(width:76,height:76).background(kind.color.gradient,in:RoundedRectangle(cornerRadius:20,style:.continuous)).accessibilityHidden(true)
            VStack(spacing:3) {
                Text(title).font(.title2.bold())
                if !detail.isEmpty {Text(detail).font(.subheadline).foregroundStyle(.secondary)}
            }.multilineTextAlignment(.center)
        }.frame(maxWidth:.infinity).accessibilityElement(children:.combine)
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
    @Published var copy:CopyFile?
    var open:Bool {copy != nil || general || settings || player || sleep || power}
    func close(){general=false;settings=false;player=false;sleep=false;power=false;copy=nil}
}
