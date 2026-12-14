import Foundation
@main struct Probe {
    static func main() throws {
        _=umask(0o077)
        let fs=FileStore(home:FileManager.default.homeDirectoryForCurrentUser)
        let rt=LocalRuntime(fs:fs)
        let status=try Engine(fs:fs,rt:rt).inspect()
        print("original",!status.hasProxy,"live",status.current.route.rawValue,"api",status.healthy)
        if !status.hasProxy {
            let changed=try fs.patched(status.bytes)
            let new = try fs.decode(changed)
            let old = try fs.decode(status.bytes)
            print("updated only", Set(new.keys).union(old.keys).filter{!NSDictionary(dictionary:[ $0:old[$0] ?? NSNull() ]).isEqual(to:[$0:new[$0] ?? NSNull()])})
            print("equal roundtrip",try fs.patched(status.bytes)==changed)
        }
    }
}
