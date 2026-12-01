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
        #if os(macOS)
        MenuBarExtra {
            MenuBarContent().environmentObject(store)
        } label: {
            Label(store.current.map { String(format: "%.2f c/kWh", store.price($0)) } ?? "Price", systemImage: "bolt.fill")
        }
        #endif
    }
}

#if os(macOS)
/// The Mac menu bar item: the price now and the cheapest hours, so a closed window still shows prices.
struct MenuBarContent: View {
    @EnvironmentObject var store: PriceStore
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let c = store.current { Text("Now \(fmt(store.price(c))) c/kWh").font(.headline) } else { Text("No prices yet") }
            Text(sentence(store)).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ForEach([1, 3], id: \.self) { h in
                if let w = store.cheapestWindow(hours: h) { Text("Cheapest \(h) h: \(dayTime(w.start)) · \(fmt(w.avg)) c") .font(.caption) }
            }
            Divider()
            Button("Refresh") { Task { await store.refresh() } }
            Button("Quit") { NSApplication.shared.terminate(nil) }
        }.padding(10).frame(width: 280)
    }
}
#endif
