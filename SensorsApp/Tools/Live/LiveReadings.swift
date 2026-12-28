import ActivityKit
import Foundation
import Observation

/// The module name tells it from the app's own `Activity`, which is what the person is doing.
private typealias ShownActivity = ActivityKit.Activity<ReadingsActivity>

/// Shows chosen readings in a Live Activity and keeps the app measuring in the background for it.
@MainActor
@Observable
final class LiveReadings {
    static let slotCount = 4

    /// Stays on until the person turns it off or removes the Live Activity from the lock screen.
    /// iOS ends a Live Activity after eight hours, so opening the app replaces one that is over an hour old.
    private(set) var isOn: Bool {
        didSet { defaults.set(isOn, forKey: "liveActivity") }
    }
    /// The main reading first, which is always there, and then up to three more.
    private(set) var slots: [LiveMetric?] {
        didSet { defaults.set(slots.map { $0?.id ?? "" }, forKey: "liveActivityReadings") }
    }
    private(set) var problem: String?

    /// iOS only lets an app start a Live Activity while it is in front.
    @ObservationIgnored var isInFront = false

    /// Of the Live Activity that is showing.
    @ObservationIgnored private var activityID: String?
    @ObservationIgnored private var startedAt = Date.distantPast
    @ObservationIgnored private var watcher: Task<Void, Never>?
    @ObservationIgnored private var isSending = false
    @ObservationIgnored private var sent: ReadingsActivity.ContentState?
    @ObservationIgnored private var lastSent = Date.distantPast
    @ObservationIgnored private let request = UUID()
    @ObservationIgnored private let defaults: UserDefaults

    /// In seconds. iOS may show fewer updates than it gets.
    private static let pace = 2.0
    /// Says that the readings are still right when none of them changed.
    private static let longestSilence = 20.0
    private static let staleAfter = 60.0
    private static let renewAfter = 3600.0

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        isOn = defaults.bool(forKey: "liveActivity")
        var slots = (defaults.stringArray(forKey: "liveActivityReadings") ?? ["speed", "altitude", "flight.climb", "cabinAltitude"])
            .prefix(Self.slotCount).map(LiveMetric.init(id:))
        slots += Array(repeating: nil, count: Self.slotCount - slots.count)
        if slots[0] == nil { slots[0] = .reading(.speed) }
        self.slots = slots
    }

    var needs: SensorNeeds {
        // GPS is also what lets the app go on in the background.
        slots.compactMap { $0?.needs }.reduce(.location) { $0.union($1) }
    }

    var needsDestination: Bool { slots.contains { $0?.needsDestination ?? false } }

    /// The main reading can't be empty, so its metric can only go to a slot that has another one to give back.
    func canChoose(_ metric: LiveMetric?, for slot: Int) -> Bool {
        guard let metric else { return slot > 0 }
        return slots[0] != metric || slots[slot] != nil
    }

    /// Puts a metric in a slot. If another slot has it, the two change places.
    func choose(_ metric: LiveMetric?, for slot: Int) {
        guard slots[slot] != metric, canChoose(metric, for: slot) else { return }
        var updated = slots
        if let metric, let other = updated.firstIndex(of: metric) { updated[other] = updated[slot] }
        updated[slot] = metric
        slots = updated
        lastSent = .distantPast
    }

    func setOn(_ on: Bool, with sensors: Sensors) {
        problem = nil
        isOn = on
        if !on { stop(sensors) }
    }

    func state(from sensors: Sensors, flight: FlightSession) -> ReadingsActivity.ContentState {
        let items = slots.compactMap { $0?.item(from: sensors, flight: flight) }
        return ReadingsActivity.ContentState(main: items[0], extras: Array(items.dropFirst()))
    }

    /// Called on every refresh of the readings.
    func refresh(from sensors: Sensors, flight: FlightSession) {
        guard isOn else { return }
        let isMissing = activityID == nil
        // A new one also gets a new eight hours.
        if isInFront, isMissing || abs(sensors.now.timeIntervalSince(startedAt)) > Self.renewAfter {
            start(with: state(from: sensors, flight: flight), sensors: sensors)
        }
        guard let activityID, !isSending else { return }
        let silence = abs(sensors.now.timeIntervalSince(lastSent))
        guard silence >= Self.pace else { return }
        sensors.request(needs, for: request)
        let state = state(from: sensors, flight: flight)
        guard state != sent || silence >= Self.longestSilence else { return }
        (sent, lastSent, isSending) = (state, sensors.now, true)
        let staleDate = Date.now.addingTimeInterval(Self.staleAfter)
        Task {
            await Self.update(activityID, to: state, staleDate: staleDate)
            isSending = false
        }
    }

    private func start(with state: ReadingsActivity.ContentState, sensors: Sensors) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            return fail("Live Activities are off for this app in Settings.", sensors)
        }
        // Left over from when the app was closed.
        let old = ShownActivity.activities.map(\.id)
        do {
            let content = ActivityContent(state: state, staleDate: Date.now.addingTimeInterval(Self.staleAfter))
            let id = try ShownActivity.request(attributes: ReadingsActivity(), content: content).id
            (activityID, sent, lastSent, startedAt) = (id, state, sensors.now, sensors.now)
            sensors.location.runsInBackground = true
            sensors.request(needs, for: request)
            watcher?.cancel()
            watcher = Task { [weak self, weak sensors] in
                let wasRemoved = await Self.waitForEnd(of: id)
                guard !Task.isCancelled, let self, let sensors, activityID == id else { return }
                if wasRemoved { isOn = false }
                stop(sensors)
            }
        } catch {
            // One that is still showing can stay.
            guard activityID == nil else { return startedAt = sensors.now }
            fail("The Live Activity could not be started. \(error.localizedDescription)", sensors)
        }
        if !old.isEmpty { Task { await Self.end(old) } }
    }

    private func fail(_ problem: String, _ sensors: Sensors) {
        self.problem = problem
        isOn = false
        stop(sensors)
    }

    private func stop(_ sensors: Sensors) {
        watcher?.cancel()
        watcher = nil
        sensors.request([], for: request)
        sensors.location.runsInBackground = false
        // After eight hours the last readings may stay on the lock screen, so only what was turned off is removed.
        if !isOn {
            let ids = ShownActivity.activities.map(\.id)
            if !ids.isEmpty { Task { await Self.end(ids) } }
        }
        activityID = nil
        sent = nil
    }

    // These look the activity up by its identifier, because an activity can't cross from the main actor.

    private nonisolated static func update(_ id: String, to state: ReadingsActivity.ContentState, staleDate: Date) async {
        for activity in ShownActivity.activities where activity.id == id {
            await activity.update(ActivityContent(state: state, staleDate: staleDate))
        }
    }

    private nonisolated static func end(_ ids: [String]) async {
        for activity in ShownActivity.activities where ids.contains(activity.id) {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }

    /// Whether the person removed it. Otherwise iOS ended it.
    private nonisolated static func waitForEnd(of id: String) async -> Bool {
        guard let activity = ShownActivity.activities.first(where: { $0.id == id }) else { return false }
        for await state in activity.activityStateUpdates {
            if state == .dismissed { return true }
            if state == .ended { return false }
        }
        return false
    }
}
