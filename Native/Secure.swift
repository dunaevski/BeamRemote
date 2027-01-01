import Foundation
import Security
#if !WIDGET
import CryptoKit
import CommonCrypto
import ItsytvCore
#endif

enum BeamError:LocalizedError {
    case message(String)
    var errorDescription:String? { switch self {case .message(let s): return s} }
}
enum Vault {
    static func remove(_ name:String){ SecItemDelete(query(name) as CFDictionary) }
    static func query(_ name:String)->[String:Any] {
        [kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:"Beam2",kSecAttrAccount as String:name]
    }
    static func read(_ name:String)throws -> Data? {
        var q=query(name); q[kSecReturnData as String]=true
        var item:CFTypeRef?
        let status=SecItemCopyMatching(q as CFDictionary,&item)
        if status==errSecItemNotFound {return nil}
        guard status==errSecSuccess,let d=item as? Data else {throw BeamError.message("Разблокируйте iPhone для доступа к Связке ключей")}
        return d
    }
    static func write(_ d:Data,_ name:String)throws {
        var q=query(name)
        let attrs=[kSecValueData as String:d]
        var status=SecItemUpdate(q as CFDictionary,attrs as CFDictionary)
        if status==errSecItemNotFound {
            q[kSecAttrAccessible as String]=kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            q[kSecValueData as String]=d
            status=SecItemAdd(q as CFDictionary,nil)
        }
        guard status==errSecSuccess else{throw BeamError.message("Не удалось сохранить данные в Связке ключей")}
    }
    static func random(_ n:Int)throws->Data {
        var bytes=[UInt8](repeating:0,count:n)
        guard SecRandomCopyBytes(kSecRandomDefault,n,&bytes)==errSecSuccess else { throw BeamError.message("Генератор ключей недоступен") }
        return Data(bytes)
    }
}

#if !WIDGET
// Store one RSA client identity on the phone. Security signs the X.509 TBSCertificate.
struct TVIdentity:Codable {
    let key:Data
    let certificate:Data
    static let failure=BeamError.message("Не удалось подготовить сертификат Android TV")
    static func legacy(_ data:Data)throws->TVIdentity {
        var items:CFArray?
        let options=[kSecImportExportPassphrase as String:"Beam-local"]
        guard SecPKCS12Import(data as CFData,options as CFDictionary,&items)==errSecSuccess,
              let rows=items as? [[String:Any]],let item=rows.first?[kSecImportItemIdentity as String],
              CFGetTypeID(item as CFTypeRef)==SecIdentityGetTypeID() else{throw failure}
        let identity=item as! SecIdentity
        var key:SecKey?,cert:SecCertificate?
        guard SecIdentityCopyPrivateKey(identity,&key)==errSecSuccess,let key,
              SecIdentityCopyCertificate(identity,&cert)==errSecSuccess,let cert,
              let raw=SecKeyCopyExternalRepresentation(key,nil) as Data? else{throw failure}
        return TVIdentity(key:raw,certificate:SecCertificateCopyData(cert) as Data)
    }
    static func generate()throws->TVIdentity {
        let attrs:[String:Any]=[kSecAttrKeyType as String:kSecAttrKeyTypeRSA,kSecAttrKeySizeInBits as String:2048]
        guard let key=SecKeyCreateRandomKey(attrs as CFDictionary,nil),
              let pub=SecKeyCopyPublicKey(key),let publicData=SecKeyCopyExternalRepresentation(pub,nil) as Data?,
              let raw=SecKeyCopyExternalRepresentation(key,nil) as Data? else{throw failure}
        func der(_ tag:UInt8,_ body:Data)->Data {
            let n=body.count
            let length:[UInt8] = n<128 ? [UInt8(n)] : n<256 ? [129,UInt8(n)] : [130,UInt8(n>>8),UInt8(n&255)]
            return Data([tag]+length)+body
        }
        let algorithm=Data([48,13,6,9,42,134,72,134,247,13,1,1,11,5,0])
        let rsa=Data([48,13,6,9,42,134,72,134,247,13,1,1,1,5,0])
        let name=der(48,der(49,der(48,Data([6,3,85,4,3])+der(12,Data("Beam".utf8)))))
        let dates=der(48,der(23,Data("240101000000Z".utf8))+der(23,Data("491231235959Z".utf8)))
        let serial=der(2,Data([1]) + (try Vault.random(15)))
        let info=der(48,rsa+der(3,Data([0])+publicData))
        let tbs=der(48,serial+algorithm+name+dates+name+info)
        guard let sig=SecKeyCreateSignature(key,.rsaSignatureMessagePKCS1v15SHA256,tbs as CFData,nil) as Data? else{throw failure}
        return TVIdentity(key:raw,certificate:der(48,tbs+algorithm+der(3,Data([0])+sig)))
    }
    static func load()throws->TVIdentity {
        if let data=try Vault.read("identity"){return try JSONDecoder().decode(Self.self,from:data)}
        let id=try generate()
        try Vault.write(JSONEncoder().encode(id),"identity")
        return id
    }
    func install()throws->(SecIdentity,SecKey) {
        let attrs:[String:Any]=[kSecAttrKeyType as String:kSecAttrKeyTypeRSA,kSecAttrKeyClass as String:kSecAttrKeyClassPrivate]
        guard let priv=SecKeyCreateWithData(key as CFData,attrs as CFDictionary,nil),
              let cert=SecCertificateCreateWithData(nil,certificate as CFData),let pub=SecCertificateCopyKey(cert) else {throw Self.failure}
        for (klass,item) in [(kSecClassKey,priv as CFTypeRef),(kSecClassCertificate,cert as CFTypeRef)] {
            let q:[String:Any]=[kSecClass as String:klass,kSecValueRef as String:item,kSecAttrAccessible as String:kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
            let rc=SecItemAdd(q as CFDictionary,nil)
            guard rc==errSecSuccess || rc==errSecDuplicateItem else{throw Self.failure}
        }
        let q:[String:Any]=[kSecClass as String:kSecClassIdentity,kSecReturnRef as String:true,kSecMatchLimit as String:kSecMatchLimitAll]
        var found:CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary,&found)==errSecSuccess,let identities=found as? [SecIdentity] else{throw Self.failure}
        for identity in identities {
            var c:SecCertificate?
            if SecIdentityCopyCertificate(identity,&c)==errSecSuccess,let c,SecCertificateCopyData(c) as Data == certificate { return (identity,pub) }
        }
        throw Self.failure
    }
}

struct Backup:Codable {
    var house:House
    var identity:Data?
    var codes:[String:Data]
    var apple:[String:HAPCredentials]
    init(_ house:House)throws {
        self.house=house; identity=try Vault.read("identity"); codes=[:]; apple=[:]
        for d in house.rooms.flatMap(\.devices) {
            if d.helper {codes[d.id.uuidString]=try Vault.read(d.id.uuidString)}
            if d.kind == .apple && !d.appleID.isEmpty {apple[d.appleID]=KeychainStorage.load(for:d.appleID,allowNameFallback:false)}
        }
    }
    static func derive(_ password:String,_ salt:Data)throws->SymmetricKey {
        guard password.count>=10 else{throw BeamError.message("Пароль должен содержать минимум 10 символов")}
        var key=[UInt8](repeating:0,count:32)
        let result=password.withCString { ptr in salt.withUnsafeBytes { bytes in
            CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2),ptr,password.utf8.count,bytes.bindMemory(to:UInt8.self).baseAddress,salt.count,CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),600000,&key,32)
        }}
        guard result==0 else{throw BeamError.message("Ошибка защиты копии")}
        return SymmetricKey(data:key)
    }
    func seal(_ password:String)throws->Data {
        let salt=try Vault.random(16)
        let box=try AES.GCM.seal(JSONEncoder().encode(self),using:Self.derive(password,salt))
        guard let data=box.combined else{throw TVIdentity.failure}
        return Data("BEAM2".utf8)+salt+data
    }
    static func open(_ data:Data,_ password:String)throws->Backup {
        guard data.count>=49,data.starts(with:Data("BEAM2".utf8)) else{throw BeamError.message("Неверный формат копии")}
        let key=try derive(password,data.subdata(in:5..<21))
        let plain=try AES.GCM.open(AES.GCM.SealedBox(combined:Data(data.dropFirst(21))),using:key)
        let b=try JSONDecoder().decode(Self.self,from:plain)
        guard b.house.valid else{throw BeamError.message("Повреждённые настройки")}
        return b
    }
    func restore()throws {
        if let identity {
            _=try JSONDecoder().decode(TVIdentity.self,from:identity).install()
            try Vault.write(identity,"identity")
        }
        for d in house.rooms.flatMap(\.devices) {
            if d.helper,let code=codes[d.id.uuidString],code.count==16{try Vault.write(code,d.id.uuidString)}
            if d.kind == .apple,let credential=apple[d.appleID]{try KeychainStorage.save(credentials:credential,for:d.appleID)}
        }
    }
}

#endif
