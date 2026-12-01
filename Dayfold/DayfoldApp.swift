import SwiftUI

@main struct DayfoldApp: App {
  @StateObject private var store = Store()
  @StateObject private var cloud = FirebaseNotebook()
  #if os(iOS)
    @StateObject private var phone = PhoneFocus()
  #endif
  #if os(macOS)
    @StateObject private var focus = FocusController()
  #endif
  init() {
    #if DEBUG
      JournalKey.importPersonalSetup()
    #endif
  }
  var body: some Scene {
    #if os(macOS)
      Window("Dayfold", id: "daybook") {
        Daybook().environmentObject(store).environmentObject(cloud).environmentObject(focus)
          .preferredColorScheme(.light)
          .frame(minWidth: 760, minHeight: 540)
      }.defaultSize(width: 960, height: 760)
      MenuBarExtra(
        "Dayfold Focus", systemImage: "scope", isInserted: .constant(cloud.session != nil)
      ) {
        if let session = cloud.session {
          Text(
            session.title + " · until " + session.end.formatted(date: .omitted, time: .shortened))
          Button("End focus session") { cloud.endFocus(session.id) }
        }
      }
    #else
      WindowGroup {
        Daybook().environmentObject(store).environmentObject(cloud).environmentObject(phone)
          .preferredColorScheme(.light)
      }
    #endif
  }
}
enum Page: String, CaseIterable {
  case today = "Today"
  case journal = "Journal"
  case becoming = "Habits"
  case progress = "Progress"
  var icon: String {
    switch self {
    case .today: "sun.max"
    case .journal: "book.pages"
    case .becoming: "leaf"
    case .progress: "chart.bar"
    }
  }
}
enum Editor: Identifiable {
  case sync
  case focus
  case date, intention
  case task(PlanItem?)
  case block(TimeBlock?)
  case checkIn(CheckIn?)
  case reflection
  case practice(Practice?, String)
  case pact, share, points
  var id: String {
    switch self {
    case .sync: "sync"
    case .focus: "focus"
    case .date: "date"
    case .intention: "intention"
    case .task(let t): "task-\(t?.id.uuidString ?? "")"
    case .block(let b): "block-\(b?.id.uuidString ?? "")"
    case .checkIn: "checkIn"
    case .reflection: "reflection"
    case .practice(let p, _): "practice-\(p?.id.uuidString ?? "")"
    case .pact: "pact"
    case .share: "share"
    case .points: "points"
    }
  }
}
struct Daybook: View {
  #if os(macOS)
    @EnvironmentObject var focus: FocusController
  #endif
  @EnvironmentObject var cloud: FirebaseNotebook
  #if os(iOS)
    @EnvironmentObject var phone: PhoneFocus
  #endif
  @EnvironmentObject var store: Store
  @Environment(\.scenePhase) var scenePhase
  @State private var page: Page = .today
  @State private var date = Date.now
  @State private var lastToday = DayKey.from(.now)
  @State private var editor: Editor?
  @State private var planMode = false
  var day: Day { store.day(date) }
  private var isToday: Bool { Calendar.current.isDateInToday(date) }
  var body: some View {
    HStack(spacing: 0) {
      #if os(macOS)
        VStack(alignment: .leading, spacing: 6) {
          HStack {
            Mark()
            Text("Dayfold").font(display(25))
          }.padding(.bottom, 24)
          ForEach(Page.allCases, id: \.self) { item in
            Button {
              page = item
            } label: {
              Label(item.rawValue, systemImage: item.icon).frame(
                maxWidth: .infinity, alignment: .leading
              )
              .padding(10).background(
                page == item ? Color.lilac : .clear, in: RoundedRectangle(cornerRadius: 8))
            }.accessibilityAddTraits(page == item ? .isSelected : [])
          }
          Divider().padding(.vertical, 10)
          Button {
            editor = .focus
          } label: {
            Label("Focus Mode", systemImage: "scope").padding(10)
          }
          Spacer()
          Button {
            editor = .sync
          } label: {
            Label("Notebook sync", systemImage: "arrow.triangle.2.circlepath").padding(10)
          }
        }.padding(16).frame(width: 192).background(Color(rgb: 0xF1EFE7))
        Divider()
      #endif
      VStack(spacing: 0) {
        HStack(spacing: 8) {
          #if os(iOS)
            Mark()
            Text("Dayfold").font(display(23)).tracking(-1)
          #endif
          Spacer()
          #if os(iOS)
            RoundButton(icon: "scope", label: "Focus Mode") { editor = .focus }
            RoundButton(icon: "arrow.triangle.2.circlepath", label: "Notebook sync") {
              editor = .sync
            }
          #endif
          RoundButton(icon: "calendar", label: "Choose day") { editor = .date }
          RoundButton(icon: "square.and.arrow.up", label: "Share day") { editor = .share }
        }.padding(.horizontal, 20).padding(.bottom, 4)
        ScrollView {
          VStack(alignment: .leading, spacing: 19) {
            VStack(alignment: .leading, spacing: 4) {
              Button {
                editor = .date
              } label: {
                HStack(spacing: 5) {
                  Eyebrow(date.formatted(.dateTime.weekday(.wide).month(.wide).day()))
                  Image(systemName: "chevron.down").font(.system(size: 9))
                }
              }.foregroundStyle(Color.muted)
              HStack(alignment: .center) {
                Text(page == .today ? (isToday ? "Today" : "Daybook") : page.rawValue).font(
                  display(46)
                ).tracking(-2)
                Spacer()
                if page == .today {
                  Button {
                    page = .progress
                  } label: {
                    HStack(spacing: 5) {
                      Image(systemName: "flame")
                      Text("\(store.book.streak(at: date)) day streak")
                    }
                    .font(.caption.weight(.medium)).foregroundStyle(Color.ink).padding(
                      .horizontal, 10
                    ).padding(.vertical, 6).background(Color(rgb: 0xF4EBDA), in: Capsule())
                  }
                }
              }
            }
            switch page {
            case .today: todayView
            case .journal: JournalView(date: $date, day: day) { editor = $0 }
            case .becoming: BecomingView(date: date) { editor = $0 }
            case .progress: ProgressViewPage(date: $date) { editor = $0 }
            }
          }.frame(maxWidth: 720).frame(maxWidth: .infinity).padding(.horizontal, 20).padding(
            .top, 12
          ).padding(.bottom, 28)
        }.id(page == .journal ? "journal-" + DayKey.from(date) : page.rawValue).scrollIndicators(
          .hidden)
        #if os(iOS)
          VStack(spacing: 0) {
            Divider()
            HStack(spacing: 0) {
              ForEach(Page.allCases, id: \.self) { item in
                Button {
                  page = item
                } label: {
                  VStack(spacing: 4) {
                    Image(systemName: item.icon).symbolVariant(page == item ? .fill : .none).font(
                      .system(size: 19)
                    ).frame(width: 46, height: 26).background(
                      page == item ? Color.lilac : .clear, in: Capsule())
                    Text(item.rawValue).font(.caption2.weight(page == item ? .semibold : .regular))
                  }.foregroundStyle(page == item ? Color.plum : Color.muted).frame(
                    maxWidth: .infinity
                  )
                  .padding(.top, 7).padding(.bottom, 2)
                }.accessibilityAddTraits(page == item ? .isSelected : [])
              }
            }
          }
        #endif
      }
    }
    #if os(macOS)
      .buttonStyle(.plain)
    #endif
    .foregroundStyle(Color.ink).background(Color.paper.ignoresSafeArea()).tint(Color.plum)
    .accessibilityHidden(editor != nil)
    .sheet(item: $editor) { route in
      Group {
        switch route {
        case .sync: SyncSettings()
        #if os(macOS)
          case .focus: FocusPanel(focus: focus)
        #else
          case .focus: PhoneFocusPanel()
        #endif
        case .date: DateSheet(date: $date)
        case .intention: IntentionEditor(date: date, day: day)
        case .task(let item): TaskEditor(date: date, item: item)
        case .block(let block): BlockEditor(date: date, block: block)
        case .checkIn(let check): CheckInEditor(date: date, original: check)
        case .reflection: ReflectionEditor(date: date, day: day)
        case .practice(let practice, let seed): PracticeEditor(practice: practice, seed: seed)
        case .pact: PactView(date: date)
        case .share: ShareView(date: date, day: day)
        case .points: PointsView()
        }
      }.environmentObject(store).tint(Color.plum).presentationDragIndicator(.visible)
        .preferredColorScheme(.light)
        #if os(macOS)
          .frame(width: 490, height: 540)
          .buttonStyle(.plain)
        #endif
    }
    .alert(
      "Journal storage",
      isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })
    ) {
      Button("OK") { store.error = nil }
    } message: {
      Text(store.error ?? "")
    }
    .onAppear {
      cloud.launch(store: store)
      #if os(macOS)
        focus.bind(cloud)
      #endif
    }
    .onChange(of: cloud.session, initial: true) { _, value in
      #if os(iOS)
        phone.reconcile(value)
      #endif
    }
    .task(id: scenePhase) {
      #if os(iOS)
        guard scenePhase == .active else { return }
        phone.reconcile(cloud.session)
      #endif
      cloud.refresh()
      while !Task.isCancelled {
        await store.synchronize()
        do { try await Task.sleep(for: .seconds(6)) } catch { return }
      }
    }
    .onChange(of: editor?.id) { _, route in if route == nil { refreshDate() } }
    .onChange(of: scenePhase) { _, value in if value == .active { refreshDate() } }
    .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
      refreshDate()
    }
  }
  func refreshDate() {
    guard editor == nil else { return }
    let now = DayKey.from(.now)
    if lastToday != now && DayKey.from(date) == lastToday { date = .now }
    lastToday = now
  }
  var todayView: some View {
    Group {
      IntentionCard(intention: day.intention) { editor = .intention }.accessibilityIdentifier(
        "dailyIntention")
      HStack(spacing: 0) {
        stat("clock", duration(day.minutes), "Time logged") {
          planMode = true
          editor = .block(nil)
        }
        Divider().frame(height: 32)
        stat("checklist", "\(day.done)/\(day.tasks.count)", "Tasks done") {
          planMode = false
          editor = .task(nil)
        }
        Divider().frame(height: 32)
        stat("sparkle", "\(day.points)", "Day points") { editor = .points }
      }.padding(.vertical, 2)
      Button {
        editor = .checkIn(nil)
      } label: {
        HStack(spacing: 12) {
          Image(systemName: "eye").font(.system(size: 21)).frame(width: 38, height: 38).background(
            Color.paper.opacity(0.65), in: Circle())
          VStack(alignment: .leading, spacing: 4) {
            Eyebrow("Awareness check-in").foregroundStyle(Color.plum)
            Text(
              day.checkIns.last.map { "Last felt \(ratings[$0.rating - 1].lowercased())" }
                ?? "How present are you?"
            ).font(display(19))
          }
          Spacer()
          Image(systemName: "arrow.right")
        }.padding(14).background(Color.lilac, in: RoundedRectangle(cornerRadius: 14))
      }.buttonStyle(.plain).accessibilityIdentifier("awarenessCheckIn")
      VStack(alignment: .leading, spacing: 10) {
        SectionHead(title: "Daily timeline", button: planMode ? "+ Log time" : "+ Add task") {
          editor = planMode ? .block(nil) : .task(nil)
        }
        HStack(spacing: 6) {
          filter("Planned", active: !planMode) { planMode = false }
          filter("Time log", active: planMode) { planMode = true }
        }
        if planMode {
          if day.blocks.isEmpty {
            emptyLine("clock", "Log an activity to see where your time went.") {
              editor = .block(nil)
            }
          }
          ForEach(day.blocks.sorted { $0.start < $1.start }) { block in
            Button {
              editor = .block(block)
            } label: {
              HStack {
                Image(systemName: block.category.icon).frame(width: 24)
                VStack(alignment: .leading, spacing: 3) {
                  Text(block.title.trimmed.isEmpty ? block.category.rawValue : block.title).font(
                    .subheadline.weight(.medium))
                  Text(
                    "\(clockText(block.start)) – \(clockText(block.end)) · \(block.category.rawValue)"
                  ).font(.caption).foregroundStyle(Color.muted)
                }
                Spacer()
                Text(duration(block.minutes)).font(.subheadline)
              }.padding(.vertical, 7)
            }
            Divider()
          }
        } else {
          if day.tasks.isEmpty {
            emptyLine("list.bullet", "Add the first task to your plan.") { editor = .task(nil) }
          }
          ForEach(day.tasks.sorted { ($0.minute ?? 1441) < ($1.minute ?? 1441) }) { item in
            HStack(spacing: 8) {
              Button {
                store.edit(date) { d in
                  if let i = d.tasks.firstIndex(where: { $0.id == item.id }) {
                    d.tasks[i].done.toggle()
                  }
                }
              } label: {
                Image(systemName: item.done ? "checkmark.circle.fill" : "circle").font(.title3)
                  .foregroundStyle(item.done ? Color.plum : Color.muted).frame(
                    width: 44, height: 44)
              }.accessibilityLabel(
                item.done ? "Mark \(item.title) incomplete" : "Complete \(item.title)")
              Button {
                editor = .task(item)
              } label: {
                HStack {
                  Text(item.title).strikethrough(item.done).multilineTextAlignment(.leading)
                  Spacer()
                  Text(item.minute.map { clockText($0) } ?? "Anytime").font(.caption)
                    .foregroundStyle(Color.muted)
                  Image(systemName: "chevron.right").font(.caption2)
                }.frame(minHeight: 44)
              }
            }
            Divider()
          }
        }
      }
      if day.pact != nil || isToday {
        NoteBox(
          icon: "flag", title: day.fulfilled ? "Pact fulfilled" : "Daily pact",
          detail: day.pact.map {
            "\(min(day.pactProgress,$0.target))/\($0.target) \($0.metric.unit) toward your commitment"
          } ?? "Choose a commitment for the rest of today.", tint: Color.sage
        ) { editor = .pact }
      }
    }
  }
  func filter(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Text(title).font(.footnote.weight(.medium)).padding(.horizontal, 12).padding(.vertical, 7)
        .foregroundStyle(active ? Color.paper : Color.muted).background(
          active ? Color.ink : Color(rgb: 0xEFEDE5), in: Capsule())
    }.accessibilityAddTraits(active ? .isSelected : [])
  }
  func emptyLine(_ icon: String, _ text: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      HStack {
        Image(systemName: icon)
        Text(text).font(.subheadline)
        Spacer()
        Image(systemName: "plus").font(.footnote)
      }.foregroundStyle(Color.muted).padding(.vertical, 13)
    }
  }
  func stat(_ icon: String, _ value: String, _ label: String, action: @escaping () -> Void)
    -> some View
  {
    Button(action: action) {
      VStack(spacing: 4) {
        HStack(spacing: 5) {
          Image(systemName: icon).font(.caption).foregroundStyle(Color.plum)
          Text(value).font(display(21))
        }
        Text(label).font(.caption).foregroundStyle(Color.muted)
      }.frame(maxWidth: .infinity)
    }
  }
}
