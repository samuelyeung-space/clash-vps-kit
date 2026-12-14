import AppKit
import SwiftUI
import Darwin

_ = umask(0o077)
let storage=FileStore(home:FileManager.default.homeDirectoryForCurrentUser)
let engine=Engine(fs:storage,rt:LocalRuntime(fs:storage))

// The only command line option is read-only. Installation is a foreground button.
if CommandLine.arguments.contains("--check") {
    do {
        let info=try engine.inspect()
        print("saved=\(info.hasProxy)  proxy=\(info.healthy)  route=\(info.current.route.rawValue)  restore=\(info.canRestore)")
        exit(0)
    } catch { print("check failed");exit(1) }
}
final class Controller:ObservableObject {
    @Published var status:Snapshot?
    @Published var busy=false
    @Published var message=""
    @Published var issue=false
    @Published var activity="正在检查本机服务…"
    func refresh(_ action:Action?=nil){
        guard !busy else {return}
        let before=status?.bytes
        if action != nil && before == nil {return}
        busy=true;issue=false;message=""
        activity = action == nil ? "检查文件服务和 7897 端口…" :
                  action == .restore ? "恢复原配置，正在检查服务…" : "连接文件服务并验证 7897 端口…"
        DispatchQueue.global(qos:.userInitiated).async {
            var result="",errorFlag=false
            var snap:Snapshot?
            if let act=action,let expected=before {
                do {result=try engine.apply(act,expected:expected)}
                catch {result=(error as? Failure)?.errorDescription ?? "无法完成操作，请检查文件服务和当前账户的权限。";errorFlag=true}
            }
            do {snap=try engine.inspect()}
            catch {
                if result.isEmpty {result=(error as? Failure)?.errorDescription ?? "无法读取当前用户的文件服务。"}
                errorFlag=true
            }
            let final=(snap,result,errorFlag)
            DispatchQueue.main.async {
                self.status=final.0;self.message=final.1;self.issue=final.2;self.busy=false
            }
        }
    }
}
struct Screen:View {
    @ObservedObject var model:Controller
    private var s:Snapshot? {model.status}
    let blue=Color(red:0.14,green:0.36,blue:0.86)
    let good=Color(red:0.07,green:0.56,blue:0.42)
    func row(_ icon:String,_ name:String,_ value:String,_ ok:Bool)->some View {
        HStack(spacing:12){
            Image(systemName:icon).foregroundStyle(.secondary).frame(width:20)
            Text(name).font(.system(size:14,weight:.medium))
            Spacer()
            Text(value).font(.system(size:13,weight:.medium)).foregroundStyle(ok ? good : Color.secondary)
            Circle().foregroundStyle(ok ? good : Color.secondary.opacity(0.45)).frame(width:8,height:8)
        }.frame(height:39)
    }
    var summary:String {
        if model.busy {return model.activity}
        if !model.message.isEmpty {return model.message}
        guard let st=s else {return "请检查此 Mac 上的文件服务。"}
        if st.hasProxy && !st.canRestore {return "已有代理设置，找不到匹配的备份。为保护现有配置，只提供检查功能。"}
        if !st.healthy {return st.canRestore ? "7897 暂不可用。打开 Clash 后刷新，或先连上 NordVPN，再恢复原配置。" : "请先打开 Clash 并确认 7897 端口可用，然后点刷新。"}
        if st.hasProxy {return st.current.route == .via ? "连接正常。只使用 NordVPN 时，请先连接 NordVPN，再点恢复原配置。" : "代理已保存。请重新连接文件服务，再检查端口。"}
        if !st.current.loaded {return "未找到已加载的文件服务，请先启动原服务。"}
        return "安装会备份配置并重载文件服务，连接会短暂中断。请等文件传输结束后再安装。"
    }
    var body:some View {
        VStack(alignment:.leading,spacing:18) {
            HStack(spacing:14) {
                Image(nsImage:NSApp.applicationIconImage).resizable().frame(width:60,height:60)
                VStack(alignment:.leading,spacing:5) {
                    Text("文件隧道助手").font(.system(size:23,weight:.bold))
                    Text("只让本机文件服务使用 Clash").font(.system(size:14)).foregroundStyle(.secondary)
                }
                Spacer()
                if model.busy { ProgressView().controlSize(.small) }
                else { Button(action:{model.refresh()}) { Image(systemName:"arrow.clockwise").font(.system(size:16)).padding(5) }.buttonStyle(.plain).help("刷新状态").accessibilityLabel("刷新状态") }
            }
            VStack(spacing:0) {
                row("network","Clash 端口",s.map{$0.healthy ? "7897 可访问 OpenAI" : "未通过测试"} ?? "待检查",s?.healthy == true)
                Divider()
                row("arrow.left.arrow.right","文件服务",s?.current.route.rawValue ?? "待检查",s?.current.route == .via)
                Divider()
                row("internaldrive","重启后使用",s.map{$0.hasProxy ? "Clash 7897" : "原网络设置"} ?? "待检查",s?.hasProxy == true)
            }.padding(.horizontal,16).padding(.vertical,5).background(.background,in:RoundedRectangle(cornerRadius:13)).overlay(RoundedRectangle(cornerRadius:13).stroke(Color.secondary.opacity(0.16)))
            HStack(alignment:.top,spacing:10) {
                Image(systemName:model.issue ? "exclamationmark.triangle.fill" : "info.circle.fill").foregroundStyle(model.issue ? Color.orange : blue)
                Text(summary).font(.system(size:13)).lineSpacing(3).fixedSize(horizontal:false,vertical:true)
                Spacer(minLength:0)
            }.frame(minHeight:50,alignment:.topLeading)
            Divider()
            HStack(spacing:10) {
                VStack(alignment:.leading,spacing:4) {
                    Text("不改变系统代理或登录项").font(.system(size:12,weight:.medium))
                    Text("使用时请保持 Clash 运行").font(.system(size:12)).foregroundStyle(.secondary)
                }
                Spacer()
                if s?.hasProxy == true {
                    Button("恢复原配置") {model.refresh(.restore)}.disabled(s?.canRestore != true)
                    if s?.current.route != .via {
                        Button("重新连接") {model.refresh(.reconnect)}.disabled(s?.healthy != true || s?.canRestore != true).buttonStyle(.borderedProminent)
                    } else { Button("完成"){NSApp.terminate(nil)}.buttonStyle(.borderedProminent) }
                } else {
                    Button("安装并验证") {model.refresh(.install)}.disabled(s?.healthy != true || s?.current.loaded != true).buttonStyle(.borderedProminent)
                }
            }.controlSize(.large).disabled(model.busy)
        }.padding(.horizontal,26).padding(.vertical,24).frame(width:520).background(Color(nsColor:.windowBackgroundColor))
    }
}
final class AppDelegate:NSObject,NSApplicationDelegate,NSWindowDelegate {
    var window:NSWindow!
    let model=Controller()
    func applicationDidFinishLaunching(_ notice:Notification) {
        let appMenu=NSMenu()
        let holder=NSMenuItem(); appMenu.addItem(holder)
        let main=NSMenu();main.addItem(withTitle:"退出文件隧道助手",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        holder.submenu=main;NSApp.mainMenu=appMenu
        let host=NSHostingController(rootView:Screen(model:model))
        window=NSWindow(contentViewController:host)
        window.styleMask=[.titled,.closable,.miniaturizable]
        window.title="Clash · 本机文件服务"
        window.delegate=self;window.isReleasedWhenClosed=false
        window.center();window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
        model.refresh()
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication)->Bool {true}
    func applicationShouldTerminate(_ sender:NSApplication)->NSApplication.TerminateReply {model.busy ? .terminateCancel:.terminateNow}
    func windowShouldClose(_ sender:NSWindow)->Bool {!model.busy}
}
let app=NSApplication.shared
let delegate=AppDelegate()
app.setActivationPolicy(.regular)
app.delegate=delegate
app.run()
