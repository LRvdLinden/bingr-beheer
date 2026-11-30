import SwiftUI

/// Inloggen, of het beheer (tabbalk op iPhone, zijbalk op iPad en Mac); met vergrendelscherm en meldingen eroverheen.
struct RootView: View {
    @Environment(Session.self) private var session
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if session.isSignedIn {
                if sizeClass == .regular {
                    SplitLayout()
                } else {
                    TabLayout()
                }
            } else {
                LoginView()
            }
            // vergrendeld, of afgeschermd in de app-wisselaar (iOS)
            if shielded {
                LockView(showButton: showUnlockButton)
                    .transition(.opacity)
            }
        }
        .overlay(alignment: .bottom) {
            if let t = session.toast {
                ToastView(toast: t)
                    .padding(.bottom, 70)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .onTapGesture { session.toast = nil }
                    .task(id: t.id) {
                        try? await Task.sleep(for: .seconds(3.5))
                        if session.toast?.id == t.id { withAnimation { session.toast = nil } }
                    }
            }
        }
        .animation(.easeOut(duration: 0.2), value: session.toast)
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { session.didEnterBackground() }
            #if targetEnvironment(macCatalyst)
            if phase == .inactive { session.didResignActive() }
            if phase == .active { session.didBecomeActive() }
            #endif
            if phase == .active {
                Task { await session.refreshSupportCounts() }
                // pushmeldingen: toestemming kan in de systeeminstellingen veranderd zijn; token opnieuw ophalen
                Task { await PushService.shared.refresh() }
            }
        }
        // pushmeldingen: eenmalig na het inloggen, op een rustig moment (PushService.didSignIn)
        .alert("Pushmeldingen aanzetten?", isPresented: Binding(
            get: { PushService.shared.showPrompt && session.isSignedIn && !shielded },
            set: { if !$0 && PushService.shared.showPrompt { PushService.shared.answerPrompt(false) } }
        )) {
            Button("Niet nu", role: .cancel) { PushService.shared.answerPrompt(false) }
            Button("Aanzetten") { PushService.shared.answerPrompt(true) }
        } message: {
            Text("BingrBeheer kan een melding sturen bij nieuwe supporttickets, antwoorden van klanten, nieuwe builds en statuswijzigingen. Per soort aan of uit te zetten in Instellingen.")
        }
    }

    /// iOS: ook afschermen zolang de app niet actief is (app-wisselaar). Mac: alleen als hij echt vergrendeld is; een
    /// venster dat niet voorop staat blijft gewoon zichtbaar.
    private var shielded: Bool {
        guard session.isSignedIn && session.lockEnabled else { return false }
        #if targetEnvironment(macCatalyst)
        return session.isLocked
        #else
        return session.isLocked || scenePhase != .active
        #endif
    }

    private var showUnlockButton: Bool {
        #if targetEnvironment(macCatalyst)
        return session.isLocked
        #else
        return session.isLocked && scenePhase == .active
        #endif
    }
}

/// iPhone: tabbalk met Overzicht, Gebruikers, Support, Status en Meer. Meer is de gegroepeerde lijst van indeling A
/// (Klanten, Abonnementen en geld, Berichten, Apps en server, Instellingen, Uitloggen); een onderdeel dat niet in de
/// tabbalk staat (ook via een deeplink of pushmelding) opent daar als pagina.
struct TabLayout: View {
    @Environment(Session.self) private var session
    @State private var tab: TabChoice = .section(.overview)
    /// laatst gekozen tab van de tabbalk: waar de app naartoe gaat als je in Meer terug naar de lijst gaat
    @State private var lastTab: AppSection = .overview
    @State private var popping = false

    enum TabChoice: Hashable {
        case section(AppSection)
        case more
    }

    static let tabs: [AppSection] = [.overview, .users, .support, .status]

    var body: some View {
        TabView(selection: $tab) {
            ForEach(Self.tabs) { s in
                SectionScreen(section: s)
                    .tabItem { Label(s.title, systemImage: s.icon) }
                    .tag(TabChoice.section(s))
                    .badge(s == .support ? (session.supportCounts?.unread ?? 0) : 0)
            }
            MoreTab(path: pathBinding)
                .tabItem { Label("Meer", systemImage: "ellipsis.circle") }
                .tag(TabChoice.more)
        }
        .onChange(of: session.section, initial: true) { _, new in
            if popping { popping = false; return }
            if Self.tabs.contains(new) {
                lastTab = new
                tab = .section(new)
            } else {
                tab = .more
            }
        }
        .onChange(of: tab) { _, new in
            if case .section(let s) = new, session.section != s {
                lastTab = s
                session.section = s
            }
        }
    }

    /// De pagina's in Meer: het gekozen onderdeel dat niet in de tabbalk staat.
    private var pathBinding: Binding<[AppSection]> {
        Binding(
            get: { Self.tabs.contains(session.section) ? [] : [session.section] },
            set: { path in
                if let last = path.last {
                    session.section = last
                } else if !Self.tabs.contains(session.section) {
                    // terug naar de lijst: de sectie wordt weer die van de laatste tab, zonder de tab te wisselen
                    popping = true
                    session.section = lastTab
                }
            }
        )
    }
}

/// TabChoice Meer (iPhone): de groepen van indeling A als lijst; Instellingen en Uitloggen onderaan.
struct MoreTab: View {
    @Binding var path: [AppSection]
    @Environment(Session.self) private var session
    @State private var confirmLogout = false
    @State private var confirmLogoutAll = false

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    row(.overview)
                }
                ForEach(AppGroup.allCases) { g in
                    Section(g.title) {
                        ForEach(g.sections) { s in row(s) }
                    }
                }
                Section {
                    row(.settings)
                    Button(role: .destructive) { confirmLogoutAll = true } label: {
                        Label("Overal uitloggen", systemImage: "rectangle.portrait.and.arrow.right.fill")
                    }
                    Button(role: .destructive) { confirmLogout = true } label: {
                        Label("Uitloggen", systemImage: "rectangle.portrait.and.arrow.right")
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .screenBackground()
            .navigationTitle("Meer")
            .toolbarBackground(Color.black, for: .navigationBar)
            .navigationDestination(for: AppSection.self) { s in
                SectionContent(section: s)
                    .toolbarBackground(Color.black, for: .navigationBar)
            }
        }
        .confirmationDialog("Uitloggen?", isPresented: $confirmLogout, titleVisibility: .visible) {
            Button("Uitloggen", role: .destructive) { session.logout() }
        }
        .confirmationDialog("Overal uitloggen?", isPresented: $confirmLogoutAll, titleVisibility: .visible) {
            Button("Overal uitloggen", role: .destructive) {
                Task {
                    do { try await session.logoutAll() } catch { session.report(error) }
                }
            }
        } message: {
            Text("Alle sessies van het beheer (deze app, andere apparaten en het web-dashboard) vervallen meteen.")
        }
    }

    private func row(_ s: AppSection) -> some View {
        NavigationLink(value: s) {
            HStack {
                Label(s.title, systemImage: s.icon)
                Spacer()
                if s == .noPlan, let n = session.noPlanCount, n > 0 {
                    Text(Fmt.num(n)).font(.subheadline.monospacedDigit()).foregroundStyle(Color.textSecondary)
                }
            }
        }
    }
}

/// iPad en Mac: zijbalk met Overzicht bovenaan, de vier groepen met kopje, en Instellingen en Uitloggen onderaan.
struct SplitLayout: View {
    @Environment(Session.self) private var session
    @State private var visibility: NavigationSplitViewVisibility = .all
    @State private var confirmLogout = false

    private func row(_ s: AppSection) -> some View {
        Label(s.title, systemImage: s.icon)
            .badge(s == .support ? (session.supportCounts?.unread ?? 0) : (s == .noPlan ? (session.noPlanCount ?? 0) : 0))
            .tag(s)
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $visibility) {
            List(selection: Binding<AppSection?>(get: { session.section }, set: { if let s = $0 { session.section = s } })) {
                Section {
                    row(.overview)
                }
                ForEach(AppGroup.allCases) { g in
                    Section(g.title) {
                        ForEach(g.sections) { s in row(s) }
                    }
                }
                Section {
                    row(.settings)
                    Button(role: .destructive) { confirmLogout = true } label: {
                        Label("Uitloggen", systemImage: "rectangle.portrait.and.arrow.right")
                    }
                }
            }
            .navigationTitle("")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { BingrLogo(size: 20) }
            }
            .navigationSplitViewColumnWidth(min: 220, ideal: 250)
            .confirmationDialog("Uitloggen?", isPresented: $confirmLogout, titleVisibility: .visible) {
                Button("Uitloggen", role: .destructive) { session.logout() }
            }
        } detail: {
            SectionScreen(section: session.section, compact: false)
                .id(session.section)
        }
        .navigationSplitViewStyle(.balanced)
    }
}

/// Eén onderdeel met een eigen navigatiestapel, met rechtsboven het menu (app-icoon met pijltje, zoals het profielmenu van
/// de webspeler en het menu van het web-dashboard).
struct SectionScreen: View {
    let section: AppSection
    var compact = true
    @Environment(Session.self) private var session
    @State private var confirmLogout = false
    @State private var confirmLogoutAll = false

    var body: some View {
        @Bindable var session = session
        Group {
            if section == .support {
                NavigationStack(path: $session.supportPath) {
                    content
                }
            } else {
                NavigationStack { content }
            }
        }
        .confirmationDialog("Uitloggen?", isPresented: $confirmLogout, titleVisibility: .visible) {
            Button("Uitloggen", role: .destructive) { session.logout() }
        }
        .confirmationDialog("Overal uitloggen?", isPresented: $confirmLogoutAll, titleVisibility: .visible) {
            Button("Overal uitloggen", role: .destructive) {
                Task {
                    do { try await session.logoutAll() } catch { session.report(error) }
                }
            }
        } message: {
            Text("Alle sessies van het beheer (deze app, andere apparaten en het web-dashboard) vervallen meteen.")
        }
    }

    @ViewBuilder private var content: some View {
        SectionContent(section: section)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    AppMenuButton(
                        compact: compact,
                        select: { s in session.section = s },
                        logout: { confirmLogout = true },
                        logoutAll: { confirmLogoutAll = true }
                    )
                }
            }
            .toolbarBackground(Color.black, for: .navigationBar)
    }
}

/// Menu rechtsboven: het app-icoon van BingrBeheer met een pijltje; items: de onderdelen, Overal uitloggen en Uitloggen
/// (zoals het menu van het web-dashboard). Een rode stip op het icoon bij ongelezen supporttickets.
struct AppMenuButton: View {
    var compact: Bool
    var select: (AppSection) -> Void
    var logout: () -> Void
    var logoutAll: () -> Void
    @Environment(Session.self) private var session

    private var unread: Int { session.supportCounts?.unread ?? 0 }

    private func title(_ s: AppSection) -> String {
        if s == .support && unread > 0 { return "\(s.title) (\(unread))" }
        if s == .noPlan, let n = session.noPlanCount, n > 0 { return "\(s.title) (\(n))" }
        return s.title
    }

    private func item(_ s: AppSection) -> some View {
        Button { select(s) } label: {
            Label(title(s), systemImage: !compact && s == session.section ? "checkmark" : s.icon)
        }
    }

    var body: some View {
        Menu {
            Section {
                item(.overview)
            }
            ForEach(AppGroup.allCases) { g in
                Section(g.title) {
                    ForEach(g.sections) { s in item(s) }
                }
            }
            Section {
                item(.settings)
            }
            Section {
                Button(role: .destructive, action: logoutAll) {
                    Label("Overal uitloggen", systemImage: "rectangle.portrait.and.arrow.right.fill")
                }
                Button(action: logout) {
                    Label("Uitloggen", systemImage: "rectangle.portrait.and.arrow.right")
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image("MenuIcon")
                    .renderingMode(.original)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 30, height: 30)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.white.opacity(0.25), lineWidth: 1))
                    .overlay(alignment: .topTrailing) {
                        if unread > 0 {
                            Circle().fill(Color.bingrRed)
                                .frame(width: 10, height: 10)
                                .overlay(Circle().stroke(Color.black, lineWidth: 2))
                                .offset(x: 3, y: -3)
                        }
                    }
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Color.textSecondary)
            }
            .contentShape(Rectangle())
        }
        .accessibilityLabel(unread > 0 ? "Menu, \(unread) ongelezen in Support" : "Menu")
    }
}
