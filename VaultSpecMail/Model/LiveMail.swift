import BackgroundTasks
import Foundation
import Observation
import UIKit
import UserNotifications

/// A signed-in mailbox kept in step with the server: the copy on the device first (it opens offline), then new mail
/// and changes from other devices every 15 seconds while Mail is on screen. Changes made here are sealed by the
/// session and saved; ones made offline go first on the next sync. The same as Android's MailViewModel.
@Observable
final class LiveMail {
    enum Status { case syncing, ok, offline }

    @ObservationIgnored let session: MailSession
    let box: Mailbox
    private(set) var status = Status.syncing
    private(set) var refreshing = false
    /// Open messages whose body couldn't be fetched (offline); they open when a sync works again.
    private(set) var notDownloaded: Set<String> = []
    /// Set when a change couldn't be saved or a message couldn't be opened; the screen shows it once.
    var problem: String?
    /// Face ID or Touch ID opens this mailbox.
    private(set) var biometricsOn: Bool
    @ObservationIgnored private var started = false
    @ObservationIgnored private var opening: Set<String> = []
    @ObservationIgnored private var syncing = false

    /// New-mail notifications on this device.
    let notify: NotifySettings

    init(_ session: MailSession) {
        self.session = session
        notify = NotifySettings(accountId: session.account.id)
        biometricsOn = session.device.biometricsEnabled
        box = Mailbox(me: Person(name: session.name, email: session.addresses.first ?? ""))
        box.mine = session.addresses
        if let s = session.cachedSettings() { box.apply(s) }
        box.synced(session.cached(), deletes: [])
        if session.offline { status = .offline }
        box.onState = { [weak self] m in self?.save { try await $0.saveState(m) } }
        box.onSettings = { [weak self] in
            guard let self else { return }
            let settings = box.settings
            save { try await $0.saveSettings(settings) }
            refreshGrant()
        }
        BackgroundCheck.live = session
        refreshGrant()
    }

    // MARK: Notifications

    /// Turning on asks iOS first; the grant (see NotifyGrant) exists only while they're on.
    func setNotifications(_ on: Bool) async {
        guard on else {
            notify.set(on: false)
            NotifyGrant.delete()
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: BackgroundCheck.id)
            return
        }
        let granted = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        notify.deniedBySystem = !granted
        guard granted else {
            problem = "Notifications are off for VaultSpec Mail in iOS Settings."
            return
        }
        notify.set(on: true)
        NotifySettings.setCursor(session.account.id, session.cursor)
        refreshGrant()
        UIApplication.shared.registerForRemoteNotifications()
        BackgroundCheck.schedule()
    }

    func setNotify(_ section: String, alerts: Bool) {
        notify.set(section, alerts: alerts)
        refreshGrant()
    }

    /// What the extension may use, rewritten whenever keys, sections, rules or choices change.
    func refreshGrant() {
        guard notify.on else { return }
        NotifyGrant(accountId: session.account.id, keys: session.notifySeeds, sections: box.sections, rules: box.rules,
                    notify: Array(notify.sections).sorted()).save()
    }

    /// Whether iOS still allows notifications (they can be turned off in iOS Settings at any time).
    func checkSystemPermission() async {
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        notify.deniedBySystem = status == .denied
    }

    private func save(_ block: @escaping (MailSession) async throws -> Void) {
        Task {
            do { try await block(session) } catch is MailOffline { status = .offline } catch {
                problem = "That change couldn't be saved. Try again."
            }
        }
    }

    /// The first time the mailbox is on screen: the account's settings, then new mail.
    func start() async {
        guard !started else { return }
        started = true
        if let s = try? await session.loadSettings() { box.apply(s) }
        await sync()
    }

    /// Pulls new mail and changes made on other devices.
    func sync() async {
        guard !syncing else { return }
        syncing = true
        defer { syncing = false }
        do {
            // Changes made while offline go first, so the pull doesn't put the old state back
            for m in box.messages where m.remote && session.unsaved(m) { try await session.saveState(m) }
            let c = try await session.pull()
            if !c.upserts.isEmpty || !c.deletes.isEmpty { box.synced(c.upserts, deletes: c.deletes) }
            // Seen here, so a background check won't notify it again
            NotifySettings.setCursor(session.account.id, session.cursor)
            status = .ok
            let waiting = notDownloaded
            notDownloaded = []
            for id in waiting { openBody(id) }
        } catch {
            status = .offline
        }
    }

    func refresh() async {
        refreshing = true
        await sync()
        refreshing = false
    }

    /// Fetches (once) and decrypts the whole message while it's open.
    func openBody(_ id: String?) {
        guard let id, let m = box.message(id), m.remote, !m.bodyLoaded, !opening.contains(id) else { return }
        opening.insert(id)
        Task {
            defer { opening.remove(id) }
            do {
                box.loaded(try await session.body(id))
            } catch is MailOffline {
                status = .offline
                notDownloaded.insert(id)
            } catch {
                box.update(id) { $0.body = ["This message couldn't be opened on this device."]; $0.bodyLoaded = true }
            }
        }
    }

    func setBiometrics(_ on: Bool) {
        if on {
            do { try session.device.storeBiometricKey(session.mailKey) } catch { problem = "This \(deviceWord) couldn't set that up. You can keep using your password." }
        } else {
            session.device.disableBiometrics()
            session.device.biometricsDeclined = true
        }
        biometricsOn = session.device.biometricsEnabled
    }

    func file(_ id: String, _ index: Int) -> MimeReader.File? { session.file(id, index) }

    func outFiles(_ id: String) -> [VSM.OutFile] { session.outFiles(id) }

    /// Sends; returns what to say when it worked, or nil after setting `problem` (the composer stays open).
    func send(_ d: Draft) async -> String? {
        do {
            let e2e = try await session.send(d)
            await sync()
            return e2e ? "Sent, end-to-end encrypted" : "Sent"
        } catch is MailOffline {
            status = .offline
            problem = "You're offline. Your message is still here."
        } catch let e as MailSession.SendError {
            problem = e.message
        } catch let e as MailError {
            problem = e.message.isEmpty ? "Couldn't send. Your message is still here." : e.message
        } catch {
            problem = "Couldn't send. Your message is still here."
        }
        return nil
    }

    /// Keeps what was written as a draft, encrypted to your own key. Returns what to say, or nil after setting
    /// `problem` (the draft is opened again so nothing is lost).
    func saveDraft(_ d: Draft) async -> String? {
        do {
            try await session.saveDraft(d)
            await sync()
            return "Draft saved, encrypted"
        } catch is MailOffline {
            status = .offline
            problem = "You're offline, so the draft wasn't saved. It's still open."
        } catch {
            problem = "Couldn't save the draft: \(error.localizedDescription)"
        }
        return nil
    }

    /// Deletes for good on the server, then here. False when it couldn't (offline), so the message stays.
    func remove(_ id: String) async -> Bool {
        do {
            try await session.remove(id)
            box.remove(id)
            return true
        } catch is MailOffline {
            status = .offline
            problem = "You're offline. Delete it again once you're connected."
            return false
        } catch {
            problem = "That message couldn't be deleted. Try again."
            return false
        }
    }
}
