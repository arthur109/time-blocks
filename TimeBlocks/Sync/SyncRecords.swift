import Foundation

/// Everything that is the same on all of a person's devices, in the form that Server/API.md
/// describes. What a device keeps to itself isn't in here.
nonisolated struct SyncRecords: Codable, Equatable {
    struct Task: Codable, Equatable {
        struct Event: Codable, Hashable {
            var kind: String
            var date: Int64
            var minutes: Int?
            var device: String?
        }

        var title: String
        var minutes: Int
        var day: Int64
        var tracked: Int64
        var completedAt: Int64?
        var archivedAt: Int64?
        var events: [Event]?

        var isOpen: Bool { completedAt == nil && archivedAt == nil }
    }

    struct Order: Codable, Equatable { var tasks: [String] }

    struct Timer: Codable, Equatable {
        struct Alert: Codable, Equatable {
            var date: Int64
            var text: String
        }

        var task: String?
        var startedAt: Int64?
        var device: String?
        var changedAt: Int64
        var alerts: [Alert]?
    }

    struct Device: Codable, Equatable { var type: String }

    var tasks: [String: Task] = [:]
    var order: Order?
    var timer: Timer?
    var devices: [String: Device] = [:]

    /// One of them, as it is sent. Without a value it is deleted.
    struct Record: Codable, Equatable {
        enum Value: Equatable {
            case task(Task), order(Order), timer(Timer), device(Device)
            /// Deleted, or of a kind this version doesn't know.
            case none
        }

        var id: String
        var value: Value

        private enum Keys: String, CodingKey { case id, data }

        init(id: String, value: Value) {
            self.id = id
            self.value = value
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: Keys.self)
            id = try container.decode(String.self, forKey: .id)
            value = .none
            if try container.decodeNil(forKey: .data) { return }
            switch id.prefix(while: { $0 != ":" }) {
            case "task": value = .task(try container.decode(Task.self, forKey: .data))
            case "order": value = .order(try container.decode(Order.self, forKey: .data))
            case "timer": value = .timer(try container.decode(Timer.self, forKey: .data))
            case "device": value = .device(try container.decode(Device.self, forKey: .data))
            default: break
            }
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: Keys.self)
            try container.encode(id, forKey: .id)
            switch value {
            case .task(let task): try container.encode(task, forKey: .data)
            case .order(let order): try container.encode(order, forKey: .data)
            case .timer(let timer): try container.encode(timer, forKey: .data)
            case .device(let device): try container.encode(device, forKey: .data)
            case .none: try container.encodeNil(forKey: .data)
            }
        }
    }

    mutating func apply(_ records: [Record]) {
        for record in records {
            let name = String(record.id.drop { $0 != ":" }.dropFirst())
            switch record.value {
            case .task(let task): tasks[name] = task
            case .order(let order): self.order = order
            case .timer(let timer): self.timer = timer
            case .device(let device): devices[name] = device
            case .none:
                switch record.id.prefix(while: { $0 != ":" }) {
                case "task": tasks[name] = nil
                case "order": order = nil
                case "timer": timer = nil
                case "device": devices[name] = nil
                default: break
                }
            }
        }
    }

    /// Every app version works out the alerts by itself. Where they still are for the same, the
    /// ones that are there stay, or two versions would correct each other forever.
    func keepingAlerts(of others: SyncRecords) -> SyncRecords {
        guard let theirs = others.timer, timer?.task == theirs.task, timer?.startedAt == theirs.startedAt, let id = theirs.task,
              let mine = tasks[id], let other = others.tasks[id], mine.minutes == other.minutes, mine.tracked == other.tracked
        else { return self }
        var result = self
        result.timer?.alerts = theirs.alerts
        return result
    }

    /// What turns the others into these. The order and the timer come last, so that they never
    /// mention tasks the server doesn't have yet.
    func changes(from others: SyncRecords) -> [Record] {
        func changed<Value: Equatable>(
            _ mine: [String: Value], _ theirs: [String: Value], _ kind: String, _ wrap: (Value) -> Record.Value
        ) -> [Record] {
            Set(mine.keys).union(theirs.keys).sorted().filter { mine[$0] != theirs[$0] }
                .map { Record(id: "\(kind):\($0)", value: mine[$0].map(wrap) ?? .none) }
        }
        // These are only the devices known here, which says nothing about the others.
        var records = changed(devices, others.devices.filter { devices[$0.key] != nil }, "device", Record.Value.device)
            + changed(tasks, others.tasks, "task", Record.Value.task)
        if order != others.order { records.append(Record(id: "order", value: order.map(Record.Value.order) ?? .none)) }
        if timer != others.timer { records.append(Record(id: "timer", value: timer.map(Record.Value.timer) ?? .none)) }
        return records
    }
}

// MARK: To and from the store

nonisolated extension Date {
    init(milliseconds: Int64) { self.init(timeIntervalSince1970: Double(milliseconds) / 1000) }
    var milliseconds: Int64 { Int64((timeIntervalSince1970 * 1000).rounded()) }
}

private nonisolated extension UUID {
    var text: String { uuidString.lowercased() }
}

nonisolated extension SyncRecords {
    init(_ state: TaskStore.State, deviceID: String, deviceType: String) {
        for task in state.tasks { tasks[task.id.text] = Task(task) }
        order = Order(tasks: state.tasks.filter(\.isOpen).map(\.id.text))
        devices[deviceID] = Device(type: deviceType)
        if state.activeID != nil || state.timerChangedAt != nil {
            timer = Timer(
                task: state.activeID?.text, startedAt: state.startedAt?.milliseconds, device: state.startedOn,
                // From before this was recorded.
                changedAt: (state.timerChangedAt ?? state.startedAt ?? .distantPast).milliseconds
            )
        }
        tidy()
    }

    /// The tasks in the order of the list, and the finished ones after that. What only this
    /// device knows about them is kept, and so is everything about those that didn't change.
    func tasks(keeping old: [TaskItem]) -> [TaskItem] {
        let known = Dictionary(old.map { ($0.id.text, $0) }, uniquingKeysWith: { first, _ in first })
        let places = Dictionary(old.enumerated().map { ($1.id.text, $0) }, uniquingKeysWith: { first, _ in first })
        let open = order?.tasks ?? []
        let closed = Set(tasks.keys).subtracting(open).sorted { (places[$0] ?? .max, $0) < (places[$1] ?? .max, $1) }
        return (open + closed).compactMap { id in tasks[id].flatMap { $0.item(id: id, keeping: known[id]) } }
    }

    var startedTask: (id: UUID?, startedAt: Date?) {
        (timer?.task.flatMap(UUID.init), timer?.startedAt.map(Date.init(milliseconds:)))
    }
}

private nonisolated extension SyncRecords.Task {
    init(_ item: TaskItem) {
        self.init(
            title: item.title, minutes: item.minutes, day: item.day.milliseconds,
            tracked: Int64((item.tracked * 1000).rounded()),
            completedAt: item.completedAt?.milliseconds, archivedAt: item.archivedAt?.milliseconds,
            events: item.events?.map {
                Event(kind: $0.kind.rawValue, date: $0.date.milliseconds, minutes: $0.minutes, device: $0.device)
            }
        )
    }

    func item(id: String, keeping old: TaskItem?) -> TaskItem? {
        if let old, Self(old) == self { return old }
        guard let id = UUID(uuidString: id) else { return nil }
        return TaskItem(
            id: id, title: title, minutes: minutes, day: Date(milliseconds: day),
            archivedAt: archivedAt.map(Date.init(milliseconds:)), completedAt: completedAt.map(Date.init(milliseconds:)),
            events: events?.compactMap { event in
                TaskEvent.Kind(rawValue: event.kind).map {
                    TaskEvent(kind: $0, date: Date(milliseconds: event.date), minutes: event.minutes, device: event.device)
                }
            },
            tracked: Double(tracked) / 1000, details: old?.details
        )
    }
}

extension TaskStore {
    func records(deviceType: String, deviceID: String = TaskStore.deviceID) -> SyncRecords {
        SyncRecords(state, deviceID: deviceID, deviceType: deviceType)
    }

    func apply(_ records: SyncRecords) {
        let (active, startedAt) = records.startedTask
        replace(
            tasks: records.tasks(keeping: state.tasks), activeID: active,
            // The exact time, if it is still the same stretch.
            startedAt: startedAt?.milliseconds == state.startedAt?.milliseconds ? state.startedAt : startedAt,
            startedOn: records.timer?.device, timerChangedAt: records.timer.map { Date(milliseconds: $0.changedAt) }
        )
    }
}
