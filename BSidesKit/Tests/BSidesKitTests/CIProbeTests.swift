import Testing
import BSidesKit

// A deliberate failure, to show CI goes red on one (#2). Removed before merging.
@Test("CI fails on a failing test")
func ciFailsOnAFailingTest() {
    #expect(SpineInk(red: 1, green: 1, blue: 1) == .light)
}
