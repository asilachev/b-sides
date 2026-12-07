import SwiftUI

/// B-Sides: one multiplatform app for the iPhone and the Mac (docs/decisions.md → Native SwiftUI).
@main
struct BSidesApp: App {
    var body: some Scene {
        WindowGroup {
            ShelfPlaceholder()
        }
    }
}
