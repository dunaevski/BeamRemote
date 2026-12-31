//
//  SecondConfigurationResponse.swift
//  
//
//  Created by Roman Odyshew on 15.10.2023.
//

import Foundation

// TCP can split an IME update or coalesce it with RemoteStart and a ping.
struct RemoteFrames {
    private var bytes=[UInt8]()
    mutating func append(_ chunk:Data)->[Data] {
        bytes.append(contentsOf:chunk)
        var frames=[Data]()
        while !bytes.isEmpty {
            var size=0,prefix=0
            for b in bytes.prefix(4) {
                size |= Int(b & 127) << (prefix*7)
                prefix+=1
                if b<128 {break}
            }
            if bytes[prefix-1]>=128 {
                if prefix==4 {bytes.removeAll()}
                break
            }
            if size>65536 {bytes.removeAll();break}
            guard bytes.count>=prefix+size else{break}
            if size>0 {frames.append(Data(bytes.prefix(prefix+size)))}
            bytes.removeFirst(prefix+size)
        }
        return frames
    }
}

struct SecondConfigurationResponse {
    private(set) var runAppName:String?
    // Field 40, including an empty protobuf when started=false (standby).
    // Package and volume are optional state updates, never handshake requirements.
    mutating func parse(_ frame:Data)->Bool {
        let payload=Array(frame.drop(while:{$0>=128}).dropFirst())[...]
        if let name=RemotePackage.decode(payload) {runAppName=name}
        return RemotePackage.bytes(40,in:payload) != nil
    }
}

// Android TV Remote v2: RemoteMessage.ime_key_inject -> app_info -> app_package.
// Decode lengths before walking the message so a label containing byte 0x62
// cannot be mistaken for the package field.
enum RemotePackage {
    static func decode(_ payload:ArraySlice<UInt8>)->String? {
        var message=payload
        for field in [20,1,12] {
            guard let nested=bytes(field,in:message) else{return nil}
            message=nested
        }
        guard (1...255).contains(message.count) else{return nil}
        return String(bytes:message,encoding:.utf8)
    }
    fileprivate static func bytes(_ field:Int,in message:ArraySlice<UInt8>)->ArraySlice<UInt8>? {
        var rest=message
        func number()->Int? {
            var n=0
            for i in 0..<5 {
                guard let b=rest.popFirst() else{return nil}
                n |= Int(b & 127) << (7*i)
                if b<128 {return n}
            }
            return nil
        }
        while let tag=number() {
            let count:Int
            switch tag & 7 {
            case 0:
                for i in 0..<10 {
                    guard let b=rest.popFirst() else{return nil}
                    if b<128 {break}
                    if i==9 {return nil}
                }
                continue
            case 1:count=8
            case 2:
                guard let length=number(),length<=rest.count else{return nil}
                if tag >> 3 == field {return rest.prefix(length)}
                count=length
            case 5:count=4
            default:return nil
            }
            guard count<=rest.count else{return nil}
            rest=rest.dropFirst(count)
        }
        return nil
    }
}
