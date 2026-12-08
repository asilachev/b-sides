import BSidesKit
import SwiftUI

/// The sorts as the design lists them: A–Z, Year, Added, Colour, Plays (frames `02 Shelf`,
/// `03 Shelf · landscape` and `Mac · Shelf`, #14).
extension AlbumOrder {
    static let shelfChoices: [AlbumOrder] = [.artist, .year, .dateAdded, .colour, .plays]

    /// The chip's label.
    var label: String {
        switch self {
        case .artist: "A–Z"
        case .year: "Year"
        case .dateAdded: "Added"
        case .colour: "Colour"
        case .plays: "Plays"
        }
    }

    /// The menu's longer name, also read by VoiceOver.
    var name: String {
        switch self {
        case .artist: "A–Z by artist"
        case .year: "By year"
        case .dateAdded: "By date added"
        case .colour: "By colour"
        case .plays: "By plays"
        }
    }
}

/// The portrait header's sort button: a glass circle with the sort icon, opening a menu of the
/// sorts (frame `02 Shelf` → Glass Btn arrow-down-up). Glass, because it's a control
/// (docs/design.md → Liquid Glass).
struct ShelfSortButton: View {
    @Binding var order: AlbumOrder

    var body: some View {
        Menu {
            Picker("Sort", selection: $order) {
                ForEach(AlbumOrder.shelfChoices, id: \.self) { choice in
                    Text(choice.name).tag(choice)
                }
            }
        } label: {
            Image(systemName: "arrow.up.arrow.down")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(Palette.ink)
                .frame(width: 44, height: 44)
                .glassEffect(.regular.interactive(), in: .circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Sort")
        .accessibilityValue(order.name)
    }
}

/// The sort chips of the landscape shelf and the Mac: a glass capsule with a chip per sort, the
/// chosen one on a white pill (frame `03 Shelf · landscape` → Wide Sort).
struct ShelfSortChips: View {
    @Binding var order: AlbumOrder

    var body: some View {
        HStack(spacing: 2) {
            ForEach(AlbumOrder.shelfChoices, id: \.self) { choice in
                let selected = choice == order
                Button {
                    order = choice
                } label: {
                    Text(choice.label)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(selected ? Palette.ink : Palette.ink2)
                        .padding(.horizontal, 13)
                        .frame(maxHeight: .infinity)
                        .background {
                            if selected {
                                Capsule().fill(.white.opacity(0.72))
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(choice.name)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(4)
        .frame(height: 40)
        .glassEffect(.regular, in: .capsule)
    }
}

#if os(macOS)
/// The Mac's sort chips (frame `Mac · Shelf` → Mac Sort, #104): a white well with a hairline, a
/// chip per sort in the mono face in capitals, the chosen one filled in ink. Not glass: the Mac
/// has no toolbar for it to float in, and it sits on the page like the frame draws it.
struct ShelfMacSortChips: View {
    @Binding var order: AlbumOrder
    /// Whether the chosen chip is filled: not while the list is sorted by one of its columns
    /// (#108), when the chosen sort shows only in ink.
    var isActive = true

    var body: some View {
        HStack(spacing: 2) {
            ForEach(AlbumOrder.shelfChoices, id: \.self) { choice in
                let selected = choice == order
                let filled = selected && isActive
                Button {
                    order = choice
                } label: {
                    Text(choice.label.uppercased())
                        .font(Typeface.mono(9.5, weight: .semibold, relativeTo: nil))
                        .tracking(0.8)
                        .foregroundStyle(filled ? .white : selected ? Palette.ink : Palette.ink2)
                        .padding(.horizontal, 9)
                        .frame(height: 22)
                        .background(filled ? Palette.ink : .clear, in: .rect(cornerRadius: 6))
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(choice.name)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(.white, in: .rect(cornerRadius: 9))
        .overlay {
            RoundedRectangle(cornerRadius: 9)
                .strokeBorder(Color(red: 0xE1 / 255, green: 0xE3 / 255, blue: 0xE7 / 255), lineWidth: 1)
        }
    }
}
#endif
