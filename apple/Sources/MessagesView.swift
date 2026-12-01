import SwiftUI

struct MessagesView: View {
    @EnvironmentObject var store: PriceStore
    @State private var ms = MessageSettings()
    @State private var result: String?
    @State private var customizing = false

    var body: some View {
        Form {
            Section("Channels") {
                Toggle("WhatsApp alerts (CallMeBot)", isOn: $ms.waOn)
                Toggle("Email alerts (EmailJS)", isOn: $ms.emailOn)
                if !ms.canSend { Text("Nothing will be sent: switch a channel on and add a recipient with a phone number and CallMeBot key, or an email address and the EmailJS details.").font(.footnote).foregroundStyle(.orange) }
            }
            Section("Send times (up to 3, Finnish time)") {
                ForEach(0..<3, id: \.self) { i in
                    HStack {
                        TextField("HH:MM", text: $ms.times[i]).multilineTextAlignment(.leading)
                        if !ms.times[i].isEmpty { Button { ms.times[i] = "" } label: { Image(systemName: "xmark.circle") }.buttonStyle(.plain) }
                    }
                }
                Text("Each message has the prices from its send time to the same time the next day. Prices are out at 14:15; the app can only send while it is running or after iOS wakes it, so a message can come a little late.").font(.footnote).foregroundStyle(.secondary)
                Toggle("Start with a summary", isOn: $ms.summaryOn)
                if let l = store.lastSend { Text(l).font(.footnote).foregroundStyle(.secondary) }
            }
            Section("Recipients (every one gets every scheduled message)") {
                ForEach($ms.recipients) { $r in
                    VStack(alignment: .leading) {
                        TextField("Name", text: $r.name)
                        TextField("WhatsApp number, e.g. +358501234567", text: $r.phone)
                        TextField("CallMeBot API key", text: $r.apikey)
                        TextField("Email", text: $r.email)
                        HStack { Toggle("WhatsApp test", isOn: $r.wa); Toggle("Email test", isOn: $r.mail) }.font(.caption)
                    }
                }
                .onDelete { ms.recipients.remove(atOffsets: $0) }
                Button { ms.recipients.append(Recipient()) } label: { Label("Add recipient", systemImage: "plus") }
            }
            Section("EmailJS") {
                TextField("Service ID", text: $ms.ejsService); TextField("Template ID", text: $ms.ejsTemplate); SecureField("Public key", text: $ms.ejsKey)
                Text("Template: To = {{to_email}}, subject {{subject}}, body {{message}}.").font(.footnote).foregroundStyle(.secondary)
            }
            Section("Test") {
                Button("Send WhatsApp test") { run("whatsapp") }
                Button("Send email test") { run("email") }
                if let r = result { Text(r).font(.footnote) }
            }
            Section("Message text") {
                Button("Customize messages") { customizing = true }
                if let ex = example { Text(ex).font(.system(.caption, design: .monospaced)) }
            }
        }
        .navigationTitle("Messages")
        .onAppear { ms = store.messageSettings }
        .onChange(of: ms) { _, v in store.messageSettings = v }
        .sheet(isPresented: $customizing) { TemplateEditor(ms: $ms) }
    }

    var example: String? {
        let now = Int(Date().timeIntervalSince1970) / 3600 * 3600
        return store.periodMessage(a: now, b: now + 24 * 3600)?.text.components(separatedBy: "\n\n").first
    }

    func run(_ channel: String) {
        result = "Sending…"
        Task {
            let out = await store.sendTest(channel)
            result = out.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }.joined(separator: "\n")
        }
    }
}

struct TemplateEditor: View {
    @Binding var ms: MessageSettings
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Form {
                Section("Above the high limit") { TextField("", text: $ms.msgHigh, axis: .vertical) }
                Section("Below the low limit") { TextField("", text: $ms.msgLow, axis: .vertical) }
                Section("Summary") { TextField("", text: $ms.msgSummary, axis: .vertical) }
                Section("Placeholders") {
                    Text("Limit lines: {price} {avg} {weekday} {date} {time} {end} {duration} {limit} {basis}\nSummary: {from} {to} {avg} {min} {min_time} {max} {max_time} {basis} {weekday} {date}").font(.footnote)
                    Button("Restore standard texts") { let d = MessageSettings(); ms.msgHigh = d.msgHigh; ms.msgLow = d.msgLow; ms.msgSummary = d.msgSummary }
                }
            }
            .navigationTitle("Customize messages")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
