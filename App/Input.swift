import SwiftUI
import Speech
import AVFoundation
import ItsytvCore

@MainActor
private final class VoiceCapture:ObservableObject {
    @Published var active=false
    @Published var transcript=""
    @Published var recording=false
    @Published var error=""
    private var engine:AVAudioEngine?
    private var request:SFSpeechAudioBufferRecognitionRequest?
    private var recognition:SFSpeechRecognitionTask?
    private var recognizer:SFSpeechRecognizer?
    private var timeout:Task<Void,Never>?
    private var silence:Task<Void,Never>?
    private var session=UUID()
    private var ownsAudio=false
    private var completion:((String)->Void)?

    func start(_ done:@escaping (String)->Void){
        stop()
        let id=session
        active=true;error="";transcript="";completion=done
        Task {
            let speech=await withCheckedContinuation{continuation in
                SFSpeechRecognizer.requestAuthorization{continuation.resume(returning:$0)}
            }
            guard id==session else{return}
            guard speech == .authorized else{fail("Разрешите распознавание речи в настройках \(Haptics.device).");return}
            let allowed=await withCheckedContinuation{continuation in
                AVAudioApplication.requestRecordPermission{continuation.resume(returning:$0)}
            }
            guard id==session else{return}
            guard allowed else{fail("Разрешите доступ к микрофону в настройках \(Haptics.device).");return}
            guard let recognizer=SFSpeechRecognizer(locale:Locale(identifier:"ru-RU")),recognizer.isAvailable
            else{fail("Распознавание речи сейчас недоступно.");return}
            self.recognizer=recognizer
            do {
                let audio=AVAudioSession.sharedInstance()
                try audio.setCategory(.record,mode:.measurement,options:[])
                try audio.setActive(true)
                ownsAudio=true
                let engine=AVAudioEngine()
                let node=engine.inputNode,format=node.outputFormat(forBus:0)
                guard format.sampleRate>0,format.channelCount>0 else{fail("Микрофон недоступен.");return}
                let request=SFSpeechAudioBufferRecognitionRequest()
                request.taskHint = .dictation
                request.requiresOnDeviceRecognition=recognizer.supportsOnDeviceRecognition
                request.shouldReportPartialResults=true
                self.request=request
                node.installTap(onBus:0,bufferSize:1024,format:format){buffer,_ in request.append(buffer)}
                self.engine=engine
                engine.prepare();try engine.start();recording=true
                BeamLog.add("speech: recording")
                recognition=recognizer.recognitionTask(with:request){[weak self] result,problem in
                    let text=result?.bestTranscription.formattedString
                    let final=result?.isFinal==true
                    let message=problem?.localizedDescription
                    Task { @MainActor in
                        guard let self,self.session==id else{return}
                        if let text,!text.isEmpty {
                            self.transcript=text
                            self.silence?.cancel()
                            if final {self.finish();return}
                            self.silence=Task { [weak self] in
                                try? await Task.sleep(nanoseconds:1_600_000_000)
                                guard !Task.isCancelled,self?.session==id else{return}
                                self?.finish()
                            }
                        }
                        if let message {
                            if !self.transcript.isEmpty && !self.recording {self.finish()}
                            else {self.fail(message)}
                        }
                    }
                }
                timeout=Task { [weak self] in
                    try? await Task.sleep(nanoseconds:15_000_000_000)
                    guard !Task.isCancelled,self?.session==id else{return}
                    self?.finish()
                }
            } catch {fail(error.localizedDescription)}
        }
    }
    private func fail(_ message:String){
        BeamLog.add("speech: failed")
        stop();error=message
    }
    func endRecording(){
        guard recording else{return}
        recording=false
        engine?.stop()
        request?.endAudio()
        let id=session
        silence?.cancel()
        silence=Task { [weak self] in
            try? await Task.sleep(nanoseconds:1_800_000_000)
            guard !Task.isCancelled,self?.session==id else{return}
            self?.finish()
        }
    }
    func finish(){
        let text=transcript,done=completion
        BeamLog.add(text.isEmpty ? "speech: empty":"speech: transcript ready")
        stop()
        if text.isEmpty {error="Не расслышал. Попробуйте ещё раз."}
        else {done?(text)}
    }
    func stop(){
        session=UUID();active=false;recording=false;completion=nil
        timeout?.cancel();silence?.cancel()
        engine?.stop();engine?.inputNode.removeTap(onBus:0);engine=nil
        request?.endAudio();recognition?.cancel()
        recognition=nil;request=nil;recognizer=nil
        if ownsAudio {
            try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation)
            ownsAudio=false
        }
    }
}

struct InputSheet:View {
    @ObservedObject var home:Home
    let panel:InputPanel
    @StateObject private var speech=VoiceCapture()
    @State private var draft=""
    @State private var typing=false
    @State private var error=""
    @State private var sending=false
    @FocusState private var focused:Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase

    private func listen(){
        error=""
        focused=false
        let device=home.d.id
        speech.start{text in
            guard home.d.id==device else{return}
            if !typing && panel.isSearch {
                draft=SpokenQuery.clean(text)
                guard draft.utf8.count<=512 else{typing=true;focused=true;return}
                submitSearch()
                return
            }
            draft += (draft.isEmpty ? "":" ")+text
            typing=true;focused=true
        }
    }
    @State private var submission:Task<Void,Never>?
    private func close(){
        focused=false;submission?.cancel();speech.stop();home.closeInput()
    }
    private func submitSearch(){
        guard !sending,!speech.active,!draft.isEmpty,draft.utf8.count<=512 else{return}
        let device=home.d.id,text=draft
        BeamLog.add(home.d.kind.rawValue+" search: requested")
        sending=true;error="";speech.error=""
        submission=Task {
            defer {sending=false}
            guard !Task.isCancelled,device==home.d.id else{return}
            do {
                try await home.searchTV(text,smartTube:panel == .smartTube)
                BeamLog.add("search: command completed");Haptics.play(.success)
                guard !Task.isCancelled,device==home.d.id else{return}
                close()
            } catch {
                guard !Task.isCancelled else{return}
                BeamLog.add("search: failed");Haptics.play(.failure)
                self.error=error.localizedDescription
                typing=true
            }
        }
    }
    private func send(){
        guard !draft.isEmpty,!sending,!speech.active else{return}
        sending=true;error="";speech.error=""
        BeamLog.add(home.d.kind.rawValue+" input: requested")
        let device=home.d.id,text=draft
        submission=Task {
            defer {sending=false}
            guard !Task.isCancelled,device==home.d.id else{return}
            do {
                try await home.typeText(text)
                BeamLog.add("input: command completed");Haptics.play(.success)
                guard !Task.isCancelled,device==home.d.id else{return}
                close()
            }
            catch {BeamLog.add("input: failed");Haptics.play(.failure);self.error=error.localizedDescription}
        }
    }
    private var fieldText:Binding<String> {
        Binding(get:{
            guard speech.active,!speech.transcript.isEmpty else{return draft}
            return draft + (draft.isEmpty ? "":" ") + speech.transcript
        },set:{if !speech.active {draft=$0}})
    }
    private func submitField(){
        guard !sending,!speech.active,!draft.isEmpty,draft.utf8.count<=512 else{
            focused=true
            return
        }
        send()
    }
    private var composer:some View {
        HStack(spacing:8){
            HStack(spacing:8){
                Image(systemName:"magnifyingglass").accessibilityHidden(true)
                TextField(speech.active ? "Слушаю…":"Поиск",text:fieldText)
                    .focused($focused).textFieldStyle(.plain)
                    .submitLabel(panel.isSearch ? .search:.send)
                    .onSubmit {if panel.isSearch {submitSearch()} else {submitField()}}
                    .autocorrectionDisabled().textInputAutocapitalization(.never)
                    .allowsHitTesting(!speech.active && !sending)
                if sending {ProgressView().frame(width:44)}
                else {
                    Button{if speech.active {speech.endRecording()} else {listen()}}label:{
                        Image(systemName:speech.active ? "stop.circle.fill":"mic")
                            .foregroundStyle(speech.active ? Color.red:Color.primary)
                            .frame(width:44,height:48).contentShape(Rectangle())
                    }.accessibilityLabel(speech.active ? "Завершить диктовку":"Диктовать текст")
                }
            }.padding(.leading,15).padding(.trailing,2).frame(minHeight:48).beamGlass()
            Button{close()}label:{
                Image(systemName:"xmark").frame(width:48,height:48).contentShape(Circle())
            }.beamGlass().accessibilityLabel("Закрыть")
        }.font(.title3).buttonStyle(.plain).padding(.horizontal,10).padding(.bottom,8)
    }
    private var hint:String {
        if panel.isSearch {
            switch home.d.kind {
            case .projector:return panel == .smartTube ? "Поиск в SmartTube":"Поиск в Google. Для выхода на проекторе нажмите «Домой»."
            case .stick:return "Поиск откроется на стике. Для ввода сначала выберите поле в приложении."
            case .apple:return "Поиск откроется на Apple TV. Для ввода сначала выберите поле в приложении."
            default:return "Откройте поле поиска на ТВ. «Найти» введёт текст и нажмёт OK."
            }
        }
        switch home.d.kind {
        case .projector:return "«Отправить» вводит текст в выбранное поле проектора. Возможна замена текста и буфера обмена. Не вводите пароли."
        case .ya:return "Нужны Beam TV 3.0 и Android 13 или новее. Выберите текстовое поле на ТВ."
        default:return "Сначала выберите поле ввода в приложении на телевизоре."
        }
    }
    var body:some View {
        NavigationStack {
            ScrollView {
                VStack(spacing:16){
                    if typing {
                        let tooLong=fieldText.wrappedValue.utf8.count>512
                        let issue=error.isEmpty ? speech.error:error
                        Text(tooLong ? "Сократите текст до 512 байт.":(issue.isEmpty ? hint:issue))
                            .font(.footnote).foregroundStyle(tooLong || !issue.isEmpty ? Color.red:Color.secondary)
                    } else if sending {
                        ProgressView("Открываю поиск…")
                        Text(draft).font(.headline)
                    } else {
                        Button{if speech.active {speech.endRecording()} else {listen()}}label:{
                            Image(systemName:speech.active ? "stop.fill":"mic.fill")
                                .font(.largeTitle).foregroundStyle(.white).contentTransition(.symbolEffect(.replace)).frame(width:84,height:84)
                                .background(speech.active ? Color.red:Color.accentColor,in:Circle())
                        }.buttonStyle(TileStyle()).accessibilityLabel(speech.active ? "Завершить запись":"Начать запись")
                        Text(speech.transcript.isEmpty ? (speech.active ? (speech.recording ? "Слушаю…":"Подождите…"):"Голосовой ввод"):speech.transcript)
                            .font(.title3.weight(.medium))
                        if panel.isSearch {
                            Text(panel == .smartTube ? "Назовите запрос для SmartTube.":"Назовите запрос. После паузы он откроется на устройстве.")
                                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                            Button("Ввести вручную"){draft=speech.transcript;speech.stop();typing=true;focused=true;speech.error=""}.glassButton()
                        }
                    }
                    if !typing && (!error.isEmpty || !speech.error.isEmpty) {Text(error.isEmpty ? speech.error:error).font(.footnote).foregroundStyle(.red).multilineTextAlignment(.center)}
                }.padding(.horizontal,16).padding(.vertical,typing ? 6:20)
            }
            .safeAreaInset(edge:.bottom,spacing:0){
                if typing {
                    VStack(spacing:8){
                        if panel.isSearch {
                            HStack {
                                Button{submitField()}label:{Label("Ввести",systemImage:"keyboard").frame(maxWidth:.infinity)}
                                    .glassButton()
                                Button{submitSearch()}label:{Label("Найти",systemImage:"magnifyingglass").frame(maxWidth:.infinity)}
                                    .glassButton(prominent:true)
                            }.controlSize(.large).padding(.horizontal,12)
                            .disabled(speech.active || sending || draft.isEmpty || draft.utf8.count>512)
                        }
                        composer
                    }
                }
            }
            .navigationTitle(home.console?.name ?? home.d.name).navigationBarTitleDisplayMode(.inline)
            .toolbar{
                if !typing {
                    ToolbarItem(placement:.cancellationAction){
                        CloseButton{close()}
                    }
                }
            }
        }
        // Typing needs one line above the keyboard, so the window stays small.
        .presentationDetents(panel == .keyboard ? [.height(180),.large]:typing ? [.height(240)]:[.medium,.large])
        .task{
            if panel.isSearch {listen()}
            else {typing=true;await Task.yield();if !Task.isCancelled {focused=true}}
        }
        .onChange(of:phase){_,value in if value == .background {speech.stop();dismiss()}}
        .onChange(of:home.d.id){_,_ in speech.stop();dismiss()}
        .onChange(of:draft){_,value in
            if panel == .keyboard && !sending && !value.isEmpty {home.prepareTyping()}
        }
        .onDisappear{home.releaseTyping();focused=false;submission?.cancel();speech.stop()}
    }
}

struct SystemAppArt:View {
    let symbol:String
    let colors:[Color]
    let fitness:Bool
    init?(_ id:String){
        let key=id.lowercased()
        fitness=["com.apple.fitness","com.apple.tvfitness","com.apple.fitnessplus"].contains(key)
        if fitness {symbol="figure.run";colors=[.black,.black];return}
        switch key {
        case "com.apple.tvmusic","com.apple.music":symbol="music.note";colors=[Color(red:1,green:0.36,blue:0.44),Color(red:0.92,green:0.03,blue:0.23)]
        case "com.apple.tvphotos","com.apple.mobileslideshow":symbol="photo.fill";colors=[.orange,.pink,.purple]
        case "com.apple.tvappstore":symbol="bag.fill";colors=[.cyan,.blue]
        case "com.apple.tvsettings":symbol="gearshape.fill";colors=[.gray,.black]
        case "com.apple.podcasts","com.apple.tvpodcasts":symbol="antenna.radiowaves.left.and.right";colors=[.purple,.indigo]
        case "com.apple.facetime","com.apple.tvfacetime":symbol="video.fill";colors=[.green,.mint]
        case "com.apple.arcade","com.apple.tvarcade":symbol="gamecontroller.fill";colors=[.pink,.red]
        case "com.apple.tvsearch":symbol="magnifyingglass";colors=[.cyan,.indigo]
        default:
            guard let icon=AppIconFetcher.builtInSymbols[id],id != "com.apple.TVWatchList" else{return nil}
            symbol=icon;colors=[.indigo,.blue]
        }
    }
    var body:some View {
        GeometryReader{geo in
            let side=min(geo.size.width,geo.size.height)
            ZStack{
                LinearGradient(colors:colors,startPoint:.topLeading,endPoint:.bottomTrailing)
                if fitness {
                    ForEach(0..<3,id:\.self){i in
                        let color=[Color.pink,Color(red:0.65,green:1,blue:0),Color.cyan][i]
                        let inset=side*(0.14+CGFloat(i)*0.12)
                        Circle().inset(by:inset).stroke(color.opacity(0.23),lineWidth:side*0.095)
                        Circle().inset(by:inset).trim(from:0,to:0.84-CGFloat(i)*0.12)
                            .stroke(color,style:StrokeStyle(lineWidth:side*0.095,lineCap:.round)).rotationEffect(.degrees(-90))
                    }
                } else {
                    Image(systemName:symbol).font(.system(size:side*0.56,weight:.semibold)).foregroundStyle(.white)
                }
            }.clipShape(RoundedRectangle(cornerRadius:side*0.22,style:.continuous))
        }
    }
}

// Android TV Remote v2 accepts mono 8 kHz, signed 16-bit PCM.
private final class VoiceConverter {
    private let converter:AVAudioConverter
    private let output:AVAudioFormat
    private let rate:Double
    init?(_ source:AVAudioFormat,rate:Double=8000){
        guard source.sampleRate>0,source.channelCount>0,
              let format=AVAudioFormat(commonFormat:.pcmFormatInt16,sampleRate:rate,channels:1,interleaved:false),
              let converter=AVAudioConverter(from:source,to:format) else{return nil}
        output=format;self.converter=converter;self.rate=rate
    }
    func convert(_ buffer:AVAudioPCMBuffer)->Data? {
        let capacity=AVAudioFrameCount(ceil(Double(buffer.frameLength)*rate/buffer.format.sampleRate))+128
        guard let result=AVAudioPCMBuffer(pcmFormat:output,frameCapacity:capacity) else{return nil}
        var sent=false
        var error:NSError?
        let status=converter.convert(to:result,error:&error){_,out in
            if sent {out.pointee = .noDataNow;return nil}
            sent=true;out.pointee = .haveData;return buffer
        }
        guard status != .error,let data=result.int16ChannelData?[0] else{return nil}
        return Data(bytes:data,count:Int(result.frameLength)*2)
    }
}

@MainActor private final class StickVoice:ObservableObject {
    @Published var listening=false
    @Published var error=""
    private var engine:AVAudioEngine?
    private var token:UUID?
    private var ownsAudio=false
    private var packets=0
    @Published var heardAudio=false
    private var samples=Data()
    private var level=VoiceLevel()
    func start(_ host:String)async{
        let id=UUID()
        token=id;packets=0;heardAudio=false;level=VoiceLevel()
        let permitted=await withCheckedContinuation{continuation in
            AVAudioApplication.requestRecordPermission{continuation.resume(returning:$0)}
        }
        guard token==id,!Task.isCancelled else{return}
        guard permitted else{error="Разрешите микрофон в настройках \(Haptics.device).";return}
        // Warm up the audio session before Google starts its listening timeout.
        do {
            let session=AVAudioSession.sharedInstance()
            // Measurement mode minimizes system processing, so speech may arrive too quiet.
            try session.setCategory(.record,mode:.default,options:[])
            try session.setActive(true);ownsAudio=true
        } catch {self.error=error.localizedDescription;stop();return}
        guard Stick.shared.requestVoice(id,host:host) else{error="Проверьте подключение стика.";stop();return}
        for _ in 0..<35 {
            guard token==id,!Task.isCancelled else{return}
            if Stick.shared.voiceReady(id){break}
            try? await Task.sleep(nanoseconds:100_000_000)
        }
        guard token==id,!Task.isCancelled else{return}
        guard Stick.shared.voiceReady(id) else{
            error="Стик не открыл голосовой канал. Проверьте доступность Google Ассистента или используйте диктовку в клавиатуре."
            stop();return
        }
        do {
            let engine=AVAudioEngine(),node=engine.inputNode
            let format=node.outputFormat(forBus:0)
            guard let converter=VoiceConverter(format) else{throw BeamError.message("Микрофон недоступен.")}
            node.installTap(onBus:0,bufferSize:2048,format:format){[weak self] buffer,_ in
                guard let audio=converter.convert(buffer) else{return}
                Task { @MainActor in
                    guard let self,self.token==id,self.listening else{return}
                    self.samples.append(self.level.process(audio))
                    if !self.heardAudio && self.level.heard {self.heardAudio=true}
                    while self.samples.count>=8192 {
                        if Stick.shared.sendAudio(Data(self.samples.prefix(8192)),token:id) {self.packets+=1}
                        self.samples.removeFirst(8192)
                    }
                }
            }
            self.engine=engine
            engine.prepare();try engine.start();listening=true
            // The stick does not always close the channel, so stop after a pause in speech.
            for tick in 0..<150 {
                guard token==id,!Task.isCancelled,Stick.shared.voiceReady(id) else{break}
                if level.finished || (tick>=80 && !level.heard) {break}
                try? await Task.sleep(nanoseconds:100_000_000)
            }
        } catch {self.error=error.localizedDescription}
        if token==id {
            stop()
            if error.isEmpty {
                if packets==0 {error="Голосовой канал закрылся до передачи звука."}
                else if !heardAudio {error="Микрофон не уловил звук. Поднесите \(Haptics.device) ближе и повторите."}
            }
        }
    }
    func stop(){
        guard let id=token else{return}
        token=nil;listening=false
        engine?.stop();engine?.inputNode.removeTap(onBus:0);engine=nil
        if !samples.isEmpty && samples.count<8192 {
            samples.append(Data(count:8192-samples.count))
            if Stick.shared.sendAudio(samples,token:id) {packets+=1}
        }
        samples.removeAll();Stick.shared.finishVoice(id)
        BeamLog.add("assistant: packets "+String(packets)+" peak "+String(level.peak*100/32768)+"% gain "+String(Int(level.gain)))
        if ownsAudio {try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation);ownsAudio=false}
    }
}
// Siri on the Apple TV hears the iPhone through Companion, like Apple's own remote.
@MainActor private final class SiriSpeech:ObservableObject {
    @Published var listening=false
    @Published var heardAudio=false
    @Published var error=""
    private var engine:AVAudioEngine?
    private var token:UUID?
    private var ownsAudio=false
    private var level=VoiceLevel(rate:SiriEncoder.sampleRate)
    private var encoder:SiriEncoder?
    private var packets:[Data]=[]
    private var sent=0
    private var held=false
    private var finishing=false
    func start(_ home:Home)async{
        let id=UUID()
        token=id;packets=[];sent=0;held=false;finishing=false;heardAudio=false
        level=VoiceLevel(rate:SiriEncoder.sampleRate)
        let permitted=await withCheckedContinuation{continuation in
            AVAudioApplication.requestRecordPermission{continuation.resume(returning:$0)}
        }
        guard token==id,!Task.isCancelled else{return}
        guard permitted else{error="Разрешите микрофон в настройках \(Haptics.device).";return}
        // Record while Siri opens, so the first words are not lost.
        do {try record(id)} catch {self.error=error.localizedDescription;stop(home);return}
        let endpoints=home.siriEndpoints
        var accepted:Bool?
        home.startSiri{accepted=$0}
        for _ in 0..<50 {
            guard token==id,!Task.isCancelled else{if accepted != false {home.stopSiri()};return}
            if accepted != nil {break}
            try? await Task.sleep(nanoseconds:100_000_000)
        }
        // A late reply could still leave Siri open.
        guard accepted==true else{
            if accepted==nil {home.stopSiri()}
            error="Apple TV не открыла Siri. Проверьте подключение или используйте поиск."
            BeamLog.add("siri: refused");stop(home);return
        }
        held=true
        // Each event holds 100 ms of speech. Send no faster than real time.
        let clock=ContinuousClock()
        let began=clock.now
        var next=began
        while token==id,!Task.isCancelled,home.siriEndpoints==endpoints {
            let spent=clock.now-began
            if !finishing && (level.finished || spent > .seconds(20) || (spent > .seconds(8) && !level.heard)) {finish()}
            if packets.count>=5 || (finishing && !packets.isEmpty) {
                let batch=Array(packets.prefix(5))
                packets.removeFirst(batch.count)
                home.sendSiri(batch);sent+=batch.count
                next=max(next,clock.now - .milliseconds(50)) + .milliseconds(20*batch.count)
                try? await clock.sleep(until:next)
            } else if finishing {break}
            else {try? await clock.sleep(for:.milliseconds(20))}
        }
        guard token==id else{return}
        if home.siriEndpoints != endpoints {held=false}
        stop(home)
        if sent==0 {error="Siri закрылась до передачи звука."}
        else if !heardAudio {error="Микрофон не уловил звук. Поднесите \(Haptics.device) ближе и повторите."}
    }
    private func record(_ id:UUID)throws{
        let session=AVAudioSession.sharedInstance()
        try session.setCategory(.record,mode:.default,options:[])
        try session.setActive(true);ownsAudio=true
        let engine=AVAudioEngine(),node=engine.inputNode
        let format=node.outputFormat(forBus:0)
        guard let converter=VoiceConverter(format,rate:SiriEncoder.sampleRate),let encoder=SiriEncoder() else{
            throw BeamError.message("Микрофон недоступен.")
        }
        self.encoder=encoder
        node.installTap(onBus:0,bufferSize:2048,format:format){[weak self] buffer,_ in
            guard let audio=converter.convert(buffer) else{return}
            Task { @MainActor in
                guard let self,self.token==id,self.listening else{return}
                self.packets+=encoder.encode(self.level.process(audio))
                if !self.heardAudio && self.level.heard {self.heardAudio=true}
            }
        }
        self.engine=engine
        engine.prepare();try engine.start();listening=true
    }
    /// Ends recording; the remaining speech still goes to Siri.
    func finish(){
        guard token != nil,!finishing else{return}
        finishing=true;listening=false
        packets+=encoder?.flush() ?? []
        silence()
    }
    func stop(_ home:Home){
        guard token != nil else{return}
        token=nil;listening=false;packets=[];encoder=nil
        if held {home.stopSiri();held=false}
        silence()
        BeamLog.add("siri: packets "+String(sent)+" peak "+String(level.peak*100/32768)+"% gain "+String(Int(level.gain)))
    }
    private func silence(){
        engine?.stop();engine?.inputNode.removeTap(onBus:0);engine=nil
        if ownsAudio {try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation);ownsAudio=false}
    }
}
private struct VoiceMark:View {
    let listening:Bool
    let heard:Bool
    var body:some View {
        Image(systemName:listening ? "waveform":"mic.fill").font(.system(size:38,weight:.medium)).foregroundStyle(.white)
            .contentTransition(.symbolEffect(.replace)).symbolEffect(.variableColor.iterative,isActive:listening)
            .frame(width:92,height:92).background(listening ? Color.red:Color.accentColor,in:Circle())
            .scaleEffect(heard ? 1.08:1).animation(.spring(duration:0.4,bounce:0.5),value:heard).accessibilityHidden(true)
    }
}
struct SiriSheet:View {
    @ObservedObject var home:Home
    @StateObject private var voice=SiriSpeech()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    var body:some View {
        VStack(spacing:18){
            VoiceMark(listening:voice.listening,heard:voice.heardAudio)
            Text(voice.listening ? "Говорите":"Siri").font(.title2.bold())
            Text(voice.error.isEmpty ? (voice.listening ? (voice.heardAudio ? "Слышу вас…":"Слушаю…"):"Передаю Siri на Apple TV…"):voice.error)
                .multilineTextAlignment(.center).foregroundStyle(.secondary)
            if !voice.error.isEmpty {
                Button("Поиск диктовкой"){voice.stop(home);home.openPanel(.search)}.glassButton()
            }
            Button(voice.listening ? "Завершить":"Закрыть"){
                if voice.listening {voice.finish()} else {voice.stop(home);dismiss()}
            }.glassButton(prominent:true).controlSize(.large)
        }.padding()
        .task {
            await voice.start(home)
            if !Task.isCancelled {Haptics.play(voice.error.isEmpty ? .success:.failure)}
            if !Task.isCancelled && voice.error.isEmpty {dismiss()}
        }
        .onChange(of:phase){_,phase in if phase == .background {voice.stop(home);dismiss()}}
        .onDisappear{voice.stop(home)}
    }
}
struct StickVoiceSheet:View {
    @ObservedObject var home:Home
    @StateObject private var voice=StickVoice()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    var body:some View {
        VStack(spacing:18){
            VoiceMark(listening:voice.listening,heard:voice.heardAudio)
            Text(voice.listening ? "Говорите":"Google Ассистент").font(.title2.bold())
            Text(voice.error.isEmpty ? (voice.listening ? (voice.heardAudio ? "Слышу вас…":"Слушаю…"):"Открываю Ассистента на стике…"):voice.error)
                .multilineTextAlignment(.center).foregroundStyle(.secondary)
            if !voice.error.isEmpty {
                Button("Поиск диктовкой"){voice.stop();home.openPanel(.search)}.glassButton()
            }
            Button(voice.listening ? "Завершить":"Закрыть"){voice.stop();dismiss()}
                .glassButton(prominent:true).controlSize(.large)
        }.padding()
        .task {
            await voice.start(home.d.host)
            if !Task.isCancelled {Haptics.play(voice.error.isEmpty ? .success:.failure)}
            if !Task.isCancelled && voice.error.isEmpty {dismiss()}
        }
        .onChange(of:phase){_,phase in if phase == .background {voice.stop();dismiss()}}
        .onDisappear{voice.stop()}
    }
}
