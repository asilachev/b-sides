/// The colour of the text printed on a spine (docs/design.md → The shelf → Spine).
public enum SpineInk: Equatable, Sendable {
    /// #0E0F12, on light spines.
    case dark
    /// White, on dark spines.
    case light

    /// Dark ink on a spine whose luma (Rec. 601) is above 0.58, white below it.
    public init(red: Double, green: Double, blue: Double) {
        let luma = 0.299 * red + 0.587 * green + 0.114 * blue
        self = luma > 0.58 ? .dark : .light
    }
}
