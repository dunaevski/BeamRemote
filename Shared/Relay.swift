import CryptoKit
import Foundation
import Network
#if canImport(UIKit) && !WIDGET
import UIKit
import WidgetKit
#endif

// Re-signing often removes the App Group, which leaves the widget without a remote.
// The running app then hands its state to the extension over the loopback interface.
struct WidgetState:Codable {
    var rooms:[Snapshot]
    var room:String
    var stamp=Date()
}

enum WidgetRelay {
    static let ports:[UInt16]=[47631,47632,47633]
    static let limit=262_144
    // iOS gives every installation a random folder. The app and its extension
    // see the same name there, other apps do not, so it can protect the exchange.
    static func installation(_ bundle:URL)->String? {
        let parts=bundle.standardizedFileURL.pathComponents
        guard let app=parts.firstIndex(where:{$0.hasSuffix(".app")}),app>0,
              let id=UUID(uuidString:parts[app-1]) else{return nil}
        return id.uuidString
    }
    static func key(_ bundle:URL)->SymmetricKey? {
        guard let id=installation(bundle) else{return nil}
        return HKDF<SHA256>.deriveKey(inputKeyMaterial:SymmetricKey(data:Data(id.utf8)),
                                      info:Data("Beam widget relay".utf8),outputByteCount:32)
    }
    static func seal(_ state:WidgetState,_ key:SymmetricKey)->Data? {
        guard let data=try? JSONEncoder().encode(state) else{return nil}
        return try? AES.GCM.seal(data,using:key).combined
    }
    static func open(_ data:Data,_ key:SymmetricKey)->WidgetState? {
        guard data.count<=limit,let box=try? AES.GCM.SealedBox(combined:data),
              let plain=try? AES.GCM.open(box,using:key) else{return nil}
        return try? JSONDecoder().decode(WidgetState.self,from:plain)
    }
    static func fetch(_ key:SymmetricKey,ports:[UInt16]=ports,timeout:Double=0.8)async->WidgetState? {
        for port in ports {
            if let data=await read(port,timeout),let state=open(data,key) {return state}
        }
        return nil
    }
    private static func read(_ port:UInt16,_ timeout:Double)async->Data? {
        guard let port=NWEndpoint.Port(rawValue:port) else{return nil}
        let queue=DispatchQueue(label:"beam.relay.read")
        let connection=NWConnection(host:"127.0.0.1",port:port,using:.tcp)
        return await withCheckedContinuation { continuation in
            var finished=false
            var received=Data()
            // Every callback runs on the same serial queue.
            func finish(_ data:Data?) {
                guard !finished else{return}
                finished=true
                connection.cancel()
                continuation.resume(returning:data)
            }
            func next() {
                connection.receive(minimumIncompleteLength:1,maximumLength:65536) { data,_,complete,error in
                    if let data {received.append(data)}
                    if complete {finish(received)}
                    else if error != nil || received.count>limit {finish(nil)}
                    else {next()}
                }
            }
            connection.stateUpdateHandler={ state in
                switch state {
                case .ready:next()
                case .failed,.waiting:finish(nil)
                default:break
                }
            }
            connection.start(queue:queue)
            queue.asyncAfter(deadline:.now()+timeout){finish(nil)}
        }
    }
}

// Serves the sealed state to one reader at a time. It never reads a request.
final class RelayServer:@unchecked Sendable {
    private let queue=DispatchQueue(label:"beam.relay")
    private let key:SymmetricKey
    private let ports:[UInt16]
    private let ready:@Sendable()->Void
    private var listener:NWListener?
    private var payload=Data()
    init(_ key:SymmetricKey,ports:[UInt16]=WidgetRelay.ports,ready:@escaping @Sendable()->Void={}) {
        self.key=key;self.ports=ports;self.ready=ready
    }
    func publish(_ state:WidgetState) {
        queue.async {
            guard let data=WidgetRelay.seal(state,self.key) else{return}
            self.payload=data
            if self.listener==nil {self.listen(0)}
        }
    }
    // iOS may reclaim the socket of a suspended app without reporting it.
    func restart() {
        queue.async {
            self.stopListener()
            if !self.payload.isEmpty {self.listen(0)}
        }
    }
    func stop() {queue.async {self.stopListener()}}
    private func stopListener() {
        listener?.stateUpdateHandler=nil
        listener?.cancel()
        listener=nil
    }
    private func listen(_ index:Int) {
        guard index<ports.count,let port=NWEndpoint.Port(rawValue:ports[index]) else{return}
        let options=NWParameters.tcp
        options.allowLocalEndpointReuse=true
        options.requiredLocalEndpoint = .hostPort(host:"127.0.0.1",port:port)
        guard let item=try? NWListener(using:options) else{listen(index+1);return}
        listener=item
        item.newConnectionHandler={ [weak self] connection in
            guard let self else{connection.cancel();return}
            connection.start(queue:self.queue)
            connection.send(content:self.payload,contentContext:.finalMessage,isComplete:true,
                            completion:.contentProcessed{_ in
                self.queue.asyncAfter(deadline:.now()+1){connection.cancel()}
            })
        }
        item.stateUpdateHandler={ [weak self,weak item] state in
            guard let self,let item,self.listener===item else{return}
            if case .ready=state {self.ready()}
            if case .failed=state {self.stopListener();self.listen(index+1)}
        }
        item.start(queue:queue)
    }
}

#if canImport(UIKit) && !WIDGET
@MainActor enum WidgetFeed {
    private static var published=Date.distantPast
    private static var observer:NSObjectProtocol?
    private static let server=WidgetRelay.key(Bundle.main.bundleURL).map {
        RelayServer($0) {WidgetCenter.shared.reloadTimelines(ofKind:"BeamRoom")}
    }
    static func publish(_ state:WidgetState) {
        guard let server else{return}
        if observer==nil {
            observer=NotificationCenter.default.addObserver(forName:UIApplication.willEnterForegroundNotification,object:nil,queue:.main) { _ in
                server.restart()
            }
        }
        server.publish(state)
        // A background command may have resumed a suspended app.
        if UIApplication.shared.applicationState == .background,published.timeIntervalSinceNow < -20 {server.restart()}
        published=Date()
    }
}
#endif
