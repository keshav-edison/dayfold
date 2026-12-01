import SwiftUI
import UniformTypeIdentifiers

struct FirebaseSettings: View {
  @EnvironmentObject private var cloud: FirebaseNotebook
  @State private var email = ""
  @State private var password = ""
  @State private var create = false
  @State private var busy = false
  @State private var selecting = false
  @State private var failure: String?
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Label("Firebase sync", systemImage: "arrow.triangle.2.circlepath").font(.headline)
      if let email = cloud.email {
        Text(email)
        Text(cloud.status).font(.callout)
        Button("Sign out") {
          do { try cloud.logout() } catch { failure = error.localizedDescription }
        }
      } else if cloud.project != nil {
        Text(
          "Use the same account on your Mac and iPhone. Your first sign-in imports the notebook on this device."
        )
        Picker("Account", selection: $create) {
          Text("Sign in").tag(false)
          Text("Create account").tag(true)
        }.pickerStyle(.segmented)
        TextField("Email", text: $email).textContentType(.username)
          #if os(iOS)
            .textInputAutocapitalization(.never).keyboardType(.emailAddress)
          #endif
          .textFieldStyle(.roundedBorder)
        SecureField("Password", text: $password).textContentType(create ? .newPassword : .password)
          .textFieldStyle(.roundedBorder)
        Button(create ? "Create account" : "Sign in") {
          Task {
            busy = true
            defer { busy = false }
            do {
              try await cloud.login(email, password: password, create: create)
              password = ""
              failure = nil
            } catch { failure = error.localizedDescription }
          }
        }.accessibilityIdentifier("firebaseSubmit").buttonStyle(.borderedProminent).disabled(
          busy || email.trimmed.isEmpty || password.isEmpty)
      } else {
        Text("Connect Dayfold to its Firebase project using the Apple app configuration file.")
        Button("Choose GoogleService-Info.plist…") { selecting = true }.buttonStyle(.bordered)
      }
      if let error = failure ?? cloud.problem {
        Text(error).font(.callout).foregroundStyle(Color.plum)
      }
    }
    .fileImporter(isPresented: $selecting, allowedContentTypes: [.propertyList]) { result in
      do {
        try cloud.importConfiguration(try result.get())
        failure = nil
      } catch  where (error as NSError).code == NSUserCancelledError {} catch {
        failure = error.localizedDescription
      }
    }
  }
}
