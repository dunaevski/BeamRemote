import Foundation

// MiLink key event TLV. The projector supplies its own monotonic timestamps.
enum MiLinkWire {
    static func packet(key:UInt32, sequence:UInt32, up:Bool, repeats:UInt32=0)->Data {
        var bytes=Data()
        func put<T:FixedWidthInteger>(_ n:T){
            withUnsafeBytes(of:n.bigEndian){bytes.append(contentsOf:$0)}
        }
        func field(_ tag:UInt8,_ value:UInt32){bytes.append(tag);put(value)}
        bytes.append(4);put(UInt16(65))
        bytes.append(1);put(sequence);put(UInt16(58))
        field(1,0);field(2,up ? 1:0);field(3,key);field(4,0)
        field(5,up ? 0:repeats);field(6,!up && repeats==1 ? 128:0)
        bytes.append(7);put(UInt64(0));bytes.append(8);put(UInt64(0))
        field(10,UInt32.max);field(11,257)
        return bytes
    }
    static func acknowledged(_ data:Data,sequence:UInt32)->Bool {
        guard data.count>=8,data.first==4,data.dropFirst(3).first==2 else{return false}
        let length=data.dropFirst().prefix(2).reduce(0){($0<<8)+Int($1)}
        return length>=5 && data.count>=length+3 &&
            data.dropFirst(4).prefix(4).reduce(UInt32(0)){($0<<8)+UInt32($1)}==sequence
    }
}
