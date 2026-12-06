import SwiftUI

/// WhatsApp (CallMeBot) and email (EmailJS) messages: channels, send times, recipients, texts. As in the web app's Settings.
struct MessagesView: View {
    @EnvironmentObject var store: PriceStore
    @ObservedObject private var messenger = Messenger.shared
    @State private var results: [String: String] = [:]
    @State private var testing = false

    var body: some View {
        Form {
            Section("Channels") {
                Toggle("WhatsApp", isOn: $store.messages.waOn)
                Toggle("Email", isOn: $store.messages.emailOn)
                Text("Every recipient with a WhatsApp number and CallMeBot key gets the WhatsApp message, every recipient with an address gets the email.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section("Schedule (Finnish time)") {
                Toggle("Tomorrow's prices (00:00–23:59) when fetched", isOn: $store.messages.tomorrowOn)
                Toggle("Start with a price summary", isOn: $store.messages.summaryOn)
                TimeRow(label: "Send time 1", time: $store.messages.sendTimes[0])
                TimeRow(label: "Send time 2", time: $store.messages.sendTimes[1])
                TimeRow(label: "Send time 3", time: $store.messages.sendTimes[2])
                Text("As soon as tomorrow's prices are fetched (about 14:20) one message with all of tomorrow's prices is sent. A send time sends the prices from that time to the same time tomorrow, every day; hours not published yet are estimates, marked ~. Messages are sent when the app fetches prices: while it is open, and on iPhone by the background refresh that iOS runs when it chooses.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section("Recipients") {
                ForEach($store.messages.recipients) { $r in
                    VStack(alignment: .leading, spacing: 6) {
                        TextField("Name", text: $r.name)
                        TextField("WhatsApp number, e.g. +358401234567", text: $r.phone).plainInput(phone: true)
                        TextField("CallMeBot API key", text: $r.apikey).plainInput()
                        TextField("Email address", text: $r.email).plainInput(email: true)
                        Button("Remove", role: .destructive) { store.messages.recipients.removeAll { $0.id == r.id } }
                            .buttonStyle(.borderless)
                    }
                }
                Button("Add recipient") { store.messages.recipients.append(Recipient()) }
                Text("WhatsApp: add the CallMeBot contact and message it \"I allow callmebot to send me messages\" from that phone to get the API key (callmebot.com).")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section("Email service (EmailJS)") {
                TextField("Service ID", text: $store.messages.ejsService).plainInput()
                TextField("Template ID", text: $store.messages.ejsTemplate).plainInput()
                TextField("Public key", text: $store.messages.ejsKey).plainInput()
                Text("Create a free EmailJS account (emailjs.com), add an email service and a template that uses {{to_email}}, {{subject}} and {{message}}, and allow API calls from non-browser apps under Account → Security.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section("Message texts") {
                template("Above the high limit", $store.messages.msgHigh, Msg.highDefault)
                template("Below the low limit", $store.messages.msgLow, Msg.lowDefault)
                template("Summary", $store.messages.msgSummary, Msg.summaryDefault)
                Text("Placeholders: {price} {avg} {weekday} {date} {time} {end} {duration} {limit} {basis} for the limits; {from} {to} {avg} {min} {min_time} {max} {max_time} {basis} {weekday} {date} for the summary.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section("Test") {
                Button("Send a test message") { send(.all) }.disabled(testing)
                Button("Test WhatsApp only") { send(.whatsapp) }.disabled(testing)
                Button("Test email only") { send(.email) }.disabled(testing)
                if testing { ProgressView() }
                ForEach(results.keys.sorted(), id: \.self) { k in
                    let v = results[k] ?? ""
                    HStack(alignment: .top) { Text(k); Spacer(); Text(v).foregroundStyle(Msg.sentOk(v) ? Color.green : Color.secondary) }.font(.footnote)
                }
                if let l = messenger.last {
                    Text("Last scheduled message (\(l.time)), \(Date(timeIntervalSince1970: l.at).formatted(date: .abbreviated, time: .shortened)): \(l.ok ? "sent" : "not delivered to everyone")")
                        .font(.footnote).foregroundStyle(l.ok ? Color.secondary : Color.red)
                }
            }
        }
        .navigationTitle("Messages")
    }

    private func template(_ label: String, _ text: Binding<String>, _ def: String) -> some View {
        VStack(alignment: .leading) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            TextField(def, text: text, axis: .vertical)
            if text.wrappedValue != def { Button("Reset to default") { text.wrappedValue = def }.font(.caption).buttonStyle(.borderless) }
        }
    }

    private func send(_ force: Force) {
        testing = true; results = [:]
        Task {
            results = await Messenger.shared.sendTest(store: store, force: force)
            testing = false
        }
    }
}

/// One send time: a switch and, when on, the time (Finnish clock). Empty string = off.
struct TimeRow: View {
    let label: String
    @Binding var time: String

    var body: some View {
        Toggle(label, isOn: Binding(get: { !time.isEmpty }, set: { time = $0 ? "14:25" : "" }))
        if !time.isEmpty {
            DatePicker("At", selection: Binding(get: { date(time) }, set: { time = string($0) }), displayedComponents: .hourAndMinute)
                .environment(\.timeZone, Finland.tz)
        }
    }

    private func date(_ t: String) -> Date {
        let h = Int(t.prefix(2)) ?? 14, m = Int(t.suffix(2)) ?? 25
        return Finland.calendar.date(bySettingHour: h, minute: m, second: 0, of: Date()) ?? Date()
    }
    private func string(_ d: Date) -> String {
        let c = Finland.calendar.dateComponents([.hour, .minute], from: d)
        return String(format: "%02d:%02d", c.hour ?? 14, c.minute ?? 25)
    }
}

private extension View {
    /// No autocapitalisation / autocorrection for numbers, keys and addresses.
    func plainInput(phone: Bool = false, email: Bool = false) -> some View {
        #if os(iOS)
        return self.textInputAutocapitalization(.never).autocorrectionDisabled()
            .keyboardType(phone ? .phonePad : email ? .emailAddress : .default)
        #else
        return self.autocorrectionDisabled()
        #endif
    }
}
