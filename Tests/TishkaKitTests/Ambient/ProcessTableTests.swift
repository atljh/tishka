import Foundation
import Testing
import TishkaCore
@testable import TishkaKit

@Suite struct ProcessTableTests {
    /// A `KERN_PROCARGS2` buffer as the kernel lays it out.
    private func buffer(count: Int32, path: String, padding: Int = 3, _ strings: [String]) -> [UInt8] {
        var bytes = withUnsafeBytes(of: count.littleEndian) { Array($0) }
        bytes += Array(path.utf8) + [UInt8](repeating: 0, count: 1 + padding)
        for string in strings { bytes += Array(string.utf8) + [0] }
        return bytes
    }

    // MARK: Parsing

    @Test func argumentsAreReadAndTheEnvironmentIsNot() {
        let bytes = buffer(count: 3, path: "/opt/homebrew/bin/node",
                           ["node", "--no-warnings", "/opt/homebrew/bin/codex", "HOME=/Users/me", "OPENAI_API_KEY=sk-secret"])
        #expect(ProcessTable.parseArguments(bytes) == ["node", "--no-warnings", "/opt/homebrew/bin/codex"])
    }

    @Test func thePathIsNotAnArgumentHoweverItIsPadded() {
        for padding in [0, 1, 7] {
            #expect(ProcessTable.parseArguments(buffer(count: 1, path: "./codex", padding: padding, ["codex", "A=b"])) == ["codex"])
        }
    }

    @Test func anEmptyArgumentKeepsItsPlace() {
        #expect(ProcessTable.parseArguments(buffer(count: 4, path: "/bin/sh", ["sh", "-c", "", "x", "A=b"])) == ["sh", "-c", "", "x"])
    }

    @Test func aPathWithSpacesAndAnyLettersSurvives() {
        let bytes = buffer(count: 2, path: "/Users/me/My Tools/codex", ["/Users/me/My Tools/codex", "исправь тесты 👨‍👩‍👧‍👦"])
        #expect(ProcessTable.parseArguments(bytes) == ["/Users/me/My Tools/codex", "исправь тесты 👨‍👩‍👧‍👦"])
    }

    @Test func aDamagedBufferNeverReadsPastItsEnd() {
        #expect(ProcessTable.parseArguments([UInt8]()) == nil)
        #expect(ProcessTable.parseArguments([1, 0, 0]) == nil, "shorter than its own header")
        #expect(ProcessTable.parseArguments(buffer(count: 0, path: "/bin/sh", ["sh"])) == nil)
        #expect(ProcessTable.parseArguments(buffer(count: -5, path: "/bin/sh", ["sh"])) == nil)
        #expect(ProcessTable.parseArguments(buffer(count: 1, path: "/bin/sh", [])) == nil, "the path and nothing after it")
        #expect(ProcessTable.parseArguments(buffer(count: 9, path: "/bin/sh", ["sh", "-c"])) == ["sh", "-c"], "claims more than it holds")
        #expect(ProcessTable.parseArguments(buffer(count: Int32.max, path: "/bin/sh", ["sh"])) == ["sh"])
        let unterminated = buffer(count: 2, path: "/bin/sh", ["sh"]) + Array("-c".utf8)
        #expect(ProcessTable.parseArguments(unterminated) == ["sh", "-c"])
        #expect(ProcessTable.parseArguments(buffer(count: 1, path: "/bin/sh", []) + [0xFF, 0xFE, 0]) == ["\u{FFFD}\u{FFFD}"], "bytes that are not text")
    }

    @Test func onlyTheFirstArgumentsAreKept() {
        let many = (0..<500).map { "arg\($0)" }
        #expect(ProcessTable.parseArguments(buffer(count: 500, path: "/bin/echo", many))?.count == 32)
        #expect(ProcessTable.parseArguments(buffer(count: 500, path: "/bin/echo", many), limit: 2) == ["arg0", "arg1"])
    }

    @Test func aSliceOfALargerBufferIsReadFromItsOwnStart() {
        let bytes = [9, 9, 9, 9, 9] + buffer(count: 1, path: "/bin/sh", ["sh", "A=b"])
        #expect(ProcessTable.parseArguments(bytes[5...]) == ["sh"])
    }

    // MARK: This Mac, this process

    private func resolved(_ path: String) -> String { (path as NSString).resolvingSymlinksInPath }

    @Test func thisProcessIsInTheList() {
        let pids = ProcessTable.pids()
        #expect(pids.contains(getpid()))
        #expect(pids.contains(getppid()))
        #expect(Set(pids).count == pids.count)
        #expect(pids.allSatisfy { $0 > 0 })
    }

    @Test func thisProcessCanBeRead() throws {
        let pid = getpid()
        let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: ProcessTable.argumentsLimit, alignment: 4)
        defer { buffer.deallocate() }
        let arguments = try #require(ProcessTable.arguments(of: pid, into: buffer))
        #expect(arguments == Array(CommandLine.arguments.prefix(32)))

        let executable = try #require(ProcessTable.executable(of: pid))
        #expect(resolved(executable) == resolved(try #require(Bundle.main.executablePath)))

        let folder = try #require(ProcessTable.workingDirectory(of: pid))
        #expect(resolved(folder) == resolved(FileManager.default.currentDirectoryPath))
        #expect(ProcessTable.parent(of: pid) == getppid())
    }

    /// Between a shell and its terminal there is `login`, which belongs to root.
    @Test func theParentOfAnotherUsersProcessIsKnown() {
        #expect(ProcessTable.parent(of: 1) == 0)
        let others = ProcessTable.pids().filter { kill($0, 0) == -1 && errno == EPERM }
        #expect(others.filter { ProcessTable.parent(of: $0) != nil }.count > others.count * 9 / 10, "some may have ended meanwhile")
    }

    @Test func oneVariableOfTheEnvironmentAndNoMore() {
        func bytes(_ count: UInt8, _ entries: [String]) -> [UInt8] {
            [count, 0, 0, 0] + "/bin/x".utf8 + [0, 0, 0, 0] + entries.flatMap { Array($0.utf8) + [0] }
        }
        let area = bytes(2, ["x", "NAME=argument", "TOKEN=secret", "NAME=value", "", "NAME=after the end"])
        #expect(ProcessTable.parseEnvironment(area, "NAME") == "value", "an argument that looks like it is not it")
        #expect(ProcessTable.parseEnvironment(area, "NAM") == nil && ProcessTable.parseEnvironment(area, "OTHER") == nil)
        #expect(ProcessTable.parseEnvironment(bytes(1, ["x", "A=1", "", "NAME=after the end"]), "NAME") == nil)
        #expect(ProcessTable.parseEnvironment(bytes(2, ["x", "", "NAME=value"]), "NAME") == "value", "an empty argument is one too")
        #expect(ProcessTable.parseEnvironment([1, 0, 0], "NAME") == nil && ProcessTable.parseEnvironment(bytes(3, ["x"]), "NAME") == nil)
        #expect(ProcessTable.parseArguments(area) == ["x", "NAME=argument"])
    }

    @Test func aProcessThatDoesNotExistReadsAsNothing() {
        let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: ProcessTable.argumentsLimit, alignment: 4)
        defer { buffer.deallocate() }
        let nobody: pid_t = 0x3FFF_FFF0   // above any pid the kernel hands out
        #expect(ProcessTable.arguments(of: nobody, into: buffer) == nil)
        #expect(ProcessTable.executable(of: nobody) == nil)
        #expect(ProcessTable.workingDirectory(of: nobody) == nil)
        #expect(ProcessTable.cpuTime(of: nobody) == nil)
        #expect(ProcessTable.parent(of: nobody) == nil)
        #expect(ProcessTable.app(hosting: nobody) == nil)
        #expect(ProcessTable.app(hosting: 1) == nil, "launchd runs in no app")
    }

    /// CPU time as `getrusage` tells it: this process's own (`RUSAGE_SELF`), or that of the
    /// programs it ran that have finished (`RUSAGE_CHILDREN`).
    private func posixTime(_ who: Int32) -> TimeInterval {
        var usage = rusage()
        getrusage(who, &usage)
        return TimeInterval(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec)
            + TimeInterval(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
    }

    @Test func cpuTimeIsInSecondsAndGrowsWithWork() throws {
        let before = try #require(ProcessTable.cpuTime(of: getpid()))
        var sink = 0.0
        let began = posixTime(RUSAGE_SELF)
        while posixTime(RUSAGE_SELF) - began < 0.3 { for i in 1...20_000 { sink += Double(i).squareRoot() } }   // 0.3 s of this process's CPU
        let after = try #require(ProcessTable.cpuTime(of: getpid()))
        #expect(sink > 0)
        #expect(after - before >= 0.29, "the work shows")
        // The kernel counts in Mach ticks: read as nanoseconds they would be 40 times off on Apple silicon.
        let reference = posixTime(RUSAGE_SELF) + posixTime(RUSAGE_CHILDREN)
        #expect(abs(after - reference) < 0.25 + reference * 0.2, "\(after) s by libproc, \(reference) s by getrusage")
    }

    @Test func aProgramThatHasFinishedStillCountsForWhoeverRanIt() throws {
        // Were a finished test run or build dropped, the agent's CPU time would fall at that
        // moment and a busy agent would look at rest.
        let earlier = posixTime(RUSAGE_CHILDREN)
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sh")
        child.arguments = ["-c", "i=0; while [ $i -lt 60000 ]; do i=$((i+1)); done"]
        try child.run()
        child.waitUntilExit()
        let spent = posixTime(RUSAGE_CHILDREN) - earlier
        try #require(spent > 0.02, "the child worked for \(spent) s")
        // The closest of a few readings: the other tests keep working between the two clocks.
        let gap = try (0..<5).map { _ in
            abs(try #require(ProcessTable.cpuTime(of: getpid())) - posixTime(RUSAGE_SELF) - posixTime(RUSAGE_CHILDREN))
        }.min()!
        #expect(gap < spent / 2, "\(gap) s between libproc and getrusage, with \(spent) s spent in the child")
    }

    @Test func aScanFindsThisProcessWithItsFolder() throws {
        let mine = Array(CommandLine.arguments.prefix(32))
        let found = ProcessTable.agents { $0 == mine ? "Tester" : nil }.first { $0.pid == getpid() }
        // With Xcode's toolchain the test runner itself lives inside an app bundle, and is passed over.
        guard !AgentMatcher.insideApp(try #require(ProcessTable.executable(of: getpid()))) else {
            #expect(found == nil, "a process inside an app bundle is never an agent")
            return
        }
        let process = try #require(found)
        #expect(process.agent == "Tester")
        #expect(resolved(process.cwd) == resolved(FileManager.default.currentDirectoryPath))
        #expect(process.cpuTime > 0)
    }

    @Test func workHandedToOtherProgramsCountsForTheAgentThatStartedThem() throws {
        // The process that started this test run plays the agent; this process is its test run.
        let boss = getppid()
        let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: ProcessTable.argumentsLimit, alignment: 4)
        defer { buffer.deallocate() }
        let bossArguments = try #require(ProcessTable.arguments(of: boss, into: buffer))
        guard !AgentMatcher.insideApp(try #require(ProcessTable.executable(of: boss))) else { return }

        var sink = 0.0
        for i in 1...3_000_000 { sink += Double(i).squareRoot() }   // some work of our own to be counted
        #expect(sink > 0)
        let bossAlone = try #require(ProcessTable.cpuTime(of: boss))
        let ours = try #require(ProcessTable.cpuTime(of: getpid()))
        let found = try #require(ProcessTable.agents { $0 == bossArguments ? "Boss" : nil }.first { $0.pid == boss })
        #expect(found.cpuTime >= bossAlone + ours, "\(found.cpuTime) s for the agent, \(bossAlone) s its own, \(ours) s ours")
    }

    @Test func eachProcessWorksForItsNearestAgentOnly() {
        // 1 ← 5 (a shell) ← 10 (a launcher, an agent) ← 20 (the agent it starts) ← 30 (a test run) ← 40
        let parents: [pid_t: pid_t] = [5: 1, 10: 5, 20: 10, 30: 20, 40: 30, 60: 10, 70: 1]
        let agents: [pid_t: pid_t] = [10: 10, 20: 20]
        #expect(ProcessTable.employer(of: 30, parents: parents, agents: agents) == 20)
        #expect(ProcessTable.employer(of: 40, parents: parents, agents: agents) == 20, "through any number of generations")
        #expect(ProcessTable.employer(of: 60, parents: parents, agents: agents) == 10)
        #expect(ProcessTable.employer(of: 5, parents: parents, agents: agents) == nil, "the shell an agent runs in does not work for it")
        #expect(ProcessTable.employer(of: 70, parents: parents, agents: agents) == nil)
        #expect(ProcessTable.employer(of: 99, parents: parents, agents: agents) == nil, "a process that is already gone")
        #expect(ProcessTable.employer(of: 7, parents: [7: 8, 8: 7], agents: agents) == nil, "a loop ends")
        // 10 started the server (80) that 20 uses too, and the server runs the tests (90).
        let served = [80: 10, 90: 80].merging(parents) { $1 }
        #expect(ProcessTable.employer(of: 90, parents: served, agents: [10: 10, 20: 20, 80: nil]) == nil, "whose work it is, nobody can tell")
        #expect(ProcessTable.employer(of: 90, parents: served, agents: agents) == 10)
    }

    @Test func aScanOfTheRealTableWithTheRealRulesReturns() {
        // Whatever agents run on this Mac right now: every one found has a name, a folder and a CPU time.
        for process in ProcessTable.agents() {
            #expect(["Codex", "Cursor", "OpenCode", "Copilot", "Gemini", "Antigravity"].contains(process.agent))
            #expect(process.cwd.hasPrefix("/"))
            #expect(process.cpuTime >= 0)
        }
    }

    @Test func oneScanStaysWellInsideItsBudget() async {
        typealias Timing = (cpu: [Duration], wall: [Duration])
        // Timed the way the app runs it: at utility priority, where the system may pick a slower
        // core and lets other work go first. What a pass costs is its CPU time; the wall time also
        // counts the waiting.
        let (resting, busy, agents): (Timing, Timing, Int) = await withCheckedContinuation { done in
            DispatchQueue.global(qos: .utility).async {
                func timed(_ scan: () -> Void) -> Timing {
                    let clock = ContinuousClock()
                    var cpu: [Duration] = [], wall: [Duration] = []
                    for _ in 0..<15 {
                        let before = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
                        wall.append(clock.measure(scan))
                        cpu.append(.nanoseconds(Int64(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - before)))
                    }
                    return (cpu.sorted(), wall.sorted())
                }
                let resting = timed { _ = ProcessTable.agents() }
                // With an agent alive a pass also adds up what the agent's own programs used: here
                // every shell plays the agent too, which is far more agents than anyone runs.
                var agents = 0
                let busy = timed {
                    agents = ProcessTable.agents { AgentMatcher.agent(argv: $0) ?? (["zsh", "-zsh", "bash", "-bash", "sh"].contains($0[0]) ? "Shell" : nil) }.count
                }
                done.resume(returning: (resting, busy, agents))
            }
        }
        func spread(_ times: [Duration]) -> String { [times[0], times[7], times[14]].map { "\($0 / .milliseconds(1))" }.joined(separator: " / ") }
        print("agent scan over \(ProcessTable.pids().count) processes at utility priority, ms, fastest / median / slowest of 15:",
              "no agent: CPU \(spread(resting.cpu)), wall \(spread(resting.wall));",
              "\(agents) agents: CPU \(spread(busy.cpu)), wall \(spread(busy.wall))")
        #expect(resting.cpu[7] < .milliseconds(50))
        #expect(busy.cpu[7] < .milliseconds(50))
    }
}
