import XCTest

final class DayfoldUITests: XCTestCase {
  var app: XCUIApplication!

  override func setUpWithError() throws {
    continueAfterFailure = false
    app = XCUIApplication()
    app.launchEnvironment["DAYFOLD_TEST_JOURNAL"] = UUID().uuidString
    app.launch()
  }

  @MainActor func testFirebaseNotebookAndFocusAcrossClients() async throws {
    let authHost = "http://127.0.0.1:9198"
    var ping = URLRequest(url: URL(string: authHost)!)
    ping.timeoutInterval = 10
    do { _ = try await URLSession.shared.data(for: ping) } catch {
      throw XCTSkip("Run the Dayfold Firebase emulators to exercise account sync. \(error.localizedDescription)")
    }
    func request(
      _ address: String, method: String = "GET", json: [String: Any]? = nil, token: String? = nil,
      expected: Int = 200
    ) async throws -> [String: Any] {
      var req = URLRequest(url: URL(string: address)!)
      req.httpMethod = method
      if let json {
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: json)
      }
      if let token { req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
      let (data, resp) = try await URLSession.shared.data(for: req)
      let code = (resp as? HTTPURLResponse)?.statusCode
      XCTAssertEqual(code, expected, "Unexpected emulator response for " + method)
      return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }
    let email = UUID().uuidString.lowercased() + "@example.test"
    let password = "dayfold-test-password"
    let signup = authHost + "/identitytoolkit.googleapis.com/v1/accounts:signUp?key=test-api-key"
    let account = try await request(
      signup, method: "POST",
      json: ["email": email, "password": password, "returnSecureToken": true])
    let uid = try XCTUnwrap(account["localId"] as? String)
    let token = try XCTUnwrap(account["idToken"] as? String)
    let root =
      "http://127.0.0.1:8198/v1/projects/demo-dayfold/databases/(default)/documents/dayfoldUsers/"
      + uid
    app.terminate()
    app.launchEnvironment["DAYFOLD_FIREBASE_EMULATOR"] = "1"
    app.launch()
    app.buttons["Notebook sync"].tap()
    if app.buttons["Sign out"].exists { app.buttons["Sign out"].tap() }
    app.textFields["Email"].tap()
    app.textFields["Email"].typeText(email)
    app.secureTextFields["Password"].tap()
    app.secureTextFields["Password"].typeText(password + "\n")
    app.buttons["firebaseSubmit"].tap()
    XCTAssertTrue(app.buttons["Sign out"].waitForExistence(timeout: 10))
    let skipPasswordSave = app.buttons["Not Now"]
    if skipPasswordSave.waitForExistence(timeout: 2) { skipPasswordSave.tap() }
    app.buttons["Close"].tap()
    if skipPasswordSave.waitForExistence(timeout: 2) { skipPasswordSave.tap() }
    if app.buttons["Close"].exists && !app.buttons["dailyIntention"].exists { app.buttons["Close"].tap() }
    app.buttons["dailyIntention"].tap()
    fill("What matters today?", with: "From the phone")
    app.buttons["Save intention"].tap()
    var document: [String: Any] = [:]
    for _ in 0..<20 {
      let data = try await request(root + "/records", token: token)
      if let found = (data["documents"] as? [[String: Any]])?.first {
        document = found
        break
      }
      try await Task.sleep(for: .milliseconds(250))
    }
    let fields = try XCTUnwrap(document["fields"] as? [String: [String: Any]])
    let field = try XCTUnwrap(fields["field"]?["stringValue"] as? String)
    XCTAssertTrue(field.hasSuffix("/intention"))
    let recordURL = "http://127.0.0.1:8198/v1/" + (try XCTUnwrap(document["name"] as? String))
    let next = Int(fields["counter"]?["integerValue"] as? String ?? "1")! + 1
    let bytes = try JSONSerialization.data(withJSONObject: [
      "writer": "second-client", "counter": next, "order": 0,
      "value": ["text": ["_0": "From the desktop"]],
    ])
    _ = try await request(
      recordURL, method: "PATCH",
      json: [
        "fields": [
          "field": ["stringValue": field], "counter": ["integerValue": String(next)],
          "writer": ["stringValue": "second-client"],
          "payload": ["bytesValue": bytes.base64EncodedString()],
        ]
      ], token: token)
    let changed = app.buttons.matching(
      NSPredicate(
        format: "identifier == %@ AND label CONTAINS %@", "dailyIntention", "From the desktop")
    ).firstMatch
    XCTAssertTrue(changed.waitForExistence(timeout: 8))
    let id = UUID().uuidString
    let formatter = ISO8601DateFormatter()
    let start = Date.now
    let state: [String: [String: Any]] = [
      "title": ["stringValue": "Desktop session"],
      "start": ["timestampValue": formatter.string(from: start)],
      "end": ["timestampValue": formatter.string(from: start.addingTimeInterval(1800))],
      "ended": ["booleanValue": false],
    ]
    _ = try await request(
      root + "/sessions/" + id, method: "PATCH", json: ["fields": state], token: token)
    app.buttons["Focus Mode"].tap()
    XCTAssertTrue(app.buttons["End session"].waitForExistence(timeout: 8))
    app.buttons["End session"].tap()
    var ended = false
    for _ in 0..<20 {
      let value = try await request(root + "/sessions/" + id, token: token)
      ended =
        (value["fields"] as? [String: [String: Any]])?["ended"]?["booleanValue"] as? Bool == true
      if ended { break }
      try await Task.sleep(for: .milliseconds(250))
    }
    XCTAssertTrue(ended)
    _ = try await request(recordURL, expected: 403)
    let stranger = try await request(signup, method: "POST", json: ["returnSecureToken": true])
    _ = try await request(
      recordURL, token: try XCTUnwrap(stranger["idToken"] as? String), expected: 403)
  }

  func testDailyLoopAndPrivateSharing() {
    app.buttons["dailyIntention"].tap()
    fill("What matters today?", with: "Read with attention")
    app.buttons["Save intention"].tap()
    app.buttons["+ Add task"].tap()
    fill("Task", with: "Read one chapter")
    app.buttons["Save task"].tap()

    app.buttons["Progress"].tap()
    let pact = app.buttons.containing(NSPredicate(format: "label BEGINSWITH %@", "Daily pact"))
      .firstMatch
    expose(pact)
    pact.tap()
    app.buttons["Commit to this target"].tap()

    app.buttons["Today"].tap()
    let complete = app.buttons["Complete Read one chapter"]
    expose(complete)
    complete.tap()
    app.buttons["Journal"].tap()
    app.buttons["Add a check-in"].tap()
    app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Fully present")).firstMatch
      .tap()
    app.buttons["Save check-in"].tap()
    app.buttons["Start reflection"].tap()
    fill("What went well?", with: "Finished my chapter")
    app.buttons["Tomorrow"].tap()
    fill("What would you like to change?", with: "Read before scrolling")
    app.buttons["Save reflection"].tap()

    app.buttons["Turn this into a habit"].tap()
    fill("When this happens…", with: "Morning tea")
    fill("I will…", with: "Open my book")
    app.buttons["Save practice"].tap()
    app.buttons["Habits"].tap()
    app.buttons["Mark as practiced"].tap()
    XCTAssertTrue(app.buttons["Practiced this day"].exists)

    app.terminate()
    app.launch()
    XCTAssertTrue(app.buttons["dailyIntention"].label.contains("Read with attention"))
    app.buttons["Share day"].tap()
    XCTAssertTrue(app.staticTexts["Pact fulfilled"].waitForExistence(timeout: 5))
    let postcard = app.descendants(matching: .any)["sharePostcard"]
    XCTAssertTrue(postcard.exists)
    XCTAssertFalse(postcard.staticTexts["Finished my chapter"].exists)
    XCTAssertFalse(postcard.staticTexts["Read with attention"].exists)
    XCTAssertTrue(postcard.staticTexts["15"].exists)  // intention, task, pact, check-in, reflection and practice = 15
    app.buttons["Choose where to share"].tap()
    XCTAssertTrue(
      app.cells["Copy"].waitForExistence(timeout: 8) || app.cells["Save to Files"].exists)
  }
  func testJournalDraftSurvivesRelaunchAndCanBeDiscarded() {
    app.buttons["Journal"].tap()
    snapshot("Journal overview")
    app.buttons["Start reflection"].tap()
    fill("What went well?", with: "A quiet morning")
    app.buttons["Next prompt"].tap()
    fill("Where did your attention drift?", with: "Email between meetings")
    snapshot("Journal editor")
    XCTAssertTrue(app.buttons["Dictate"].exists)
    app.buttons["Close journal"].tap()
    XCTAssertTrue(app.buttons["Continue draft"].exists)
    app.terminate()
    app.launch()
    app.buttons["Journal"].tap()
    app.buttons["Continue draft"].tap()
    let field = app.textFields["Where did your attention drift?"]
    XCTAssertEqual(field.value as? String, "Email between meetings")
    app.buttons["Save reflection"].tap()
    XCTAssertTrue(app.staticTexts["A quiet morning"].exists)
    XCTAssertTrue(app.staticTexts["Email between meetings"].exists)
    app.buttons["Edit"].tap()
    fill("What went well?", with: " with tea")
    app.buttons["Journal options"].tap()
    app.buttons["Discard draft"].tap()
    app.buttons["Discard draft"].tap()
    XCTAssertTrue(app.staticTexts["A quiet morning"].exists)
    XCTAssertFalse(app.buttons["Continue draft"].exists)
  }
  private func snapshot(_ name: String) {
    let image = XCTAttachment(screenshot: app.screenshot())
    image.name = name
    image.lifetime = .keepAlways
    add(image)
  }
  func testTimeLogAndOverlapValidation() {
    app.buttons["Time log"].tap()
    app.buttons["+ Log time"].tap()
    // Use the default recent interval on a day with elapsed time.
    app.buttons["Save time log"].tap()
    app.buttons["+ Log time"].tap()
    XCTAssertTrue(
      app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH %@", "This overlaps"))
        .firstMatch.exists)
    XCTAssertFalse(app.buttons["Save time log"].isEnabled)
    app.buttons["Close"].tap()
    app.buttons["Progress"].tap()
    XCTAssertTrue(app.staticTexts["Focus"].exists)
  }
  func fill(_ label: String, with text: String) {
    let field = app.descendants(matching: .any).matching(
      NSPredicate(
        format: "label == %@ AND (elementType == %d OR elementType == %d)", label,
        XCUIElement.ElementType.textField.rawValue, XCUIElement.ElementType.textView.rawValue)
    ).firstMatch
    field.tap()
    field.typeText(text)
  }
  func expose(_ element: XCUIElement) {
    for _ in 0..<4 {
      if element.exists && element.isHittable { return }
      app.swipeUp()
    }
  }
}
