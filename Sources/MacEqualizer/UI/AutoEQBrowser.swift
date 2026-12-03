import EQCore
import SwiftUI

/// Downloads and caches the AutoEQ index and individual profiles.
@MainActor
final class AutoEQLibrary: ObservableObject {
    @Published private(set) var entries: [AutoEQ.Entry] = []
    @Published private(set) var isLoading = false
    @Published private(set) var error: String?

    private var cacheURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("MacEqualizer/autoeq-index.md")
    }

    /// Loads the cached index immediately, then refreshes it from GitHub (at most once a day).
    func load() async {
        if entries.isEmpty, let cached = try? String(contentsOf: cacheURL, encoding: .utf8) {
            entries = AutoEQ.parseIndex(cached)
        }
        let age = (try? cacheURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
            .map { Date().timeIntervalSince($0) } ?? .infinity
        guard entries.isEmpty || age > 24 * 3600 else { return }

        isLoading = true
        defer { isLoading = false }
        do {
            let (data, response) = try await URLSession.shared.data(from: AutoEQ.indexURL)
            try Self.checkHTTP(response)
            let text = String(decoding: data, as: UTF8.self)
            let parsed = AutoEQ.parseIndex(text)
            guard !parsed.isEmpty else { throw URLError(.cannotParseResponse) }
            entries = parsed
            error = nil
            try? FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(),
                                                     withIntermediateDirectories: true)
            try? data.write(to: cacheURL, options: .atomic)
        } catch {
            if entries.isEmpty { self.error = "Couldn't load the AutoEQ database: \(error.localizedDescription)" }
        }
    }

    func fetchPreset(for entry: AutoEQ.Entry) async throws -> EQPreset {
        guard let url = entry.parametricEQURL else { throw URLError(.badURL) }
        let (data, response) = try await URLSession.shared.data(from: url)
        try Self.checkHTTP(response)
        return try AutoEQ.parsePreset(String(decoding: data, as: UTF8.self), name: entry.name)
    }

    private static func checkHTTP(_ response: URLResponse) throws {
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
    }
}

/// Search the AutoEQ database by headphone model and install a correction preset.
struct AutoEQBrowser: View {
    @EnvironmentObject private var eq: EqualizerController
    @StateObject private var library = AutoEQLibrary()
    /// Closes the browser (it is shown inline in the menu bar panel, not as a sheet).
    let onClose: () -> Void

    @State private var query = ""
    @State private var selection: AutoEQ.Entry.ID?
    @State private var downloading = false
    @State private var downloadError: String?

    private var results: [AutoEQ.Entry] { AutoEQ.search(library.entries, query: query) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Headphone profiles").font(.headline)
            Text("Corrects your headphones to a neutral sound, using measurements from the AutoEQ project.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            TextField("Search, e.g. WH-1000XM4 or AirPods Pro", text: $query)
                .textFieldStyle(.roundedBorder)

            Group {
                if let error = library.error {
                    Text(error).font(.caption).foregroundStyle(.red)
                } else if library.entries.isEmpty {
                    ProgressView("Loading database…").frame(maxWidth: .infinity)
                } else if results.isEmpty {
                    Text("Nothing found").foregroundStyle(.secondary).frame(maxWidth: .infinity)
                } else {
                    List(results, selection: $selection) { entry in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(entry.name)
                            Text(entry.source).font(.caption).foregroundStyle(.secondary)
                        }
                        .tag(entry.id)
                    }
                    .listStyle(.bordered(alternatesRowBackgrounds: true))
                }
            }
            .frame(height: 240)

            if let downloadError {
                Text(downloadError).font(.caption).foregroundStyle(.red)
            }

            HStack {
                if let device = eq.activeDevice {
                    Text("Will also be used for \(device.name)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Button("Cancel", action: onClose)
                Button(downloading ? "Installing…" : "Install") { install() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(selection == nil || downloading)
            }
        }
        .task { await library.load() }
    }

    private func install() {
        guard let entry = library.entries.first(where: { $0.id == selection }) else { return }
        downloading = true
        downloadError = nil
        Task {
            defer { downloading = false }
            do {
                let preset = try await library.fetchPreset(for: entry)
                eq.addImported(preset, bindToActiveDevice: true)
                onClose()
            } catch {
                downloadError = "Couldn't download this profile: \(error.localizedDescription)"
            }
        }
    }
}
