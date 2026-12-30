import Foundation

enum ADBWire {
    static func le(_ n:UInt32)->Data {
        withUnsafeBytes(of:n.littleEndian){Data($0)}
    }
    static func word(_ data:Data,_ offset:Int)->UInt32 {
        data.dropFirst(offset).prefix(4).reversed().reduce(UInt32(0)){($0<<8) | UInt32($1)}
    }
    static func sum(_ data:Data)->UInt32 {data.reduce(UInt32(0)){$0 &+ UInt32($1)}}
    static func packet(_ command:String,_ a:UInt32,_ b:UInt32,_ data:Data)->Data {
        var result=Data(command.utf8)
        let magic = ~word(result,0)
        for value in [a,b,UInt32(data.count),sum(data),magic] {result.append(le(value))}
        result.append(data)
        return result
    }
    static func length(_ header:Data)->Int? {
        guard header.count==24,word(header,0) == ~word(header,20),word(header,12)<=4096 else{return nil}
        return Int(word(header,12))
    }
    static func components(_ text:String)->[String:String] {
        var apps=[String:String]()
        for line in text.split(whereSeparator:{$0.isNewline}) {
            let item=String(line).trimmingCharacters(in:.whitespaces)
            guard item.utf8.count<=512,
                  item.range(of:"^[A-Za-z][A-Za-z0-9_]*(\\.[A-Za-z0-9_]+)+/[.A-Za-z0-9_$]+$",options:.regularExpression) != nil,
                  let package=item.split(separator:"/").first else{continue}
            if apps[String(package)]==nil {apps[String(package)]=item}
        }
        return apps
    }
}
