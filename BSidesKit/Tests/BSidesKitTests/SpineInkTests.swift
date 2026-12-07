import Testing
@testable import BSidesKit

@Suite("Spine ink")
struct SpineInkTests {
    @Test("A light spine gets dark ink")
    func lightSpineGetsDarkInk() {
        #expect(SpineInk(red: 0.99, green: 0.99, blue: 0.98) == .dark)
    }

    @Test("A dark spine gets white ink")
    func darkSpineGetsLightInk() {
        #expect(SpineInk(red: 0.0, green: 0.09, blue: 0.26) == .light)
    }

    @Test("The threshold is a luma of 0.58")
    func thresholdIsLuma058() {
        #expect(SpineInk(red: 0.58, green: 0.58, blue: 0.58) == .light)
        #expect(SpineInk(red: 0.59, green: 0.59, blue: 0.59) == .dark)
    }
}
