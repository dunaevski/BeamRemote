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
            guard speech == .authorized else{fail("Разрешите распознавание речи в настройках iPhone.");return}
            let allowed=await withCheckedContinuation{continuation in
                AVAudioApplication.requestRecordPermission{continuation.resume(returning:$0)}
            }
            guard id==session else{return}
            guard allowed else{fail("Разрешите доступ к микрофону в настройках iPhone.");return}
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
                request.contextualStrings=["Пауза","Продолжить","Домой","Apple TV","Стик","Проектор","Громче","Тише"]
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
        let device=home.d.id,console=home.consoleID
        speech.start{text in
            guard home.d.id==device,home.consoleID==console else{return}
            let action:SpokenAction=typing || panel == .smartTube ? .dictate(text):.parse(text)
            if !typing,console==nil {
                let query:String?
                switch action {
                case .search(let value):query=value
                case .dictate(let value) where panel.isSearch && !text.lowercased().hasPrefix("введи "):query=value
                default:query=nil
                }
                if let query {
                    draft=query
                    guard query.utf8.count<=512 else{typing=true;focused=true;return}
                    submitSearch()
                    return
                }
            }
            if case .dictate(let value)=action {
                guard console==nil else{error="Скажите «тише», «громче» или «проектор».";return}
                draft += (draft.isEmpty ? "":" ")+value
                typing=true;focused=true
            } else {
                do {try home.spoken(action);dismiss()}
                catch {self.error=error.localizedDescription}
            }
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
                BeamLog.add("search: command completed")
                guard !Task.isCancelled,device==home.d.id else{return}
                close()
            } catch {
                guard !Task.isCancelled else{return}
                BeamLog.add("search: failed")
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
                BeamLog.add("input: command completed")
                guard !Task.isCancelled,device==home.d.id else{return}
                close()
            }
            catch {BeamLog.add("input: failed");self.error=error.localizedDescription}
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
                                .font(.largeTitle).foregroundStyle(.white).frame(width:76,height:76)
                                .background(speech.active ? Color.red:Color.accentColor,in:Circle())
                        }.accessibilityLabel(speech.active ? "Завершить запись":"Начать запись")
                        Text(speech.transcript.isEmpty ? (speech.active ? (speech.recording ? "Слушаю…":"Подождите…"):"Голосовой ввод"):speech.transcript)
                            .font(.title3.weight(.medium))
                        if panel.isSearch {
                            Text(panel == .smartTube ? "Назовите запрос для SmartTube.":"Скажите «пауза», «громче», «переключи на Apple TV» или назовите запрос.")
                                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                            Button("Ввести вручную"){draft=speech.transcript;speech.stop();typing=true;focused=true;speech.error=""}
                        } else {
                            Text(home.console==nil ? "«Пауза», «громче», «открой YouTube», «найди Интерстеллар»":"«Тише», «громче», «проектор»")
                                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        }
                    }
                    if !typing && (!error.isEmpty || !speech.error.isEmpty) {Text(error.isEmpty ? speech.error:error).foregroundStyle(.red)}
                    if !panel.isSearch && !speech.error.isEmpty && home.console==nil && !typing {
                        Button("Ввести вручную"){typing=true;focused=true;speech.error=""}
                    }
                }.padding(.horizontal,16).padding(.vertical,typing ? 6:20)
            }
            .safeAreaInset(edge:.bottom,spacing:0){
                if typing {
                    VStack(spacing:8){
                        if panel.isSearch {
                            HStack {
                                Button{submitField()}label:{Label("Ввести",systemImage:"keyboard").frame(maxWidth:.infinity)}
                                    .buttonStyle(.bordered)
                                Button{submitSearch()}label:{Label("Найти",systemImage:"magnifyingglass").frame(maxWidth:.infinity)}
                                    .buttonStyle(.borderedProminent)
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
                        Button{close()}label:{Label("Закрыть",systemImage:"xmark")}
                    }
                }
            }
        }
        .task{
            if panel == .voice || panel.isSearch {listen()}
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
    init?(_ source:AVAudioFormat){
        guard source.sampleRate>0,source.channelCount>0,
              let format=AVAudioFormat(commonFormat:.pcmFormatInt16,sampleRate:8000,channels:1,interleaved:false),
              let converter=AVAudioConverter(from:source,to:format) else{return nil}
        output=format;self.converter=converter
    }
    func convert(_ buffer:AVAudioPCMBuffer)->Data? {
        let capacity=AVAudioFrameCount(ceil(Double(buffer.frameLength)*8000/buffer.format.sampleRate))+128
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
    @Published var packets=0
    @Published var heardAudio=false
    private var samples=Data()
    func start(_ host:String)async{
        let id=UUID()
        token=id;packets=0;heardAudio=false
        let permitted=await withCheckedContinuation{continuation in
            AVAudioApplication.requestRecordPermission{continuation.resume(returning:$0)}
        }
        guard token==id,!Task.isCancelled else{return}
        guard permitted else{error="Разрешите микрофон в настройках iPhone.";return}
        // Warm up the audio session before Google starts its listening timeout.
        do {
            let session=AVAudioSession.sharedInstance()
            try session.setCategory(.record,mode:.measurement,options:[])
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
                    if !self.heardAudio && audio.withUnsafeBytes({ raw in
                        raw.bindMemory(to:Int16.self).contains{ $0.magnitude>300 }
                    }) {self.heardAudio=true}
                    self.samples.append(audio)
                    while self.samples.count>=8192 {
                        if Stick.shared.sendAudio(Data(self.samples.prefix(8192)),token:id) {self.packets+=1}
                        self.samples.removeFirst(8192)
                    }
                }
            }
            self.engine=engine
            engine.prepare();try engine.start();listening=true
            for _ in 0..<150 {
                guard token==id,!Task.isCancelled,Stick.shared.voiceReady(id) else{break}
                try? await Task.sleep(nanoseconds:100_000_000)
            }
        } catch {self.error=error.localizedDescription}
        if token==id {
            stop()
            if error.isEmpty {
                if packets==0 {error="Голосовой канал закрылся до передачи звука."}
                else if !heardAudio {error="Микрофон не уловил звук. Поднесите iPhone ближе и повторите."}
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
        if ownsAudio {try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation);ownsAudio=false}
    }
}
struct StickVoiceSheet:View {
    @ObservedObject var home:Home
    @StateObject private var voice=StickVoice()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    var body:some View {
        VStack(spacing:18){
            Image(systemName:voice.listening ? "waveform":"mic.fill")
                .font(.largeTitle).foregroundStyle(voice.listening ? Color.red:Color.accentColor)
            Text(voice.listening ? "Говорите":"Голосовой поиск").font(.title2.bold())
            Text(voice.error.isEmpty ? (voice.listening ? (voice.heardAudio ? "Слышу вас…":"Слушаю…"):"Открываю поиск на стике…"):voice.error)
                .multilineTextAlignment(.center).foregroundStyle(.secondary)
            if !voice.error.isEmpty && home.d.usesADB {
                Button("Поиск Google"){voice.stop();home.openPanel(.search)}
            }
            Button(voice.listening ? "Завершить":"Закрыть"){voice.stop();dismiss()}
                .buttonStyle(.borderedProminent).controlSize(.large)
        }.padding()
        .task {
            await voice.start(home.d.host)
            if !Task.isCancelled && voice.error.isEmpty {dismiss()}
        }
        .onChange(of:phase){_,phase in if phase == .background {voice.stop();dismiss()}}
        .onDisappear{voice.stop()}
    }
}
