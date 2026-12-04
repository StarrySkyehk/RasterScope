import SwiftUI

@main
struct RasterScopeApp: App {
    @State private var libraryStore = PhotoLibraryStore()
    @State private var incomingURL: URL?

    var body: some Scene {
        WindowGroup {
            LibraryView(store: libraryStore, incomingURL: $incomingURL)
                .preferredColorScheme(.dark)
                .onOpenURL { url in
                    incomingURL = url
                }
        }
    }
}
