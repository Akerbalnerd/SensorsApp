import Testing
@testable import SensorsApp

struct FormattingTests {
    @Test(arguments: [
        (SpeedUnit.kilometersPerHour, "36.00"),
        (.milesPerHour, "22.37"),
        (.metersPerSecond, "10.00"),
        (.knots, "19.44"),
    ])
    func convertsTenMetersPerSecond(unit: SpeedUnit, expected: String) {
        #expect(format(unit.convert(metersPerSecond: 10)) == expected)
    }

    @Test func negativeCoreLocationValuesAreInvalid() {
        #expect((-1.0).validReading == nil)
        #expect(0.0.validReading == 0)
    }

    @Test func missingValuesShowADash() {
        #expect(format(nil, unit: "m") == noReading)
        #expect(format(.nan) == noReading)
    }

    @Test func onlyDegreesTouchTheNumber() {
        #expect(format(317, decimals: 0, unit: "°") == "317°")
        #expect(format(5, decimals: 0, unit: "m") == "5 m")
    }

    @Test func compassPointsWrapAroundNorth() {
        #expect(compassPoint(0) == "N")
        #expect(compassPoint(317) == "NW")
        #expect(compassPoint(359) == "N")
    }

    @Test func roundedZeroHasNoMinusSign() {
        #expect(format(-0.001) == "0.00")
        #expect(format(-0.01) == "-0.01")
    }
}
