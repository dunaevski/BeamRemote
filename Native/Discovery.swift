import Foundation
import Darwin

final class Discovery:NSObject,NetServiceBrowserDelegate,NetServiceDelegate {
    private var browsers=[NetServiceBrowser]()
    private var services=[NetService]()
    var found:((String,String,String)->Void)?
    func start(){
        guard browsers.isEmpty else{return}
        for type in ["_beamtv._tcp.","_androidtvremote2._tcp.","_mitv._tcp."] {
            let b=NetServiceBrowser(); b.delegate=self; browsers.append(b)
            b.searchForServices(ofType:type,inDomain:"local.")
        }
    }
    func netServiceBrowser(_ browser:NetServiceBrowser,didFind service:NetService,moreComing:Bool){
        services.append(service);service.delegate=self;service.resolve(withTimeout:5)
    }
    func netServiceDidResolveAddress(_ sender:NetService) {
        for data in sender.addresses ?? [] {
            if data.count<MemoryLayout<sockaddr_in>.size {continue}
            var addr=sockaddr_in()
            _=withUnsafeMutableBytes(of:&addr){data.copyBytes(to:$0)}
            guard addr.sin_family == AF_INET else{continue}
            var buf=[CChar](repeating:0,count:Int(INET_ADDRSTRLEN))
            guard inet_ntop(AF_INET,&addr.sin_addr,&buf,socklen_t(buf.count)) != nil else{continue}
            let ip=String(cString:buf)
            if validIP(ip){found?(sender.type,sender.name,ip);return}
        }
    }
    func stop(){browsers.forEach{$0.stop()};browsers=[];services.forEach{$0.stop()};services=[]}
}
