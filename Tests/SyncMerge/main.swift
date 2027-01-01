import Foundation

// What happens when two devices changed something without knowing about each other. Times are
// in minutes after 9:00, and each device does what TaskStore does.

var failures = 0
func expect(_ ok: Bool, _ what: @autoclosure () -> String) {
    guard !ok else { return }
    failures += 1
    print("FAIL", what())
}

typealias Records = SyncRecords
func ms(_ minutes: Double) -> Int64 { 1_798_880_400_000 + Int64(minutes * 60_000) }

struct Device {
    var id: String
    var records = Records()

    init(_ id: String, _ records: Records = Records()) {
        self.id = id
        self.records = records
    }

    func tracked(_ task: String) -> Double { Double(records.tasks[task]?.tracked ?? -60_000) / 60_000 }
    /// With the stretch that is still running.
    func total(_ task: String, at now: Double) -> Double {
        let isRunning = records.timer?.task == task ? records.timer?.startedAt : nil
        return tracked(task) + (isRunning.map { Double(ms(now) - $0) / 60_000 } ?? 0)
    }
    var running: String? { records.timer?.startedAt == nil ? nil : records.timer?.task }

    private mutating func log(_ kind: String, _ task: String, _ at: Double) {
        let device = ["started", "resumed"].contains(kind) ? id : nil
        records.tasks[task]!.events!.append(.init(kind: kind, date: ms(at), device: device))
    }
    mutating func add(_ task: String, at: Double = 0) {
        records.tasks[task] = .init(title: task, minutes: 45, day: ms(at), tracked: 0, events: [])
        log("created", task, at)
        records.tidy()
    }
    mutating func stop(at: Double, as kind: String? = "paused") {
        guard let task = running, let start = records.timer?.startedAt else { return }
        records.tasks[task]!.tracked += ms(at) - start
        if let kind { log(kind, task, at) }
        records.timer!.startedAt = nil
        records.timer!.changedAt = ms(at)
        records.tidy()
    }
    mutating func start(_ task: String, at: Double) {
        stop(at: at)
        log("started", task, at)
        records.timer = .init(task: task, startedAt: ms(at), device: id, changedAt: ms(at))
        records.tidy()
    }
    private mutating func clear(_ task: String, at: Double, as kind: String? = nil) {
        guard records.timer?.task == task else { return }
        stop(at: at, as: kind)
        records.timer!.task = nil
        records.timer!.changedAt = ms(at)
    }
    mutating func complete(_ task: String, at: Double) {
        clear(task, at: at)
        records.tasks[task]!.completedAt = ms(at)
        log("completed", task, at)
        records.tidy()
    }
    mutating func archive(_ task: String, at: Double) {
        clear(task, at: at)
        records.tasks[task]!.archivedAt = ms(at)
        log("archived", task, at)
        records.tidy()
    }
    mutating func delete(_ task: String, at: Double) {
        clear(task, at: at)
        records.tasks[task] = nil
        records.tidy()
    }
    mutating func putOff(_ task: String, at: Double) {
        clear(task, at: at, as: "paused")
        records.tasks[task]!.day = ms(24 * 60)
        records.tidy()
    }
    mutating func reset(_ task: String, at: Double) {
        records.tasks[task]!.tracked = 0
        log("reset", task, at)
        if running == task { records.timer!.startedAt = ms(at); records.timer!.changedAt = ms(at) }
        records.tidy()
    }
    /// The answer to whether the break since the app stopped it counts after all.
    mutating func keep(at: Double) {
        guard let task = records.timer?.task, let last = records.tasks[task]!.events!.last, last.kind == "slept" else { return }
        let end = records.tasks[task]!.events!.removeLast().date
        records.timer = .init(task: task, startedAt: end, device: id, changedAt: ms(at))
        records.tidy()
    }
}

/// Both from the same start, offline, and then together at `now`. It may not matter which of
/// them hears of the other first.
func together(
    _ what: String, now: Double, start: (inout Device) -> Void = { _ in }, mac: (inout Device) -> Void, phone: (inout Device) -> Void,
    check: (Device) -> Void
) {
    var base = Device("mac")
    base.add("X"); base.add("Y")
    start(&base)
    var a = base, b = Device("phone", base.records)
    mac(&a); phone(&b)
    for (mine, theirs, name) in [(a, b, "the Mac merges"), (b, a, "the phone merges")] {
        let old = failures
        let result = Device("both", merged(base.records, mine.records, theirs.records, now))
        check(result)
        if failures > old { print("  ↑", what + ",", name) }
    }
}

func merged(_ base: Records, _ mine: Records, _ theirs: Records, _ now: Double) -> Records {
    let before = failures
    defer { if failures > before, before < 12 { for (n, r) in [("base", base), ("mine", mine), ("theirs", theirs), ("result", Records.merged(base: base, mine: mine, theirs: theirs, now: ms(now)))] {
        print(n, r.timer?.task ?? "-", r.timer?.startedAt.map { ($0 - ms(0)) / 60_000 } ?? "-", r.timer?.device ?? "")
        for (id, task) in r.tasks.sorted(by: { $0.key < $1.key }) { print("   ", id, task.tracked / 60_000, task.events!.map { "\($0.kind) \(($0.date - ms(0)) / 60_000) \($0.device ?? "")" }.joined(separator: ", ")) }
    } } }
    let result = Records.merged(base: base, mine: mine, theirs: theirs, now: ms(now))
    let again = Records.merged(base: theirs, mine: result, theirs: theirs, now: ms(now))
    expect(again == result, "merging again changes something")
    var tidy = result
    tidy.tidy()
    expect(tidy == result, "not tidy")
    for task in result.tasks.values {
        expect((task.events ?? []).map(\.date) == (task.events ?? []).map(\.date).sorted(), "events out of order")
        // Every event list explains the time, as nothing here is from before there were any.
        let id = result.tasks.first { $0.value == task }!.key
        expect(counted(task, running: result.timer?.task == id ? result.timer?.startedAt : nil) == task.tracked, "\(task.events!.map { "\($0.kind) \(($0.date - ms(0)) / 60_000)" }) isn't \(task.tracked / 60_000)")
    }
    return result
}

func counted(_ task: Records.Task, running: Int64?) -> Int64 {
    var (sum, starts): (Int64, [Int64]) = (0, [])
    for event in task.events ?? [] {
        switch event.kind {
        // What another device did meanwhile is inside what was already running.
        case "started", "resumed": if starts.last != event.date { starts.append(event.date) }
        case "reset":
            sum = 0
            if !starts.isEmpty { starts = [event.date] }
        case "created", "restored", "planned": break
        default:
            if let running, event.date > running { expect(!["completed", "archived"].contains(event.kind), "finished while it runs") }
            if let began = starts.popLast(), starts.isEmpty { sum += event.date - began }
        }
    }
    expect(starts.count == (running == nil ? 0 : 1), "an open end")
    if let start = starts.first, let running { sum += running - start }
    return sum
}

func close(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.01 }

// MARK: Nothing done to one task stops another

let waysToFinish: [(String, (inout Device) -> Void)] = [
    ("completes", { $0.complete("Y", at: 90) }), ("archives", { $0.archive("Y", at: 90) }),
    ("deletes", { $0.delete("Y", at: 90) }), ("puts off", { $0.putOff("Y", at: 90) }),
]
for (name, finish) in waysToFinish {
    together(
        "the phone \(name) the paused Y while X runs", now: 180,
        start: { $0.start("Y", at: 0); $0.stop(at: 10) }, mac: { $0.start("X", at: 60) }, phone: finish
    ) { expect($0.running == "X" && close($0.total("X", at: 180), 120), "X has \($0.total("X", at: 180)), running \($0.running ?? "nothing")") }
}
together("the phone pauses Y, which the Mac left for X", now: 180, start: { $0.start("Y", at: 0) }, mac: { $0.start("X", at: 60) }, phone: { $0.stop(at: 90) }) {
    expect($0.running == "X" && close($0.total("X", at: 180), 120) && close($0.tracked("Y"), 60), "X \($0.total("X", at: 180)), Y \($0.tracked("Y"))")
}

// MARK: No time is lost

together(
    "the phone paused first, and the Mac worked on", now: 210, start: { $0.start("X", at: 0) },
    mac: { $0.stop(at: 60); $0.start("X", at: 70); $0.stop(at: 130); $0.start("X", at: 140); $0.stop(at: 200) }, phone: { $0.stop(at: 5) }
) { expect(close($0.tracked("X"), 125) && $0.running == nil, "X has \($0.tracked("X"))") }
together(
    "reset on the phone, then worked on with the Mac", now: 160, start: { $0.start("X", at: 0); $0.stop(at: 30) },
    mac: { $0.start("X", at: 90); $0.stop(at: 150) }, phone: { $0.reset("X", at: 60) }
) { expect(close($0.tracked("X"), 60), "X has \($0.tracked("X"))") }
together("reset on the phone while it runs on the Mac", now: 120, mac: { $0.start("X", at: 30) }, phone: { $0.reset("X", at: 60) }) {
    expect($0.running == "X" && close($0.total("X", at: 120), 60), "X has \($0.total("X", at: 120))")
}
together("completed on the phone, then started on the Mac", now: 180, mac: { $0.start("X", at: 65) }, phone: { $0.complete("X", at: 60) }) {
    expect($0.running == "X" && $0.records.tasks["X"]!.isOpen && close($0.total("X", at: 180), 115), "X has \($0.total("X", at: 180))")
}
together("completed on the phone, then worked on with the Mac", now: 180, mac: { $0.start("X", at: 65); $0.stop(at: 95) }, phone: { $0.complete("X", at: 60) }) {
    expect(!$0.records.tasks["X"]!.isOpen && close($0.tracked("X"), 30), "X has \($0.tracked("X"))")
}
together("completed on the phone while the Mac still runs it", now: 180, mac: { $0.start("X", at: 50) }, phone: { $0.complete("X", at: 60) }) {
    expect($0.running == nil && !$0.records.tasks["X"]!.isOpen && close($0.tracked("X"), 130), "X has \($0.tracked("X"))")
}
together("deleted on the phone while the Mac works on it", now: 180, mac: { $0.start("X", at: 50) }, phone: { $0.delete("X", at: 60) }) {
    expect($0.running == "X" && close($0.total("X", at: 180), 130), "X has \($0.total("X", at: 180))")
}
together("deleted on the phone, and renamed on the Mac", now: 180, mac: { $0.records.tasks["X"]!.title = "Z" }, phone: { $0.delete("X", at: 60) }) {
    expect($0.records.tasks["X"] == nil, "X is back")
}

// MARK: The same time counts once

together("both work on it", now: 70, mac: { $0.start("X", at: 0); $0.stop(at: 59) }, phone: { $0.start("X", at: 1); $0.stop(at: 60) }) {
    expect(close($0.tracked("X"), 60), "X has \($0.tracked("X"))")
}
together("both work on it, and the Mac goes on", now: 70, mac: { $0.start("X", at: 5) }, phone: { $0.start("X", at: 0); $0.stop(at: 30) }) {
    expect($0.running == "X" && close($0.total("X", at: 70), 70), "X has \($0.total("X", at: 70))")
}
together("both run it", now: 70, mac: { $0.start("X", at: 0) }, phone: { $0.start("X", at: 30) }) {
    expect($0.running == "X" && close($0.total("X", at: 70), 70), "X has \($0.total("X", at: 70))")
}
together("each starts another", now: 70, mac: { $0.start("X", at: 0) }, phone: { $0.start("Y", at: 30) }) {
    expect($0.running == "Y" && close($0.tracked("X"), 30) && close($0.total("Y", at: 70), 40), "X \($0.tracked("X")), Y \($0.total("Y", at: 70))")
}

// MARK: Who stopped it

together("the lid stops it at 10, and someone pauses it on the phone at 10:30", now: 120, start: { $0.start("X", at: 0) }, mac: { $0.stop(at: 60, as: "slept") }, phone: { $0.stop(at: 90) }) {
    expect(close($0.tracked("X"), 90) && $0.records.timer!.changedAt == ms(90), "X has \($0.tracked("X"))")
}
together("paused on the phone at 9:05, and the lid stops it at 10", now: 120, start: { $0.start("X", at: 0) }, mac: { $0.stop(at: 60, as: "slept") }, phone: { $0.stop(at: 5) }) {
    expect(close($0.tracked("X"), 5), "X has \($0.tracked("X"))")
}
together(
    "the break is kept, but the phone ran Y meanwhile", now: 130, start: { $0.start("X", at: 0); $0.stop(at: 60, as: "slept") },
    mac: { $0.keep(at: 120) }, phone: { $0.start("Y", at: 70); $0.stop(at: 100) }
) { expect($0.running == "X" && close($0.total("X", at: 130), 100) && close($0.tracked("Y"), 30), "X \($0.total("X", at: 130)), Y \($0.tracked("Y"))") }
together(
    "the break is kept and X paused, but the phone ran Y meanwhile", now: 130, start: { $0.start("X", at: 0); $0.stop(at: 60, as: "slept") },
    mac: { $0.keep(at: 120); $0.stop(at: 125) }, phone: { $0.start("Y", at: 65); $0.stop(at: 75); $0.start("Y", at: 80); $0.stop(at: 85) }
) { expect($0.running == nil && close($0.tracked("X"), 110) && close($0.tracked("Y"), 15), "X \($0.tracked("X")), Y \($0.tracked("Y"))") }
together("the break is kept", now: 130, start: { $0.start("X", at: 0); $0.stop(at: 60, as: "slept") }, mac: { $0.keep(at: 120) }, phone: { $0.records.tasks["X"]!.title = "Z" }) {
    expect($0.running == "X" && close($0.total("X", at: 130), 130) && $0.records.tasks["X"]!.title == "Z", "X \($0.total("X", at: 130))")
}

// MARK: Several rounds

/// Devices that sync one after the other, as with the server.
struct Cloud {
    var records: Records
    var devices: [Device]
    var bases: [Records]

    init(_ start: Device, _ count: Int = 2) {
        records = start.records
        devices = (0..<count).map { Device($0 == 0 ? "mac" : "phone\($0)", start.records) }
        bases = .init(repeating: start.records, count: count)
    }
    mutating func sync(_ index: Int, at now: Double) {
        let base = bases[index], mine = devices[index].records
        devices[index].records = base == records ? mine : merged(base, mine, records, now)
        records = devices[index].records
        bases[index] = records
    }
}
do { // the phone's own work isn't part of what the Mac is assumed to have done
    var start = Device("mac"); start.add("B"); start.add("C")
    for now in [165.0, 200] {
        var cloud = Cloud(start)
        cloud.devices[0].start("B", at: 0); cloud.sync(0, at: 0); cloud.devices[0].stop(at: 69)
        cloud.devices[1].start("B", at: 144); cloud.devices[1].stop(at: 165); cloud.devices[1].start("C", at: now); cloud.sync(1, at: 210)
        cloud.sync(0, at: 220); cloud.sync(1, at: 221)
        let both = cloud.devices[1]
        expect(close(both.tracked("B"), 90) && both.running == "C", "B has \(both.tracked("B")), \(both.records.tasks["B"]!.events!.map { "\($0.kind) \(($0.date - ms(0)) / 60_000)" })")
        expect(cloud.devices[0].records == both.records, "not the same")
    }
}
do { // started again after it was ticked off elsewhere
    var start = Device("mac"); start.add("A")
    var cloud = Cloud(start)
    cloud.devices[1].start("A", at: 53); cloud.sync(1, at: 53)
    cloud.devices[0].complete("A", at: 67)
    cloud.devices[1].stop(at: 91); cloud.devices[1].start("A", at: 125)
    cloud.sync(0, at: 130)
    expect(cloud.devices[0].records.tasks["A"]!.completedAt == ms(67), "the completion moved")
    cloud.sync(1, at: 131); cloud.sync(0, at: 132)
    let both = cloud.devices[0]
    expect(both.running == "A" && both.records.tasks["A"]!.isOpen && close(both.total("A", at: 132), 45), "A has \(both.total("A", at: 132)), running \(both.running ?? "nothing")")
}

do { // the Mac worked on it while the phone was assumed to
    var start = Device("mac"); start.add("A"); start.add("C")
    var cloud = Cloud(start)
    cloud.devices[1].start("A", at: 17); cloud.sync(1, at: 17); cloud.devices[1].start("C", at: 21)
    cloud.devices[0].start("A", at: 43); cloud.devices[0].stop(at: 58)
    cloud.sync(0, at: 60)
    expect(cloud.devices[0].running == "A" && close(cloud.devices[0].total("A", at: 60), 43), "A has \(cloud.devices[0].total("A", at: 60)) meanwhile")
    cloud.sync(1, at: 70); cloud.sync(0, at: 71)
    expect(close(cloud.devices[0].tracked("A"), 19) && cloud.devices[0].running == "C", "A has \(cloud.devices[0].tracked("A"))")
}
do { // finished and restored by someone who didn't know that it ran
    var start = Device("mac"); start.add("B")
    var cloud = Cloud(start)
    cloud.devices[1].start("B", at: 9); cloud.sync(1, at: 9)
    cloud.devices[0].complete("B", at: 73)
    cloud.devices[0].records.tasks["B"]!.completedAt = nil
    cloud.devices[0].records.tasks["B"]!.events!.append(.init(kind: "restored", date: ms(105)))
    cloud.devices[0].records.tidy()
    cloud.devices[1].stop(at: 107)
    cloud.sync(0, at: 108); cloud.sync(1, at: 136); cloud.sync(0, at: 137)
    expect(close(cloud.devices[0].tracked("B"), 98) && cloud.devices[0].running == nil, "B has \(cloud.devices[0].tracked("B"))")
}

// MARK: Anything at all

func press(on device: inout Device, at clock: Double, _ dice: inout Dice) {
    let task = device.records.tasks.keys.sorted().randomElement(using: &dice) ?? "X"
    guard let isOpen = device.records.tasks[task]?.isOpen else { return }
    switch Int.random(in: 0..<12, using: &dice) {
    case 0...4 where isOpen: device.start(task, at: clock)
    case 5, 6: device.stop(at: clock, as: Bool.random(using: &dice) ? "paused" : "slept")
    case 7 where isOpen: device.complete(task, at: clock)
    case 8 where isOpen: device.reset(task, at: clock)
    case 9 where isOpen && device.records.tasks.count > 1: device.delete(task, at: clock)
    case 10 where device.running == nil: device.keep(at: clock)
    default: break
    }
}

struct Dice: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
for seed in 0..<20_000 {
    var dice = Dice(state: UInt64(seed) &* 7919)
    var start = Device("mac")
    for task in ["X", "Y", "Z"] { start.add(task) }
    var cloud = Cloud(start, 3)
    var clock = 0.0
    let old = failures
    for _ in 0..<Int.random(in: 4...16, using: &dice) {
        clock += Double(Int.random(in: 1...40, using: &dice))
        let index = Int.random(in: 0..<3, using: &dice)
        press(on: &cloud.devices[index], at: clock, &dice)
        if Int.random(in: 0..<3, using: &dice) == 0 { cloud.sync(index, at: clock) }
    }
    for _ in 0..<2 { for index in 0..<3 { clock += 1; cloud.sync(index, at: clock) } }
    expect(Set(cloud.devices.map { $0.records.order!.tasks }).count == 1, "different orders")
    expect(cloud.devices.allSatisfy { $0.records == cloud.records }, "different in the end")
    expect(cloud.records.tasks.keys.allSatisfy { cloud.devices[0].total($0, at: clock) <= clock }, "more than there was")
    if failures > old { print("  ↑ round seed", seed); if failures > 8 { break } }
}
for seed in 0..<20_000 {
    var dice = Dice(state: UInt64(seed))
    var base = Device("mac")
    for task in ["X", "Y", "Z"] { base.add(task) }
    var clock = 0.0
    func act(_ device: inout Device, _ times: Int, from: Double) {
        clock = from
        for _ in 0..<times {
            clock += Double(Int.random(in: 1...40, using: &dice))
            press(on: &device, at: clock, &dice)
        }
    }
    act(&base, Int.random(in: 0...4, using: &dice), from: 0)
    let split = clock
    var a = base, b = Device("phone", base.records)
    act(&a, Int.random(in: 0...5, using: &dice), from: split); var end = clock
    act(&b, Int.random(in: 0...5, using: &dice), from: split); end = max(end, clock) + 1
    let old = failures
    let here = Device("", merged(base.records, a.records, b.records, end)), there = Device("", merged(base.records, b.records, a.records, end))
    expect(here.running == there.running, "it matters who merges: \(here.running ?? "-") \(there.running ?? "-")")
    for task in Set(here.records.tasks.keys).union(there.records.tasks.keys) {
        expect(close(here.total(task, at: end), there.total(task, at: end)), "it matters who merges: \(here.total(task, at: end)) \(there.total(task, at: end))")
        expect(here.total(task, at: end) <= end, "more than there was")
    }
    if failures > old {
        print("  ↑ seed", seed, "until", end)
        for (name, records) in [("base", base.records), ("mac", a.records), ("phone", b.records), ("both", here.records)] {
            print("   ", name, "runs", records.timer?.task ?? "-", records.timer?.startedAt.map { ($0 - ms(0)) / 60_000 } ?? "-")
            for (id, task) in records.tasks.sorted(by: { $0.key < $1.key }) {
                print("      ", id, task.tracked / 60_000, task.events!.map { "\($0.kind) \(($0.date - ms(0)) / 60_000)" }.joined(separator: ", "))
            }
        }
        if failures > 8 { break }
    }
}

// MARK: Pressed in a Live Activity that shows more than the phone has synced

extension Device {
    var shown: Records.Shown? {
        guard let timer = records.timer, let id = timer.task, let task = records.tasks[id] else { return nil }
        return .init(task: id, title: task.title, minutes: task.minutes, tracked: task.tracked, startedAt: timer.startedAt)
    }
    mutating func press(_ button: Int, _ task: String, at: Double) {
        switch button {
        case 0: complete(task, at: at)
        case 1: running == task ? stop(at: at) : start(task, at: at)
        default: break
        }
    }
}
var learned = 0
for seed in 0..<30_000 {
    var dice = Dice(state: UInt64(seed))
    var old = Device("mac")
    old.add("X"); old.add("Y")
    var clock = 0.0
    func act(_ device: inout Device, _ times: Int) {
        for _ in 0..<times {
            clock += Double(Int.random(in: 1...40, using: &dice))
            let task = device.records.tasks.keys.sorted().randomElement(using: &dice) ?? "X"
            guard device.records.tasks[task]?.isOpen == true else { continue }
            switch Int.random(in: 0..<10, using: &dice) {
            case 0...4: device.start(task, at: clock)
            case 5, 6: device.stop(at: clock, as: Bool.random(using: &dice) ? "paused" : "slept")
            case 7: device.complete(task, at: clock)
            case 8: device.reset(task, at: clock)
            default: if device.records.tasks["Z"] == nil { device.add("Z", at: clock) }
            }
        }
    }
    act(&old, Int.random(in: 0...4, using: &dice))
    var (mac, ahead) = (old, Device("phone", old.records))
    if old.running == nil, Bool.random(using: &dice) {
        // The phone worked on something that it couldn't send.
        let task = Bool.random(using: &dice) ? "X" : "Y"
        if ahead.records.tasks[task]!.isOpen { ahead.start(task, at: clock + 1); ahead.stop(at: clock + 11); clock += 12 }
    }
    let hasUnsent = ahead.records != old.records
    act(&mac, Int.random(in: 0...4, using: &dice))
    guard let shown = mac.shown, mac.records.tasks[shown.task]!.isOpen else { continue }
    clock += 1
    let button = Int.random(in: 0...1, using: &dice), pressed = clock
    // What it would be if the phone had synced before.
    let synced = mac
    var phone = Device("phone", merged(old.records, ahead.records, synced.records, clock))
    phone.press(button, shown.task, at: pressed)
    var (base, late) = (old.records, ahead)
    if Records.learn(shown, base: &base, mine: &late.records) { learned += 1 }
    late.press(button, shown.task, at: pressed)
    act(&mac, Int.random(in: 0...3, using: &dice))
    let end = clock + 1, before = failures
    let right = Device("", merged(synced.records, phone.records, mac.records, end))
    let result = Device("", merged(base, late.records, mac.records, end))
    expect(result.running == right.running, "\(result.running ?? "nothing") runs, not \(right.running ?? "nothing")")
    // Only which of two paused tasks it is may differ, if the phone went on to another one alone.
    expect(hasUnsent || result.records.timer?.task == right.records.timer?.task, "another task is shown")
    for task in Set(result.records.tasks.keys).union(right.records.tasks.keys) {
        expect(close(result.total(task, at: end), right.total(task, at: end)), "\(task) has \(result.total(task, at: end)), not \(right.total(task, at: end))")
        expect(result.records.tasks[task]?.isOpen == right.records.tasks[task]?.isOpen, "\(task) is open or not")
    }
    if failures > before {
        print("  ↑ learning, seed", seed, "button", button, "on", shown.task, "at", pressed, "until", end)
        for (name, records) in [("old", old.records), ("shown", synced.records), ("base", base), ("mac", mac.records), ("phone", late.records), ("both", result.records), ("right", right.records)] {
            print("   ", name, "runs", records.timer?.task ?? "-", records.timer?.startedAt.map { ($0 - ms(0)) / 60_000 } ?? "-")
            for (id, task) in records.tasks.sorted(by: { $0.key < $1.key }) {
                print("      ", id, task.tracked / 60_000, task.events!.map { "\($0.kind) \(($0.date - ms(0)) / 60_000)" }.joined(separator: ", "))
            }
        }
        if failures > 8 { break }
    }
}
do {
    // The phone ran X for 13 minutes without sending it, and then the Mac started it.
    var server = Device("mac")
    server.add("X")
    var (base, phone) = (server.records, Device("phone", server.records))
    phone.start("X", at: 0); phone.stop(at: 13)
    server.start("X", at: 65)
    expect(Records.learn(server.shown!, base: &base, mine: &phone.records), "nothing was learned")
    phone.complete("X", at: 111)
    expect(close(phone.tracked("X"), 59), "X has \(phone.tracked("X")) on the phone")
    let both = Device("", merged(base, phone.records, server.records, 120))
    expect(!both.records.tasks["X"]!.isOpen && close(both.tracked("X"), 59), "X has \(both.tracked("X"))")
}
do {
    // The Mac goes silent after 20 minutes, and the server shows the task as paused.
    var server = Device("mac")
    server.add("X"); server.start("X", at: 0)
    var (base, phone) = (server.records, Device("phone", server.records))
    let shown = Records.Shown(task: "X", title: "X", minutes: 45, tracked: 20 * 60_000)
    expect(!Records.learn(shown, base: &base, mine: &phone.records), "the base changed")
    phone.start("X", at: 60)
    let both = Device("", merged(base, phone.records, server.records, 100))
    expect(both.running == "X" && close(both.total("X", at: 100), 60), "X has \(both.total("X", at: 100))")
    var mac = server
    mac.stop(at: 18, as: "slept")
    let all = Device("", merged(server.records, mac.records, both.records, 110))
    expect(all.running == "X" && close(all.total("X", at: 110), 68), "X has \(all.total("X", at: 110))")
}
expect(learned > 5_000, "it hardly ever learned anything: \(learned)")

// MARK: Alerts and ids

do {
    for minutes in 1...600 {
        let all = Milestone.all(minutes: minutes)
        expect(all.last?.remaining == 0, "\(minutes) has no end")
        for (one, next) in zip(all, all.dropFirst()) where one.text == "15 minutes left" || next.text == "15 minutes left" {
            expect(one.remaining - next.remaining >= 300 || minutes == 30, "\(minutes) minutes: \(all.map(\.text))")
        }
    }
    expect(Milestone.all(minutes: 25).map(\.text) == ["13 minutes left", "3 minutes left", "Time’s up"], "25 minutes")

    // Another version says something else. That isn't a change.
    var mac = Device("mac")
    mac.add("X"); mac.start("X", at: 0)
    var other = mac.records
    other.timer!.alerts = [.init(date: ms(5), text: "other words")]
    expect(mac.records.keepingAlerts(of: other).changes(from: other).isEmpty, "the alerts are corrected")
    mac.records.tasks["X"]!.minutes = 50; mac.records.tidy()
    expect(mac.records.keepingAlerts(of: other).changes(from: other).map(\.id) == ["task:X", "timer"], "new alerts for another length")

    let defaults = UserDefaults(suiteName: "ids-\(getpid())")!
    defaults.set("old", forKey: "deviceID")
    expect(DeviceID.find(in: defaults, machine: "one") == ("old", false), "the id from before is kept")
    expect(DeviceID.find(in: defaults, machine: nil) == ("old", false), "kept while it can't be told")
    let moved = DeviceID.find(in: defaults, machine: "two")
    expect(moved.isCopied && moved.id != "old", "a copy has its own")
    expect(DeviceID.find(in: defaults, machine: "two") == (moved.id, false), "and keeps it")
    defaults.removePersistentDomain(forName: "ids-\(getpid())")
}

// MARK: An open form while the other device changes the task

do {
    func opened(_ change: (inout TaskItem) -> Void = { _ in }) -> (TaskStore, TaskItem, () -> TaskItem) {
        let store = TaskStore(isTemporary: true)
        store.add(title: "Water plants", minutes: 45)
        var task = store.state.tasks[0]
        task.tracked = 600
        store.replace(tasks: [task], activeID: nil, startedAt: nil, startedOn: nil, timerChangedAt: nil)
        var theirs = task
        change(&theirs)
        store.replace(tasks: [theirs], activeID: nil, startedAt: nil, startedOn: nil, timerChangedAt: nil)
        return (store, task, { store.state.tasks[0] })
    }
    func planned(_ task: TaskItem) -> Int { task.events?.count { $0.kind == .planned } ?? 0 }

    var (store, form, now) = opened { $0.title = "Water all plants" }
    store.update(form, title: "Water plants", minutes: 30)
    expect(now().title == "Water all plants" && now().minutes == 30, "the old name is back: \(now())")
    (store, form, now) = opened { $0.minutes = 60 }
    store.update(form, title: "Water the roses", minutes: 45)
    expect(now().title == "Water the roses" && now().minutes == 60 && planned(now()) == 0, "the old minutes are back: \(now())")
    (store, form, now) = opened { $0.title = "Water all plants"; $0.minutes = 60 }
    let before = now()
    store.update(form, title: "Water plants", minutes: 45)
    expect(now() == before, "saving without a change changed it: \(now())")
    (store, form, now) = opened { $0.title = "Water all plants"; $0.minutes = 60 }
    store.update(form, title: "Roses", minutes: 30)
    expect(now().title == "Roses" && now().minutes == 30 && planned(now()) == 1, "what was typed last counts: \(now())")

    (store, form, now) = opened { $0.completedAt = Date(); $0.log(.completed, at: Date()) }
    let done = now()
    store.reset(form)
    expect(now() == done, "a completed task lost its time: \(now())")
    store.archive(form)
    expect(now() == done, "a completed task is archived: \(now())")
    expect(!store.isOpen(form), "the form stays open")
    (store, form, now) = opened()
    expect(store.isOpen(form), "the form closes by itself")
    store.reset(form)
    expect(now().tracked == 0, "an open task has to lose its time")
}

print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
