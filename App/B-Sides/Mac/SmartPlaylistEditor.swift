#if os(macOS)
import BSidesKit
import SwiftUI
import os

/// The values the library holds for the fields with names, offered beside their text fields.
struct SmartSuggestions: Equatable {
    var artists: [String] = []
    var genres: [String] = []
    var styles: [String] = []
    var moods: [String] = []
    var labels: [String] = []

    init() {}

    init(albums: [Album]) {
        func distinct(_ values: some Sequence<String>) -> [String] {
            var seen = Set<String>()
            return values.filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
                .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        }
        artists = distinct(albums.compactMap(\.artistName))
        genres = distinct(albums.flatMap(\.genres))
        styles = distinct(albums.flatMap(\.styles))
        moods = distinct(albums.flatMap(\.moods))
        labels = distinct(albums.compactMap(\.label))
    }

    func values(for field: SmartField) -> [String] {
        switch field {
        case .artist: artists
        case .genre: genres
        case .style: styles
        case .mood: moods
        case .label: labels
        default: []
        }
    }
}

/// The smart playlist editor (#127): a name, "Match all/any of these rules", the rules, a limit
/// and an order, with how many albums match as the rules change. A new playlist can start from a
/// template; the user starts with no playlists at all.
struct SmartPlaylistEditor: View {
    let draft: PlaylistEditing.Draft
    let playlists: PlaylistLibrary
    let suggestions: SmartSuggestions
    let save: (SmartPlaylist) -> Void
    let cancel: () -> Void

    @State private var playlist: SmartPlaylist
    @State private var preview: SmartPlaylistResult?
    @FocusState private var nameFocused: Bool

    init(
        draft: PlaylistEditing.Draft, playlists: PlaylistLibrary, suggestions: SmartSuggestions,
        save: @escaping (SmartPlaylist) -> Void, cancel: @escaping () -> Void
    ) {
        self.draft = draft
        self.playlists = playlists
        self.suggestions = suggestions
        self.save = save
        self.cancel = cancel
        _playlist = State(initialValue: draft.playlist)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            heading
            nameRow
            Divider()
            matchRow
            rules
            Divider()
            limitAndOrder
            previewLine
            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: cancel)
                    .keyboardShortcut(.cancelAction)
                Button(draft.isNew ? "Create" : "Save") { save(cleaned) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(cleaned.name.isEmpty)
            }
        }
        .padding(22)
        .frame(width: 680)
        .background(Palette.background)
        .focusEffectDisabled()
        .onAppear { nameFocused = draft.isNew }
        .task(id: PreviewKey(playlist: playlist, version: playlists.libraryVersion)) {
            await evaluate()
        }
    }

    private struct PreviewKey: Hashable {
        let playlist: SmartPlaylist
        let version: Int
    }

    /// The playlist as saved: its name trimmed.
    private var cleaned: SmartPlaylist {
        var playlist = playlist
        playlist.name = playlist.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return playlist
    }

    // MARK: Parts

    private var heading: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(draft.isNew ? "NEW SMART PLAYLIST" : "EDIT SMART PLAYLIST")
                .font(Typeface.mono(9.5, weight: .medium))
                .tracking(0.8)
                .foregroundStyle(Palette.ink3)
            Spacer()
            if draft.isNew {
                Menu("Start from") {
                    Button("Blank") { reset(to: SmartPlaylist(id: playlist.id, name: "")) }
                    Divider()
                    ForEach(SmartPlaylist.templates(), id: \.name) { template in
                        Button(template.name) {
                            var copy = template
                            copy.id = playlist.id
                            reset(to: copy)
                        }
                    }
                }
                .fixedSize()
                .help("Start from a ready-made set of rules")
            }
        }
    }

    private var nameRow: some View {
        TextField("Name", text: $playlist.name, prompt: Text("Name"))
            .textFieldStyle(.plain)
            .font(Typeface.display(28, relativeTo: nil))
            .foregroundStyle(Palette.ink)
            .focused($nameFocused)
    }

    private var matchRow: some View {
        HStack(spacing: 8) {
            Text("Match")
            Picker("Match", selection: $playlist.match) {
                Text("all").tag(SmartMatch.all)
                Text("any").tag(SmartMatch.any)
            }
            .labelsHidden()
            .fixedSize()
            Text(playlist.rules.count == 1 ? "of this rule" : "of these rules")
            Spacer()
            Button("Add Rule", systemImage: "plus") { addRule(after: nil) }
        }
        .font(.system(size: 13))
    }

    private var rules: some View {
        VStack(alignment: .leading, spacing: 8) {
            if playlist.rules.isEmpty {
                Text("No rules: the playlist holds the whole library.")
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.ink3)
            }
            ScrollView {
                VStack(spacing: 8) {
                    ForEach($playlist.rules) { $rule in
                        SmartRuleRow(
                            rule: $rule, suggestions: suggestions.values(for: rule.field),
                            add: { addRule(after: rule.id) },
                            remove: { playlist.rules.removeAll { $0.id == rule.id } })
                    }
                }
            }
            .frame(maxHeight: 300)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var limitAndOrder: some View {
        Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 10) {
            GridRow {
                Toggle("Limit to", isOn: limitOn)
                HStack(spacing: 8) {
                    TextField("Count", value: limitCount, format: .number)
                        .frame(width: 64)
                        .multilineTextAlignment(.trailing)
                    Picker("Unit", selection: limitUnit) {
                        Text("tracks").tag(SmartLimit.Unit.tracks)
                        Text("albums").tag(SmartLimit.Unit.albums)
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                .disabled(playlist.limit == nil)
            }
            GridRow {
                Text("Order by")
                HStack(spacing: 8) {
                    Picker("Order", selection: sortKey) {
                        ForEach(SmartSort.Key.allCases, id: \.self) { key in Text(key.title).tag(key) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    if playlist.sort.key != .random {
                        Toggle("Reversed", isOn: reversed)
                    }
                }
            }
        }
        .font(.system(size: 13))
    }

    @ViewBuilder
    private var previewLine: some View {
        HStack(spacing: 6) {
            if let preview {
                let ready = preview.entries.count - preview.pendingCount
                Text(previewText(ready: ready, pending: preview.pendingCount))
            } else {
                ProgressView().controlSize(.mini)
                Text("Looking through the library…")
            }
        }
        .font(Typeface.mono(10, weight: .medium))
        .foregroundStyle(Palette.ink2)
    }

    private func previewText(ready: Int, pending: Int) -> String {
        var text = "MATCHES \(SmartPlaylistSummary.count(ready, "album").uppercased())"
        if pending > 0 {
            // docs/design.md → Smart playlists: rules on tracks see the tracks known so far.
            text += " · \(pending.formatted()) MORE TO CHECK WHEN THEIR TRACKS LIST"
        }
        if let limit = playlist.limit {
            text += " · AT MOST \(SmartPlaylistSummary.count(limit.count, limit.unit == .albums ? "album" : "track").uppercased())"
        }
        return text
    }

    // MARK: Bindings

    private var limitOn: Binding<Bool> {
        Binding(
            get: { playlist.limit != nil },
            set: { playlist.limit = $0 ? (playlist.limit ?? SmartLimit(count: 25, unit: .tracks)) : nil })
    }

    private var limitCount: Binding<Int> {
        Binding(
            get: { playlist.limit?.count ?? 25 },
            set: { playlist.limit?.count = max(1, $0) })
    }

    private var limitUnit: Binding<SmartLimit.Unit> {
        Binding(get: { playlist.limit?.unit ?? .tracks }, set: { playlist.limit?.unit = $0 })
    }

    private var sortKey: Binding<SmartSort.Key> {
        Binding(get: { playlist.sort.key }, set: { playlist.sort = SmartSort(key: $0) })
    }

    private var reversed: Binding<Bool> {
        Binding(
            get: { playlist.sort.descending != playlist.sort.key.descendsByDefault },
            set: { playlist.sort.descending = $0 != playlist.sort.key.descendsByDefault })
    }

    // MARK: Actions

    private func addRule(after id: SmartRule.ID?) {
        let rule = SmartRule(field: .genre, text: suggestions.genres.first ?? "")
        if let id, let index = playlist.rules.firstIndex(where: { $0.id == id }) {
            playlist.rules.insert(rule, at: index + 1)
        } else {
            playlist.rules.append(rule)
        }
    }

    /// A template, keeping the name the user typed if any.
    private func reset(to template: SmartPlaylist) {
        let typed = playlist.name.trimmingCharacters(in: .whitespaces)
        playlist = template
        if !typed.isEmpty { playlist.name = typed }
    }

    private func evaluate() async {
        // A pause, so typing doesn't evaluate on every key.
        try? await Task.sleep(for: .milliseconds(150))
        guard !Task.isCancelled, let library = playlists.library else { return }
        let evaluator = SmartPlaylistEvaluator(playlist)
        let result = await Task.detached(priority: .userInitiated) { evaluator.evaluate(library) }.value
        guard !Task.isCancelled else { return }
        preview = result
        #if DEBUG
            Logger(subsystem: "com.silachev.bsides", category: "playlists").notice(
                "Editor preview: \(result.entries.count) albums, \(result.pendingCount) waiting for tracks")
        #endif
    }
}

/// One rule: field, operator and a value editor that suits the field.
private struct SmartRuleRow: View {
    @Binding var rule: SmartRule
    let suggestions: [String]
    let add: () -> Void
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Picker("Field", selection: field) {
                ForEach(SmartField.allCases, id: \.self) { field in
                    Text(field.title).tag(field)
                    if field == .rating { Divider() }
                }
            }
            .labelsHidden()
            .frame(width: 140)
            Picker("Comparison", selection: $rule.op) {
                ForEach(rule.field.operators, id: \.self) { op in Text(op.title).tag(op) }
            }
            .labelsHidden()
            .frame(width: 150)
            value
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Remove Rule", systemImage: "minus", action: remove)
                .labelStyle(.iconOnly)
                .help("Remove this rule")
            Button("Add Rule", systemImage: "plus", action: add)
                .labelStyle(.iconOnly)
                .help("Add a rule below")
        }
        .font(.system(size: 13))
    }

    /// A new field keeps nothing of the old one's value, and takes its first operator.
    private var field: Binding<SmartField> {
        Binding(
            get: { rule.field },
            set: { field in
                guard field != rule.field else { return }
                rule = SmartRule(id: rule.id, field: field, number: Self.defaultNumber(field), date: Date())
            })
    }

    private static func defaultNumber(_ field: SmartField) -> Double {
        switch field.kind {
        case .decade: 1990
        case .number: field == .year ? 2000 : 1
        case .stars: 4
        case .duration: 5 * 60
        case .date: 1
        default: 0
        }
    }

    @ViewBuilder
    private var value: some View {
        switch rule.field.kind {
        case .text, .tags:
            HStack(spacing: 4) {
                TextField("Value", text: $rule.text)
                if !suggestions.isEmpty {
                    Menu {
                        ForEach(suggestions.prefix(300), id: \.self) { value in
                            Button(value) { rule.text = value }
                        }
                    } label: {
                        Image(systemName: "chevron.down")
                    }
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("Choose from the library")
                }
            }
        case .number:
            HStack(spacing: 6) {
                TextField("Value", value: $rule.number, format: .number.grouping(.never))
                    .frame(width: 70)
                if rule.op == .between {
                    Text("and")
                    TextField("Upper", value: $rule.upper, format: .number.grouping(.never))
                        .frame(width: 70)
                }
            }
        case .decade:
            Picker("Decade", selection: $rule.number) {
                ForEach(Array(stride(from: 2020, through: 1900, by: -10)), id: \.self) { year in
                    Text("\(year)s").tag(Double(year))
                }
            }
            .labelsHidden()
            .fixedSize()
        case .stars:
            Picker("Stars", selection: $rule.number) {
                ForEach(0...5, id: \.self) { stars in
                    Text(stars == 0 ? "No stars" : String(repeating: "★", count: stars) + String(repeating: "☆", count: 5 - stars))
                        .tag(Double(stars))
                }
            }
            .labelsHidden()
            .fixedSize()
        case .duration:
            HStack(spacing: 6) {
                TextField("Minutes", value: minutes(\.number), format: .number)
                    .frame(width: 56)
                if rule.op == .between {
                    Text("and")
                    TextField("Minutes", value: minutes(\.upper), format: .number)
                        .frame(width: 56)
                }
                Text("minutes")
            }
        case .date:
            if rule.op == .inTheLast || rule.op == .notInTheLast {
                HStack(spacing: 6) {
                    TextField("Count", value: $rule.number, format: .number)
                        .frame(width: 56)
                    Picker("Period", selection: $rule.period) {
                        ForEach(SmartPeriod.allCases, id: \.self) { period in Text(period.rawValue).tag(period) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            } else {
                DatePicker("Date", selection: $rule.date, displayedComponents: .date)
                    .labelsHidden()
                    .fixedSize()
            }
        }
    }

    /// A length in seconds, edited in minutes.
    private func minutes(_ path: WritableKeyPath<SmartRule, Double>) -> Binding<Double> {
        Binding(
            get: { rule[keyPath: path] / 60 },
            set: { rule[keyPath: path] = max(0, $0) * 60 })
    }
}
#endif
