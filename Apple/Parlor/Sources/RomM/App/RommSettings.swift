// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

/// Settings: connect Parlor to the owner's own RomM server. The address and user name stay on this device, the password goes
/// in this device's Keychain, and the only server Parlor talks to is the one typed here.
struct RommSettingsSection: View {
    @State private var service = RommService.shared
    @State private var address = RommConfig.address
    @State private var username = RommConfig.username
    @State private var password = ""
    @State private var busy = false
    @State private var problem: String?
    @State private var connected = RommConfig.isConfigured
    @State private var confirmRemove = false

    var body: some View {
        ParlorSection("RomM server", tint: Palette.violet) {
            if connected { connectedRows } else { formRows }
        } footer: {
            Text("Connect to a RomM server you run yourself to see its games here and download the ones you want to play. Parlor talks only to the address you type, straight from this device. Nothing goes through Parlor, and nothing about your games, your server or your password is sent to us. The password stays in this device's Keychain. Parlor does not host or provide games.")
        }
    }

    @ViewBuilder private var formRows: some View {
        TextField("Server address (https://romm.example.com)", text: $address)
            .autocorrectionDisabled()
            #if os(iOS)
            .textContentType(.URL).textInputAutocapitalization(.never).keyboardType(.URL)
            #endif
        if let h = RommHostPolicy.tailscaleIPTyped(address) {
            Text(String(format: String(localized: "%@ is a Tailscale address. Use your Tailscale name, like machine.tailnet.ts.net, or turn on tailscale serve for https."), h))
                .font(PFont.caption).foregroundStyle(Palette.pink).fixedSize(horizontal: false, vertical: true)
        }
        TextField("User name", text: $username).autocorrectionDisabled().textContentType(.username)
            #if os(iOS)
            .textInputAutocapitalization(.never)
            #endif
        SecureField("Password", text: $password).textContentType(.password)
        Button { Task { await connect() } } label: {
            HStack { ParlorRow(title: busy ? String(localized: "Connecting…") : String(localized: "Connect"), symbol: "link"); if busy { ProgressView() } }
        }.disabled(busy || address.isEmpty || username.isEmpty || password.isEmpty)
        if let problem { Text(problem).font(PFont.caption).foregroundStyle(Palette.pink).fixedSize(horizontal: false, vertical: true) }
    }

    @ViewBuilder private var connectedRows: some View {
        ParlorRow(title: RommConfig.parsedAddress?.display ?? RommConfig.address, subtitle: RommConfig.username, symbol: "externaldrive.connected.to.line.below", value: service.version.map { "RomM \($0)" })
        Button(role: .destructive) { confirmRemove = true } label: { ParlorRow(title: "Disconnect RomM", symbol: "xmark.circle", tint: Palette.red) }
            .confirmationDialog("Disconnect RomM?", isPresented: $confirmRemove) {
                Button("Disconnect", role: .destructive) { service.disconnect(); connected = false; password = "" }
            } message: { Text("Games you already downloaded stay in your library. Nothing is changed on your server.") }
    }

    private func connect() async {
        busy = true; problem = nil; defer { busy = false }
        if let why = await service.connect(address: address, username: username, password: password) { problem = why; return }
        password = ""; connected = true
    }
}
