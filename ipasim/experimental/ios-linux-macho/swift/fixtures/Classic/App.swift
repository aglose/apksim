import SwiftUI

// SwiftUI as iOS 15 has it: NavigationView, ObservableObject, sheets, lists and forms.
@main
struct ClassicApp: App {
    @StateObject private var garden = Garden()
    @StateObject private var preferences = Preferences()

    var body: some Scene {
        WindowGroup {
            TabView {
                PlantList()
                    .tabItem { Label("Plants", systemImage: "leaf") }
                PlacesView()
                    .tabItem { Label("Places", systemImage: "square.grid.2x2") }
                PreferencesView()
                    .tabItem { Label("Options", systemImage: "gear") }
            }
            .environmentObject(garden)
            .environmentObject(preferences)
            .accentColor(preferences.accent)
        }
    }
}

struct PlantList: View {
    @EnvironmentObject private var garden: Garden
    @EnvironmentObject private var preferences: Preferences
    @State private var isAdding = false
    @State private var asksToWater = false

    var body: some View {
        NavigationView {
            List {
                Section {
                    ForEach($garden.plants) { $plant in
                        NavigationLink {
                            PlantDetail(plant: $plant)
                        } label: {
                            PlantRow(plant: plant, showsLitres: preferences.showsLitres)
                        }
                    }
                    .onDelete { garden.plants.remove(atOffsets: $0) }
                } header: {
                    Text("My Plants")
                } footer: {
                    Text(garden.summary)
                }
            }
            .navigationTitle("Garden")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Water All") { asksToWater = true }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { isAdding = true } label: { Image(systemName: "plus") }
                        .accessibilityLabel("Add Plant")
                }
            }
            .sheet(isPresented: $isAdding) { AddPlant() }
            .alert("Water every plant?", isPresented: $asksToWater) {
                Button("Water") { garden.waterAll() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This takes \(garden.plants.map(\.litres).reduce(0, +), specifier: "%.1f") litres.")
            }
        }
        .navigationViewStyle(.stack)
    }
}

struct PlantRow: View {
    let plant: Plant
    let showsLitres: Bool

    var body: some View {
        HStack {
            Circle()
                .fill(plant.isWatered ? Color.blue : Color.gray.opacity(0.4))
                .frame(width: 12, height: 12)
            Text(plant.name)
            Spacer()
            if showsLitres {
                Text("\(plant.litres, specifier: "%.1f") l")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }
        }
    }
}

struct PlantDetail: View {
    @Binding var plant: Plant

    var body: some View {
        Form {
            Section("About") {
                TextField("Name", text: $plant.name)
                Toggle("Watered", isOn: $plant.isWatered)
            }
            Section {
                VStack(alignment: .leading) {
                    Text("Needs \(plant.litres, specifier: "%.1f") litres")
                    Slider(value: $plant.litres, in: 0...4, step: 0.5) { Text("Litres") }
                }
                Picker("Place", selection: $plant.place) {
                    ForEach(Plant.Place.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
            }
        }
        .navigationTitle(plant.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct AddPlant: View {
    @EnvironmentObject private var garden: Garden
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @FocusState private var isTyping: Bool

    var body: some View {
        NavigationView {
            Form {
                TextField("New plant", text: $name)
                    .focused($isTyping)
                    .submitLabel(.done)
                    .onSubmit(save)
                if name.isEmpty { Text("Give it a name").foregroundColor(.secondary) }
            }
            .navigationTitle("Add")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(name.isEmpty) }
            }
            .onAppear { isTyping = true }
        }
        .navigationViewStyle(.stack)
    }

    private func save() {
        guard !name.isEmpty else { return }
        garden.add(Plant(name: name, litres: 1))
        dismiss()
    }
}

struct PlacesView: View {
    @EnvironmentObject private var garden: Garden
    private let columns = [GridItem(.adaptive(minimum: 140), spacing: 12)]

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(Plant.Place.allCases) { place in
                    VStack {
                        Text(place.rawValue).bold()
                        Text("\(garden.plants.filter { $0.place == place }.count) here")
                    }
                    .frame(maxWidth: .infinity, minHeight: 100)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color.green.opacity(0.15)))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.green))
                }
            }
            .padding()
        }
    }
}

struct PreferencesView: View {
    @EnvironmentObject private var preferences: Preferences

    var body: some View {
        Form {
            Toggle("Show Litres", isOn: preferences.$showsLitres)
            ColorPicker("Accent", selection: $preferences.accent)
            Text(preferences.showsLitres ? "Litres are shown" : "Litres are hidden")
        }
    }
}
