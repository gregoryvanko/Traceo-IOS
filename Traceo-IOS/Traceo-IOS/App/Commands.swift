import SwiftUI

/// Clavier et barre des menus de l'iPad : ce que l'écran affiché permet.
struct MainActions {
    let show: (MainTabs.Section) -> Void
    /// `nil` : pas pendant une édition ou un suivi.
    let createHike: (() -> Void)?
    let locate: () -> Void
}

extension FocusedValues {
    @Entry var mainActions: MainActions?
}

struct TraceoCommands: Commands {
    @FocusedValue(\.mainActions) private var actions

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Nouvelle randonnée", systemImage: "plus") { actions?.createHike?() }
                .keyboardShortcut("n")
                .disabled(actions?.createHike == nil)
        }
        CommandMenu("Aller à") {
            Group {
                Button("Carte", systemImage: "map") { actions?.show(.map) }.keyboardShortcut("1")
                Button("Enregistrements", systemImage: "bookmark") { actions?.show(.records) }.keyboardShortcut("2")
                Button("Compte", systemImage: "person.crop.circle") { actions?.show(.account) }.keyboardShortcut("3")
                Button("Rechercher", systemImage: "magnifyingglass") { actions?.show(.search) }.keyboardShortcut("f")
                Divider()
                Button("Ma position", systemImage: "location") { actions?.locate() }.keyboardShortcut("l")
            }
            .disabled(actions == nil)
        }
    }
}
