import Foundation

@main struct SiriTests {
    static func main() throws {
        // Apple reads sized integers as signed, so 128 must not fit in one byte.
        let sized:[(Int64,[UInt8])]=[(39,[0x2f]),(127,[0x30,0x7f]),(128,[0x31,0x80,0]),(255,[0x31,0xff,0]),(32768,[0x32,0,0x80,0,0])]
        for (value,bytes) in sized {
            precondition(OPACK.pack(.int(value))==Data(bytes))
            let read=try OPACK.unpack(Data(bytes))
            precondition(read == .int(value))
        }
        let encoder=SiriEncoder()!
        let speech=(0..<16000).map{Int16(9000*sin(Double($0)*2 * .pi*440/16000))}.withUnsafeBytes{Data($0)}
        var packets:[Data]=[]
        for start in stride(from:0,to:speech.count,by:1366) {
            packets+=encoder.encode(speech.subdata(in:start..<min(start+1366,speech.count)))
        }
        precondition(packets.count==50)
        packets+=encoder.flush()
        // Opus configuration 9 is wideband speech, 20 ms.
        precondition((51...54).contains(packets.count) && packets.allSatisfy{$0[0]>>3==9 && $0.count<400})
        let content=SiriVoice.content(Array(packets[10..<15]))
        let read=try OPACK.unpack(OPACK.pack(content))
        precondition(read==content)
        guard case .dict(let fields)=content,case .array(let sizes)=fields[2].value,case .dict(let last)=sizes[4] else{fatalError()}
        let offset=packets[10..<14].reduce(0){$0+$1.count}
        precondition(last[1].value == .int(Int64(offset)))
        print("Siri Opus packets and Companion integers OK")
    }
}
