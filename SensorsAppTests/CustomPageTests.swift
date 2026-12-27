import Foundation
import Testing
@testable import SensorsApp

@MainActor
struct CustomPageTests {
    private let defaults: UserDefaults

    init() {
        defaults = UserDefaults(suiteName: "CustomPageTests-\(UUID().uuidString)")!
    }

    private func page(_ readings: [Reading]) -> CustomPage {
        defaults.set(readings.map(\.rawValue), forKey: "customPage")
        return CustomPage(defaults: defaults)
    }

    @Test func newReadingGoesWhereItIsDropped() {
        let page = page([.speed, .gravity])
        page.place(.steps, at: .gravity)
        page.place(.battery)
        #expect(page.readings == [.speed, .steps, .gravity, .battery])
    }

    @Test func readingsMoveInBothDirections() {
        let page = page([.speed, .gravity, .steps])
        page.place(.speed, at: .steps)
        #expect(page.readings == [.gravity, .steps, .speed])
        page.place(.speed, at: .gravity)
        #expect(page.readings == [.speed, .gravity, .steps])
        page.place(.speed, at: .speed)
        #expect(page.readings == [.speed, .gravity, .steps])
    }

    @Test func layoutIsSavedEvenWhenEmpty() {
        let page = page([.speed, .gravity])
        page.remove(.speed)
        #expect(CustomPage(defaults: defaults).readings == [.gravity])
        page.remove(.gravity)
        #expect(CustomPage(defaults: defaults).readings.isEmpty)
    }

    @Test func unknownSavedReadingsAreSkipped() {
        defaults.set(["speed", "removedReading"], forKey: "customPage")
        #expect(CustomPage(defaults: defaults).readings == [.speed])
    }
}
