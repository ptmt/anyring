import SwiftUI

struct ContentView: View {
    @ObservedObject var viewModel: AnyRingViewModel
    @State private var path: [RingID] = []
    #if os(iOS)
    @EnvironmentObject private var connectivity: WatchConnectivityCoordinator
    #endif

    #if os(iOS)
    private enum SectionTab { case rings, trends }
    @State private var tab = SectionTab.rings
    @State private var trendRing = RingID.first
    #endif

    var body: some View {
        #if os(iOS)
        TabView(selection: $tab) {
            Tab("Rings", systemImage: "circle.circle", value: SectionTab.rings) {
                dashboard
            }
            Tab("Trends", systemImage: "chart.xyaxis.line", value: SectionTab.trends) {
                NavigationStack {
                    if let rings = viewModel.rings, viewModel.dataSource.isAvailable(), !viewModel.showingAlert {
                        TrendsView(rings: rings, dataSource: viewModel.dataSource, selectedRing: $trendRing)
                    } else {
                        availability
                    }
                }
            }
        }
        .onOpenURL(perform: openWidget)
        #else
        dashboard.onOpenURL(perform: openWidget)
        #endif
    }

    private func openWidget(_ url: URL) {
        guard let destination = WidgetDestination(url: url) else { return }
        #if os(iOS)
        tab = .rings
        #endif
        switch destination {
        case .overview: path = []
        case .ring(let id): path = [id]
        }
    }

    private var dashboard: some View {
        NavigationStack(path: $path) {
            Group {
                if let rings = viewModel.rings, viewModel.dataSource.isAvailable(), !viewModel.showingAlert {
                    MainScreen(rings: rings, showTrends: showTrends)
                        .environmentObject(viewModel)
                        .refreshable {
                            viewModel.refresh()
                            #if os(iOS)
                            connectivity.refresh()
                            #endif
                        }
                } else {
                    availability
                }
            }
            .navigationDestination(for: RingID.self) { id in
                if let ring = viewModel.rings?.list.first(where: { $0.configuration.ring == id }) {
                    Form { RingConfigurationView(ring: ring).environmentObject(viewModel) }
                        .navigationTitle("Ring \(id.rawValue + 1)")
                }
            }
            #if os(iOS)
            .toolbar(path.isEmpty ? .hidden : .visible, for: .navigationBar)
            #else
            .navigationTitle("AnyProgress")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Refresh", systemImage: "arrow.clockwise") {
                        viewModel.refresh()
                    }
                    .accessibilityIdentifier("refresh")
                }
            }
            #endif
        }
    }

    private func showTrends(_ id: RingID) {
        #if os(iOS)
        trendRing = id
        tab = .trends
        #endif
    }

    @ViewBuilder private var availability: some View {
        if !viewModel.dataSource.isAvailable() {
            ContentUnavailableView("Health Data Unavailable", systemImage: "heart.slash",
                                   description: Text("Apple Health is required to track your progress."))
        } else if viewModel.showingAlert {
            ContentUnavailableView {
                Label("Health Access Needed", systemImage: "heart")
            } description: {
                Text(viewModel.authorizationError ?? "Allow AnyProgress to read your selected metrics in Apple Health.")
            } actions: {
                Button("Try Again") { viewModel.updateProviders() }
                #if os(iOS)
                Link("Open Apple Health", destination: URL(string: "x-apple-health://")!)
                #endif
            }
        } else {
            ProgressView("Loading your rings")
        }
    }
}
