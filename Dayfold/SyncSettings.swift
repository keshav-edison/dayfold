import SwiftUI
import UniformTypeIdentifiers

struct SyncSettings: View {
  @EnvironmentObject var store: Store
  @EnvironmentObject var cloud: FirebaseNotebook
  @State private var choosing = false
  @State private var pickerError: String?
  var body: some View {
    SheetFrame(title: "Notebook sync") {
      FirebaseSettings()
      if cloud.email == nil {
        Divider()
        DisclosureGroup("iCloud Drive sync") {
          VStack(alignment: .leading, spacing: 12) {
            Label(store.syncFolderName ?? "On this device", systemImage: "folder")
              .font(.headline)
            Text(store.syncStatus).font(.subheadline).accessibilityLabel(
              "Sync status, " + store.syncStatus)
            Text(
              "Create a private Dayfold folder in iCloud Drive. Choose that same folder on your iPhone and Mac to merge their journals. Both devices check for changes while Dayfold is open."
            )
            Button(store.syncFolderName == nil ? "Choose sync folder…" : "Change folder…") {
              choosing = true
            }
            .buttonStyle(.borderedProminent)
            if store.syncFolderName != nil {
              Button("Check now") { Task { await store.synchronize() } }
              Button("Disconnect this device") { store.disconnect() }
            }
            if let pickerError { Text(pickerError).foregroundStyle(.red) }
          }
        }
      }
    }
    .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder]) { result in
      do {
        store.connect(try result.get())
        pickerError = nil
      } catch  where (error as NSError).code == NSUserCancelledError {} catch {
        pickerError = error.localizedDescription
      }
    }
  }
}
