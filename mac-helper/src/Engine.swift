import Foundation
import Darwin
import CryptoKit

let label = "com.localcomputer.mcp-tunnel"
let key = "CONTROL_PLANE_HTTP_PROXY"
let proxy = "http://127.0.0.1:7897"
typealias Plist = [String:Any]
struct Failure: LocalizedError {
    let errorDescription:String?
    init(_ text:String) { errorDescription=text }
}
func require(_ pass:Bool, _ msg:String) throws {
    if !pass { throw Failure(msg) }
}
func digest(_ data:Data) -> String {
    SHA256.hash(data:data).map { String(format:"%02x",$0) }.joined()
}
enum Route: String {
    case via = "已连 Clash 7897", outside = "使用其他连接", idle = "正在等待连接", down = "服务未运行"
}
struct Live {
    var loaded: Bool
    var pid = 0
    var route: Route = .down
}
protocol Runtime {
    func state() throws -> Live
    func proxyOK() -> Bool
    func bootout() throws
    func bootstrap() throws
    func delay(_ seconds: Double)
}

struct FileStore {
    let home: URL
    var agents:URL { home.appendingPathComponent("Library/LaunchAgents") }
    var plist:URL { agents.appendingPathComponent(label+".plist") }
    var folder:URL { home.appendingPathComponent("Library/Application Support/ClashTunnelSetup") }
    var support:URL { home.appendingPathComponent("Library/Application Support/LocalComputerMCP") }
    var manager: FileManager { FileManager.default }

    func secure(_ url:URL, dir:Bool = false) throws {
        var st = stat()
        let ok = lstat(url.path, &st) == 0 && st.st_uid == getuid() &&
            (st.st_mode & S_IFMT) == (dir ? S_IFDIR : S_IFREG) &&
            (dir ? (st.st_mode & 0o022) == 0 : (st.st_nlink == 1 && (st.st_mode & 0o7777) == 0o600))
        try require(ok, "找不到预期的服务文件，或文件所有者、权限异常。未覆盖文件。")
    }
    func read() throws -> Data {
        try require(getuid() != 0 && geteuid() == getuid(), "请使用普通 Mac 登录账户打开。")
        try secure(agents,dir:true)
        try secure(plist)
        let data=try Data(contentsOf:plist)
        try require(data.count < 65536, "配置大小异常，已停止。")
        _ = try decode(data)
        return data
    }
    func decode(_ data:Data) throws -> Plist {
        guard let v = try PropertyListSerialization.propertyList(from:data,options:[],format:nil) as? Plist,
              v["Label"] as? String == label, v["Program"] == nil,
              let args = v["ProgramArguments"] as? [String], args.count == 2,
              v["WorkingDirectory"] as? String == support.path,
              args[0].hasPrefix(support.path+"/releases/"), args[0].hasSuffix("/venv/bin/python"),
              URL(fileURLWithPath:args[0]).standardizedFileURL.path == args[0],
              URL(fileURLWithPath:args[1]).deletingLastPathComponent().path == support.path,
              args[1].hasPrefix(support.path+"/run-tunnel-"), args[1].hasSuffix(".py"),
              v["KeepAlive"] as? Bool == true, v["RunAtLoad"] as? Bool == true,
              v["EnvironmentVariables"] == nil || v["EnvironmentVariables"] is [String:String]
        else { throw Failure("本机文件服务的启动方式已改变，当前版本不适用。") }
        try require(manager.isExecutableFile(atPath:args[0]) && manager.isReadableFile(atPath:args[1]),
                    "文件服务程序缺失。请先修复原本的文件服务。")
        return v
    }
    func setting(_ data:Data) throws -> String? {
        (try decode(data)["EnvironmentVariables"] as? [String:String])?[key]
    }
    func patched(_ data:Data) throws -> Data {
        var v=try decode(data)
        var env=v["EnvironmentVariables"] as? [String:String] ?? [:]
        try require(env[key] == nil, "已有专用代理设置，不会覆盖。")
        env[key]=proxy
        v["EnvironmentVariables"]=env
        let new=try PropertyListSerialization.data(fromPropertyList:v,format:.xml,options:0)
        let valid=try decode(new)
        try require((valid as NSDictionary).isEqual(to:v), "新配置未通过校验。")
        return new
    }
    func backupURL(_ installed:Data) -> URL {
        folder.appendingPathComponent("original-"+digest(installed)+".backup")
    }
    func saveBackup(_ original:Data, for installed:Data) throws {
        if !manager.fileExists(atPath:folder.path) {
            try manager.createDirectory(at:folder,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        }
        try secure(folder,dir:true)
        let dest=backupURL(installed)
        if !manager.fileExists(atPath:dest.path) {
            try original.write(to:dest,options:.withoutOverwriting)
        }
        let verified=try restoreBytes(for:installed)
        try require(verified==original, "备份与当前文件不一致，未改动。")
    }
    func restoreBytes(for installed:Data) throws -> Data {
        let b=backupURL(installed)
        try require(manager.fileExists(atPath:b.path), "没有与本次设置匹配的备份。为保留外部更新，已停止。")
        try secure(folder,dir:true)
        try secure(b)
        let data=try Data(contentsOf:b)
        let rebuilt=try patched(data)
        try require(rebuilt == installed, "备份校验失败，不能覆盖当前配置。")
        return data
    }
    func exchange(_ expected:Data, _ new:Data) throws {
        _=try decode(new)
        let temp=agents.appendingPathComponent(".clash-tunnel-"+UUID().uuidString+".tmp")
        defer { try? manager.removeItem(at:temp) }
        try new.write(to:temp, options:.withoutOverwriting)
        try secure(temp)
        let bytes=try Data(contentsOf:temp)
        let live=try read()
        try require(bytes==new && live==expected,"文件已被其他程序修改，操作已停止。")
        guard rename(temp.path,plist.path)==0 else { throw Failure("系统未允许更改当前用户的文件服务。") }
    }
}
struct Snapshot {
    let bytes:Data
    let current:Live
    let hasProxy:Bool
    let canRestore:Bool
    let healthy:Bool
}
enum Action { case install, restore, reconnect }
struct Engine {
    let fs:FileStore
    let rt:Runtime
    func inspect() throws -> Snapshot {
        let bytes=try fs.read()
        let value=try fs.setting(bytes)
        try require(value==nil || value==proxy,"已存在其他专用代理，已保留原设置。")
        let current=try rt.state()
        let canRestore=value==proxy && (try? fs.restoreBytes(for:bytes)) != nil
        return Snapshot(bytes:bytes,current:current,hasProxy:value==proxy,canRestore:canRestore,healthy:rt.proxyOK())
    }
    func stop() throws {
        if try rt.state().loaded {
            try rt.bootout()
            for _ in 0..<30 {
                if try !rt.state().loaded { return }
                rt.delay(0.2)
            }
            throw Failure("旧服务仍在运行。")
        }
    }
    func reload() throws {
        try stop()
        try rt.bootstrap()
    }
    func stable(via:Bool) -> Bool {
        var last=0, count=0
        for _ in 0..<24 {
            rt.delay(0.8)
            if let s=try? rt.state(),s.loaded,s.pid>0,(!via || s.route == .via) {
                count = s.pid == last ? count+1 : 1
                last=s.pid
                if count>=4 { return true }
            } else { count=0 }
        }
        return false
    }
    func apply(_ action:Action, expected:Data) throws -> String {
        let before=try fs.read()
        try require(before==expected, "配置刚刚发生变化，请刷新后重试。")
        let prev=try rt.state()
        let was=try fs.setting(before)
        var after=before
        switch action {
        case .install:
            try require(was==nil && prev.loaded, "请先启动原有文件服务，或刷新查看现有设置。")
            try require(rt.proxyOK(), "Clash 7897 未通过 HTTPS 测试。请先打开 Clash 并检查节点。")
            after=try fs.patched(before)
            try fs.saveBackup(before,for:after)
        case .restore:
            try require(was==proxy,"当前没有可恢复的专用设置。")
            after=try fs.restoreBytes(for:before)
        case .reconnect:
            try require(was==proxy && rt.proxyOK(), "请确认本机 7897 可用。")
            _=try fs.restoreBytes(for:before)
        }
        if before != after { try fs.exchange(before,after) }
        var attemptedStop=false
        do {
            let saved=try fs.read()
            try require(saved==after,"配置已被更改。")
            attemptedStop=true
            try reload()
            let ok=stable(via:action != .restore)
            try require(ok && (action == .restore || rt.proxyOK()), "服务未通过重连检查。")
            let final=try fs.read()
            try require(final==after, "检测到同时发生的配置变更。")
            if action == .restore {
                return "已恢复原配置，文件进程已运行。请在对话中验证能否读取文件。"
            }
            return "设置已保存。文件进程已连接 Clash 7897。请回到对话中验证文件读取。"
        } catch {
            guard let now=try? fs.read(), now==after else {
                throw Failure("检测到其他程序改动或读取失败。已停止覆盖，请检查原文件服务。")
            }
            if before != after {
                do { try fs.exchange(after,before) }
                catch { throw Failure("恢复未完成。备份留在当前账户的 ClashTunnelSetup 文件夹，请保留此窗口。") }
            }
            var recovered = !attemptedStop
            if attemptedStop {
                do {
                    if prev.loaded {
                        let nowLive=try rt.state()
                        if nowLive.loaded && nowLive.pid==prev.pid && prev.pid>0 {
                            recovered=true
                        } else {
                            try reload()
                            recovered=stable(via:was==proxy)
                        }
                    } else { try stop(); recovered=true }
                } catch { recovered=false }
            }
            throw Failure("操作未完成，已保留操作前的磁盘配置。" +
                          (recovered ? "请检查实际文件连接，原临时设置可能已失效。" : "服务未确认恢复，请检查原服务或重新登录 Mac。"))
        }
    }
}
