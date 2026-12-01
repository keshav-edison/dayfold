# Dayfold

Dayfold is a SwiftUI day planner and journal for iPhone and Mac. Plan your day with tasks and time blocks, track habits, write reflections, and start timed focus sessions. Your notebook is saved on the device.

## Run Dayfold

1. Clone this repository and open `Dayfold.xcodeproj` in Xcode (verified with Xcode 26.6). The project targets iOS 17+ and macOS 14+. Xcode downloads the pinned Swift packages on first build.
2. Select the **Dayfold** scheme and choose **My Mac** or an **iPhone simulator**.
3. Press **Run** (⌘R). You can use the planner and journal immediately, without creating an account.

## Optional features

- **Notebook sync** uses your own Firebase project. The setup guide covers importing your configuration on each device and deploying the included Firestore access rules. [Firebase setup](Firebase/Setup.md)
- **Voice dictation** streams microphone audio to Deepgram when you tap **Dictate**. Enter your own API key in **Dictation settings**. Dayfold stores it in that device’s Keychain.
- **Screen Time blocking** on a physical iPhone uses Family Controls and a shared App Group for the app and its monitor extension. [Device setup](Firebase/Setup.md#enable-screen-time-blocking-on-a-personal-iphone)

### Signed Mac builds

The default Mac build uses local signing. For Firebase Authentication and a provisioned Keychain access group, register the app’s bundle identifier with your Apple development team and create a file named `Local.xcconfig` beside the Xcode project. Replace the example team ID with your own.

```xcconfig
DEVELOPMENT_TEAM = YOUR_TEAM_ID
CODE_SIGN_IDENTITY[sdk=macosx*] = Apple Development
CODE_SIGN_ENTITLEMENTS[sdk=macosx*] = Dayfold/Mac.entitlements
```

To bundle your own Firebase configuration at build time, place it at `Dayfold/GoogleService-Info.plist` and set `EXCLUDED_SOURCE_FILE_NAMES =` in `Local.xcconfig`. Both files are ignored by Git.

## License

Dayfold is available under the [MIT License](LICENSE).
