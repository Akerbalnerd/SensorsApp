import SwiftUI

struct AirportPicker: View {
    @Environment(FlightSession.self) private var flight
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var matches: [Airport] = []

    var body: some View {
        NavigationStack {
            List {
                if search.isEmpty, let destination = flight.destination {
                    Section("Chosen") {
                        row(destination)
                        Button("Remove destination", role: .destructive) { choose(nil) }
                    }
                }
                ForEach(matches) { row($0) }
            }
            .overlay {
                if !search.isEmpty, matches.isEmpty {
                    ContentUnavailableView.search(text: search)
                } else if search.isEmpty, flight.destination == nil {
                    ContentUnavailableView("Search for a city, airport or code", systemImage: "airplane.arrival")
                }
            }
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "City, airport or code")
            .autocorrectionDisabled()
            .onChange(of: search) { matches = flight.airports?.matching(search) ?? [] }
            .navigationTitle("Destination")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
    }

    private func row(_ airport: Airport) -> some View {
        Button { choose(airport) } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(airport.shortName)
                    Text("\(airport.name), \(airport.countryName)").font(.footnote).foregroundStyle(.secondary)
                }
                Spacer()
                Text(airport.code).monospaced().foregroundStyle(.secondary)
            }
        }
        .foregroundStyle(.primary)
    }

    private func choose(_ airport: Airport?) {
        flight.choose(airport)
        dismiss()
    }
}
