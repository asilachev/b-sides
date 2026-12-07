import BSidesKit
import SwiftUI

/// A stand-in for the shelf until #13 draws it: flat spines placed by `ShelfGeometry`, so the app
/// already runs on the package's logic. No covers, text or swiping yet.
struct ShelfPlaceholder: View {
    /// The loaded library's name and size, shown until the real shelf draws its albums.
    var title = "B-Sides"
    var albumCount = 0

    /// Made-up spine colours (AGENTS.md → Ground rules: demo data only).
    private static let demoSpines: [Color] = [
        Color(red: 0.89, green: 0.42, blue: 0.29), Color(red: 0.95, green: 0.77, blue: 0.31),
        Color(red: 0.36, green: 0.62, blue: 0.48), Color(red: 0.20, green: 0.33, blue: 0.56),
        Color(red: 0.12, green: 0.27, blue: 0.76), Color(red: 0.55, green: 0.36, blue: 0.70),
        Color(red: 0.85, green: 0.33, blue: 0.47), Color(red: 0.93, green: 0.89, blue: 0.82),
        Color(red: 0.16, green: 0.17, blue: 0.20), Color(red: 0.64, green: 0.73, blue: 0.80),
        Color(red: 0.78, green: 0.55, blue: 0.33),
    ]

    var body: some View {
        VStack(spacing: 24) {
            Text(title)
                .font(.largeTitle.weight(.heavy))
            GeometryReader { proxy in
                let height = min(270, proxy.size.height * 0.8)
                let geometry = ShelfGeometry(recordHeight: height)
                let middle = Self.demoSpines.count / 2
                ZStack {
                    ForEach(Self.demoSpines.indices, id: \.self) { index in
                        let record = geometry.record(at: Double(index - middle))
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(Self.demoSpines[index])
                            .frame(width: record.spineWidth, height: record.size)
                            .offset(x: record.x)
                            .zIndex(record.zIndex)
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
            }
            .frame(maxHeight: 320)
            Text("\(albumCount) albums · the shelf arrives with #13.")
                .font(.footnote.monospaced())
                .foregroundStyle(.secondary)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // docs/design.md → Look: a calm light grey surface; the dark scheme comes later.
        .background(Color(red: 0.93, green: 0.93, blue: 0.94))
        .environment(\.colorScheme, .light)
    }
}

#Preview {
    ShelfPlaceholder()
}
