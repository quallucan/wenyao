import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private var screenParametersObserver: NSObjectProtocol?
  private var wakeObserver: NSObjectProtocol?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()

    screenParametersObserver = NotificationCenter.default.addObserver(
      forName: NSApplication.didChangeScreenParametersNotification,
      object: nil,
      queue: OperationQueue.main
    ) { [weak self] _ in
      self?.redrawAfterDisplayChange()
    }
    wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.didWakeNotification,
      object: nil,
      queue: OperationQueue.main
    ) { [weak self] _ in
      self?.redrawAfterDisplayChange()
    }
  }

  private func redrawAfterDisplayChange() {
    self.contentView?.needsDisplay = true
    self.displayIfNeeded()
  }

  deinit {
    if let screenParametersObserver {
      NotificationCenter.default.removeObserver(screenParametersObserver)
    }
    if let wakeObserver {
      NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
    }
  }
}
