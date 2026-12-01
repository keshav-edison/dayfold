# Dayfold sync and iPhone blocking

## Connect your Mac and iPhone

Dayfold saves your notebook on the device. To sync through Firebase, connect each installation to a project you control.

1. Create a Firebase project. Enable **Email/Password** in Authentication and create the default Cloud Firestore database in production mode.
2. Register an Apple app using the exact bundle identifier of your Dayfold app target. If the Mac and iPhone builds use different bundle identifiers, register each in the same Firebase project. Download the matching `GoogleService-Info.plist` for each.
3. Install the Firebase CLI, sign in with `firebase login`, and run the following from the repository root. Replace `YOUR_PROJECT_ID` with the project you just created. These rules limit notebook and focus-session access to the signed-in owner.

   ```sh
   cd Firebase
   firebase deploy --only firestore:rules --project YOUR_PROJECT_ID
   ```

4. On each device, open **Notebook sync → Choose GoogleService-Info.plist…** and import its file. For Firebase Authentication on macOS, use the signed Mac configuration in the README.
5. On the first device, select **Create account**. On the other device, select **Sign in** with the same account. Wait for **Notebook up to date**. Each device’s first sign-in imports its local notebook. Signing out returns to the device notebook.

The Firestore listener merges per-field journal edits using logical clocks and keeps deletions. Focus sessions have a unique ID and an absolute deadline. Ending an older session only updates that session. A phone-originated session can use the last Focus target selected on this Mac. On a new Mac, **Focus Mode → Focus this Mac** attaches a target to the session.

## Enable Screen Time blocking on a personal iPhone

1. Use a team enrolled in the **Apple Developer Program**. Xcode rejects Family Controls on a free Personal Team. An individual membership is sufficient for development. [Apple enrollment](https://developer.apple.com/programs/enroll/)
2. Select that team under **Signing & Capabilities** for both `Dayfold` and `DayfoldMonitor`. Choose unique bundle identifiers for the app and its monitor extension (the extension identifier must begin with the app identifier followed by a dot). Register your own App Group. Replace `group.studio.dayfold.daybook.focus` with that group in `Dayfold/Phone.entitlements`, `DayfoldMonitor/Monitor.entitlements`, and `Dayfold/ShieldState.swift`. Enable **Family Controls (Development)** and **App Groups** for both App IDs and assign the same group to both. The project contains their entitlements. Use automatic signing and run the Dayfold scheme on the iPhone to install the app and its monitor extension. [Apple development setup](https://developer.apple.com/documentation/xcode/configuring-family-controls)
3. On the phone, open **Focus Mode → Enable Screen Time access**, approve individual authorization, then choose apps, categories, or websites. Selections stay on that iPhone.
4. Start a session on either device. When Dayfold is already open on the iPhone it listens for changes. When it returns to the foreground it checks again and shields the selected apps for the remaining time. The Device Activity extension clears shields at the scheduled end. If a session ends early on the Mac while the phone app is suspended, the iPhone reconciles on its next foreground check or at the original deadline.
5. **For TestFlight or App Store distribution**, the Account Holder must request **Family Controls (Distribution)** for the app and the Device Activity Monitor extension, then refresh their distribution provisioning profiles after approval. Development on a registered device uses the development capability. [Apple entitlement request](https://developer.apple.com/documentation/familycontrols/requesting-the-family-controls-entitlement)
