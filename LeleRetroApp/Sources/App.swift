import SwiftUI
import UniformTypeIdentifiers

@main
struct LeleRetroApp: App {
    @StateObject private var library = Library.shared

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(library)
                .preferredColorScheme(.dark)
                .onOpenURL { url in library.importFiles([url], mode: .games) }
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var library: Library
    @State private var playing: Game?
    @State private var showImporter = false
    @State private var importMode: ImportMode = .games

    private func startImport(_ mode: ImportMode) {
        importMode = mode
        showImporter = true
    }

    var body: some View {
        NavigationView {
            ZStack {
                if library.games.isEmpty {
                    EmptyStateView(onAdd: { startImport(.games) }, onBios: { startImport(.bios) })
                } else {
                    GameListView(playing: $playing)
                }
                if let text = library.busy {
                    ZStack {
                        Color.black.opacity(0.55).ignoresSafeArea()
                        VStack(spacing: 14) {
                            ProgressView().progressViewStyle(.circular).scaleEffect(1.4)
                            Text(text).font(.headline)
                        }
                        .padding(28)
                        .background(RoundedRectangle(cornerRadius: 18).fill(Color(white: 0.15)))
                    }
                }
            }
            .navigationTitle("LeleRetro")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        Button { startImport(.games) } label: { Label("Aggiungi giochi", systemImage: "plus") }
                        Button { startImport(.bios) } label: { Label("Aggiungi BIOS", systemImage: "cpu") }
                    } label: {
                        Image(systemName: "plus.circle.fill").font(.title2)
                    }
                }
            }
        }
        .navigationViewStyle(.stack)
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { library.importFiles(urls, mode: importMode) }
        }
        .sheet(item: $library.pending, onDismiss: { library.advanceQueue() }) { staged in
            ChooseConsoleView(staged: staged)
                .environmentObject(library)
        }
        .fullScreenCover(item: $playing) { game in
            PlayerContainer(game: game, onClose: { playing = nil })
                .ignoresSafeArea()
                .statusBar(hidden: true)
        }
        .overlay(alignment: .bottom) {
            if let n = library.notice {
                VStack(spacing: 10) {
                    Text(n).font(.subheadline).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                    Button("OK") { library.notice = nil; library.advanceQueue() }.buttonStyle(.borderedProminent)
                }
                .padding(16)
                .background(RoundedRectangle(cornerRadius: 16).fill(Color(white: 0.18)))
                .padding(16)
            }
        }
    }
}

struct EmptyStateView: View {
    let onAdd: () -> Void
    let onBios: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                Image(systemName: "gamecontroller.fill")
                    .font(.system(size: 72))
                    .foregroundColor(.accentColor)
                    .padding(.top, 48)
                Text("Nessun gioco")
                    .font(.title.bold())
                Text("Tocca il pulsante e scegli il file del gioco dal tuo telefono: ZIP, ISO, CUE o la ROM originale. L'app capisce da sola a quale console appartiene.")
                    .multilineTextAlignment(.center)
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 28)
                Button(action: onAdd) {
                    Label("Aggiungi gioco", systemImage: "plus.circle.fill")
                        .font(.title3.bold())
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                }
                .buttonStyle(.borderedProminent)
                .padding(.horizontal, 32)
                .padding(.top, 8)
                Button(action: onBios) {
                    Label("Aggiungi BIOS", systemImage: "cpu")
                }
                .padding(.top, 4)
                Text("PS1, PS2 e Saturn possono richiedere il BIOS della console. Aggiungilo con il tasto qui sopra, nello stesso modo.")
                    .font(.footnote)
                    .multilineTextAlignment(.center)
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 36)
            }
            .frame(maxWidth: .infinity)
        }
    }
}

struct GameListView: View {
    @EnvironmentObject var library: Library
    @Binding var playing: Game?

    private var systemsWithGames: [ConsoleSystem] {
        Systems.all.filter { sys in library.games.contains { $0.system.id == sys.id } }
    }

    var body: some View {
        List {
            ForEach(systemsWithGames) { sys in
                let list = library.games.filter { $0.system.id == sys.id }
                Section(header: Text(sys.name)) {
                    ForEach(list) { game in
                        Button { playing = game } label: { GameRow(game: game) }
                            .buttonStyle(.plain)
                    }
                    .onDelete { offsets in
                        for i in offsets { library.delete(list[i]) }
                    }
                }
            }
        }
    }
}

struct GameRow: View {
    let game: Game

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 10).fill(game.system.color)
                Text(game.system.short)
                    .font(.system(size: 12, weight: .heavy))
                    .foregroundColor(.white)
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
            }
            .frame(width: 48, height: 48)
            VStack(alignment: .leading, spacing: 3) {
                Text(game.title).font(.headline).lineLimit(2)
                if game.system.experimental {
                    Text("Sperimentale").font(.caption).foregroundColor(.orange)
                }
            }
            Spacer()
            Image(systemName: "play.fill").foregroundColor(.secondary)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}

struct ChooseConsoleView: View {
    @EnvironmentObject var library: Library
    let staged: StagedImport

    var body: some View {
        NavigationView {
            List {
                Section(header: Text("A quale console appartiene «\(staged.title)»?")) {
                    ForEach(staged.candidates) { sys in
                        Button { library.choose(sys) } label: {
                            HStack(spacing: 14) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 10).fill(sys.color)
                                    Text(sys.short).font(.system(size: 12, weight: .heavy)).foregroundColor(.white)
                                        .minimumScaleFactor(0.6).lineLimit(1)
                                }
                                .frame(width: 48, height: 48)
                                Text(sys.name).font(.headline)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .navigationTitle("Scegli la console")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annulla") { library.cancelPending() }
                }
            }
        }
    }
}
