import Foundation
import Darwin
final class Mock:Runtime {
    let store:FileStore
    var loaded=true, via=true, good=true, failStart=0, failStop=false
    var fakeLoss=false, boots=0, stops=0, pid=117
    var onCheck:(()->Void)?
    init(_ fs:FileStore) { store=fs }
    func proxyOK() -> Bool { onCheck?();return good }
    func state() throws -> Live {
        Live(loaded:loaded,pid:loaded ? pid:0,route:loaded ? (via ? .via:.outside) : .down)
    }
    func bootout() throws {
        stops+=1
        if failStop {throw Failure("blocked")}
        loaded=false
    }
    func bootstrap() throws {
        boots+=1
        if failStart==boots { throw Failure("failed") }
        loaded=true
        pid+=1
        via = try store.setting(store.read())==proxy && !fakeLoss
    }
    func delay(_ seconds:Double) {}
}
func check(_ success:Bool,_ str:String) throws {
    if !success {throw Failure("FAILED "+str)}
    print("PASS",str)
}
func denied(_ f:()throws->Void) -> Bool {
    do {try f();return false} catch {return true}
}
@main struct Tests {
    static func main() throws {
        _=umask(0o077)
        let dir=URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent("build/test-"+UUID().uuidString)
        let fs=FileStore(home:dir)
        let fm=FileManager.default
        defer {try? fm.removeItem(at:dir)}
        let py=fs.support.appendingPathComponent("releases/fake/venv/bin/python")
        let script=fs.support.appendingPathComponent("run-tunnel-test.py")
        for d in [fs.agents,py.deletingLastPathComponent()] {try fm.createDirectory(at:d,withIntermediateDirectories:true)}
        try Data().write(to:py)
        _=chmod(py.path,0o700)
        try Data().write(to:script)
        let sample:Plist=["Label":label,"KeepAlive":true,"RunAtLoad":true,"WorkingDirectory":fs.support.path,"ProgramArguments":[py.path,script.path],"EnvironmentVariables":["UNRELATED":"keep"],"ThrottleInterval":15]
        func xml(_ v:Plist) throws -> Data { try PropertyListSerialization.data(fromPropertyList:v,format:.xml,options:0) }
        let original=try xml(sample)
        try original.write(to:fs.plist)
        let mock=Mock(fs)
        let core=Engine(fs:fs,rt:mock)
        let info=try core.inspect()
        try check(!info.hasProxy && info.current.route == .via && mock.stops==0,"temporary versus persistent")
        mock.good=false
        try check(denied{_=try core.apply(.install,expected:original)} && mock.stops==0,"proxy offline leaves original untouched")
        mock.good=true
        try check(denied{_=try core.apply(.install,expected:Data())},"stale snapshot")
        _=try core.apply(.install,expected:original)
        let after=try fs.read()
        let env=try fs.decode(after)["EnvironmentVariables"] as? [String:String]
        try check(env==["UNRELATED":"keep",key:proxy] && mock.boots==1 && mock.via,"install and preserve other settings")
        try check(try fs.restoreBytes(for:after)==original,"exact protected backup")
        try check(denied{_=try core.apply(.install,expected:after)} && mock.boots==1,"no repeated installation")
        try mock.bootout(); try mock.bootstrap()
        try check(mock.via,"simulated next launch uses saved setting")
        _=try core.apply(.reconnect,expected:after)
        try check(try fs.read()==after,"reconnect leaves disk unchanged")
        var updated=try fs.decode(after)
        updated["ThrottleInterval"]=28
        let other=try xml(updated)
        try other.write(to:fs.plist)
        try check(denied{_=try core.apply(.restore,expected:other)},"refuse overwriting outside update")
        try after.write(to:fs.plist)
        mock.good=false
        _=try core.apply(.restore,expected:after)
        try check(try fs.read()==original && !mock.via,"restore without Clash")
        mock.good=true
        mock.failStart=mock.boots+1
        let blocked=denied{_=try core.apply(.install,expected:original)}
        try check(try fs.read()==original && blocked && mock.loaded,"start failure recovery")
        mock.fakeLoss=true
        let failed=denied{_=try core.apply(.install,expected:original)}
        try check(try fs.read()==original && failed && mock.loaded,"unverified route rolls back")
        mock.fakeLoss=false
        let oldStops=mock.stops
        mock.failStop=true
        let hang=denied{_=try core.apply(.install,expected:original)}
        try check(try fs.read()==original && hang && mock.loaded,"stop failure recovery")
        try check(mock.stops==oldStops+1,"no retry when original service is still running")
        mock.failStop=false
        try Data("invalid".utf8).write(to:fs.backupURL(after))
        try check(denied{_=try core.apply(.install,expected:original)},"damaged backup rejected")
        try original.write(to:fs.backupURL(after))
        var conflict=sample
        conflict["EnvironmentVariables"]=[key:"http://127.0.0.1:9999"]
        let conf=try xml(conflict)
        try conf.write(to:fs.plist)
        try check(denied{_=try core.apply(.install,expected:conf)},"foreign proxy protected")
        try original.write(to:fs.plist)
        mock.onCheck={try? conf.write(to:fs.plist)}
        let altered=denied{_=try core.apply(.install,expected:original)}
        try check(try fs.read()==conf && altered,"concurrent update protected")
        mock.onCheck=nil
        try original.write(to:fs.plist)
        _=chmod(fs.plist.path,0o666)
        try check(denied{_=try fs.read()},"insecure permissions rejected")
        try fm.removeItem(at:fs.plist)
        try fm.createSymbolicLink(at:fs.plist,withDestinationURL:fs.backupURL(after))
        try check(denied{_=try fs.read()},"symlink rejected")
    }
}
