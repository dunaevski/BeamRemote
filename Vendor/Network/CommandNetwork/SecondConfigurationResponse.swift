//
//  SecondConfigurationResponse.swift
//  
//
//  Created by Roman Odyshew on 15.10.2023.
//

import Foundation

struct SecondConfigurationResponse {
    private(set) var powerPart = false
    private(set) var currentAppPart = false
    private(set) var volumeLevelPart = false
    
    private(set) var runAppName: String?
    
    var modelName: String = ""
    var readyFullResponse: Bool {
        return powerPart && currentAppPart && volumeLevelPart
    }

    mutating func parse(_ data: Data) -> Bool {
        let dataArray = Array(data)
        return parse(dataArray)
    }
    
    // The data arrives in portions in arbitrary order, and we attempt to parse parts related to the current state of power,
    // the currently running application, and the volume level
    mutating func parse(_ data: [UInt8]) -> Bool {
        var result: Bool = false
        
        if !powerPart {
            powerPart = parsePowerPart(data)
            result = powerPart
        }
        
        if !currentAppPart {
            runAppName = parseCurrentApp(data)
            currentAppPart = runAppName != nil
            result = result || currentAppPart
        }
        
        if !volumeLevelPart {
            volumeLevelPart = VolumeLevel(data) != nil
            result = result || volumeLevelPart
        }
        
        return result
    }
    
    // incoming data format: [5, 194, 2, 2, 8, <unknown|0/1>]
    private func parsePowerPart(_ data: [UInt8]) -> Bool {
        let pattern: [UInt8] = [194, 2, 2, 8]
        
        guard data.count >= pattern.count else {
            return false
        }
        
        guard let index = data.firstIndex(of: 194) else {
            return false
        }
        
        let powerPartLength = index + pattern.count
        guard powerPartLength <= data.count else {
            return false
        }
        
        if Array(data[index..<powerPartLength]) == pattern {
            return true
        }
        
        return false
    }
    
    // incoming data format: [data_length, 162, 1, sub_length, 10, sub_length, 98, runing_app_name_length, runing_app_name_string]
    // For example: [16, 162, 1, 13, 10, 11, 98, 9, 99, 111, 109, 46, 118, 107, 46, 116, 118]
    private func parseCurrentApp(_ data: [UInt8]) -> String? {
        guard let index = data.firstIndex(of: 162), index > 0 else {
            return nil
        }
        
        let length = Int(data[index - 1])
        if length < 7 {
            return nil
        }
        
        if data.count < index + length {
            return nil
        }
        
        guard data.indices.contains(index + 1), data[index + 1] == 1,
              data.indices.contains(index + 3), data[index + 3] == 10 else {
            return nil
        }
        
        guard var index = data.firstIndex(of: 98), data.indices.contains(index + 1) else {
            return nil
        }
        
        index += 1
        let appNameLength = Int(data[index])
        if data.count <= index + appNameLength {
            return nil
        }
        
        index += 1
        let appNameArray = data[index..<index + appNameLength]
        return String(data: Data(appNameArray), encoding: .utf8)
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
    private static func bytes(_ field:Int,in message:ArraySlice<UInt8>)->ArraySlice<UInt8>? {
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
