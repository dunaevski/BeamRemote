import Foundation
import CryptoKit

struct BridgeReply:Decodable {
    let id:String
    var error:String?
    var apps:[Tile]?
    var icon:Data?
    var volume:Int?
    var maximum:Int?
    var current:String?
    var keyboard:Bool?
}
enum BridgeClient {
    private static let icons:URLSession = {
        let config=URLSessionConfiguration.ephemeral
        config.httpMaximumConnectionsPerHost=2
        return URLSession(configuration:config)
    }()
    static func send(_ host:String,_ code:Data,_ cmd:String,_ pkg:String="")async throws->BridgeReply {
        guard validIP(host),code.count==16,let url=URL(string:"http://"+host+":8793/beam") else{throw URLError(.badURL)}
        let id=UUID().uuidString
        let args:[String:Any]=["id":id,"time":Int(Date().timeIntervalSince1970),"cmd":cmd,"pkg":pkg]
        let key=SymmetricKey(data:code)
        let data=try JSONSerialization.data(withJSONObject:args)
        var r=URLRequest(url:url,timeoutInterval:6)
        r.httpMethod="POST"
        r.setValue("application/octet-stream",forHTTPHeaderField:"Content-Type")
        r.httpBody=try AES.GCM.seal(data,using:key,authenticating:Data("BeamRequest".utf8)).combined
        let (reply,_)=try await (cmd=="icon" ? icons:URLSession.shared).data(for:r)
        let message=try AES.GCM.open(AES.GCM.SealedBox(combined:reply),using:key,authenticating:Data("BeamResponse".utf8))
        let item=try JSONDecoder().decode(BridgeReply.self,from:message)
        guard item.id==id else{throw URLError(.badServerResponse)}
        if let message=item.error {throw NSError(domain:"BeamTV",code:1,userInfo:[NSLocalizedDescriptionKey:message])}
        return item
    }
}
