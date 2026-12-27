import AppKit
import Darwin
import TishkaCore

/// The process list, read with libproc: no `ps`, no `lsof`, no child process at all. Every process
/// is read on its own, so one that exits in the middle of a scan costs only itself.
enum ProcessTable {
    /// Every process that is a coding agent, with its working folder and the CPU time that it and
    /// the programs it started have used. Other users' processes cannot be read, which leaves this user's.
    // ponytail: reads the arguments of every process on each pass (measured: about 4 ms of CPU for
    // 700 processes in a release build). Remember verdicts by pid and start time if a profile ever shows this.
    static func agents(match: ([String]) -> String? = AgentMatcher.agent) -> [AgentProcess] {
        let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: argumentsLimit, alignment: MemoryLayout<Int32>.alignment)
        defer { buffer.deallocate() }
        let all = pids()
        var found: [AgentProcess] = []
        var places: [pid_t: Int?] = [:]   // in `found`; nil is a server that several agents share
        for pid in all {
            guard let argv = arguments(of: pid, into: buffer) else { continue }
            if AgentMatcher.isServer(argv) { places[pid] = .some(nil) }
            guard let agent = match(argv), let path = executable(of: pid), !AgentMatcher.insideApp(path),
                  let cwd = workingDirectory(of: pid), let cpu = cpuTime(of: pid) else { continue }
            places[pid] = found.count
            found.append(AgentProcess(pid: pid, agent: agent, cwd: cwd, cpuTime: cpu))
        }
        guard !found.isEmpty else { return [] }

        // What an agent hands to other programs (a test run, a build) is its work too: without
        // it, an agent waiting for its own tests would look at rest and the Mac could fall asleep
        // under them. The running ones are added here; the finished ones the kernel has already
        // added to whoever started them (see `cpuTime`), so the total keeps growing when one ends.
        // It dips only between a program's end and its parent noticing, when the kernel no longer
        // says whose it was; the tracker reads a fall as a pass without work.
        // ponytail: every descendant counts. A server the agent left running that keeps using
        // more than 2 % holds the session at work; tell such ones apart if that ever shows.
        let parents = Dictionary(all.compactMap { pid in parent(of: pid).map { (pid, $0) } }, uniquingKeysWith: { first, _ in first })
        for pid in all where places[pid] == nil {
            guard let place = employer(of: pid, parents: parents, agents: places) else { continue }
            found[place].cpuTime += cpuTime(of: pid) ?? 0
        }
        return found
    }

    /// The agent a process works for: its nearest ancestor that is one (as `agents` knows it).
    /// Each process counts for one agent only, so a launcher and the agent it starts never count
    /// the same work twice. What works for a server (a nil in `agents`) works for nobody in particular.
    static func employer<Agent>(of pid: pid_t, parents: [pid_t: pid_t], agents: [pid_t: Agent?]) -> Agent? {
        var current = pid
        for _ in 0..<32 {
            guard let up = parents[current], up > 1 else { return nil }
            if let agent = agents[up] { return agent }
            current = up
        }
        return nil
    }

    static func pids() -> [pid_t] {
        // Room for processes that start between the two calls.
        var buffer = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 64)
        let count = buffer.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
        return buffer.prefix(Int(max(0, count))).filter { $0 > 0 }
    }

    // MARK: One process

    /// The most the kernel keeps of a process's arguments and environment. The buffer must hold
    /// all of it: given less, the kernel returns the end of the area, which is the environment.
    static let argumentsLimit: Int = {
        var limit: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname("kern.argmax", &limit, &size, nil, 0) == 0 && limit > 0 ? Int(limit) : 1 << 20
    }()

    static func arguments(of pid: pid_t, into buffer: UnsafeMutableRawBufferPointer) -> [String]? {
        launch(of: pid, into: buffer).flatMap { parseArguments($0) }
    }

    /// One variable of its environment; see `parseEnvironment`.
    static func variable(_ name: String, of pid: pid_t, into buffer: UnsafeMutableRawBufferPointer) -> String? {
        launch(of: pid, into: buffer).flatMap { parseEnvironment($0, name) }
    }

    /// What the process was started with, as the kernel keeps it.
    private static func launch(of pid: pid_t, into buffer: UnsafeMutableRawBufferPointer) -> UnsafeRawBufferPointer? {
        var name = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = buffer.count
        guard sysctl(&name, 3, buffer.baseAddress, &size, nil, 0) == 0 else { return nil }
        return UnsafeRawBufferPointer(rebasing: buffer[..<min(size, buffer.count)])
    }

    /// `KERN_PROCARGS2`: the argument count, the executable's path, padding, then the arguments and the environment,
    /// each entry ending in a zero byte. Returns the count and where the arguments begin.
    private static func head<Bytes: RandomAccessCollection>(_ bytes: Bytes) -> (count: Int, start: Int)? where Bytes.Element == UInt8, Bytes.Index == Int {
        let header = MemoryLayout<Int32>.size
        guard bytes.count > header else { return nil }
        let count = bytes.prefix(header).reversed().reduce(Int32(0)) { $0 << 8 | Int32($1) }   // little-endian
        guard count > 0 else { return nil }
        var index = bytes.startIndex + header
        while index < bytes.endIndex, bytes[index] != 0 { index += 1 }
        while index < bytes.endIndex, bytes[index] == 0 { index += 1 }
        return (Int(count), index)
    }

    /// Only the first `limit` arguments: enough to tell what the process is.
    static func parseArguments<Bytes: RandomAccessCollection>(_ bytes: Bytes, limit: Int = 32) -> [String]? where Bytes.Element == UInt8, Bytes.Index == Int {
        guard case (let count, var index)? = head(bytes) else { return nil }
        let end = bytes.endIndex
        var argv: [String] = []
        while argv.count < min(count, limit), index < end {
            let start = index
            while index < end, bytes[index] != 0 { index += 1 }
            argv.append(String(decoding: bytes[start..<index], as: UTF8.self))
            index += 1
        }
        return argv.isEmpty ? nil : argv
    }

    /// One variable of the environment. The others hold keys and tokens: none of them is kept, or even made into a string.
    static func parseEnvironment<Bytes: RandomAccessCollection>(_ bytes: Bytes, _ name: String) -> String? where Bytes.Element == UInt8, Bytes.Index == Int {
        guard case (let arguments, var index)? = head(bytes) else { return nil }
        let wanted = Array((name + "=").utf8)
        var entry = 0
        while index < bytes.endIndex {
            let start = index
            while index < bytes.endIndex, bytes[index] != 0 { index += 1 }
            if entry >= arguments {
                if index == start { return nil }   // an empty one ends it
                if bytes[start..<index].starts(with: wanted) { return String(decoding: bytes[(start + wanted.count)..<index], as: UTF8.self) }
            }
            entry += 1
            index += 1
        }
        return nil
    }

    /// The file the process runs, resolved (its arguments may name it any way they like).
    static func executable(of pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return String(cString: buffer)
    }

    static func workingDirectory(of pid: pid_t) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = withUnsafeBytes(of: info.pvi_cdir.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return path.isEmpty ? nil : path
    }

    /// User and system CPU time, in seconds, that the process has used since it started, and
    /// that the programs it ran had used by the time they finished (theirs likewise, all the way down).
    static func cpuTime(of pid: pid_t) -> TimeInterval? {
        var usage = rusage_info_v2()
        let status = withUnsafeMutablePointer(to: &usage) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V2, $0) }
        }
        guard status == 0 else { return nil }
        let ticks = usage.ri_user_time &+ usage.ri_system_time &+ usage.ri_child_user_time &+ usage.ri_child_system_time
        return TimeInterval(ticks) * secondsPerTick
    }

    /// The kernel counts CPU time in Mach ticks, which are not nanoseconds on Apple silicon.
    private static let secondsPerTick: Double = {
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        return Double(timebase.numer) / Double(max(1, timebase.denom)) / 1e9
    }()

    /// The short form, which the kernel gives for any process. The long one is refused for another user's, and
    /// between a shell and its terminal there often is one: `login`, which is root's.
    static func parent(of pid: pid_t) -> pid_t? {
        var info = proc_bsdshortinfo()
        let size = Int32(MemoryLayout<proc_bsdshortinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &info, size) == size else { return nil }
        return pid_t(info.pbsi_ppid)
    }

    /// The app a process runs in (a terminal, an editor), by bundle id: the one the system wrote into its
    /// environment, if that still runs (this reaches through tmux, and through terminals whose shells belong to a
    /// helper), else the first of its ancestors that is a regular app.
    static func app(hosting pid: pid_t) -> String? {
        let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: argumentsLimit, alignment: MemoryLayout<Int32>.alignment)
        defer { buffer.deallocate() }
        if let named = launch(of: pid, into: buffer).flatMap({ parseEnvironment($0, "__CFBundleIdentifier") }), AppFocus.isBundleID(named),
           NSRunningApplication.runningApplications(withBundleIdentifier: named).contains(where: { $0.activationPolicy == .regular }) { return named }
        var current = pid
        for _ in 0..<32 {
            guard let next = parent(of: current), next > 1 else { return nil }
            if let app = NSRunningApplication(processIdentifier: next), app.activationPolicy == .regular {
                return app.bundleIdentifier
            }
            current = next
        }
        return nil
    }
}
