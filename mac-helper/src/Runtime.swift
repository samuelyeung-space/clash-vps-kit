import Foundation
import Darwin

struct LocalRuntime:Runtime {
    let fs:FileStore
    var domain:String { "gui/\(getuid())" }
    var target:String { domain+"/"+label }
    func delay(_ seconds:Double) { Thread.sleep(forTimeInterval:seconds) }
    // Only call fixed macOS utilities. Raw output stays in this process.
    private func run(_ exe:String, _ args:[String], _ seconds:Double=8) -> (Int32,String) {
        let p=Process(), pipe=Pipe()
        p.executableURL=URL(fileURLWithPath:exe)
        p.arguments=args
        p.environment=["PATH":"/usr/bin:/usr/sbin:/bin:/sbin","HOME":fs.home.path,"LC_ALL":"C"]
        p.standardOutput=pipe
        p.standardInput=FileHandle.nullDevice
        p.standardError=FileHandle.nullDevice
        do { try p.run() } catch { return (126,"") }
        DispatchQueue.global().asyncAfter(deadline:.now()+seconds) {
            if p.isRunning { p.terminate() }
        }
        let data=pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus,String(decoding:data,as:UTF8.self))
    }
    func state() throws -> Live {
        let (rc,text)=run("/bin/launchctl",["print",target])
        if rc==113 || rc==3 { return Live(loaded:false) }
        try require(rc==0,"无法确认文件服务的状态。")
        let rows=text.components(separatedBy:"\n").map{$0.trimmingCharacters(in:.whitespaces)}
        try require(rows.contains("path = "+fs.plist.path),"运行中的服务来自其他路径，操作已停止。")
        guard let row=rows.first(where:{$0.hasPrefix("pid = ")}),let pid=Int(row.dropFirst(6)),pid>0
        else { return Live(loaded:true) }
        let (_,s)=run("/usr/sbin/lsof",["+c","0","-nP","-a","-p",String(pid),"-iTCP","-sTCP:ESTABLISHED","-Fcn"])
        let lines=s.components(separatedBy:"\n")
        let good=lines.contains("ctunnel-client") && lines.contains("p"+String(pid))
        let via=good && lines.contains(where:{$0.hasPrefix("n") && ($0.hasSuffix("->127.0.0.1:7897") || $0.hasSuffix("->[::1]:7897"))})
        let remote=good && lines.contains(where:{$0.hasPrefix("n") && $0.hasSuffix(":443")})
        return Live(loaded:true,pid:pid,route:via ? .via : remote ? .outside : .idle)
    }
    func proxyOK() -> Bool {
        let (rc,text)=run("/usr/bin/curl",["-q","--silent","--connect-timeout","4","--max-time","7",
            "--proxy",proxy,"--noproxy","","--proto","=https","--output","/dev/null","-w","%{http_code}",
            "https://api.openai.com/v1/models"],9)
        return rc==0 && text=="401"
    }
    func bootout() throws {
        let (rc,_)=run("/bin/launchctl",["bootout",target],18)
        try require(rc==0,"不能停止当前账户的文件服务。")
    }
    func bootstrap() throws {
        let (rc,_)=run("/bin/launchctl",["bootstrap",domain,fs.plist.path],18)
        try require(rc==0,"无法重新载入文件服务。")
    }
}
