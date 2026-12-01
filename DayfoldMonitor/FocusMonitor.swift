import DeviceActivity

final class FocusMonitor: DeviceActivityMonitor {
  override func intervalDidEnd(for activity: DeviceActivityName) {
    super.intervalDidEnd(for: activity)
    try? ShieldState.clear(activity.rawValue)
  }
}
