import Charts
import SwiftUI

struct TrendsView: View {
    let rings: RingWrapper<RingViewModel>
    let dataSource: any HealthKitDataSource
    #if os(iOS)
    @Binding var selectedRing: RingID?
    #else
    @State var selectedRing: RingID
    #endif
    @State private var period = TrendPeriod.days
    @State private var page = 0
    @State private var now = Date.now
    @Environment(\.scenePhase) private var scenePhase

    // Refreshing updates the query end time, but the same calendar buckets
    // should keep their chart and selection.
    struct PageID: Hashable {
        let ring: RingID
        let sample: HKObjectTypeCodable
        let units: HKUnitCodable
        let aggregation: Aggregation
        let workout: WorkoutZoneMetric?
        let period: TrendPeriod
        let start: Date

        init(config: HealthKitProvider.Configuration, window: TrendWindow) {
            ring = config.ring
            sample = config.healthKitParams.sampleType
            units = config.healthKitParams.units
            aggregation = config.healthKitParams.aggregation
            workout = config.workoutMetric
            period = window.period
            start = window.start
        }
    }

    var body: some View {
        let window = TrendWindow(period: period, page: page, now: now)
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 16) {
                    VStack(spacing: 12) {
                        Picker("Group by", selection: Binding(get: { period }, set: {
                            period = $0
                            page = 0
                        })) {
                            ForEach(TrendPeriod.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .accessibilityIdentifier("trendPeriod")
                        dateNavigation(window)
                    }
                    .id("controls")
                    ForEach(rings.list, id: \.configuration.ring) { model in
                        RingTrend(model: model, dataSource: dataSource, window: window, page: page)
                            .id(model.configuration.ring)
                    }
                }
                .padding()
            }
            #if os(iOS)
            .background(Color(uiColor: .systemGroupedBackground))
            .onChange(of: selectedRing, initial: true) {
                guard let target = selectedRing else { return }
                if target == .first { proxy.scrollTo("controls", anchor: .top) }
                else { proxy.scrollTo(target, anchor: .top) }
                selectedRing = nil
            }
            #else
            .onAppear { proxy.scrollTo(selectedRing, anchor: .top) }
            #endif
        }
        .navigationTitle("Trends")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        #endif
        .toolbar {
            if page > 0 {
                Button("Latest") { page = 0 }
            }
        }
        .onChange(of: scenePhase) { if scenePhase == .active { now = .now } }
    }

    private func dateNavigation(_ window: TrendWindow) -> some View {
        HStack {
            Button("Earlier", systemImage: "chevron.left") { page += 1 }
                .accessibilityIdentifier("earlierTrends")
            Spacer()
            Text(rangeLabel(window)).font(.subheadline.weight(.medium)).multilineTextAlignment(.center)
            Spacer()
            Button("Later", systemImage: "chevron.right") { page -= 1 }
                .disabled(page == 0)
                .accessibilityIdentifier("laterTrends")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
    }

    private func rangeLabel(_ window: TrendWindow) -> String {
        let last = page == 0 ? window.end : window.end.addingTimeInterval(-1)
        if window.period == .months {
            return (window.start..<last).formatted(.interval.month(.abbreviated).year())
        }
        return (window.start..<last).formatted(.interval.day().month(.abbreviated).year())
    }
}

private struct RingTrend: View {
    @ObservedObject var model: RingViewModel
    let dataSource: any HealthKitDataSource
    let window: TrendWindow
    let page: Int
    @State private var retry = 0
    @State private var response: (page: TrendsView.PageID, result: Result<[TrendReading], Error>)?

    private struct Request: Equatable {
        let page: TrendsView.PageID
        let end: Date
        let retry: Int
    }

    var body: some View {
        if let config = model.configuration as? HealthKitProvider.Configuration {
            let pageID = TrendsView.PageID(config: config, window: window)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Circle().fill(config.appearance.mainColor.color).frame(width: 10, height: 10)
                    Text(model.name).font(.headline)
                }
                results(for: config, pageID: pageID)
            }
            .frame(maxWidth: .infinity, minHeight: 260, alignment: .topLeading)
            .padding()
            .background(.background, in: RoundedRectangle(cornerRadius: 20))
            .task(id: Request(page: pageID, end: window.end, retry: retry)) {
                do {
                    let readings = try await dataSource.history(for: config, in: window)
                    try Task.checkCancellation()
                    if response?.page == pageID, case .success(let previous) = response?.result,
                       previous == readings { return }
                    response = (pageID, .success(readings))
                } catch {
                    if !Task.isCancelled { response = (pageID, .failure(error)) }
                }
            }
        }
    }

    @ViewBuilder
    private func results(for config: HealthKitProvider.Configuration, pageID: TrendsView.PageID) -> some View {
        switch response?.page == pageID ? response?.result : nil {
        case nil:
            TrendLoadingView().id(pageID)
        case .failure(let error):
            ContentUnavailableView {
                Label("Couldn’t Load Trend", systemImage: "exclamationmark.triangle")
            } description: {
                Text(error.localizedDescription)
            } actions: {
                Button("Try Again") {
                    response = nil
                    retry += 1
                }
            }
        case .success(let readings):
            if let latest = readings.lastIndex(where: { $0.value != nil }) {
                TrendChart(config: config, period: window.period, readings: readings,
                           isLatestPage: page == 0, latest: latest)
                    .id(pageID)
            } else {
                ContentUnavailableView("No Readings", systemImage: "chart.xyaxis.line",
                    description: Text("Try a different date range or check access to \(config.name) in Apple Health."))
                    .accessibilityIdentifier("emptyTrend.\(config.ring.rawValue)")
            }
        }
    }

}

private struct TrendLoadingView: View {
    @State private var visible = false

    var body: some View {
        ProgressView("Loading trend")
            .frame(maxWidth: .infinity, minHeight: 200)
            .opacity(visible ? 1 : 0)
            .task {
                // Fast reads should finish without flashing a spinner when switching tabs.
                do { try await Task.sleep(for: .milliseconds(200)) }
                catch { return }
                visible = true
            }
    }
}

private struct TrendChart: View {
    let config: HealthKitProvider.Configuration
    let period: TrendPeriod
    let readings: [TrendReading]
    let isLatestPage: Bool
    let latest: Int
    @State private var selectedDate: Date?

    private var selected: Int {
        readings.firstIndex { $0.start == selectedDate } ?? latest
    }

    private var color: Color { config.appearance.mainColor.color }
    private var aggregation: String {
        switch config.healthKitParams.aggregation {
        case .sum: "Total"
        case .avg: "Average"
        case .min: "Minimum"
        case .max: "Maximum"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("\(aggregation) · \(label(selected))")
                .font(.subheadline).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline) {
                Text(value(selected)).font(.title.bold()).monospacedDigit()
                    .accessibilityIdentifier("trendValue.\(config.ring.rawValue)")
                if let change {
                    Spacer()
                    Text(change).font(.caption).foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                        .accessibilityIdentifier("trendChange.\(config.ring.rawValue)")
                }
            }
            chart.frame(height: 164).accessibilityIdentifier("trendChart.\(config.ring.rawValue)")
        }
    }

    @ChartContentBuilder
    private func mark(at index: Double, value: Double) -> some ChartContent {
        if value == 0 {
            PointMark(x: .value("Period", index), y: .value(config.units, value))
        } else {
            RectangleMark(
                xStart: .value("Start", index - 0.35),
                xEnd: .value("End", index + 0.35),
                yStart: .value("Baseline", 0.0),
                yEnd: .value(config.units, value)
            )
            .cornerRadius(4)
        }
    }

    private var chart: some View {
        Chart {
            ForEach(readings.indices, id: \.self) { index in
                if let value = readings[index].value {
                    mark(at: Double(index), value: value)
                        .foregroundStyle(color.opacity(index == selected ? 1 : 0.55))
                        .accessibilityLabel(label(index))
                        .accessibilityValue(self.value(index))
                }
            }
            if readings[selected].value == nil {
                RuleMark(x: .value("Selected", Double(selected)))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
        }
        .chartXScale(domain: -0.5...(Double(readings.count) - 0.5))
        .chartXAxis {
            AxisMarks(values: Array(stride(from: 0, to: readings.count, by: 3)).map(Double.init)) { axis in
                if let x = axis.as(Double.self), readings.indices.contains(Int(x)) {
                    AxisValueLabel {
                        Text(readings[Int(x)].start, format: period == .months ? .dateTime.month(.abbreviated) : .dateTime.month().day())
                    }
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                Color.clear.contentShape(Rectangle()).onTapGesture { location in
                    guard let frame = proxy.plotFrame, geometry[frame].contains(location),
                          let x: Double = proxy.value(atX: location.x - geometry[frame].minX),
                          readings.indices.contains(Int(x.rounded())) else { return }
                    selectedDate = readings[Int(x.rounded())].start
                }
            }
        }
    }

    private var change: String? {
        guard selected > 0, !(isLatestPage && selected == readings.count - 1),
              let current = readings[selected].value, let previous = readings[selected - 1].value else { return nil }
        let delta = (current - previous).formatted(.number.sign(strategy: .always(includingZero: false)).precision(.fractionLength(0...2)))
        let unit = switch period {
        case .days: "day"
        case .weeks: "week"
        case .months: "month"
        }
        return "\(delta) \(config.units) vs previous \(unit)"
    }

    private func value(_ index: Int) -> String {
        guard let value = readings[index].value else { return "No data" }
        return "\(value.formatted(.number.precision(.fractionLength(0...2)))) \(config.units)"
    }

    private func label(_ index: Int) -> String {
        let date = readings[index].start
        let dateLabel: String
        switch period {
        case .days: dateLabel = date.formatted(.dateTime.weekday().month().day())
        case .weeks: dateLabel = "Week of \(date.formatted(.dateTime.month().day()))"
        case .months: dateLabel = date.formatted(.dateTime.month(.wide).year())
        }
        return isLatestPage && index == readings.count - 1 ? "\(dateLabel) so far" : dateLabel
    }
}
