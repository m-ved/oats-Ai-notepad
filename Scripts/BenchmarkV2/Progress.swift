import AppKit
import Combine
import Darwin
import SwiftUI

private struct Entry: Decodable {
    struct Attempt: Decodable { let directory: String; let start: Double }
    let model, fixture, experiment, state: String
    let eligibleSeconds: Double?
    let attempts: [Attempt]
}
private struct Ledger: Decodable { let entries: [Entry] }
private struct Sample: Decodable {
    let phase: String
    let heartbeat, elapsed, processed, total: Double
    let etaSeconds, throughput, rtf, cpu, memoryMB, lastInference: Double?
    let thermal, backlog, drops: Int
}
private func duration(_ seconds: Double) -> String {
    let n = max(0, Int(seconds))
    return String(format: "%d:%02d:%02d", n/3600, n/60%60, n%60)
}
private func number(_ v: Double?, _ unit: String) -> String {
    v.map { String(format: "%.1f", $0) + unit } ?? "—"
}
private func clockTime(_ seconds: Double?) -> String {
    seconds.map { Date(timeIntervalSince1970: $0).formatted(date: .omitted, time: .standard) } ?? "—"
}
private func writerActive(_ dir: URL) -> Bool {
    let fd = open(dir.appendingPathComponent("writer.lock").path, O_RDONLY)
    guard fd >= 0 else { return false }
    defer { close(fd) }
    if flock(fd, LOCK_SH | LOCK_NB) == 0 { flock(fd, LOCK_UN); return false }
    return errno == EWOULDBLOCK
}

private struct ProgressScreen: View {
    let root: URL
    @State private var entries = [Entry]()
    @State private var ledgerModified: Date?
    @State private var sample: Sample?
    @State private var showFixtures = false
    @State private var writer = false
    @State private var readError: String?
    let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    var active: Entry? { entries.first { $0.state == "Running" } }
    var stale: Bool { sample.map { Date().timeIntervalSince1970 - $0.heartbeat > 5 } ?? false }
    var state: String {
        if let readError { return readError }
        if active != nil {
            if !writer { return "Interrupted" }
            if stale || (sample == nil && Date().timeIntervalSince1970 - (active?.attempts.last?.start ?? Date().timeIntervalSince1970) > 30) {
                return "Potentially stalled"
            }
            return sample?.phase ?? "Running"
        }
        if entries.isEmpty { return "Waiting for run" }
        if entries.allSatisfy({ $0.state == "Completed" }) { return "Completed" }
        if entries.contains(where: { $0.state == "Failed" }) { return "Failed" }
        return writer ? "Running" : "Interrupted"
    }
    var fraction: Double { sample.map { min(1, $0.processed / max(0.001, $0.total)) } ?? 0 }
    var overallFraction: Double {
        let weighted = entries.allSatisfy { $0.eligibleSeconds != nil }
        var done = 0.0, total = 0.0
        for e in entries {
            let weight = weighted ? (e.eligibleSeconds ?? 0) : 1
            total += weight
            if e.state == "Completed" { done += weight }
            else if e.state == "Running" { done += weight * fraction }
        }
        return total > 0 ? min(1, done / total) : 0
    }
    func refresh() {
        do {
            let ledger = root.appendingPathComponent("ledger.json")
            let modified = try ledger.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            if modified != ledgerModified || entries.isEmpty {
                entries = try JSONDecoder().decode(Ledger.self, from: Data(contentsOf: ledger)).entries
                ledgerModified = modified
            }
            readError = nil
        } catch {
            readError = FileManager.default.fileExists(atPath: root.appendingPathComponent("ledger.json").path)
                ? "Could not read checkpoint" : "Waiting for run"
            return
        }
        writer = writerActive(root)
        sample = active?.attempts.last.flatMap { attempt in
            let file = root.appendingPathComponent(attempt.directory).appendingPathComponent("progress.json")
            return (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Sample.self, from: $0) }
        }
    }
    var body: some View {
        let done = entries.filter { $0.state == "Completed" }.count
        let failed = entries.filter { $0.state == "Failed" }.count
        let interrupted = entries.filter { $0.state == "Interrupted" }.count + (active != nil && !writer ? 1 : 0)
        let pending = entries.filter { $0.state == "Pending" }.count
        VStack(alignment: .leading, spacing: 16) {
            Label(state, systemImage: state == "Completed" ? "checkmark.circle.fill" : "waveform")
                .font(.title.bold()).foregroundStyle(state == "Potentially stalled" || state == "Failed" ? Color.orange : Color.accentColor)
            if let e = active {
                Text(e.model.contains("turbo") ? "Whisper Turbo compressed" : "Whisper Small").font(.title3.bold())
                Text("Experiment \(e.experiment) · \(e.fixture)").foregroundStyle(.secondary)
                HStack {
                    Text("Audio processed")
                    Spacer()
                    Text("\(duration(sample?.processed ?? 0)) / \(sample.map { duration($0.total) } ?? "—")   ·   \(Int(fraction * 100))%")
                }
                ProgressView(value: fraction).tint(.teal).accessibilityLabel("Fixture audio processed")
                Grid(alignment: .leading, horizontalSpacing: 32, verticalSpacing: 7) {
                    GridRow { Text("Elapsed"); Text(duration(sample?.elapsed ?? (Date().timeIntervalSince1970 - (e.attempts.last?.start ?? Date().timeIntervalSince1970)))); Text("Estimated finish"); Text(stale ? "—" : clockTime(sample?.etaSeconds.map { Date().timeIntervalSince1970 + $0 })) }
                    GridRow { Text("Real-time factor"); Text(number(sample?.rtf, "×")); Text("Throughput"); Text(number(sample?.throughput, "×")) }
                    GridRow { Text("CPU"); Text(number(sample?.cpu, "%")); Text("Footprint"); Text(number(sample?.memoryMB, " MB")) }
                    GridRow { Text("Thermal"); Text(sample.flatMap { ["Nominal","Fair","Serious","Critical"].indices.contains($0.thermal) ? ["Nominal","Fair","Serious","Critical"][$0.thermal] : nil } ?? "—"); Text("Queued chunks"); Text(sample.map { String($0.backlog) } ?? "—") }
                    GridRow { Text("Last inference"); Text(clockTime(sample?.lastInference)); Text("Heartbeat"); Text(clockTime(sample?.heartbeat)) }
                }.font(.callout)
            }
            Divider()
            HStack { Text("Overall progress").font(.headline); Spacer(); Text("\(done + failed) / \(entries.count) finished") }
            ProgressView(value: overallFraction).accessibilityLabel("Overall progress").accessibilityValue("\(Int(overallFraction * 100)) percent")
            DisclosureGroup(isExpanded: $showFixtures) {
                ScrollView {
                    LazyVStack(alignment: .leading) {
                        ForEach(entries.indices, id: \.self) { i in
                            let e = entries[i]
                            HStack {
                                Text(e.model.contains("turbo") ? "Turbo" : "Small")
                                Text(e.fixture)
                                Spacer()
                                Text(e.state == "Running" && !writer ? "Interrupted" : e.state)
                            }
                        }
                    }
                }.frame(maxHeight: 140)
            } label: {
                Text("\(done) completed    \(failed) failed    \(pending) pending    \(interrupted) interrupted").font(.callout)
            }
        }.monospacedDigit().padding(24).frame(minWidth: 570, alignment: .leading)
         .transaction { $0.disablesAnimations = true }
         .onAppear { refresh() }.onReceive(tick) { _ in refresh() }
    }
}

private final class MonitorDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
let application = NSApplication.shared
private let monitorDelegate = MonitorDelegate()
application.delegate = monitorDelegate
application.setActivationPolicy(.regular)
let selection: URL
if let path = CommandLine.arguments.dropFirst().first(where: { !$0.hasPrefix("-psn_") }) {
    selection = URL(fileURLWithPath: path, isDirectory: true)
} else {
    application.activate(ignoringOtherApps: true)
    let panel = NSOpenPanel()
    panel.prompt = "Monitor"
    panel.message = "Choose the benchmark run folder containing ledger.json."
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    guard panel.runModal() == .OK, let folder = panel.url else { exit(0) }
    selection = folder
}
let menu = NSMenu()
let appItem = NSMenuItem()
menu.addItem(appItem)
let appMenu = NSMenu()
appMenu.addItem(withTitle: "Quit Benchmark Monitor", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
appItem.submenu = appMenu
application.mainMenu = menu
let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 425),
                      styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
window.title = "Oats AI-Notepad Benchmark"
window.contentView = NSHostingView(rootView: ProgressScreen(root: selection))
window.center()
window.makeKeyAndOrderFront(nil)
application.activate(ignoringOtherApps: true)
application.run()
