import SwiftUI

@main
struct ElectricityFinlandApp: App {
    @StateObject private var store = PriceStore.shared
    @Environment(\.scenePhase) private var phase
    init() { Task { @MainActor in Notifier.shared.setup() } }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .task {
                    await store.refresh()
                    // While the app runs, check again every 5 minutes (new prices appear about 14:15).
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .seconds(300))
                        await store.refresh()
                    }
                }
                .onChange(of: phase) { _, p in if p == .active { Task { await store.refresh() } } }
                #if os(macOS)
                .frame(minWidth: 480, minHeight: 640)
                #endif
        }
        #if os(iOS)
        .backgroundTask(.appRefresh(Notifier.refreshID)) {
            await PriceStore.shared.refresh()
        }
        #endif
    }
}
