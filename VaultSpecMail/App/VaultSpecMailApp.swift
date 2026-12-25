import SwiftUI

@main
struct VaultSpecMailApp: App {
    @UIApplicationDelegateAdaptor(MailAppDelegate.self) private var delegate
    @State private var model: AccountModel
    @AppStorage(Appearance.key) private var appearance = Appearance.system.rawValue

    init() {
        MailFont.register()
        let args = ProcessInfo.processInfo.arguments
        // -demo opens the sample mailbox straight away (screenshots, the simulator); -resetTour shows the tour again
        if args.contains("-resetTour") { TourSeen.reset() }
        _model = State(initialValue: AccountModel(start: args.contains("-demo") ? .sample : nil))
    }

    var body: some Scene {
        WindowGroup {
            MailRoot(model: model)
                .themed()
                .preferredColorScheme((Appearance(rawValue: appearance) ?? .system).scheme)
        }
    }
}

/// Everything before the mailbox, then the mailbox itself.
struct MailRoot: View {
    let model: AccountModel
    @Environment(\.palette) private var p

    var body: some View {
        ZStack {
            p.background.ignoresSafeArea()
            switch model.screen {
            case .welcome: WelcomeView(model: model)
            case .signIn: SignInView(model: model)
            case .twoFactor(let pending): TwoFactorView(model: model, pending: pending)
            case .signUp: SignUpView(model: model)
            case .recoveryKey(let signedIn, let key): RecoveryKeyView(model: model, signedIn: signedIn, recoveryKey: key)
            case .offerBiometrics(let live): OfferBiometricsView(model: model, live: live)
            case .locked(let name, let biometrics, let note): LockedView(model: model, name: name, biometrics: biometrics, note: note)
            case .sample: MailApp(live: nil, onLeave: { model.go(.welcome) }, onSignOut: {})
            case .open(let live):
                MailApp(live: live, onLeave: { model.lock() }, onSignOut: { await model.signOut() })
                    .id(live.account.id)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: model.screen.key)
        // Mail locks itself after ten minutes out of sight; the keys leave memory until Face ID or the password
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background: leftAt = .now
            case .active:
                if let left = leftAt, Date.now.timeIntervalSince(left) >= 600 { model.lock() }
                leftAt = nil
            default: break
            }
        }
    }

    @Environment(\.scenePhase) private var scenePhase
    @State private var leftAt: Date?
}
