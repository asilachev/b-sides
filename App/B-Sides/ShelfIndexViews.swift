import BSidesKit
import SwiftUI

/// The A–Z bar below the portrait and Mac shelf (frame `02 Shelf` → Shelf Scrubber, #14): A to
/// Z and `#` spread across the width, the middle album's initial in the accent colour. A tap,
/// or a finger sliding along it, jumps the shelf to the first album of the letter under it.
struct ShelfAZBar: View {
    let index: ShelfIndex
    /// The initial of the album in the middle.
    let current: String?
    let jump: (String) -> Void

    /// The letter the finger is on while it slides, so each letter jumps once.
    @State private var touched: String?

    var body: some View {
        GeometryReader { proxy in
            let letters = ShelfIndex.letters
            HStack(spacing: 0) {
                ForEach(letters, id: \.self) { letter in
                    let isCurrent = letter == current
                    Text(letter)
                        .font(Typeface.mono(9, weight: isCurrent ? .bold : .regular, relativeTo: nil))
                        // Letters no album files under stay in the row, quieter (#14).
                        .foregroundStyle(isCurrent ? Palette.accent : index.contains(letter) ? Palette.ink : Palette.ink3)
                        .frame(maxWidth: .infinity)
                        .accessibilityLabel(letter == "#" ? "Numbers and symbols" : letter)
                        .accessibilityAddTraits(isCurrent ? [.isButton, .isSelected] : .isButton)
                        .accessibilityAction { jump(letter) }
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let share = value.location.x / max(proxy.size.width, 1)
                        let slot = min(max(Int(share * Double(letters.count)), 0), letters.count - 1)
                        let letter = letters[slot]
                        if letter != touched {
                            touched = letter
                            jump(letter)
                        }
                    }
                    .onEnded { _ in touched = nil }
            )
        }
        .frame(height: 28)
    }
}

/// The letters under the landscape shelf's spines, where each initial starts (frame
/// `03 Shelf · landscape` → Shelf Letter, #14). A letter sits under its spine, on the accent
/// dot's line, and rolls with the shelf; a tap jumps to that album.
struct ShelfSpineLetters: View {
    let index: ShelfIndex
    let geometry: ShelfGeometry
    let position: Double
    let jump: (Int) -> Void

    var body: some View {
        GeometryReader { proxy in
            let reach = geometry.reach(inWidth: proxy.size.width)
            let visible = ShelfWindow.indices(around: position, reach: reach, count: index.initials.count)
            ZStack {
                ForEach(index.marks(in: visible), id: \.index) { mark in
                    let x = Self.letterX(geometry.record(at: Double(mark.index) - position))
                    Text(mark.letter)
                        .font(Typeface.mono(8, relativeTo: nil))
                        .foregroundStyle(Palette.ink)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                        .onTapGesture { jump(mark.index) }
                        .accessibilityLabel("Jump to \(mark.letter)")
                        .accessibilityAddTraits(.isButton)
                        .offset(x: x, y: geometry.recordHeight / 2 + 9.5)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
    }

    /// Under the spine from the first record out. The middle record's spine is turned away, so
    /// its letter sits under the middle of its cover, stepped left of the accent dot so the
    /// initial shows without covering it; between the two it slides across smoothly (#85).
    private static func letterX(_ record: ShelfRecordPlacement) -> Double {
        let k = min(abs(record.offset), 1)
        let centre = (record.coverInnerEdge + record.spineOuterEdge) / 2 - 10
        let blend = k * k * (3 - 2 * k)
        return centre + (record.x - centre) * blend
    }
}
