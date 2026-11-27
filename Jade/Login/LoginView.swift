import SwiftUI
import JellyfinKit

struct LoginView: View {
    @Environment(AppModel.self) private var model
    @State private var address = ""
    @State private var username = ""
    @State private var password = ""
    @State private var isWorking = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Indirizzo del server", text: $address, prompt: Text("es. 192.168.1.5:8096"))
                        .textContentType(.URL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } footer: {
                    Text("L'indirizzo che usi per aprire Jellyfin nel browser.")
                }
                Section {
                    TextField("Nome utente", text: $username)
                        .textContentType(.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Password", text: $password)
                        .textContentType(.password)
                }
                if let errorMessage {
                    Section {
                        Text(errorMessage).foregroundStyle(.red)
                    }
                }
                Section {
                    Button {
                        Task { await signIn() }
                    } label: {
                        HStack {
                            Text("Accedi")
                            if isWorking { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(isWorking || address.isEmpty || username.isEmpty)
                }
            }
            .navigationTitle("Collega Jellyfin")
        }
    }

    private func signIn() async {
        isWorking = true
        errorMessage = nil
        defer { isWorking = false }
        do {
            try await model.signIn(address: address, username: username, password: password)
        } catch let error as JellyfinError {
            errorMessage = error.message
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
