import SwiftUI

struct ServerView: View {
    @EnvironmentObject var store: PriceStore
    @ObservedObject private var server = Server.shared
    @State private var password = ""
    @State private var newName = ""
    @State private var newPw = ""
    @State private var curPw = ""
    @State private var accName = ""
    @State private var accPw = ""

    var body: some View {
        Form {
            Section("Your server") {
                TextField("https://electricity.example.com", text: Binding(get: { server.baseURL }, set: { server.baseURL = $0 }))
                    #if os(iOS)
                    .keyboardType(.URL).textInputAutocapitalization(.never)
                    #endif
                TextField("Username", text: Binding(get: { server.username }, set: { server.username = $0 }))
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                SecureField("Password", text: $password)
                HStack {
                    Button("Log in") { Task { await server.login(password: password); password = "" } }.disabled(server.baseURL.isEmpty || server.username.isEmpty || password.isEmpty)
                    if server.loggedIn { Button("Log out", role: .destructive) { Task { await server.logout() } } }
                }
                Toggle("Use the server's data", isOn: Binding(get: { server.useServer }, set: { server.useServer = $0; Task { await store.refresh() } })).disabled(!server.loggedIn)
                if let m = server.message { Text(m).font(.footnote).foregroundStyle(.secondary) }
                Text("The server (the Docker app of this project) keeps the prices, history, weather, consumption and your settings, and sends the WhatsApp / email messages even when no device is open. The first login there is admin / admin; choose your own at once.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if server.loggedIn {
                Section("Settings") {
                    Button("Load my settings from the server") { Task { await store.pullServerSettings(); server.message = "Settings loaded." } }
                    Button("Save my settings on the server") { Task { await store.pushServerSettings() } }
                }
                Section("Account") {
                    SecureField("Current password", text: $curPw); TextField("New username", text: $accName); SecureField("New password (8+ characters)", text: $accPw)
                    Button("Change account") { Task { await server.changeAccount(current: curPw, newName: accName, newPassword: accPw); curPw = ""; accPw = "" } }
                        .disabled(curPw.isEmpty || accName.count < 3 || accPw.count < 8)
                }
            }
            if server.isAdmin {
                Section("Users (admin)") {
                    ForEach(server.users) { u in
                        HStack {
                            Text(u.username + (u.is_admin ? " (admin)" : "") + (u.must_change ? " · must choose password" : ""))
                            Spacer()
                            if !u.is_admin {
                                Button("Reset") { if !newPw.isEmpty { Task { await server.resetPassword(u, newPw) } } else { server.message = "Type a temporary password below first." } }
                                Button("Remove", role: .destructive) { Task { await server.removeUser(u) } }
                            }
                        }.font(.footnote)
                    }
                    TextField("New username", text: $newName); SecureField("Temporary password (8+)", text: $newPw)
                    Button("Add user") { Task { await server.addUser(newName, newPw); newName = ""; newPw = "" } }.disabled(newName.count < 3 || newPw.count < 8)
                }
                .task { await server.loadUsers() }
            }
        }
        .navigationTitle("Server")
    }
}
