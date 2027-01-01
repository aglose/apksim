import SwiftUI

extension Place.Kind {
    var title: LocalizedStringKey {
        switch self {
        case .lake: "kind.lake"
        case .mountain: "kind.mountain"
        case .city: "kind.city"
        }
    }
}

struct PlaceListView: View {
    @StateObject private var model: PlaceListModel
    @EnvironmentObject private var router: Router
    @EnvironmentObject private var preferences: Preferences

    init(model: @autoclosure @escaping () -> PlaceListModel) { _model = StateObject(wrappedValue: model()) }

    var body: some View {
        List {
            Picker("list.kind", selection: $model.kind) {
                Text("kind.all").tag(Place.Kind?.none)
                ForEach(Place.Kind.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
            }
            .pickerStyle(.segmented)
            switch model.state {
            case .loading: ProgressView("list.loading")
            case .failed(let reason): Label(reason, systemImage: "xmark.octagon")
            case .rows(let rows):
                Section {
                    ForEach(rows) { row in
                        NavigationLink(value: row.id) { PlaceRow(row: row, unit: preferences.unit) }
                            .swipeActions(edge: .leading) { Button("detail.visited") { model.toggle(row) } }
                    }
                } footer: {
                    Text("list.count \(rows.count)")
                }
            }
        }
        .searchable(text: $model.query, prompt: "list.search")
        .navigationTitle("tab.places")
        .onReceive(router.searches) { model.query = $0 }
        .toolbar { ToolbarItem(placement: .status) { Text("list.searches \(model.searches)").font(.caption) } }
    }
}

struct PlaceRow: View {
    let row: PlaceListModel.Row
    let unit: Preferences.Unit

    var body: some View {
        HStack {
            VStack(alignment: .leading) {
                Text(row.place.name).font(.headline)
                Text(row.place.distance.converted(to: unit.length),
                     format: .measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(0...1))))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if row.isVisited { Image(systemName: "checkmark.seal.fill").foregroundStyle(.green).accessibilityLabel("detail.visited") }
        }
    }
}

struct PlaceDetailView: View {
    @StateObject private var model: PlaceDetailModel
    @EnvironmentObject private var preferences: Preferences
    @State private var selected: Int?
    @State private var page = 0

    init(model: @autoclosure @escaping () -> PlaceDetailModel) { _model = StateObject(wrappedValue: model()) }

    var body: some View {
        Group {
            if let place = model.place {
                ScrollView { content(place).padding() }.navigationTitle(place.name)
            } else if let problem = model.problem {
                ContentUnavailableView("detail.missing", systemImage: "questionmark.folder", description: Text(problem))
            } else {
                ProgressView()
            }
        }
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func content(_ place: Place) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Toggle("detail.visited", isOn: Binding(get: { model.entry != nil }, set: { _ in model.toggleVisited() }))
            if let entry = model.entry {
                Text("detail.since \(entry.visitedAt.formatted(date: .long, time: .omitted))").font(.caption)
                NoteEditor(text: $model.note, isLarge: preferences.largeText)
                    .frame(height: 90)
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(.quaternary))
            }
            Text("detail.heights").font(.headline)
            HeightProfile(heights: place.heights, selection: $selected).frame(height: 120)
            if let selected {
                Text("detail.height \(selected + 1) \(place.heights[selected].formatted(.number.precision(.fractionLength(0))))")
            } else {
                Text("detail.touch").foregroundStyle(.secondary)
            }
            PageViewController(pages: facts(place).map { FactCard(text: $0) }, page: $page).frame(height: 110)
            HStack {
                Text("detail.page \(page + 1) \(facts(place).count)").font(.caption)
                Spacer()
                Button("detail.nextPage") { page = (page + 1) % facts(place).count }
            }
        }
    }

    private func facts(_ place: Place) -> [LocalizedStringKey] {
        var facts: [LocalizedStringKey] = [place.kind.title, "fact.steps \(Int(place.kilometers * 1300))"]
        if let year = place.founded { facts.append("fact.founded \(String(year))") }
        return facts
    }
}

struct FactCard: View {
    @Environment(\.locale) private var locale
    let text: LocalizedStringKey

    var body: some View {
        VStack {
            Text(text).font(.title3)
            Text(verbatim: locale.identifier).font(.caption2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.teal.opacity(0.2), in: RoundedRectangle(cornerRadius: 12))
    }
}

struct JournalView: View {
    @StateObject private var model: JournalModel
    @EnvironmentObject private var router: Router
    @EnvironmentObject private var preferences: Preferences

    init(model: @autoclosure @escaping () -> JournalModel) { _model = StateObject(wrappedValue: model()) }

    var body: some View {
        NavigationView {
            VStack {
                if model.items.isEmpty {
                    Text("journal.empty")
                } else {
                    Text("journal.total \(Measurement(value: model.kilometers, unit: UnitLength.kilometers).converted(to: preferences.unit.length).formatted(.measurement(width: .wide, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(0)))))")
                        .padding(.top)
                    JournalCollection(items: model.items) { id in
                        router.path = [id]
                        router.tab = .places
                    }
                }
            }
            .navigationBarTitle("tab.journal")
        }
        .navigationViewStyle(.stack)
    }
}
