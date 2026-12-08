import Foundation

/// The Mac album card's size for the room the main area gives it (#151): as large as fits, up to
/// 820 × 520 pt, with the cover as tall as the card's inside and the column beside it 330 to
/// 400 pt wide.
///
/// In a narrow main area the cover, then the column, give way, down to a 120 pt cover and a
/// 220 pt column, so the card and its close button stay inside the area (#201: at the window's
/// smallest the card ran under the inspector, its close button and the tracks' lengths cut off).
public struct AlbumCardSize: Equatable, Sendable {
    public static let padding = 28.0
    public static let gap = 28.0
    public static let column = (min: 330.0, max: 400.0)
    /// The least the card shrinks to in a narrow area.
    public static let smallest = (cover: 120.0, column: 220.0)

    public let width: Double
    public let height: Double
    public let cover: Double

    public init(room: CGSize) {
        let height = min(max(room.height - 64, 360), 520)
        // 32 pt either side when there's room, down to 12 pt in a narrow area.
        let widthRoom = max(room.width - 64, min(room.width - 24, 560))
        let inside = widthRoom - 2 * Self.padding - Self.gap
        let cover = max(min(height - 2 * Self.padding, inside - Self.column.min), Self.smallest.cover)
        let column = min(max(inside - cover, Self.smallest.column), Self.column.max)
        self.cover = cover
        self.height = height
        width = 2 * Self.padding + cover + Self.gap + column
    }
}
