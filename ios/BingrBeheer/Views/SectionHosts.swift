import SwiftUI

/// Indeling A: de onderdelen die twee pagina's hebben krijgen een segmentkeuze bovenaan, en één plek die elk onderdeel
/// kent (`SectionContent`), gebruikt door de tabbalk, de zijbalk en de lijst Meer.

/// Segmentkeuze boven een pagina (past onder de navigatiebalk, zwarte achtergrond zoals de rest van de app).
private struct PageSwitch<Page: Hashable & Identifiable>: View {
    let pages: [Page]
    let title: (Page) -> String
    @Binding var selection: Page

    var body: some View {
        Picker("Pagina", selection: $selection) {
            ForEach(pages) { p in Text(title(p)).tag(p) }
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color.black)
    }
}

/// Overzicht: het dashboard, of Insights (was een eigen onderdeel).
struct OverviewHost: View {
    @Environment(Session.self) private var session

    var body: some View {
        @Bindable var session = session
        Group {
            switch session.overviewPage {
            case .dashboard: OverviewView()
            case .insights: InsightsView()
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            PageSwitch(pages: OverviewPage.allCases, title: { $0.title }, selection: $session.overviewPage)
        }
    }
}

/// Abonnementen: Premium, of Lifetime-only als segment (was een onderdeel van Instellingen).
struct SubscriptionsView: View {
    @Environment(Session.self) private var session

    var body: some View {
        @Bindable var session = session
        Group {
            switch session.subscriptionsPage {
            case .premium: PremiumView()
            case .lifetime: LifetimeView()
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            PageSwitch(pages: SubscriptionsPage.allCases, title: { $0.title }, selection: $session.subscriptionsPage)
        }
    }
}

/// De inhoud van één onderdeel (zonder eigen navigatiestapel).
struct SectionContent: View {
    let section: AppSection

    var body: some View {
        switch section {
        case .overview: OverviewHost()
        case .users: UsersView()
        case .noPlan: NoPlanView()
        case .support: SupportView()
        case .subscriptions: SubscriptionsView()
        case .revenue: RevenueView()
        case .payments: PaymentsView()
        case .messages: MessagesView()
        case .newsletter: NewsletterView()
        case .mail: MailLogView()
        case .status: StatusView()
        case .crashes: CrashesView()
        case .server: ServerView()
        case .appUpdate: AppUpdateView()
        case .appStore: AppStoreView()
        case .downloads: DownloadsView()
        case .bingrtv: BingrTVView()
        case .settings: SettingsView()
        }
    }
}
