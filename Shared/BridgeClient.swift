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
}
enum BridgeClient {
    static func parse(_ s:String)->Data? {
        let compact=s.filter{!$0.isWhitespace && $0 != "-"}
        guard compact.utf8.count==32,compact.allSatisfy({ $0.isHexDigit }) else{return nil}
        var bytes=Data()
        for i in stride(from:0,to:32,by:2){
            guard let byte=UInt8(compact.dropFirst(i).prefix(2),radix:16) else{return nil}
            bytes.append(byte)
        }
        return bytes
    }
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
        let (reply,_)=try await URLSession.shared.data(for:r)
        let message=try AES.GCM.open(AES.GCM.SealedBox(combined:reply),using:key,authenticating:Data("BeamResponse".utf8))
        let item=try JSONDecoder().decode(BridgeReply.self,from:message)
        guard item.id==id else{throw URLError(.badServerResponse)}
        if let message=item.error {throw NSError(domain:"BeamTV",code:1,userInfo:[NSLocalizedDescriptionKey:message])}
        return item
    }
}
