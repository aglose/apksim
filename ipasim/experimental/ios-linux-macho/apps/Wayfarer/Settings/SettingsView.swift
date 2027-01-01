import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var preferences: Preferences
    @Environment(\.locale) private var locale
    @Environment(\.openURL) private var openURL

    var body: some View {
        NavigationStack {
            Form {
                Section("settings.display") {
                    Picker("settings.unit", selection: $preferences.unit) {
                        ForEach(Preferences.Unit.allCases) { unit in
                            Text(verbatim: name(of: unit)).tag(unit)
                        }
                    }
                    .pickerStyle(.navigationLink)
                    Toggle("settings.largeText", isOn: $preferences.largeText)
                }
                Section("settings.about") {
                    LabeledContent("settings.language", value: locale.localizedString(forLanguageCode: locale.language.languageCode?.identifier ?? "en") ?? "?")
                    LabeledContent("settings.version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?")
                    Button("settings.favorite") { openURL(URL(string: "wayfarer://places/3")!) }
                    Link("settings.search", destination: URL(string: "wayfarer://places?q=lake")!)
                }
            }
            .navigationTitle("tab.settings")
        }
    }

    private func name(of unit: Preferences.Unit) -> String {
        let formatter = MeasurementFormatter()
        formatter.locale = locale
        formatter.unitStyle = .long
        return formatter.string(from: unit.length)
    }
}
