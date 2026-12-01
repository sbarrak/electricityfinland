import SwiftUI

@main
struct ElectricityFinlandApp: App {
    @StateObject private var store = PriceStore()
    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .task { await store.refresh() }
                #if os(macOS)
                .frame(minWidth: 480, minHeight: 640)
                #endif
        }
    }
}
