import AppKit
import Sparkle

let home = FileManager.default.homeDirectoryForCurrentUser
let logFile = home.appendingPathComponent("move-test/app.log")
let info = Bundle.main.infoDictionary ?? [:]
let version = info["CFBundleVersion"] as? String ?? "?"

func note(_ text: String) {
    let line = "\(version) \(text.replacingOccurrences(of: "\n", with: " "))\n"
    guard let handle = try? FileHandle(forWritingTo: logFile) else { return }
    handle.seekToEndOfFile()
    handle.write(Data(line.utf8))
    try? handle.close()
}

func reasons(_ error: any Error) -> String {
    var parts: [String] = []
    var next: NSError? = error as NSError
    while let current = next {
        parts.append("\(current.domain) \(current.code) \(current.localizedDescription)")
        next = current.userInfo[NSUnderlyingErrorKey] as? NSError
    }
    return parts.joined(separator: " < ")
}

@MainActor
func finish(_ text: String) {
    note(text)
    exit(0)
}

@MainActor
final class Driver: NSObject, SPUUserDriver {
    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        reply(SUUpdatePermissionResponse(automaticUpdateChecks: false, sendSystemProfile: false))
    }
    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) { note("asks") }
    func showUpdateFound(with appcastItem: SUAppcastItem, state: SPUUserUpdateState, reply: @escaping (SPUUserUpdateChoice) -> Void) {
        note("found \(appcastItem.versionString) at \(appcastItem.fileURL?.absoluteString ?? "none")")
        reply(.install)
    }
    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {}
    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: any Error) {}
    func showUpdateNotFoundWithError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        acknowledgement()
        finish("nothing newer")
    }
    func showUpdaterError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        acknowledgement()
        finish("refused \(reasons(error))")
    }
    func showDownloadInitiated(cancellation: @escaping () -> Void) {}
    func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64) {}
    func showDownloadDidReceiveData(ofLength length: UInt64) {}
    func showDownloadDidStartExtractingUpdate() { note("downloaded") }
    func showExtractionReceivedProgress(_ progress: Double) {}
    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        note("ready to install")
        reply(.install)
    }
    func showInstallingUpdate(withApplicationTerminated applicationTerminated: Bool, retryTerminatingApplication: @escaping () -> Void) {
        note("installing")
    }
    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) { acknowledgement() }
    func showUpdateInFocus() {}
    func dismissUpdateInstallation() {}
}

@MainActor
final class Delegate: NSObject, NSApplicationDelegate, SPUUpdaterDelegate {
    let driver = Driver()
    var updater: SPUUpdater?

    func applicationDidFinishLaunching(_ notification: Notification) {
        note("open, knows \(info["SUFeedURL"] as? String ?? "no address")")
        let made = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: driver, delegate: self)
        updater = made
        do { try made.start() } catch { finish("refused at start \(reasons(error))") }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { made.checkForUpdates() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 120) { finish("gave up after 120 s") }
    }

    func updater(_ updater: SPUUpdater, willDownloadUpdate item: SUAppcastItem, with request: NSMutableURLRequest) {
        note("downloads \(request.url?.absoluteString ?? "none")")
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = Delegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { app.run() }
}
