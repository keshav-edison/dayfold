import AVFoundation
import SwiftUI

extension ReflectionPrompt {
  var title: String {
    switch self {
    case .bright: "Bright spot"
    case .drift: "Attention"
    case .change: "Tomorrow"
    }
  }
  var question: String {
    switch self {
    case .bright: "What went well?"
    case .drift: "Where did your attention drift?"
    case .change: "What would you like to change?"
    }
  }
  var hint: String {
    switch self {
    case .bright: "A moment worth keeping…"
    case .drift: "I lost track of time when…"
    case .change: "Tomorrow, I want to…"
    }
  }
  var field: WritableKeyPath<Reflection, String> {
    switch self {
    case .bright: \.bright
    case .drift: \.drift
    case .change: \.change
    }
  }
  var next: Self? {
    switch self {
    case .bright: .drift
    case .drift: .change
    case .change: nil
    }
  }
}

struct JournalView: View {
  @EnvironmentObject private var store: Store
  @Binding var date: Date
  var day: Day
  var edit: (Editor) -> Void
  @State private var allEntries = false

  private struct EarlierEntry: Identifiable {
    var id: String
    var date: Date
    var excerpt: String
    var isDraft: Bool
  }
  private var earlier: [EarlierEntry] {
    let key = DayKey.from(date)
    return store.book.days.compactMap { id, day in
      guard id != key, day.reflection.exists || day.reflectionDraft != nil else { return nil }
      let parts = id.split(separator: "-").compactMap { Int($0) }
      guard parts.count == 3,
        let entryDate = Calendar.current.date(
          from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
      else { return nil }
      let entry = day.reflectionDraft?.entry ?? day.reflection
      let excerpt =
        ReflectionPrompt.allCases.map { entry[keyPath: $0.field].trimmed }.first { !$0.isEmpty }
        ?? "Continue your draft"
      return EarlierEntry(
        id: id, date: entryDate, excerpt: excerpt, isDraft: day.reflectionDraft != nil)
    }.sorted { $0.id > $1.id }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 22) {
      if day.reflectionDraft != nil || !day.reflection.exists {
        VStack(alignment: .leading, spacing: 16) {
          HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 12) {
              Eyebrow(day.reflectionDraft == nil ? "Daily reflection" : "Saved draft")
              Text(
                day.reflectionDraft == nil
                  ? "What stayed\nwith you?" : "Pick up where\nyou left off."
              )
              .font(display(32, italic: true)).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            JournalWindow().frame(width: 85, height: 110).accessibilityHidden(true)
          }
          Button {
            edit(.reflection)
          } label: {
            Label(
              day.reflectionDraft == nil ? "Start reflection" : "Continue draft",
              systemImage: "pencil.line"
            )
            .font(.subheadline.weight(.semibold)).foregroundStyle(Color.paper).padding(
              .horizontal, 16
            ).frame(minHeight: 44)
            .background(Color.ink, in: Capsule())
          }
        }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
          .background(Color(rgb: 0xE7E4EE), in: RoundedRectangle(cornerRadius: 18))
      }
      if day.reflection.exists {
        VStack(alignment: .leading, spacing: 14) {
          SectionHead(title: "Daily reflection", button: day.reflectionDraft == nil ? "Edit" : nil)
          { edit(.reflection) }
          ForEach(ReflectionPrompt.allCases, id: \.self) { prompt in
            if !day.reflection[keyPath: prompt.field].trimmed.isEmpty {
              VStack(alignment: .leading, spacing: 6) {
                Eyebrow(prompt.title).foregroundStyle(Color.plum)
                Text(day.reflection[keyPath: prompt.field]).font(display(19)).textSelection(
                  .enabled)
              }
            }
          }
          if !day.reflection.change.trimmed.isEmpty {
            Divider()
            Button {
              edit(.practice(nil, day.reflection.change))
            } label: {
              Label("Turn this into a habit", systemImage: "leaf").font(
                .subheadline.weight(.semibold)
              ).frame(minHeight: 44)
            }
          }
        }.padding(17).background(Color(rgb: 0xF2EEE2), in: RoundedRectangle(cornerRadius: 16))
      }
      VStack(alignment: .leading, spacing: 8) {
        SectionHead(title: "Awareness log", button: day.checkIns.isEmpty ? nil : "+ Check in") {
          edit(.checkIn(nil))
        }
        if day.checkIns.isEmpty {
          Button {
            edit(.checkIn(nil))
          } label: {
            HStack(spacing: 12) {
              Image(systemName: "eye").frame(width: 34, height: 34).background(
                Color.sage, in: Circle())
              VStack(alignment: .leading, spacing: 3) {
                Text("How present are you?").font(.subheadline.weight(.semibold))
                Text("Add a check-in").font(.caption).foregroundStyle(Color.muted)
              }
              Spacer()
              Image(systemName: "plus")
            }.padding(14).overlay(RoundedRectangle(cornerRadius: 13).stroke(Color.rule))
          }.accessibilityLabel("Add a check-in")
        }
        ForEach(day.checkIns.reversed()) { check in
          Button {
            edit(.checkIn(check))
          } label: {
            HStack(alignment: .top, spacing: 12) {
              Text(clockText(check.minute)).font(.caption.monospacedDigit()).foregroundStyle(
                Color.muted)
              VStack(alignment: .leading, spacing: 4) {
                Text(ratings[check.rating - 1]).font(.subheadline.weight(.semibold))
                if !check.note.isEmpty { Text(check.note).font(.subheadline) }
              }
              Spacer()
              Text("\(check.rating)/5").font(.caption.monospacedDigit()).padding(6).background(
                Color.lilac, in: Capsule())
            }.frame(minHeight: 44, alignment: .leading)
          }
          Divider()
        }
      }
      let entries = earlier
      if !entries.isEmpty {
        VStack(alignment: .leading, spacing: 7) {
          SectionHead(
            title: "Other entries",
            button: entries.count > 3 ? (allEntries ? "Show fewer" : "Show all") : nil
          ) { allEntries.toggle() }
          ForEach(allEntries ? entries : Array(entries.prefix(3))) { entry in
            Button {
              date = entry.date
              allEntries = false
            } label: {
              HStack {
                VStack(alignment: .leading, spacing: 4) {
                  Text(
                    entry.date.formatted(.dateTime.day().month(.abbreviated).year())
                      + (entry.isDraft ? " · Draft" : "")
                  ).font(.caption).foregroundStyle(Color.muted)
                  Text(entry.excerpt).font(display(17)).lineLimit(1)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption)
              }.frame(minHeight: 48)
            }
            Divider()
          }
        }
      }
    }.buttonStyle(.plain)
  }
}

// A little arched window engraved into the journal cover.
private struct JournalWindow: View {
  var body: some View {
    Canvas { ctx, size in
      let w = size.width
      let h = size.height
      let rect = CGRect(x: 3, y: 3, width: w - 6, height: h - 6)
      let arch = Path(
        roundedRect: rect,
        cornerRadii: RectangleCornerRadii(
          topLeading: w / 2, bottomLeading: 3, bottomTrailing: 3, topTrailing: w / 2))
      ctx.fill(arch, with: .color(Color(rgb: 0xD1CCDF)))
      ctx.stroke(arch, with: .color(Color.plum), lineWidth: 1)
      ctx.clip(to: arch)
      let sun = CGRect(x: w * 0.54, y: h * 0.22, width: w * 0.21, height: w * 0.21)
      ctx.fill(Path(ellipseIn: sun), with: .color(Color(rgb: 0xFAE0AF)))
      for i in 0..<3 {
        var hill = Path()
        hill.move(to: CGPoint(x: 0, y: h))
        for j in 0...60 {
          let x = Double(j) / 60
          hill.addLine(
            to: CGPoint(
              x: x * w, y: (0.57 + Double(i) * 0.14 + 0.1 * sin(x * 5.5 + Double(i) * 2.2)) * h))
        }
        hill.addLine(to: CGPoint(x: w, y: h))
        hill.closeSubpath()
        ctx.fill(hill, with: .color([Color(rgb: 0xADABC4), Color(rgb: 0x8B8CA4), Color.plum][i]))
        var ink = ctx
        ink.clip(to: hill)
        for j in 0..<38 {
          var line = Path()
          line.move(to: CGPoint(x: CGFloat(j) * 4 - 40, y: h))
          line.addLine(to: CGPoint(x: CGFloat(j) * 4 + 4, y: h * 0.45))
          ink.stroke(line, with: .color(Color.paper.opacity(0.32)), lineWidth: 0.6)
        }
      }
    }
  }
}

struct ReflectionEditor: View {
  @EnvironmentObject private var store: Store
  @Environment(\.dismiss) private var dismiss
  @Environment(\.scenePhase) private var scene
  @Environment(\.dynamicTypeSize) private var typeSize
  @StateObject private var audio = JournalDictation()
  @FocusState private var writing: Bool
  let date: Date
  @State private var reflection: Reflection
  @State private var prompt: ReflectionPrompt
  @State private var finished = false
  @State private var showingKey = false
  @State private var discard = false
  @State private var removeEntry = false
  @State private var storageFailed = false
  @State private var pending: ExitAction?
  private enum ExitAction { case save, close }

  init(date: Date, day: Day) {
    self.date = date
    _reflection = State(initialValue: day.reflectionDraft?.entry ?? day.reflection)
    _prompt = State(initialValue: day.reflectionDraft?.prompt ?? .bright)
  }
  private var draft: ReflectionDraft { ReflectionDraft(entry: reflection, prompt: prompt) }
  private var saved: Day { store.day(date) }
  private var dirty: Bool { saved.reflection != reflection }
  private var busy: Bool { audio.phase != .idle }
  private var saveEnabled: Bool { reflection.exists || saved.reflection.exists || busy }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack {
        RoundButton(icon: "xmark", label: "Close journal") { exit(.close) }
        Spacer()
        VStack(spacing: 3) {
          Eyebrow("Daily reflection")
          Text(date.formatted(.dateTime.month(.abbreviated).day().year())).font(.caption)
            .foregroundStyle(Color.muted)
        }
        Spacer()
        Button("Save") { exit(.save) }
          .accessibilityLabel("Save reflection").font(.subheadline.weight(.semibold))
          .padding(.horizontal, 15).frame(minHeight: 40).foregroundStyle(Color.paper)
          .background(Color.ink, in: Capsule()).disabled(!saveEnabled || pending != nil).opacity(
            saveEnabled ? 1 : 0.45)
      }.padding(.horizontal, 16).padding(.top, 18).padding(.bottom, 12)
      Divider()
      ScrollView {
        VStack(alignment: .leading, spacing: 18) {
          ViewThatFits(in: .horizontal) {
            promptRow
            ScrollView(.horizontal) { promptRow }.scrollIndicators(.hidden)
          }
          VStack(alignment: .leading, spacing: 12) {
            Text(prompt.question).font(display(29, italic: true)).accessibilityAddTraits(.isHeader)
            Rectangle().fill(Color.rule).frame(height: 1)
            TextField(prompt.hint, text: $reflection[dynamicMember: prompt.field], axis: .vertical)
              .font(.custom("Georgia", size: 19, relativeTo: .body)).lineSpacing(4)
              .lineLimit(4...).focused($writing).accessibilityLabel(prompt.question)
              .frame(maxWidth: .infinity, alignment: .leading)
            if !audio.interim.isEmpty {
              Text(audio.interim).font(.body.italic()).foregroundStyle(Color.plum)
            }
          }.padding(18).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.opacity(0.65), in: RoundedRectangle(cornerRadius: 13))
            .overlay(RoundedRectangle(cornerRadius: 13).stroke(Color.rule))
          if let notice = audio.notice { Text(notice).font(.footnote).foregroundStyle(Color.plum) }
          if storageFailed {
            Text(
              "Couldn’t save on this device. Your text is still here. Free some space and tap Save again."
            ).font(.footnote).foregroundStyle(Color.ink)
          }
        }.padding(.horizontal, 18).padding(.vertical, 16)
      }.scrollDismissesKeyboard(.interactively)
      Divider()
      VStack(alignment: .leading, spacing: 2) {
        HStack(spacing: 8) {
          Button(action: toggleVoice) {
            Label(voiceTitle, systemImage: busy ? "stop.circle.fill" : "mic.fill")
              .font(.subheadline.weight(.semibold)).padding(.horizontal, 13).frame(minHeight: 44)
              .background(busy ? Color(rgb: 0xF4DCCC) : Color.lilac, in: Capsule())
          }.disabled(audio.phase == .finishing)
          Spacer()
          if let next = prompt.next {
            Button {
              prompt = next
            } label: {
              Label("Next prompt", systemImage: "arrow.right").labelStyle(.titleAndIcon).font(
                .footnote.weight(.semibold)
              ).frame(minHeight: 44)
            }.disabled(busy)
          } else if writing {
            Button("Hide keyboard") { writing = false }.font(.footnote).frame(minHeight: 44)
          }
          Menu {
            Button("Dictation settings", systemImage: "mic") {
              writing = false
              showingKey = true
            }
            if dirty || saved.reflectionDraft != nil {
              Button("Discard draft", systemImage: "trash", role: .destructive) { discard = true }
            }
          } label: {
            Image(systemName: "ellipsis.circle").frame(width: 44, height: 44)
          }
          .accessibilityLabel("Journal options").disabled(busy)
        }
        ViewThatFits(in: .horizontal) {
          HStack {
            Text("English · Deepgram")
            Spacer(minLength: 12)
            status
          }
          VStack(alignment: .leading) {
            Text("English · Deepgram")
            status
          }
        }.font(.caption).foregroundStyle(Color.muted)
      }.padding(.horizontal, 18).padding(.vertical, 8)
    }.foregroundStyle(Color.ink).background(Color.paper.ignoresSafeArea())
      .interactiveDismissDisabled(busy || dirty)
      .onAppear { writing = !typeSize.isAccessibilitySize }
      .task(id: draft) {
        do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
        persistDraft()
      }
      .onDisappear {
        if !finished {
          audio.end(nil)
          persistDraft()
        }
      }
      .onChange(of: scene) { _, state in
        if state == .background {
          audio.stop()
          persistDraft()
        }
      }
      .onChange(of: audio.phase) { _, phase in
        guard phase == .idle else { return }
        persistDraft()
        if let action = pending {
          pending = nil
          if action == .close || audio.notice == nil { exit(action) }
        }
      }
      #if os(iOS)
        .onReceive(
          NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)
        ) { event in
          if event.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            == AVAudioSession.InterruptionType.began.rawValue
          {
            audio.stop()
          }
        }
      #endif
      .onReceive(NotificationCenter.default.publisher(for: .AVAudioEngineConfigurationChange)) {
        _ in
        if audio.phase == .recording { audio.stop() }
      }
      .sheet(isPresented: $showingKey) { JournalVoiceSettings().tint(Color.plum) }
      .confirmationDialog(
        "Discard your draft edits?", isPresented: $discard, titleVisibility: .visible
      ) {
        Button("Discard draft", role: .destructive) {
          store.edit(date) { $0.reflectionDraft = nil }
          closeIfSaved()
        }
      }
      .confirmationDialog(
        "Remove the saved reflection for this day?", isPresented: $removeEntry,
        titleVisibility: .visible
      ) {
        Button("Remove reflection", role: .destructive) { commit() }
      }
  }
  private var promptRow: some View {
    HStack(spacing: 6) {
      ForEach(ReflectionPrompt.allCases, id: \.self) { item in
        Button {
          prompt = item
        } label: {
          HStack(spacing: 4) {
            if !reflection[keyPath: item.field].trimmed.isEmpty {
              Image(systemName: "checkmark").font(.caption2.bold())
            }
            Text(item.title).font(.footnote.weight(.medium))
          }.fixedSize().padding(.horizontal, 12).padding(.vertical, 7)
            .foregroundStyle(item == prompt ? Color.paper : Color.ink)
            .background(item == prompt ? Color.plum : Color(rgb: 0xEFEBE4), in: Capsule())
            .frame(minHeight: 44)
        }.accessibilityLabel(item.title).accessibilityAddTraits(item == prompt ? .isSelected : [])
          .disabled(busy)
      }
    }
  }
  @ViewBuilder private var status: some View {
    if busy {
      Text(
        audio.phase == .recording
          ? "Microphone on" : (audio.phase == .connecting ? "Connecting…" : "Finishing transcript…")
      )
    } else if dirty {
      Text(
        saved.reflectionDraft == draft
          ? "Draft saved on device" : (storageFailed ? "Draft unsaved" : "Saving draft…"))
    }
  }
  private var voiceTitle: String {
    switch audio.phase {
    case .idle: "Dictate"
    case .connecting: "Cancel"
    case .recording: "Stop"
    case .finishing: "Finishing…"
    }
  }
  private func toggleVoice() {
    if busy {
      audio.stop()
      return
    }
    writing = false
    guard JournalKey.read() != nil else {
      showingKey = true
      return
    }
    let target = prompt.field
    audio.start { words in
      let prior = reflection[keyPath: target]
      reflection[keyPath: target] =
        prior + (prior.isEmpty || prior.last?.isWhitespace == true ? "" : " ") + words
    }
  }
  private func persistDraft() {
    guard !finished else { return }
    let desired: ReflectionDraft? = dirty ? draft : nil
    guard saved.reflectionDraft != desired else {
      storageFailed = false
      return
    }
    store.edit(date) { $0.reflectionDraft = desired }
    storageFailed = store.error != nil
  }
  private func exit(_ action: ExitAction) {
    if busy {
      pending = action
      audio.stop()
      return
    }
    if action == .save {
      if !reflection.exists && saved.reflection.exists { removeEntry = true } else { commit() }
    } else {
      persistDraft()
      if !storageFailed {
        finished = true
        dismiss()
      }
    }
  }
  private func commit() {
    store.edit(date) {
      $0.reflection = reflection
      $0.reflectionDraft = nil
    }
    closeIfSaved()
  }
  private func closeIfSaved() {
    storageFailed = store.error != nil
    if !storageFailed {
      finished = true
      dismiss()
    }
  }
}

private struct JournalVoiceSettings: View {
  @Environment(\.dismiss) private var dismiss
  @State private var key = ""
  @State private var failed = false
  var body: some View {
    SheetFrame(
      title: "Dictation settings", submit: "Save key", valid: !key.trimmed.isEmpty,
      save: {
        if JournalKey.save(key) { dismiss() } else { failed = true }
      }
    ) {
      Text(
        "Deepgram transcribes your microphone in English when you tap Dictate. Your key is stored in this device’s Keychain."
      ).font(.subheadline)
      SecureField(JournalKey.read() == nil ? "Deepgram API key" : "Replacement API key", text: $key)
        #if os(iOS)
          .textInputAutocapitalization(.never)
        #endif
        .autocorrectionDisabled().textFieldStyle(.roundedBorder)
      if failed { Text("Unlock your device and try saving the key again.").font(.footnote) }
    }.presentationDetents([.medium, .large])
  }
}
