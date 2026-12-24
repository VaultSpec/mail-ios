import SwiftUI

@main
struct VaultSpecMailApp: App {
    @State private var model: AccountModel
    @AppStorage(Appearance.key) private var appearance = Appearance.system.rawValue

    init() {
        MailFont.register()
        let args = ProcessInfo.processInfo.arguments
        // -demo opens the sample mailbox straight away (screenshots, the simulator); -resetTour shows the tour again
        if args.contains("-resetTour") { TourSeen.reset() }
        _model = State(initialValue: AccountModel(start: args.contains("-demo") ? .sample : .welcome))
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
            case .signedIn(let signedIn): SignedInView(model: model, signedIn: signedIn)
            case .sample: MailApp(onLeave: { model.go(.welcome) })
            }
        }
        .animation(.easeInOut(duration: 0.2), value: model.screen.key)
    }
}
