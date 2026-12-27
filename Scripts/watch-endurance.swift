import AppKit
import Foundation

let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory:true)
let minutes = [5,15,30,60]
let models = ["small","large-v3-v20240930_turbo_632MB"]
let names = ["Whisper Small","Whisper Turbo"]
func clock(_ t:Double)->String {
    let n = max(0,Int(t))
    return String(format:"%02d:%02d:%02d",n/3600,n/60%60,n%60)
}
func writer(_ file:URL)->String? {
    let p = Process(), pipe = Pipe()
    p.executableURL = URL(fileURLWithPath:"/usr/sbin/lsof")
    p.arguments = ["-t",file.path]
    p.standardOutput = pipe
    p.standardError = FileHandle.nullDevice
    do {try p.run()} catch {return nil}
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return String(decoding:data,as:UTF8.self).split(separator:"\n").first.map(String.init)
}
func snapshot()->(String,String,Double,String) {
    var rows = [String](), title = "No active test detected", detail = "Only saved checkpoints count as completed.", fraction = 0.0
    var total = 0
    for (idx,model) in models.enumerated() {
        let base = root.appendingPathComponent("openai_whisper-"+model+"-paced")
        let log = base.appendingPathExtension("log")
        let file = base.appendingPathExtension("json")
        let data = (try? Data(contentsOf:file)) ?? Data()
        let report = (try? JSONSerialization.jsonObject(with:data)) as? [String:Any]
        let fixtures = report?["fixtures"] as? [[String:Any]] ?? []
        let done = fixtures.filter{$0["experiment"] as? String == "I"}
        let ids = done.compactMap{$0["id"] as? String}
        let line = (try? String(contentsOf:log,encoding:.utf8))?.split(separator:"\n").last.map(String.init) ?? ""
        let pid = writer(log)
        var cells = [String]()
        for m in minutes {
            let id = "I-endurance-\(m)m"
            if ids.contains(id) { total += 1; cells.append("✓ \(m)m"); continue }
            let active = line == "Running "+id && pid != nil
            cells.append((active ? "▶ " : "○ ")+"\(m)m")
            if active, let pid {
                title = names[idx]+"  ·  \(m) min  ·  PID "+pid
                let ratio = done.last?["realTimeFactor"] as? Double ?? 1.04
                let start = (try? (done.isEmpty ? log : file).resourceValues(forKeys:[.contentModificationDateKey]))?.contentModificationDate
                let t = max(0,-(start ?? Date()).timeIntervalSinceNow)
                let duration = Double(m)*60*ratio
                fraction = min(0.99,t/duration)
                detail = t >= duration ? "Past estimate • waiting for a saved result" : "Estimated \(Int(fraction*100))%   •   \(clock(t)) elapsed   •   ~\(clock(duration-t)) left"
            }
        }
        rows.append(names[idx]+"    "+cells.joined(separator:"     "))
    }
    if total == 8 { title = "All eight results saved"; fraction = 1 }
    return (title,detail,fraction,rows.joined(separator:"\n\n"))
}
if CommandLine.arguments.contains("--status") {print(snapshot());exit(0)}
let app = NSApplication.shared
app.setActivationPolicy(.regular)
let win = NSWindow(contentRect:NSRect(x:0,y:0,width:530,height:255),styleMask:[.titled,.closable,.miniaturizable],backing:.buffered,defer:false)
win.title = "Oats AI-Notepad  •  Endurance monitor"
win.isReleasedWhenClosed = false
func label(_ y:Int,_ height:Int,_ size:CGFloat)->NSTextField {
    let l = NSTextField(labelWithString:"")
    l.frame = NSRect(x:22,y:y,width:490,height:height)
    l.font = NSFont.monospacedSystemFont(ofSize:size,weight:.medium)
    l.maximumNumberOfLines = 4
    win.contentView!.addSubview(l)
    return l
}
let title = label(203,28,18), detail = label(148,23,13), rows = label(64,67,14), footer = label(8,48,11)
let bar = NSProgressIndicator(frame:NSRect(x:22,y:181,width:480,height:14))
bar.isIndeterminate = false
bar.maxValue = 1
win.contentView!.addSubview(bar)
footer.textColor = .secondaryLabelColor
func refresh(){
    let s = snapshot()
    title.stringValue = s.0; detail.stringValue = s.1; bar.doubleValue = s.2; rows.stringValue = s.3
    footer.stringValue = "✓ Saved    ▶ Log open    ○ Pending      "+DateFormatter.localizedString(from:Date(),dateStyle:.none,timeStyle:.medium)+"\nElapsed-time estimate only. Audio progress is not reported.\nClosing this window leaves the tests running."
}
refresh()
_ = Timer.scheduledTimer(withTimeInterval:5,repeats:true){_ in refresh()}
_ = NotificationCenter.default.addObserver(forName:NSWindow.willCloseNotification,object:win,queue:.main){_ in app.terminate(nil)}
win.center();win.makeKeyAndOrderFront(nil);app.activate(ignoringOtherApps:true);app.run()
