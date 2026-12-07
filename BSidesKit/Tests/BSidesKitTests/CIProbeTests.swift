import Testing
import BSidesKit

// A deliberate warning in a passing test, to show CI goes red on one (#2). Removed before merging.
@Test("CI fails on a warning")
func ciFailsOnAWarning() {
    let unused = SpineInk(red: 1, green: 1, blue: 1)
    #expect(SpineInk(red: 1, green: 1, blue: 1) == .dark)
}
