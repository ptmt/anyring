import Testing
import SwiftUI
import WidgetKit
import XCTest
import Foundation
import HealthKit
import UIKit
import SwiftUI
@testable import AnyProgress

@Suite struct RollingWeekTests {
    @Test func midnightAndTimeZoneChangesKeepIncludedRangeAligned() throws {
        for zone in ["UTC", "America/Los_Angeles", "Europe/Berlin", "Asia/Kathmandu", "Pacific/Kiritimati"] {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = try #require(TimeZone(identifier: zone))
            let midnight = try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: 16)))
            for now in [midnight.addingTimeInterval(-1), midnight, midnight.addingTimeInterval(1)] {
                for count in [1, 2, 3, 5, 7] {
                    let week = RollingWeek.days(count: count, now: now, calendar: calendar)
                    #expect(week.filter(\.included).count == count)
                    #expect(week.filter(\.isToday).count == 1)
                    #expect(week.last?.date == calendar.startOfDay(for: now))
                    #expect(week.first(where: \.included)?.date == WorkoutZoneTotals.period(days: count, now: now, calendar: calendar).start)
                    #expect(week.filter { !$0.included }.allSatisfy { $0.date < week.first(where: \.included)!.date })
                }
            }
        }
    }

    @Test func lastSevenCalendarDaysIncludeOnlyContiguousCountedDays() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        calendar.locale = Locale(identifier: "fr_FR")
        calendar.firstWeekday = 2
        for (month, day) in [(3, 30), (10, 26), (11, 16)] {
            let now = calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: 12))!
            for count in [1, 2, 3, 5, 7] {
                let week = RollingWeek.days(count: count, now: now, calendar: calendar)
                #expect(week.count == 7)
                #expect(Set(week.map(\.date)).count == 7)
                #expect(week.map(\.included) == (0..<7).map { $0 >= 7 - count })
                #expect(week.last?.isToday == true)
                for (index, item) in week.enumerated() {
                    #expect(item.date == calendar.date(byAdding: .day, value: index - 6, to: calendar.startOfDay(for: now)))
                    #expect(item.date <= now)
                }
                let tomorrow = calendar.date(byAdding: .day, value: 1, to: now)!
                #expect(RollingWeek.days(count: count, now: tomorrow, calendar: calendar).last?.date == calendar.startOfDay(for: tomorrow))
                #expect(week.first(where: \.included)?.date == WorkoutZoneTotals.period(days: count, now: now, calendar: calendar).start)
            }
        }
    }
}

/// Render the production widget view, not a reimplementation, at accessory sizes.
final class WidgetRenderingTests: XCTestCase {
    @MainActor
    func testGlowVariantsRenderWithinWidgetPrivacyBoundary() throws {
        for style in [RingGlowStyle.softBloom, .focusedRim, .ambient] {
            for family in [WidgetFamily.accessoryCircular, .accessoryRectangular, .systemSmall] {
                func render(_ progress: Double, privateMode: Bool) throws -> UIImage {
                    let rings = RingWrapper([0.8, 0.6, progress].map {
                        RingSnapshot(progress: $0, mainColor: CodableColor(.purple), gradient: true,
                            secondaryColor: CodableColor(Color(hex: 0x834395)), glowStyle: style)
                    })
                    let entry = SimpleEntry(date: Date(timeIntervalSince1970: 0), rings: rings,
                        names: ["Synthetic A", "Synthetic B", "Synthetic C"], readingDate: nil)
                    let renderer = ImageRenderer(content: RingWidgetEntryView(entry: entry, familyOverride: family)
                        .redacted(reason: privateMode ? .privacy : []).environment(\.colorScheme, .dark)
                        .frame(width: family == .accessoryCircular ? 76 : 170, height: family == .systemSmall ? 170 : 76).background(.black))
                    renderer.scale = 3
                    return try XCTUnwrap(renderer.uiImage)
                }
                XCTAssertEqual(try render(0.1, privateMode: true).pngData(), try render(1.5, privateMode: true).pngData())
                let attachment = XCTAttachment(image: try render(0.4, privateMode: false))
                attachment.name = "Glow \(style.rawValue) \(family) synthetic widget"
                attachment.lifetime = .keepAlways; add(attachment)
            }
        }
    }

    @MainActor
    func testTrackingWeekRolloverRefreshesReadingsAndTimeZoneChanges() async throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        let midnight = calendar.date(from: DateComponents(year: 2026, month: 11, day: 16))!
        var refreshes = 0
        let appeared = expectation(description: "Calendar strip mounted")
        @MainActor
        func waitForRefreshes(_ count: Int) async throws {
            let deadline = Date().addingTimeInterval(30)
            while refreshes < count && Date() < deadline { try await Task.sleep(for: .milliseconds(20)) }
            XCTAssertEqual(refreshes, count)
        }
        func content(_ date: Date, _ zone: Calendar) -> some View {
            TrackingWeekView(days: 1, updatePeriod: { _ in }, referenceDate: date, refresh: { refreshes += 1 })
                .environment(\.calendar, zone)
                .onAppear { appeared.fulfill() }
        }
        let host = UIHostingController(rootView: content(midnight.addingTimeInterval(-1), calendar))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 375, height: 812)
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true; window.rootViewController = nil }
        host.view.layoutIfNeeded()
        await fulfillment(of: [appeared], timeout: 30)
        XCTAssertEqual(refreshes, 0, "Initial rendering must not duplicate startup queries")
        host.rootView = content(midnight, calendar)
        try await waitForRefreshes(1)
        XCTAssertEqual(refreshes, 1, "Midnight must refresh readings with the included-day strip")
        host.rootView = content(midnight.addingTimeInterval(60), calendar)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(refreshes, 1, "Ordinary minute ticks must not query HealthKit")
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        host.rootView = content(midnight.addingTimeInterval(60), calendar)
        try await waitForRefreshes(2)
        XCTAssertEqual(refreshes, 2, "Changed calendar timezone must refresh the period")
    }

    @MainActor
    func testWorkoutZoneNamesMinutesInCompactWatchAndWidgets() throws {
        var config = UserDefaultsConfigurationPersistence.defaultConfig
        for (index, metric) in WorkoutZoneMetric.allCases.enumerated() {
            var ring = config.configs[index] as! HealthKitProvider.Configuration
            ring.selectWorkoutMetric(metric)
            config.configs[index] = ring
            let provider = ring.provider.init(dataSource: MockHealthKitDataSource(), config: ring,
                configPersistence: MockConfigurationPersistence())
            let model = provider.viewModel(globalConfig: GlobalConfiguration(days: 5))
            XCTAssertEqual(model.units, "min")
            let renderer = ImageRenderer(content: RingMetricView(ring: model, compact: true)
                .frame(width: 184).padding().background(.black).environment(\.colorScheme, .dark))
            let attachment = XCTAttachment(image: try XCTUnwrap(renderer.uiImage))
            attachment.name = metric.name + " compact Watch"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        let rings = RingWrapper([0.2, 0.4, 0.6].map { RingSnapshot(progress: $0, mainColor: CodableColor(.green)) })
        for family in [WidgetFamily.accessoryInline, .accessoryRectangular] {
            let entry = SimpleEntry(date: Date(), rings: rings, names: config.configs.map(\.displayName), readingDate: nil)
            let renderer = ImageRenderer(content: RingWidgetEntryView(entry: entry, familyOverride: family)
                .environment(\.colorScheme, .dark).foregroundStyle(.white)
                .frame(width: family == .accessoryInline ? 250 : 170, height: family == .accessoryInline ? 26 : 76)
                .background(.black))
            let attachment = XCTAttachment(image: try XCTUnwrap(renderer.uiImage))
            attachment.name = "Workout zones \(family)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    @MainActor
    func testPrivacyDoesNotRevealRingShapesOrProgress() throws {
        func render(_ values: [Double]) throws -> Data {
            let entry = SimpleEntry(date: Date(), rings: RingWrapper(values.map {
                RingSnapshot(progress: $0, mainColor: CodableColor(.green))
            }), names: ["Private", "Steps", "Energy"], readingDate: nil)
            let renderer = ImageRenderer(content: RingWidgetEntryView(entry: entry, familyOverride: .accessoryCircular)
                .redacted(reason: .privacy).frame(width: 76, height: 76))
            return try XCTUnwrap(renderer.uiImage?.pngData())
        }
        XCTAssertEqual(try render([0, 0, 0]), try render([0.25, 0.5, 1.5]))
    }

    @MainActor
    func testPrivateWidgetNamesDoNotChangeRedactedPixels() throws {
        let rings = RingWrapper([0.25, 0.5, 1].map { RingSnapshot(progress: $0, mainColor: CodableColor(.green)) })
        for family in [WidgetFamily.accessoryInline, .accessoryRectangular, .accessoryCircular] {
            func render(_ names: [String]) throws -> Data {
                let entry = SimpleEntry(date: Date(), rings: rings, names: names, readingDate: nil)
                let renderer = ImageRenderer(content: RingWidgetEntryView(entry: entry, familyOverride: family)
                    .redacted(reason: .privacy).frame(width: 170, height: 76))
                return try XCTUnwrap(renderer.uiImage?.pngData())
            }
            XCTAssertEqual(try render(["Private recovery goal", "Private steps", "Private energy"]),
                           try render(["Other", "", String(repeating: "秘密", count: 20)]))
        }
    }

    @MainActor
    func testCustomNamesRenderInWidgetsAndCompactWatchMetrics() throws {
        var config = UserDefaultsConfigurationPersistence.defaultConfig
        config.configs[0].customName = "Personal recovery goal for every morning"
        config.configs[1].customName = "Мои шаги 👟"
        let names = config.configs.map(\.displayName)
        XCTAssertEqual(names[0], "Personal recovery goal for every morning")
        XCTAssertEqual(names[1], "Мои шаги 👟")
        XCTAssertEqual(names[2], config.configs[2].name)
        let rings = RingWrapper([0.25, 0.5, 1].map { RingSnapshot(progress: $0, mainColor: CodableColor(.green)) })
        let entry = SimpleEntry(date: Date(), rings: rings, names: names, readingDate: nil)
        for (family, size) in [(WidgetFamily.accessoryRectangular, CGSize(width: 170, height: 76)),
                               (.accessoryInline, CGSize(width: 250, height: 26))] {
            let renderer = ImageRenderer(content: RingWidgetEntryView(entry: entry, familyOverride: family)
                .environment(\.colorScheme, .light)
                .frame(width: size.width, height: size.height).background(.white))
            let attachment = XCTAttachment(image: try XCTUnwrap(renderer.uiImage))
            attachment.name = "Custom names \(family)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        let provider = HealthKitProvider(dataSource: MockHealthKitDataSource(), config: config.configs[0],
                                         configPersistence: MockConfigurationPersistence())
        let model = provider.viewModel(globalConfig: config.global)
        let renderer = ImageRenderer(content: RingMetricView(ring: model, compact: true)
            .frame(width: 184).padding().background(.black).environment(\.colorScheme, .dark))
        let attachment = XCTAttachment(image: try XCTUnwrap(renderer.uiImage))
        attachment.name = "Custom name compact Watch metric"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    func testAccessoryFamiliesRenderDataEmptyAndPrivacyStates() throws {
        let rings = RingWrapper([0.0, 0.5, 1.5].map { RingSnapshot(progress: $0, mainColor: CodableColor(.green)) })
        let populated = SimpleEntry(date: Date(), rings: rings,
                                    names: ["Recovery", "Steps", "Energy"], readingDate: Date())
        let empty = SimpleEntry(date: Date(), rings: nil, names: [], readingDate: nil)
        for (family, size) in [(WidgetFamily.accessoryCircular, CGSize(width: 76, height: 76)),
                               (.accessoryRectangular, CGSize(width: 170, height: 76)),
                               (.accessoryInline, CGSize(width: 250, height: 26))] {
            for (state, entry) in [("progress", populated), ("empty", empty), ("private", populated)] {
                let view = RingWidgetEntryView(entry: entry, familyOverride: family)
                    .environment(\.colorScheme, .dark)
                    .redacted(reason: state == "private" ? .privacy : [])
                    .frame(width: size.width, height: size.height)
                    .background(.black)
                let renderer = ImageRenderer(content: view)
                renderer.scale = 3
                let image = try XCTUnwrap(renderer.uiImage)
                XCTAssertEqual(image.size, size)
                let attachment = XCTAttachment(image: image)
                attachment.name = "\(family)-\(state)"
                attachment.lifetime = .keepAlways
                add(attachment)
            }
        }
    }
}

@Suite @MainActor
struct ConfigurationTests {
    @Test func historyUsesLocalCalendarBoundariesAndContiguousPages() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Europe/Berlin"))
        calendar.firstWeekday = 2
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 31, hour: 13)))
        for period in TrendPeriod.allCases {
            let latest = TrendWindow(period: period, page: 0, now: now, calendar: calendar)
            let older = TrendWindow(period: period, page: 1, now: now, calendar: calendar)
            #expect(older.end == latest.start)
            #expect(latest.end == now)
            #expect(latest.starts.count == (period == .days ? 14 : 12))
            let dates = older.starts + latest.starts
            for (start, next) in zip(dates, dates.dropFirst()) {
                #expect(calendar.startOfDay(for: start) == start)
                #expect(calendar.date(byAdding: period.interval, to: start) == next)
                if period == .weeks { #expect(calendar.component(.weekday, from: start) == 2) }
                if period == .months { #expect(calendar.component(.day, from: start) == 1) }
            }
        }
    }

    @Test func trendIdentityTracksTheMetricAndCalendarPageAcrossRefreshes() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        let noon = Date(timeIntervalSince1970: 12 * 3600)
        var config = HealthKitProvider.Configuration(ring: .first, healthKitParams: hrvConfiguration,
                                                     appearance: RingAppearance(mainColor: CodableColor(.green)))
        func page(_ period: TrendPeriod = .days, offset: Int = 0, at date: Date) -> TrendsView.PageID {
            TrendsView.PageID(config: config, window: TrendWindow(period: period, page: offset, now: date, calendar: calendar))
        }
        let original = page(at: noon)
        #expect(page(at: noon.addingTimeInterval(60)) == original)
        #expect(page(at: noon.addingTimeInterval(12 * 3600)) != original)
        #expect(page(.weeks, at: noon) != original)
        #expect(page(offset: 1, at: noon) != original)
        config.customName = "Recovery"
        #expect(page(at: noon) == original)
        config.healthKitParams.aggregation = .avg
        #expect(page(at: noon) != original)
        config.healthKitParams = stepCount
        #expect(page(at: noon) != original)
    }

    @Test func historyPreservesMissingPeriodsAndRecordedZero() {
        let window = TrendWindow(period: .weeks, page: 0)
        let readings = window.readings { date in
            if date == window.start { return 0 }
            if date == window.starts.last { return 5 }
            return nil
        }
        #expect(readings.map(\.start) == window.starts)
        #expect(readings.first?.value == 0)
        #expect(readings[1].value == nil)
        #expect(readings.last?.value == 5)
        #expect(readings.compactMap(\.value) == [0, 5])
    }

    @Test func workoutHistoryKeepsGapsAndSkipsCrossBoundaryTotals() {
        let window = TrendWindow(period: .days, page: 0)
        let records = [window.start, window.starts[2].addingTimeInterval(-300)].map { date in
            WorkoutZoneRecord(id: UUID().uuidString, start: date, end: date.addingTimeInterval(600),
                              activeDuration: 600, configurationIndices: Array(0...4),
                              durations: [0: 60, 1: 120, 2: 180, 3: 60, 4: 180])
        }
        let readings = window.workoutReadings(for: .combinedZones2And3, workouts: records)
        #expect(readings.first?.value == 5)
        #expect(readings.dropFirst().allSatisfy { $0.value == nil })
    }

    @Test func savedConfigurationsKeepCompleteLegacySettingsWithoutReplacingCurrent() throws {
        let defaults = UserDefaults(suiteName: "AnyRingTemplates.\(UUID().uuidString)")!
        var original = UserDefaultsConfigurationPersistence.defaultConfig
        original.global = GlobalConfiguration(days: 5, shape: .rectangular)
        original.configs[0].minValue = 12
        original.configs[0].maxValue = 180
        original.configs[0].customName = "Recovery 🌿"
        original.configs[0].appearance.innerGlow = true
        let encoder = JSONEncoder(); encoder.userInfo[.legacyColorArchive] = true
        let legacy = try encoder.encode(original)
        defaults.set(legacy, forKey: UserDefaultsConfigurationPersistence.key)
        let store = UserDefaultsConfigurationPersistence(userDefaults: defaults)
        let model = AnyRingViewModel(persistence: store, dataSource: MockHealthKitDataSource(), requestAuthorization: false)
        let saved = try model.saveConfiguration(named: "Recovery")
        #expect(saved.config == original)
        #expect(defaults.data(forKey: UserDefaultsConfigurationPersistence.key) == legacy)
        model.updatePeriod(days: 7)
        var published: [AnyRingConfig] = []
        model.onConfigurationChanged = { published.append($0) }
        try model.selectConfiguration(id: saved.id)
        #expect(model.config == original)
        #expect(model.rings?.first.configuration.customName == "Recovery 🌿")
        #expect(published == [original])
        let cold = AnyRingViewModel(persistence: UserDefaultsConfigurationPersistence(userDefaults: defaults), dataSource: MockHealthKitDataSource(), requestAuthorization: false)
        #expect(cold.config == original)
        #expect(cold.savedConfigurations == [saved])
        try cold.renameConfiguration(id: saved.id, name: "Renamed")
        #expect(cold.savedConfigurations.first?.id == saved.id)
        #expect(cold.savedConfigurations.first?.config == original)
        try cold.deleteConfiguration(id: saved.id)
        #expect(cold.savedConfigurations.isEmpty)
        #expect(cold.config == original)
    }
    @Test func savedTemplateNameValidationPreservesCurrentAndExistingRecords() throws {
        let suite = "SavedNameValidation.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = UserDefaultsConfigurationPersistence(userDefaults: defaults)
        let model = AnyRingViewModel(persistence: store, dataSource: MockHealthKitDataSource(), requestAuthorization: false)
        let original = model.config
        let saved = try model.saveConfiguration(named: "  Recovery 🌿 \n")
        #expect(saved.name == "Recovery 🌿")
        let bytes = defaults.data(forKey: UserDefaultsConfigurationPersistence.savedConfigurationsKey)
        for name in ["", " ", "\n\t"] {
            #expect(throws: SavedConfigurationError.self) { try model.saveConfiguration(named: name) }
            #expect(throws: SavedConfigurationError.self) { try model.renameConfiguration(id: saved.id, name: name) }
            #expect(model.config == original)
            #expect(model.savedConfigurations == [saved])
            #expect(defaults.data(forKey: UserDefaultsConfigurationPersistence.savedConfigurationsKey) == bytes)
        }
        // Duplicate display names are allowed, but identity must remain unique.
        let second = try model.saveConfiguration(named: saved.name)
        #expect(second.id != saved.id)
        #expect(model.savedConfigurations.count == 2)
        #expect(model.config == original)
    }

    @Test func invalidSavedIdentitiesAndNilNamesFailClosedWithoutDeletingBytes() throws {
        let suite = "SavedDecodeValidation.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let config = UserDefaultsConfigurationPersistence.defaultConfig
        let record = SavedConfiguration(id: UUID(), name: "Recovery", config: config)
        let object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(record)) as? [String: Any])
        var nilName = object; nilName["name"] = NSNull()
        var missingName = object; missingName.removeValue(forKey: "name")
        for objects in [[object, object], [nilName], [missingName]] {
            let bytes = try JSONSerialization.data(withJSONObject: objects)
            defaults.set(bytes, forKey: UserDefaultsConfigurationPersistence.savedConfigurationsKey)
            let store = UserDefaultsConfigurationPersistence(userDefaults: defaults)
            #expect(throws: (any Error).self) { try store.restoreSavedConfigurations() }
            let model = AnyRingViewModel(persistence: store, dataSource: MockHealthKitDataSource(), requestAuthorization: false)
            #expect(model.savedConfigurationsError != nil)
            #expect(throws: (any Error).self) { try model.saveConfiguration(named: "Do not replace") }
            #expect(throws: (any Error).self) { try model.selectConfiguration(id: record.id) }
            #expect(model.config == config)
            #expect(defaults.data(forKey: UserDefaultsConfigurationPersistence.savedConfigurationsKey) == bytes)
        }
        // Unknown additive fields and a legacy empty display name must not erase a library.
        var compatible = object
        compatible["futureField"] = true
        compatible["name"] = ""
        let bytes = try JSONSerialization.data(withJSONObject: [compatible])
        defaults.set(bytes, forKey: UserDefaultsConfigurationPersistence.savedConfigurationsKey)
        let restored = try UserDefaultsConfigurationPersistence(userDefaults: defaults).restoreSavedConfigurations()
        #expect(restored.count == 1)
        #expect(restored.first?.id == record.id)
        #expect(restored.first?.config == config)
        #expect(defaults.data(forKey: UserDefaultsConfigurationPersistence.savedConfigurationsKey) == bytes)
    }

    @Test func unreadableSavedLibraryIsNeverReplacedByDefaultsOrSave() throws {
        let defaults = UserDefaults(suiteName: "AnyRingTemplates.\(UUID())")!
        let bytes = Data("unknown future or damaged records".utf8)
        defaults.set(bytes, forKey: UserDefaultsConfigurationPersistence.savedConfigurationsKey)
        let persistence = UserDefaultsConfigurationPersistence(userDefaults: defaults)
        let model = AnyRingViewModel(persistence: persistence, dataSource: MockHealthKitDataSource(), requestAuthorization: false)
        #expect(model.savedConfigurationsError != nil)
        #expect(throws: (any Error).self) { try model.saveConfiguration(named: "Do not overwrite") }
        #expect(defaults.data(forKey: UserDefaultsConfigurationPersistence.savedConfigurationsKey) == bytes)
        #expect(defaults.object(forKey: UserDefaultsConfigurationPersistence.key) == nil)
    }

    @Test func actualHealthKitZoneConfigurationUsesZeroBasedFiveZones() throws {
        if #available(iOS 27.0, *) {
            let unit = HKUnit.count().unitDivided(by: .minute())
            let configuration = try HKWorkoutZoneConfiguration(quantityType: HKQuantityType(.heartRate),
                zoneBoundaries: [100.0, 120, 140, 160].map { HKQuantity(unit: unit, doubleValue: $0) })
            #expect(configuration.zones.map(\.index) == Array(0...4))
            #expect(configuration.source == .app)
        }
    }
    @Test func workoutZoneCoverageRejectsBoundariesOverlapsMissingAndInvalidValues() throws {
        let start = Date(timeIntervalSince1970: 1000)
        func record(_ id: String = "a", _ offset: Double = 0, _ duration: Double = 600,
                    _ values: [Int: Double]? = [0: 60, 1: 120, 2: 180, 3: 60, 4: 180],
                    _ indices: [Int] = Array(0...4)) -> WorkoutZoneRecord {
            WorkoutZoneRecord(id: id, start: start.addingTimeInterval(offset),
                end: start.addingTimeInterval(offset + duration), activeDuration: duration,
                configurationIndices: indices, durations: values)
        }
        let period = DateInterval(start: start, duration: 1200)
        let valid = record()
        #expect(try WorkoutZoneTotals.minutes(.combinedZones2And3, records: [valid, valid], period: period) == 5)
        #expect(try WorkoutZoneTotals.minutes(.combinedZones2And3, records: [record("b", 600), valid], period: period) == 10)
        for records in [[], [record("a", -1)], [record("a", 601)], [valid, record("b", 300)],
                        [record("a", 0, 600, nil)], [record("a", 0, 600, [:])],
                        [record("a", 0, 600, [0: .nan, 1: 120, 2: 180, 3: 60, 4: 180])],
                        [record("a", 0, 600, [0: -1, 1: 120, 2: 180, 3: 60, 4: 180])],
                        [record("a", 0, 600, [0: 60, 1: 120, 2: 180, 3: 60, 4: .infinity])],
                        [record("a", 0, 600, [0: 60, 1: 120, 2: 180, 3: 60, 4: 180], [1,2,3,4,5])]] {
            #expect(throws: WorkoutZoneError.self) {
                try WorkoutZoneTotals.minutes(.combinedZones2And3, records: records, period: period)
            }
        }
        let zero = record("zero", 0, 600, [0: 600, 1: 0, 2: 0, 3: 0, 4: 0])
        #expect(try WorkoutZoneTotals.minutes(.combinedZones2And3, records: [zero], period: period) == 0)
    }

    @Test func workoutPeriodUsesCalendarDaysThroughBothDSTTransitions() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        for (month, day, hours) in [(3, 30, 59.0), (10, 26, 61.0)] {
            let now = calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: 12))!
            let period = WorkoutZoneTotals.period(days: 3, now: now, calendar: calendar)
            #expect(calendar.component(.hour, from: period.start) == 0)
            #expect(calendar.component(.day, from: period.start) == day - 2)
            #expect(period.duration / 3600 == hours)
        }
    }
    @Test func storedHealthKitAggregateDoesNotRequireFullActiveDurationCoverage() throws {
        let start = Date(timeIntervalSince1970: 1000)
        let stored = WorkoutZoneRecord(id: "stored", start: start, end: start.addingTimeInterval(900),
            activeDuration: 600, configurationIndices: Array(0...4),
            durations: [0: 30, 1: 120, 2: 180, 3: 0, 4: 0])
        let period = DateInterval(start: start, duration: 900)
        #expect(try WorkoutZoneTotals.minutes(.combinedZones2And3, records: [stored], period: period) == 5)
        #expect(try WorkoutZoneTotals.minutes(.combinedZones4And5, records: [stored], period: period) == 0)
    }
    @Test func workoutZoneMissingDurationEntryIsNotRecordedZero() {
        let start = Date(timeIntervalSince1970: 1000)
        let sparse = WorkoutZoneRecord(id: "sparse", start: start, end: start.addingTimeInterval(600),
            activeDuration: 600, configurationIndices: Array(0...4),
            durations: [0: 60, 1: 0, 2: 0, 3: 0])
        #expect(throws: WorkoutZoneError.self) {
            try WorkoutZoneTotals.minutes(.combinedZones2And3, records: [sparse],
                period: DateInterval(start: start, duration: 600))
        }
    }
    @Test func workoutSourceCompatibilityFailsClosedAndLegacyConfigSurvives() async throws {
        let original = UserDefaultsConfigurationPersistence.defaultConfig
        #expect(try JSONDecoder().decode(AnyRingConfig.self, from: JSONEncoder().encode(original)) == original)
        var ring = original.configs[0] as! HealthKitProvider.Configuration
        ring.selectWorkoutMetric(.combinedZones2And3)
        let data = try JSONEncoder().encode(ring)
        var object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["workoutMetric"] = "futureUnknownZoneMetric"
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(HealthKitProvider.Configuration.self, from: JSONSerialization.data(withJSONObject: object))
        }
        object.removeValue(forKey: "workoutMetric")
        let oldClient = try JSONDecoder().decode(HealthKitProvider.Configuration.self,
            from: JSONSerialization.data(withJSONObject: object))
        #expect(oldClient.workoutMetric == nil)
        #expect(oldClient.healthKitParams.aggregation == .sum)
        await #expect(throws: HealthDataError.self) {
            try await DeviceHealthKitDataSource().fetchStatistics(withStart: Date(timeIntervalSince1970: 0), to: Date(),
                ofType: oldClient.healthKitParams.sampleType.hkSampleType,
                unit: oldClient.healthKitParams.units.hkunit, aggregation: oldClient.healthKitParams.aggregation)
        }
    }
    @Test func workoutMetricsPersistIndependentSourceIdentityAndMinutes() throws {
        var config = UserDefaultsConfigurationPersistence.defaultConfig
        var first = config.configs[0] as! HealthKitProvider.Configuration
        first.selectWorkoutMetric(.combinedZones2And3)
        first.customName = "Easy training"
        first.maxValue = 42
        config.configs[0] = first
        var second = first
        second.ring = .second
        second.selectWorkoutMetric(.combinedZones4And5)
        config.configs[1] = second
        config.global.days = 5
        let restored = try JSONDecoder().decode(AnyRingConfig.self, from: JSONEncoder().encode(config))
        #expect(restored == config)
        #expect(first.units == "min")
        #expect(first.name == "Heart rate zones 2–3")
        #expect(first.readTypes == Set([HKObjectType.workoutType(), HKQuantityType(.heartRate)]))
        #expect(!first.hasSameReadingConfiguration(as: second))
        #expect(restored.global.days == 5)
    }
    @Test func workoutZonesSumSecondsNotHeartRateAndUseZeroBasedIndices() throws {
        let start = Date(timeIntervalSince1970: 1000)
        let workout = WorkoutZoneRecord(id: "a", start: start, end: start.addingTimeInterval(900),
            activeDuration: 600, configurationIndices: Array(0...4),
            durations: [0: 60, 1: 120, 2: 180, 3: 60, 4: 180])
        let period = DateInterval(start: start, duration: 1000)
        #expect(try WorkoutZoneTotals.minutes(.combinedZones2And3, records: [workout], period: period) == 5)
        #expect(try WorkoutZoneTotals.minutes(.combinedZones4And5, records: [workout], period: period) == 4)
    }
    private func store() -> UserDefaultsConfigurationPersistence {
        let defaults = UserDefaults(suiteName: "AnyRingTests.\(UUID().uuidString)")!
        return UserDefaultsConfigurationPersistence(userDefaults: defaults)
    }

    @Test func customNameWireRoundTripTrimsWhitespaceWithoutChangingMetric() throws {
        let original = UserDefaultsConfigurationPersistence.defaultConfig
        var object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(original)) as! [String: Any]
        var first = object["first"] as! [String: Any]
        first["customName"] = "  Мой пульс 🫀 \n"
        object["first"] = first
        let decoded = try JSONDecoder().decode(AnyRingConfig.self, from: JSONSerialization.data(withJSONObject: object))
        let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(decoded)) as! [String: Any]
        #expect((encoded["first"] as? [String: Any])?["customName"] as? String == "Мой пульс 🫀")
        #expect(decoded.configs[0].name == original.configs[0].name)
    }

    @Test func customNameWireCompatibilityAndInvalidTypes() throws {
        let original = UserDefaultsConfigurationPersistence.defaultConfig
        let encoded = try JSONEncoder().encode(original)
        for value: Any in [NSNull(), " \n\t ", String(repeating: "e\u{301}", count: 41)] {
            var object = try JSONSerialization.jsonObject(with: encoded) as! [String: Any]
            var first = object["first"] as! [String: Any]
            first["customName"] = value
            first["futureUnknownField"] = ["ignored": true]
            object["first"] = first
            let decoded = try JSONDecoder().decode(AnyRingConfig.self, from: JSONSerialization.data(withJSONObject: object))
            #expect(decoded.hasSameReadingConfiguration(as: original))
            #expect(decoded.configs[0].customName == RingName.normalized(value as? String))
        }
        for value: Any in [42, true, ["not": "a string"], ["not a string"]] {
            var object = try JSONSerialization.jsonObject(with: encoded) as! [String: Any]
            var first = object["first"] as! [String: Any]
            first["customName"] = value
            object["first"] = first
            let data = try JSONSerialization.data(withJSONObject: object)
            #expect(throws: DecodingError.self) { try JSONDecoder().decode(AnyRingConfig.self, from: data) }
        }
        var object = try JSONSerialization.jsonObject(with: encoded) as! [String: Any]
        for key in ["first", "second", "third"] {
            var ring = object[key] as! [String: Any]
            ring.removeValue(forKey: "customName")
            object[key] = ring
        }
        let legacy = try JSONDecoder().decode(AnyRingConfig.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(legacy == original)
    }

    @Test func customNamesAreOptionalBoundedAndClearable() throws {
        let original = UserDefaultsConfigurationPersistence.defaultConfig
        let legacy = try JSONDecoder().decode(AnyRingConfig.self, from: JSONEncoder().encode(original))
        #expect(legacy.configs.allSatisfy { $0.customName == nil && $0.displayName == $0.name })
        var config = original
        config.configs[0].customName = String(repeating: "👨‍👩‍👧‍👦", count: 45)
        #expect(config.configs[0].customName == String(repeating: "👨‍👩‍👧‍👦", count: 40))
        config.configs[0].customName = " \n\t "
        #expect(config.configs[0].customName == nil)
        #expect(config == original)
    }

    @Test func renamePersistsPublishesAndRebindsCacheWithoutHealthRead() async throws {
        let defaults = UserDefaults(suiteName: "RenameTests.\(UUID())")!
        let persistence = UserDefaultsConfigurationPersistence(userDefaults: defaults)
        let source = MockHealthKitDataSource()
        var config = UserDefaultsConfigurationPersistence.defaultConfig
        var heart = config.configs[0] as! HealthKitProvider.Configuration
        heart.healthKitParams = hrConfiguration
        heart.minValue = 42
        heart.maxValue = 80
        config.configs[0] = heart
        persistence.persist(config: config)
        let model = AnyRingViewModel(persistence: persistence, dataSource: source, requestAuthorization: false)
        let snapshots = try await model.getSnapshots()
        let acquired = Date(timeIntervalSince1970: 1234)
        persistence.widgetCache.store(lastSnapshot: snapshots, config: config, date: acquired)
        for _ in 0..<10 { await Task.yield() }
        let before = source.readCount
        var published: AnyRingConfig?
        model.onConfigurationChanged = { published = $0 }
        var renamed = model.rings!.first.configuration
        renamed.customName = "  Мой пульс 🫀  "
        model.rings!.first.update(config: renamed)
        for _ in 0..<10 { await Task.yield() }
        #expect(model.rings!.first.name == "Мой пульс 🫀")
        #expect(source.readCount == before)
        #expect(published?.configs[0].customName == "Мой пульс 🫀")
        #expect(persistence.widgetCache.restoreReading(config: model.config)?.date == acquired)
        #expect(persistence.widgetCache.restoreReading(config: config) == nil)
        let relaunched = UserDefaultsConfigurationPersistence(userDefaults: defaults)
        #expect(relaunched.restore() == model.config)
        let saved = try #require(relaunched.restore()?.configs[0] as? HealthKitProvider.Configuration)
        #expect(saved.healthKitParams == heart.healthKitParams)
        #expect(saved.appearance.mainColor.red == heart.appearance.mainColor.red)
        #expect(saved.appearance.gradient == heart.appearance.gradient)
        #expect(saved.ring == heart.ring)
    }

    @Test func watchRenameRoundTripsWithoutReplacingModelsOrReadingAgain() async throws {
        let source = MockHealthKitDataSource()
        let watch = AnyRingViewModel(persistence: store(), dataSource: source, requestAuthorization: false)
        let existing = watch.rings!.first
        for _ in 0..<10 { await Task.yield() }
        let count = source.readCount
        var renamed = watch.config
        renamed.configs[0].customName = "Recovery 🫀"
        renamed.configs[1].customName = "Daily walk"
        renamed.configs[2].customName = "Energy"
        let snapshot = ConfigurationSnapshot(config: renamed, revision: 500)
        let decoded = try JSONDecoder().decode(ConfigurationSnapshot.self, from: JSONEncoder().encode(snapshot))
        watch.apply(decoded)
        for _ in 0..<10 { await Task.yield() }
        #expect(watch.rings!.first === existing)
        #expect(watch.rings!.list.map(\.name) == ["Recovery 🫀", "Daily walk", "Energy"])
        #expect(source.readCount == count)
        #expect(watch.persistence.restoreSnapshot()?.revision == 500)
        renamed.configs[0].customName = nil
        watch.apply(ConfigurationSnapshot(config: renamed, revision: 501))
        #expect(watch.rings!.first.name == "HRV")
        #expect(watch.persistence.restore()?.configs[0].customName == nil)
    }

    @Test func queuedOlderDeliveryCannotReplaceLiveReply() {
        let config = UserDefaultsConfigurationPersistence.defaultConfig
        var state = ConfigurationSyncState()
        let accepted = state.receive(ConfigurationSnapshot(config: config, revision: 20))
        #expect(accepted)
        var older = config; older.global.days = 7
        let rejectedOlder = state.receive(ConfigurationSnapshot(config: older, revision: 10))
        #expect(!rejectedOlder)
        let rejectedDuplicate = state.receive(ConfigurationSnapshot(config: older, revision: 20))
        #expect(!rejectedDuplicate)
        #expect(state.latest?.config.global.days == 3)
    }

    @Test func revisionAndSettingsSurviveRelaunch() {
        let persistence = store()
        persistence.persist(config: UserDefaultsConfigurationPersistence.defaultConfig)
        var latest = persistence.restore()!
        latest.global.days = 7
        persistence.persist(config: latest)
        let saved = persistence.restoreSnapshot()!
        var restored = ConfigurationSyncState(latest: saved)
        let acceptedOlder = restored.receive(ConfigurationSnapshot(config: UserDefaultsConfigurationPersistence.defaultConfig, revision: saved.revision - 1))
        #expect(!acceptedOlder)
        #expect(restored.latest?.config.global.days == 7)
        persistence.persist(config: latest)
        #expect(persistence.restoreSnapshot()?.revision == saved.revision)
    }

    @Test func periodAndRingEditsUpdateTheSyncSource() {
        let model = AnyRingViewModel(persistence: store(), dataSource: MockHealthKitDataSource(), requestAuthorization: false)
        var published: AnyRingConfig?
        model.onConfigurationChanged = { published = $0 }
        model.updatePeriod(days: 7)
        #expect(model.config.global.days == 7)
        #expect(published?.global.days == 7)
        var ring = model.rings!.first.configuration
        ring.maxValue = 200
        model.rings!.first.update(config: ring)
        #expect(model.config.configs[0].maxValue == 200)
        #expect(model.persistence.restore()?.configs[0].maxValue == 200)
        #expect(published?.configs[0].maxValue == 200)
    }

    @Test func receivedSnapshotReplacesVisibleSettingsImmediately() {
        let model = AnyRingViewModel(persistence: store(), dataSource: MockHealthKitDataSource(), requestAuthorization: false)
        var changed = model.config
        changed.global.days = 7
        changed.configs[0].maxValue = 500
        model.apply(ConfigurationSnapshot(config: changed, revision: 50))
        #expect(model.globalConfig.days == 7)
        #expect(model.rings?.first.configuration.maxValue == 500)
        #expect(model.rings?.first.globalConfig.days == 7)
        #expect(model.persistence.restoreSnapshot()?.revision == 50)
    }

    @Test func oldColorArchivesMigrateWithoutLosingConfiguration() throws {
        let data = try NSKeyedArchiver.archivedData(withRootObject: UIColor(red: 0.2, green: 0.4, blue: 0.6, alpha: 1), requiringSecureCoding: false)
        let color = try JSONDecoder().decode(CodableColor.self, from: JSONEncoder().encode(data))
        #expect(abs(color.red - 0.2) < 0.001)
        #expect(abs(color.green - 0.4) < 0.001)
        #expect(abs(color.blue - 0.6) < 0.001)
        let roundTrip = try JSONDecoder().decode(CodableColor.self, from: JSONEncoder().encode(color))
        #expect(roundTrip.red == color.red)
    }

    @Test func legacyConfigurationMigratesInPlace() throws {
        let defaults = UserDefaults(suiteName: "AnyRingTests.\(UUID().uuidString)")!
        let configuration = UserDefaultsConfigurationPersistence.defaultConfig
        defaults.set(try JSONEncoder().encode(configuration), forKey: UserDefaultsConfigurationPersistence.key)
        let persistence = UserDefaultsConfigurationPersistence(userDefaults: defaults)
        #expect(persistence.restore() == configuration)
        persistence.persist(config: persistence.restore()!)
        #expect(persistence.restoreSnapshot()?.config == configuration)
    }

    @Test func malformedRingIDsAndPeriodsAreRejected() throws {
        let data = try JSONEncoder().encode(UserDefaultsConfigurationPersistence.defaultConfig)
        var object = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        object["global"] = ["days": 0]
        let invalid = try JSONSerialization.data(withJSONObject: object)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(AnyRingConfig.self, from: invalid) }
    }

    @Test func maximumStatisticsUsesMaximumOption() {
        #expect(DeviceHealthKitDataSource.statisticsOption(for: .max) == .discreteMax)
    }

    @Test func widgetLinksRejectUnknownRingsAndUnrelatedURLs() {
        #expect(WidgetDestination(url: URL(string: "anyprogress://rings")!) == .overview)
        #expect(WidgetDestination(url: URL(string: "anyprogress://ring/0")!) == .ring(.first))
        #expect(WidgetDestination(url: URL(string: "anyprogress://ring/2")!) == .ring(.third))
        for value in ["https://ring/0", "anyprogress://ring/3", "anyprogress://ring/nope", "anyprogress://other", "anyprogress://rings/0"] {
            #expect(WidgetDestination(url: URL(string: value)!) == nil)
        }
        #expect(WidgetDestination(url: WidgetDestination.ring(.second).url) == .ring(.second))
    }

    @Test func widgetReadingUsesConfiguredOrderGoalsAndPeriod() async throws {
        let persistence = store()
        var config = UserDefaultsConfigurationPersistence.defaultConfig
        config.global.days = 1
        config.configs[0].name = "My recovery"
        config.configs[0].maxValue = 220
        config.configs[1].maxValue = 10000
        config.configs[2].maxValue = 500
        persistence.persist(config: config)
        let model = AnyRingViewModel(persistence: persistence, dataSource: MockHealthKitDataSource(), requestAuthorization: false)
        let rings: RingWrapper<RingSnapshot>? = try await model.getSnapshots()
        #expect(model.config.configs.first?.name == "My recovery")
        #expect(rings?.first.progress == 0.5)
        #expect(rings?.second.progress == 0.51)
        #expect(rings?.third.progress == 2.2)
        model.refreshWidgetSnapshot()
        // A changed goal must not accept an asynchronous reading of the previous configuration.
        config.configs[0].maxValue = 440
        persistence.persist(config: config)
        await Task.yield()
        #expect(persistence.widgetCache.restoreReading(config: config) == nil)
    }

    @Test func widgetCacheRequiresMatchingSavedConfigurationAndRetainsReadingDate() {
        let defaults = UserDefaults(suiteName: "WidgetCacheTests.\(UUID().uuidString)")!
        let cache = SimpleCache(storage: defaults)
        let config = UserDefaultsConfigurationPersistence.defaultConfig
        let rings = RingWrapper([0.0, 0.5, 1.5].map { RingSnapshot(progress: $0, mainColor: CodableColor(.green)) })
        let readAt = Date(timeIntervalSince1970: 1234)
        #expect(cache.restoreLastSnapshot(config: config) == nil)
        cache.store(lastSnapshot: rings, config: config, date: readAt)
        #expect(cache.restoreReading(config: config)?.date == readAt)
        #expect(cache.restoreLastSnapshot(config: config)?.third.progress == 1.5)
        var changed = config
        changed.configs[0].maxValue += 1
        #expect(cache.restoreLastSnapshot(config: changed) == nil)
        #expect(cache.restoreLastSnapshot(config: nil) == nil)
        cache.store(lastSnapshot: nil, config: config)
        #expect(cache.restoreReading(config: config)?.date == readAt)
    }

    @Test func invalidSnapshotProgressCannotBeShownAsARealPercentage() {
        #expect(RingSnapshot(progress: .nan, mainColor: CodableColor(.green)).percentageText == "—")
        #expect(RingSnapshot(progress: .infinity, mainColor: CodableColor(.green)).percentageText == "—")
        #expect(RingSnapshot(progress: -0.5, mainColor: CodableColor(.green)).percentageText == "0%")
        #expect(RingSnapshot(progress: 1.5, mainColor: CodableColor(.green)).percentageText == "150%")
        #expect(RingSnapshot(progress: 0, mainColor: CodableColor(.green)).percentageText == "0%")
    }

    @Test func progressUsesLowerBoundAndHandlesInvalidRanges() {
        #expect(Progress(absolute: 50, maxAbsolute: 100, minAbsolute: 20).normalized == 0.375)
        #expect(Progress(absolute: 50, maxAbsolute: 100, minAbsolute: 20, reversed: true).normalized == 0.625)
        #expect(Progress(absolute: 10, maxAbsolute: 10, minAbsolute: 10).normalized == 0)
        #expect(Progress(absolute: .infinity, maxAbsolute: 100, minAbsolute: 0).normalized == 0)
        #expect(RectangularShape.point(for: .infinity).x == 0.5)
    }
}

/// HealthKit delivers authorization and query results on arbitrary background queues.
/// Synthetic values only: never reads or writes the user's Health database.
@MainActor
final class BackgroundHealthDataSource: HealthKitDataSource {
    enum Delivery: Sendable { case main, background }
    enum Reading: Sendable { case populated, empty, denied }
    let delivery: Delivery
    let reading: Reading
    let authorization: Result<Bool, Error>
    private(set) var authorized = false
    private(set) var readCount = 0

    init(delivery: Delivery = .background, reading: Reading = .populated,
         authorization: Result<Bool, Error> = .success(true)) {
        self.delivery = delivery
        self.reading = reading
        self.authorization = authorization
    }

    func isAvailable() -> Bool { true }
    func requestPermissions(permissions: Set<HKObjectType>) async throws -> Bool {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) {
                self.authorized = (try? self.authorization.get()) == true
                let result = self.authorization
                self.deliver { continuation.resume(with: result) }
            }
        }
    }
    private func deliver(_ body: @escaping @Sendable () -> Void) {
        let queue = delivery == .main ? DispatchQueue.main : DispatchQueue.global()
        queue.asyncAfter(deadline: .now() + 0.02, execute: body)
    }
    func fetchStatistics(withStart: Date, to: Date, ofType: HKSampleType,
                         unit: HKUnit, aggregation: Aggregation) async throws -> Double {
        readCount += 1
        let result: Result<Double, Error>
        if !authorized || reading == .empty { result = .failure(HealthDataError.noSamples) }
        else if reading == .denied { result = .failure(HKError(.errorAuthorizationDenied)) }
        else { result = .success(42) }
        return try await withCheckedThrowingContinuation { continuation in
            self.deliver { continuation.resume(with: result) }
        }
    }
}

@Suite @MainActor
struct BackgroundHealthDeliveryTests {
    @Test(arguments: [BackgroundHealthDataSource.Delivery.main, .background],
          [BackgroundHealthDataSource.Reading.populated, .empty, .denied])
    func authorizationThenReadHandlesNewAndLegacyConfiguration(
        delivery: BackgroundHealthDataSource.Delivery, reading: BackgroundHealthDataSource.Reading
    ) async throws {
        for legacy in [false, true] {
            let suite = "BackgroundHealthTests.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }
            let persistence = UserDefaultsConfigurationPersistence(userDefaults: defaults)
            var expected = UserDefaultsConfigurationPersistence.defaultConfig
            if legacy {
                var ring = expected.configs[0] as! HealthKitProvider.Configuration
                ring.healthKitParams = vo2Max
                ring.healthKitParams.units = .count
                ring.healthKitParams.aggregation = .sum
                expected.configs[0] = ring
                let encoder = JSONEncoder(); encoder.userInfo[.legacyColorArchive] = true
                defaults.set(try encoder.encode(expected), forKey: UserDefaultsConfigurationPersistence.key)
                expected = persistence.restore()!
            }
            let source = BackgroundHealthDataSource(delivery: delivery, reading: reading)
            let model = AnyRingViewModel(persistence: persistence, dataSource: source)
            // Match AppController's first-run persistence, after model creation.
            persistence.persist(config: model.config)
            for _ in 0..<100 {
                if source.readCount >= 9 && model.rings?.list.allSatisfy({ !$0.isRefreshing }) == true { break }
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(source.authorized)
            #expect(source.readCount >= 9)
            #expect(model.config == expected)
            #expect(!model.showingAlert)
            if reading == .populated {
                for _ in 0..<100 {
                    if persistence.widgetCache.restoreReading(config: model.config) != nil { break }
                    try await Task.sleep(for: .milliseconds(20))
                }
                #expect(model.rings?.list.allSatisfy({ $0.progress.absolute == 42 && $0.error == nil }) == true)
                #expect(persistence.widgetCache.restoreReading(config: model.config) != nil)
            } else {
                #expect(model.rings?.list.allSatisfy({ $0.error != nil }) == true)
                #expect(persistence.widgetCache.restoreReading(config: model.config) == nil)
            }
        }
    }

    @Test(arguments: [BackgroundHealthDataSource.Delivery.main, .background], [false, true])
    func unsuccessfulAuthorizationDoesNotRefresh(delivery: BackgroundHealthDataSource.Delivery,
                                                 throwsError: Bool) async throws {
        let suite = "BackgroundHealthTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let source = BackgroundHealthDataSource(delivery: delivery,
            authorization: throwsError ? .failure(HKError(.errorAuthorizationDenied)) : .success(false))
        let model = AnyRingViewModel(persistence: UserDefaultsConfigurationPersistence(userDefaults: defaults), dataSource: source)
        for _ in 0..<100 {
            if model.showingAlert { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(model.showingAlert)
        #expect((model.authorizationError != nil) == throwsError)
        #expect(source.readCount == 3) // Only initial reads, not an authorization-triggered refresh.
    }
}

@MainActor
private final class ControlledWorkoutSource: HealthKitDataSource {
    struct Read {
        let start: Date
        let end: Date
        let continuation: CheckedContinuation<[WorkoutZoneRecord], Error>
    }
    var reads: [Read] = []
    var statisticsCount = 0
    func isAvailable() -> Bool { true }
    func requestPermissions(permissions: Set<HKObjectType>) async throws -> Bool { true }
    func fetchStatistics(withStart: Date, to: Date, ofType: HKSampleType,
                         unit: HKUnit, aggregation: Aggregation) async throws -> Double {
        statisticsCount += 1
        return 55
    }
    func fetchWorkouts(from start: Date, to end: Date) async throws -> [WorkoutZoneRecord] {
        try await withCheckedThrowingContinuation { reads.append(Read(start: start, end: end, continuation: $0)) }
    }
    func complete(_ index: Int, factor: Double = 1) {
        let end = reads[index].end.addingTimeInterval(-60)
        let record = WorkoutZoneRecord(id: "synthetic", start: end.addingTimeInterval(-600 * factor), end: end,
            activeDuration: 600 * factor, configurationIndices: Array(0...4),
            durations: [0: 60 * factor, 1: 120 * factor, 2: 180 * factor, 3: 60 * factor, 4: 180 * factor])
        let continuation = reads[index].continuation
        // Actual background callback delivery, no Health samples or private logs.
        DispatchQueue.global().async { continuation.resume(returning: [record]) }
    }
}

@Suite @MainActor
struct WorkoutProviderTests {
    private func wait(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(20))
        while !condition() && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(condition())
    }
    @Test func actualModelConcurrentWorkoutMetricsRenameGenerationCancellationAndCache() async throws {
        var config = UserDefaultsConfigurationPersistence.defaultConfig
        for (index, metric) in WorkoutZoneMetric.allCases.enumerated() {
            var ring = config.configs[index] as! HealthKitProvider.Configuration
            ring.selectWorkoutMetric(metric)
            config.configs[index] = ring
        }
        config.global.days = 5
        let persistence = UserDefaultsConfigurationPersistence(userDefaults: UserDefaults(suiteName: "WorkoutAsync.\(UUID())")!)
        persistence.persist(config: config)
        let source = ControlledWorkoutSource()
        let model = AnyRingViewModel(persistence: persistence, dataSource: source, requestAuthorization: false)
        try await wait { source.reads.count == 2 }
        let first = model.rings!.first
        let second = model.rings!.second
        var renamed = first.configuration
        renamed.customName = "Easy training"
        first.update(config: renamed)
        #expect(source.reads.count == 2)
        model.refresh()
        try await wait { source.reads.count == 4 }
        source.complete(0, factor: 2)
        source.complete(1, factor: 2)
        source.complete(2)
        source.complete(3)
        try await wait { !first.isRefreshing && !second.isRefreshing }
        #expect(first.progress.absolute == 5)
        #expect(second.progress.absolute == 4)
        #expect(first.name == "Easy training")
        #expect(first.units == "min")
        #expect(first.direction == "Higher is better")
        #expect(source.statisticsCount == 2) // Third ring only, never an HR-mean fallback.
        #expect(source.reads.allSatisfy { Calendar.current.isDate($0.start, inSameDayAs: Calendar.current.date(byAdding: .day, value: -4, to: $0.end)!) })
        model.refreshWidgetSnapshot()
        try await wait { source.reads.count == 6 }
        source.complete(4)
        source.complete(5)
        try await wait { persistence.widgetCache.restoreReading(config: model.config) != nil }
        let cached = try #require(persistence.widgetCache.restoreReading(config: model.config))
        let date = cached.date
        var label = first.configuration
        label.customName = "Renamed without reads"
        first.update(config: label)
        #expect(source.reads.count == 6)
        #expect(persistence.widgetCache.restoreReading(config: model.config)?.date == date)
        #expect(persistence.restore() == model.config)
    }
}

/// Deliberately ignores cancellation to exercise late results from superseded work.
@MainActor
private final class ControlledHealthDataSource: HealthKitDataSource {
    struct Read {
        let type: HKSampleType
        let start: Date
        let end: Date
        let complete: (Result<Double, Error>) -> Void
    }
    var reads: [Read] = []
    var permissions: [(Result<Bool, Error>) -> Void] = []
    func isAvailable() -> Bool { true }
    func requestPermissions(permissions: Set<HKObjectType>) async throws -> Bool {
        try await withCheckedThrowingContinuation { continuation in
            self.permissions.append { continuation.resume(with: $0) }
        }
    }
    func fetchStatistics(withStart start: Date, to end: Date, ofType type: HKSampleType,
                         unit: HKUnit, aggregation: Aggregation) async throws -> Double {
        try await withCheckedThrowingContinuation { continuation in
            self.reads.append(Read(type: type, start: start, end: end, complete: { continuation.resume(with: $0) }))
        }
    }
}

@MainActor
private final class CancellableHealthDataSource: HealthKitDataSource {
    var activeReads = 0
    var cancelledReads = 0
    func isAvailable() -> Bool { true }
    func requestPermissions(permissions: Set<HKObjectType>) async throws -> Bool { true }
    func fetchStatistics(withStart: Date, to: Date, ofType: HKSampleType,
                         unit: HKUnit, aggregation: Aggregation) async throws -> Double {
        activeReads += 1
        defer { activeReads -= 1 }
        do { try await Task.sleep(for: .seconds(30)) }
        catch { cancelledReads += 1; throw error }
        return 42
    }
}

@Suite @MainActor
struct HealthRefreshTests {
    @Test func informationUsesAvailabilityWithoutChangingZeroOrMissingSemantics() async throws {
        for result: Result<Double, Error> in [.success(36.5), .success(0), .success(0.001),
                                              .failure(HealthDataError.noSamples)] {
            let source = ControlledHealthDataSource()
            let model = model(source)
            try await waitUntil { source.reads.count == 3 }
            let ring = model.rings!.first
            #expect(ring.needsReadingInformation)
            #expect(ring.valueText == "—")
            source.reads.forEach { $0.complete(result) }
            try await waitUntil { model.rings!.list.allSatisfy { !$0.isRefreshing } }
            switch result {
            case .success(let value):
                #expect(ring.needsReadingInformation == (value == 0))
                #expect(ring.progress.absolute == value)
                #expect(ring.error == nil)
                if value < 0.01 { #expect(ring.valueText == "0") }
            case .failure:
                #expect(ring.needsReadingInformation)
                #expect(ring.valueText == "—")
                #expect(ring.error is HealthDataError)
            }
        }
        let source = ControlledHealthDataSource()
        let model = model(source)
        try await waitUntil { source.reads.count == 3 }
        source.reads.forEach { $0.complete(.success(36.5)) }
        try await waitUntil { model.rings!.list.allSatisfy { !$0.isRefreshing } }
        let ring = model.rings!.first
        ring.refresh()
        #expect(!ring.needsReadingInformation) // retained valid value while refreshing
        try await waitUntil { source.reads.count == 4 }
        source.reads[3].complete(.failure(HealthDataError.noSamples))
        try await waitUntil { !ring.isRefreshing }
        #expect(ring.needsReadingInformation)
        #expect(ring.progress.absolute == 36.5) // don't erase the prior reading
        #expect(ring.valueText != "—")
    }

    @Test func selectingSavedSourcesRequeriesAndRejectsObsoleteWidgetResults() async throws {
        let source = ControlledHealthDataSource()
        let model = model(source)
        try await waitUntil { source.reads.count == 3 }
        source.reads[0..<3].forEach { $0.complete(.success(10)) }
        try await waitUntil { model.rings!.list.allSatisfy { !$0.isRefreshing } }
        let original = try model.saveConfiguration(named: "Original sources")
        var changed = model.rings!.first.configuration as! HealthKitProvider.Configuration
        changed.healthKitParams = hrConfiguration
        changed.minValue = 35
        changed.maxValue = 60
        changed.customName = "Resting"
        model.rings!.first.update(config: changed)
        try await waitUntil { source.reads.count == 4 }
        model.updatePeriod(days: 5)
        model.updateShape(.circle)
        try await waitUntil { source.reads.count == 7 }
        source.reads[3..<7].forEach { $0.complete(.success(20)) }
        let alternative = try model.saveConfiguration(named: "Resting heart rate")
        model.refreshWidgetSnapshot()
        try await waitUntil { source.reads.count == 10 }
        let obsoleteWidget = Array(source.reads[7..<10])
        var published: [AnyRingConfig] = []
        model.onConfigurationChanged = { published.append($0) }
        try model.selectConfiguration(id: original.id)
        try await waitUntil { source.reads.count == 13 }
        source.reads[10..<13].forEach { $0.complete(.success(42)) }
        obsoleteWidget.forEach { $0.complete(.success(999)) }
        try await waitUntil { model.rings!.list.allSatisfy { !$0.isRefreshing } }
        #expect(model.rings!.list.allSatisfy { $0.progress.absolute == 42 })
        #expect(model.persistence.widgetCache.restoreReading(config: model.config) == nil)
        #expect(published == [original.config])
        try model.selectConfiguration(id: alternative.id)
        try await waitUntil { source.reads.count == 16 }
        source.reads[13..<16].forEach { $0.complete(.success(50)) }
        #expect(model.config == alternative.config)
        #expect(model.rings!.first.configuration.hasSameReadingConfiguration(as: changed))
        #expect(model.rings!.first.name == "Resting")
        #expect(model.globalConfig.days == 5)
        #expect(model.globalConfig.shape == .circle)
        #expect(model.savedConfigurations.count == 2)
        model.refreshWidgetSnapshot()
        try await waitUntil { source.reads.count == 19 }
        source.reads[16..<19].forEach { $0.complete(.success(50)) }
        try await waitUntil { model.persistence.widgetCache.restoreReading(config: alternative.config) != nil }
        #expect(model.persistence.widgetCache.restoreReading(config: alternative.config)?.configuration == alternative.config)
    }
    @Test func switchingToUnavailableWorkoutMetricDoesNotShowPreviousHeartRateAsMinutes() async throws {
        let source = MockHealthKitDataSource()
        let persistence = UserDefaultsConfigurationPersistence(userDefaults: UserDefaults(suiteName: "WorkoutSwitch.\(UUID())")!)
        let model = AnyRingViewModel(persistence: persistence, dataSource: source, requestAuthorization: false)
        let ring = model.rings!.first
        for _ in 0..<100 where ring.isRefreshing { try await Task.sleep(for: .milliseconds(10)) }
        #expect(!ring.progress.empty)
        var changed = ring.configuration as! HealthKitProvider.Configuration
        changed.selectWorkoutMetric(.combinedZones2And3)
        ring.update(config: changed)
        for _ in 0..<100 where ring.isRefreshing { try await Task.sleep(for: .milliseconds(10)) }
        #expect(ring.valueText == "—")
        #expect(ring.progress.empty)
    }
    private func model(_ source: ControlledHealthDataSource, authorize: Bool = false) -> AnyRingViewModel {
        let persistence = UserDefaultsConfigurationPersistence(userDefaults: UserDefaults(suiteName: "RefreshTests.\(UUID())")!)
        let model = AnyRingViewModel(persistence: persistence, dataSource: source, requestAuthorization: authorize)
        persistence.persist(config: model.config)
        return model
    }

    private func settle() async throws { try await Task.sleep(for: .milliseconds(50)) }

    private func waitUntil(_ ready: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(30))
        while !ready() && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(ready())
    }

    @Test func periodChangeQueriesExactCalendarRangeOnceAndRejectsObsoleteResults() async throws {
        let source = ControlledHealthDataSource()
        let model = model(source)
        try await waitUntil { source.reads.count == 3 }
        source.reads[0..<3].forEach { $0.complete(.success(10)) }
        try await waitUntil { model.rings!.list.allSatisfy { !$0.isRefreshing } }
        var published: [Int] = []
        model.onConfigurationChanged = { published.append($0.global.days) }
        model.updatePeriod(days: 5)
        try await waitUntil { source.reads.count == 6 }
        let obsolete = Array(source.reads[3..<6])
        model.updatePeriod(days: 7)
        try await waitUntil { source.reads.count == 9 }
        model.updatePeriod(days: 7)
        try await settle()
        #expect(source.reads.count == 9)
        #expect(published == [5, 7])
        #expect(model.persistence.restore()?.global.days == 7)
        for read in source.reads[3..<9] {
            let count = source.reads[3..<6].contains(where: { $0.start == read.start }) ? 5 : 7
            let calendar = Calendar.current
            #expect(read.start == calendar.startOfDay(for: calendar.date(byAdding: .day, value: -(count - 1), to: read.end)!))
        }
        source.reads[6..<9].forEach { $0.complete(.success(42)) }
        try await waitUntil { model.rings!.list.allSatisfy { !$0.isRefreshing } }
        obsolete.forEach { $0.complete(.success(999)) }
        try await settle()
        #expect(model.rings!.list.allSatisfy { $0.progress.absolute == 42 })
        model.refreshWidgetSnapshot()
        try await waitUntil { source.reads.count == 12 }
        let staleWidget = Array(source.reads[9..<12])
        model.updatePeriod(days: 2)
        try await waitUntil { source.reads.count == 15 }
        staleWidget.forEach { $0.complete(.success(999)) }
        source.reads[12..<15].forEach { $0.complete(.success(12)) }
        try await settle()
        #expect(model.persistence.widgetCache.restoreReading(config: model.config) == nil)
        model.refreshWidgetSnapshot()
        try await waitUntil { source.reads.count == 18 }
        source.reads[15..<18].forEach { $0.complete(.success(12)) }
        try await waitUntil { model.persistence.widgetCache.restoreReading(config: model.config) != nil }
        #expect(model.persistence.widgetCache.restoreReading(config: model.config)?.configuration.global.days == 2)
    }

    @Test func renameWhileAppReadingIsPendingPreservesResultAndQueryCount() async throws {
        let source = ControlledHealthDataSource()
        let model = model(source)
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        while source.reads.count < 3 && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(source.reads.count == 3)
        let ring = model.rings!.first
        var renamed = ring.configuration
        renamed.customName = "Pending recovery"
        ring.update(config: renamed)
        source.reads.forEach { $0.complete(.success(42)) }
        let completeDeadline = ContinuousClock.now.advanced(by: .seconds(10))
        while ring.isRefreshing && ContinuousClock.now < completeDeadline { try await Task.sleep(for: .milliseconds(10)) }
        #expect(!ring.isRefreshing)
        #expect(ring.progress.absolute == 42)
        #expect(ring.name == "Pending recovery")
        #expect(source.reads.count == 3)
        #expect(model.rings!.first === ring)
    }

    @Test func renameWhileWidgetReadingIsPendingUsesLatestLabelsWithoutExtraQueries() async throws {
        let source = ControlledHealthDataSource()
        let model = model(source)
        let initialDeadline = ContinuousClock.now.advanced(by: .seconds(10))
        while source.reads.count < 3 && ContinuousClock.now < initialDeadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(source.reads.count == 3)
        source.reads.forEach { $0.complete(.success(1)) }
        model.refreshWidgetSnapshot()
        try await waitUntil { source.reads.count == 6 }
        let original = model.config
        var renamed = model.rings!.first.configuration
        renamed.customName = "Latest name"
        model.rings!.first.update(config: renamed)
        source.reads.suffix(3).forEach { $0.complete(.success(42)) }
        let savedDeadline = ContinuousClock.now.advanced(by: .seconds(10))
        while model.persistence.widgetCache.restoreReading(config: model.config) == nil && ContinuousClock.now < savedDeadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        let reading = try #require(model.persistence.widgetCache.restoreReading(config: model.config))
        #expect(reading.configuration.configs[0].displayName == "Latest name")
        #expect(source.reads.count == 6)
        #expect(model.persistence.widgetCache.restoreReading(config: original) == nil)
    }

    @Test func shapeEditRefreshesTheInvalidatedWidgetCache() async throws {
        let persistence = UserDefaultsConfigurationPersistence(userDefaults: UserDefaults(suiteName: "ShapeCacheTests.\(UUID())")!)
        let model = AnyRingViewModel(persistence: persistence, dataSource: MockHealthKitDataSource())
        persistence.persist(config: model.config)
        for _ in 0..<100 {
            if persistence.widgetCache.restoreReading(config: model.config) != nil { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(persistence.widgetCache.restoreReading(config: model.config) != nil)
        model.updateShape(.heart)
        for _ in 0..<100 {
            if persistence.widgetCache.restoreReading(config: model.config) != nil { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let reading = try #require(persistence.widgetCache.restoreReading(config: model.config))
        #expect(reading.configuration.global.shape == .heart)
        #expect(reading.rings.count == 3)
        #expect(reading.rings[1].progress == 5100 / model.config.configs[1].maxValue)
    }

    @Test func widgetRefreshRejectsLateResultsAndRetainsLastGoodReadingOnFailure() async throws {
        let source = ControlledHealthDataSource()
        let model = model(source)
        try await waitUntil { source.reads.count == 3 }
        source.reads.forEach { $0.complete(.success(1)) }
        model.refreshWidgetSnapshot()
        try await waitUntil { source.reads.count == 6 }
        let obsolete = Array(source.reads[3..<6])
        model.updateShape(.heart)
        model.refreshWidgetSnapshot()
        try await waitUntil { source.reads.count == 9 }
        let current = Array(source.reads[6..<9])
        current.forEach { $0.complete(.success(42)) }
        try await waitUntil { model.persistence.widgetCache.restoreReading(config: model.config) != nil }
        let saved = try #require(model.persistence.widgetCache.restoreReading(config: model.config))
        #expect(saved.configuration.global.shape == .heart)
        obsolete.forEach { $0.complete(.success(999)) }
        try await settle()
        #expect(model.persistence.widgetCache.restoreReading(config: model.config)?.date == saved.date)
        #expect(model.persistence.widgetCache.restoreReading(config: model.config)?.rings[1].progress == 42 / model.config.configs[1].maxValue)
        model.refreshWidgetSnapshot()
        try await waitUntil { source.reads.count == 12 }
        source.reads[9..<12].forEach { $0.complete(.failure(HealthDataError.noSamples)) }
        try await settle()
        #expect(model.persistence.widgetCache.restoreReading(config: model.config)?.date == saved.date)
        #expect(model.persistence.widgetCache.restoreReading(config: model.config)?.rings[1].progress == 42 / model.config.configs[1].maxValue)
    }

    @Test func simultaneousSnapshotsReadAllMetricsIndependently() async throws {
        let source = ControlledHealthDataSource()
        let model = model(source)
        // Wait for registration, not a fixed scheduling delay: the rendering suite
        // can occupy MainActor long enough for a 50 ms sleep to finish first.
        let initialDeadline = ContinuousClock.now.advanced(by: .seconds(10))
        while source.reads.count < 3 && ContinuousClock.now < initialDeadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(source.reads.count == 3)
        source.reads.forEach { $0.complete(.success(1)) }
        var results: [RingWrapper<RingSnapshot>] = []
        let first = Task { results.append(try await model.getSnapshots()) }
        let second = Task { results.append(try await model.getSnapshots()) }
        // Rendering can occupy MainActor beyond ten seconds on the hosted runner.
        // Use the existing readiness helper, retaining exact independent query counts.
        try await waitUntil { source.reads.count == 9 }
        #expect(Set(source.reads.suffix(6).map(\.type)).count == 3)
        for read in source.reads.suffix(6).reversed() { read.complete(.success(42)) }
        try await first.value
        try await second.value
        #expect(results.count == 2)
        #expect(results.allSatisfy { $0.list.count == 3 })
    }

    @Test func supersededRefreshCannotReplaceProgressOrError() async throws {
        let source = ControlledHealthDataSource()
        let model = model(source)
        try await waitUntil { source.reads.count == 3 }
        let ring = model.rings!.first
        var changed = ring.configuration
        changed.maxValue = 200
        ring.update(config: changed)
        try await waitUntil { source.reads.count == 4 }
        #expect(source.reads.count == 4)
        source.reads[3].complete(.success(80))
        try await waitUntil { !ring.isRefreshing }
        source.reads[0].complete(.failure(HealthDataError.noSamples))
        try await settle()
        #expect(ring.progress.absolute == 80)
        #expect(ring.progress.maxAbsolute == 200)
        #expect(ring.error == nil)
        #expect(!ring.isRefreshing)
        ring.refresh()
        try await waitUntil { source.reads.count == 5 }
        source.reads[4].complete(.failure(HealthDataError.noSamples))
        try await waitUntil { !ring.isRefreshing }
        #expect(ring.error is HealthDataError)
        #expect(ring.progress.absolute == 80) // Keep last good reading on error.
        source.reads[1...2].forEach { $0.complete(.success(1)) }
    }

    @Test func staleAuthorizationCannotRefreshReplacementConfiguration() async throws {
        let source = ControlledHealthDataSource()
        let model = model(source, authorize: true)
        try await settle()
        model.updateProviders()
        try await settle()
        #expect(source.permissions.count == 2)
        source.permissions[0](.failure(HealthDataError.noSamples))
        source.permissions[1](.success(false))
        try await settle()
        #expect(model.showingAlert)
        #expect(model.authorizationError == nil)
        #expect(source.reads.count == 6)
        source.reads.forEach { $0.complete(.success(1)) }
    }

    @Test func cancellationStopsOnlyTheOwningSnapshotQueries() async throws {
        let source = CancellableHealthDataSource()
        let persistence = UserDefaultsConfigurationPersistence(userDefaults: UserDefaults(suiteName: "CancelTests.\(UUID())")!)
        var model: AnyRingViewModel? = AnyRingViewModel(persistence: persistence, dataSource: source, requestAuthorization: false)
        try await settle()
        let first = Task { [model = model!] in try await model.getSnapshots() }
        let second = Task { [model = model!] in try await model.getSnapshots() }
        defer { first.cancel(); second.cancel() }
        try await waitUntil { source.activeReads == 9 }
        #expect(source.activeReads == 9)
        first.cancel()
        do { _ = try await first.value; Issue.record("Cancelled snapshot returned progress") }
        catch { #expect(error is CancellationError) }
        #expect(source.cancelledReads == 3)
        #expect(source.activeReads == 6)
        second.cancel()
        do { _ = try await second.value; Issue.record("Cancelled snapshot returned progress") }
        catch { #expect(error is CancellationError) }
        #expect(source.activeReads == 3)
        model = nil
        try await waitUntil { source.activeReads == 0 }
        #expect(source.activeReads == 0)
        #expect(source.cancelledReads == 9)
    }

    @Test func providerPassesCalendarWindowAndRejectsAlreadyCancelledRead() async throws {
        let source = ControlledHealthDataSource()
        let config = UserDefaultsConfigurationPersistence.defaultConfig.configs[0]
        let provider = HealthKitProvider(dataSource: source, config: config, configPersistence: MockConfigurationPersistence())
        let task = Task { try await provider.calculateProgress(providerConfig: config, globalConfig: GlobalConfiguration(days: 7)) }
        try await settle()
        let read = try #require(source.reads.first)
        let expected = Calendar.current.startOfDay(for: Calendar.current.date(byAdding: .day, value: -6, to: read.end)!)
        #expect(read.start == expected)
        read.complete(.success(42))
        #expect(try await task.value.absolute == 42)
        let cancelled = Task { try await provider.calculateProgress(providerConfig: config, globalConfig: .Default) }
        cancelled.cancel()
        do { _ = try await cancelled.value; Issue.record("Cancelled read returned progress") }
        catch { #expect(error is CancellationError) }
        #expect(source.reads.count == 1)
    }

    @Test func snapshotRetainsConfigurationAtRequestStart() async throws {
        let source = ControlledHealthDataSource()
        let model = model(source)
        try await settle()
        let original = model.config.configs[0].appearance
        var result: RingWrapper<RingSnapshot>?
        let snapshot = Task { result = try await model.getSnapshots() }
        try await settle()
        var changed = model.rings!.first.configuration
        changed.appearance.mainColor = CodableColor(.purple)
        changed.maxValue = 999
        model.rings!.first.update(config: changed)
        try await settle()
        source.reads.forEach { $0.complete(.success(42)) }
        try await settle()
        try await snapshot.value
        #expect(result?.first.mainColor.red == original.mainColor.red)
        #expect(result?.first.mainColor.green == original.mainColor.green)
        #expect(result?.first.mainColor.blue == original.mainColor.blue)
        #expect(model.persistence.restore()?.configs[0].maxValue == 999)
    }
}

import WatchConnectivity

@MainActor
private final class FakeWatchTransport: WatchConnectivityTransport {
    var isSupported = true
    var activationState = WCSessionActivationState.notActivated
    var isReachable = false
    var isWatchAppInstalled = true
    var isPaired = true
    var receivedApplicationContext: [String: Any] = [:]
    var contexts: [[String: Any]] = []
    var messages: [[String: Any]] = []
    var backgroundSnapshots: [[String: Any]] = []
    var activations = 0
    var failsContext = false
    var errorHandler: (@Sendable (Error) -> Void)?
    weak var delegate: (any WCSessionDelegate)?
    weak var peer: WatchConnectivityCoordinator?
    func configure(delegate: any WCSessionDelegate) { self.delegate = delegate }
    func activate() { activations += 1 }
    func updateApplicationContext(_ context: [String: Any]) throws {
        if failsContext { throw CocoaError(.fileWriteUnknown) }
        contexts.append(context)
    }
    func queueBackgroundSnapshot(_ payload: [String: Any]) { backgroundSnapshots.append(payload) }
    func sendMessage(_ message: [String: Any], replyHandler: (@Sendable ([String: Any]) -> Void)?, errorHandler: (@Sendable (Error) -> Void)?) {
        messages.append(message)
        self.errorHandler = errorHandler
        if let peer {
            if let replyHandler { peer.session(.default, didReceiveMessage: message, replyHandler: replyHandler) }
            else { peer.session(.default, didReceiveMessage: message) }
        }
    }
}

@Suite @MainActor
struct WatchSyncTests {
    private func store() -> UserDefaultsConfigurationPersistence {
        UserDefaultsConfigurationPersistence(userDefaults: UserDefaults(suiteName: "WatchSyncTests.\(UUID().uuidString)")!)
    }

    private func payload(_ config: AnyRingConfig, revision: Double) throws -> [String: Any] {
        ["snapshot": try JSONEncoder().encode(ConfigurationSnapshot(config: config, revision: revision))]
    }

    @Test func phoneRetainsLatestEditBeforeActivation() throws {
        let transport = FakeWatchTransport()
        let sync = WatchConnectivityCoordinator(persistence: store(), transport: transport, role: .phone) { _ in }
        sync.start()
        var config = UserDefaultsConfigurationPersistence.defaultConfig
        config.global.days = 5; sync.publish(config)
        config.global.days = 7; sync.publish(config)
        #expect(transport.contexts.isEmpty)
        transport.activationState = .activated
        sync.activationCompleted()
        let received = try JSONDecoder().decode(ConfigurationSnapshot.self, from: transport.contexts.last!["snapshot"] as! Data)
        #expect(received.config.global.days == 7)
        #expect(transport.backgroundSnapshots.count == 1)
    }

    @Test func phoneQueuesUpdatesWhenWatchIsNotReachable() {
        let transport = FakeWatchTransport(); transport.activationState = .activated
        let sync = WatchConnectivityCoordinator(persistence: store(), transport: transport, role: .phone) { _ in }
        sync.start()
        #expect(transport.contexts.count == 1)
        #expect(transport.messages.isEmpty)
        transport.isReachable = true
        sync.refresh()
        #expect(transport.messages.count == 1)
        #expect(transport.backgroundSnapshots.count == 1)
        var changed = UserDefaultsConfigurationPersistence.defaultConfig; changed.global.days = 7
        sync.publish(changed)
        #expect(transport.backgroundSnapshots.count == 2)
    }

    @Test func activationAfterWatchInstallationReplaysLatestSettings() {
        let transport = FakeWatchTransport(); transport.activationState = .activated; transport.isWatchAppInstalled = false
        let sync = WatchConnectivityCoordinator(persistence: store(), transport: transport, role: .phone) { _ in }
        sync.start()
        #expect(transport.contexts.isEmpty)
        transport.isWatchAppInstalled = true
        sync.refresh()
        #expect(transport.contexts.count == 1)
    }

    @Test func failedContextSendIsRetried() {
        let transport = FakeWatchTransport(); transport.activationState = .activated; transport.failsContext = true
        let sync = WatchConnectivityCoordinator(persistence: store(), transport: transport, role: .phone) { _ in }
        sync.start()
        #expect(transport.contexts.isEmpty)
        transport.failsContext = false; sync.refresh()
        #expect(transport.contexts.count == 1)
    }

    @Test func offlineColdLaunchAppliesCachedContextBeforeAnyViewAppears() throws {
        let persistence = store()
        let model = AnyRingViewModel(persistence: persistence, dataSource: MockHealthKitDataSource(), requestAuthorization: false)
        var changed = model.config; changed.global.days = 7
        let transport = FakeWatchTransport(); transport.activationState = .activated
        transport.receivedApplicationContext = try payload(changed, revision: 200)
        let sync = WatchConnectivityCoordinator(persistence: persistence, transport: transport, role: .watch) { model.apply($0) }
        sync.start()
        #expect(model.globalConfig.days == 7)
        #expect(model.persistence.restoreSnapshot()?.revision == 200)
        #expect(transport.messages.isEmpty)
    }

    @Test func foregroundAndReachabilityRequestLatestSettings() {
        let transport = FakeWatchTransport(); transport.activationState = .activated
        let sync = WatchConnectivityCoordinator(persistence: store(), transport: transport, role: .watch) { _ in }
        sync.start()
        #expect(transport.messages.isEmpty)
        transport.isReachable = true; sync.refresh()
        #expect(transport.messages.count == 1)
        sync.refresh()
        #expect(transport.messages.count == 1) // Concurrent refresh requests coalesce.
    }

    @Test func staleBackgroundContextCannotUndoNewerMessage() throws {
        let persistence = store()
        var config = UserDefaultsConfigurationPersistence.defaultConfig; config.global.days = 7
        let transport = FakeWatchTransport(); transport.activationState = .activated
        let sync = WatchConnectivityCoordinator(persistence: persistence, transport: transport, role: .watch) { persistence.persist(snapshot: $0) }
        let latest = try payload(config, revision: 300)
        sync.accept(snapshotData: latest["snapshot"] as? Data, legacyConfig: nil)
        transport.receivedApplicationContext = try payload(UserDefaultsConfigurationPersistence.defaultConfig, revision: 200)
        sync.start()
        #expect(persistence.restore()?.global.days == 7)
    }

    @Test func malformedPayloadDoesNotReplaceSavedSettings() {
        let persistence = store()
        let config = UserDefaultsConfigurationPersistence.defaultConfig
        persistence.persist(snapshot: ConfigurationSnapshot(config: config, revision: 200))
        let sync = WatchConnectivityCoordinator(persistence: persistence, transport: FakeWatchTransport(), role: .watch) { persistence.persist(snapshot: $0) }
        sync.accept(snapshotData: Data("broken json".utf8), legacyConfig: nil)
        #expect(persistence.restore() == config)
        #expect(persistence.restoreSnapshot()?.revision == 200)
    }
}

@Suite @MainActor
struct HealthDataRegressionTests {
    @Test func widgetMissingHealthSamplesAreUnavailableRatherThanZero() {
        #expect(throws: HealthDataError.self) {
            try DeviceHealthKitDataSource.quantityValue(nil, unit: .count(), requireSamples: true)
        }
        #expect((try? DeviceHealthKitDataSource.quantityValue(HKQuantity(unit: .count(), doubleValue: 0),
                                                           unit: .count(), requireSamples: true)) == 0)
    }

    @Test func incompatibleUnitsReturnAnErrorInsteadOfAnObjectiveCException() {
        let quantity = HKQuantity(unit: .kilocalorie(), doubleValue: 200)
        #expect(throws: HealthDataError.self) { try DeviceHealthKitDataSource.quantityValue(quantity, unit: .gram()) }
        #expect((try? DeviceHealthKitDataSource.quantityValue(quantity, unit: .kilocalorie())) == 200)
    }

    @Test func invalidLegacyVO2SettingsAreMigrated() throws {
        var config = UserDefaultsConfigurationPersistence.defaultConfig
        var ring = config.configs[0] as! HealthKitProvider.Configuration
        ring.healthKitParams = vo2Max
        ring.healthKitParams.units = .count
        ring.healthKitParams.aggregation = .sum
        config.configs[0] = ring
        let decoded = try JSONDecoder().decode(AnyRingConfig.self, from: JSONEncoder().encode(config))
        let migrated = decoded.configs[0] as! HealthKitProvider.Configuration
        #expect(migrated.healthKitParams.units == .oxygenUptake)
        #expect(migrated.healthKitParams.aggregation == .avg)
    }

    @Test func compatibilityPayloadStillUsesArchivedColors() throws {
        let config = UserDefaultsConfigurationPersistence.defaultConfig
        let encoder = JSONEncoder(); encoder.userInfo[.legacyColorArchive] = true
        let data = try encoder.encode(config)
        let object = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        let first = object["first"] as! [String: Any]
        let appearance = first["appearance"] as! [String: Any]
        #expect(appearance["mainColor"] is String)
        #expect(try JSONDecoder().decode(AnyRingConfig.self, from: data) == config)
    }
}

@Suite @MainActor
struct VisualizationAndSyncReceiptTests {
    private func store() -> UserDefaultsConfigurationPersistence {
        UserDefaultsConfigurationPersistence(userDefaults: UserDefaults(suiteName: "VisualizationTests.\(UUID().uuidString)")!)
    }

    @Test func oldConfigurationsDefaultToRoundedCorners() throws {
        let data = try JSONEncoder().encode(UserDefaultsConfigurationPersistence.defaultConfig)
        var object = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        object["global"] = ["days": 5]
        let decoded = try JSONDecoder().decode(AnyRingConfig.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(decoded.global.days == 5)
        #expect(decoded.global.shape == .roundedSquare)
    }

    @Test func everyContourIsClosedFiniteAndBounded() {
        let bounds = CGRect(x: 7, y: 11, width: 180, height: 180)
        for shape in RingShape.allCases {
            let contour = RingContour(shape: shape, rect: bounds)
            #expect(contour.length > 0)
            #expect(contour.points.first == contour.points.last)
            #expect(contour.points.allSatisfy { point in
                point.x.isFinite && point.y.isFinite && point.x >= bounds.minX - 0.001 && point.x <= bounds.maxX + 0.001 &&
                point.y >= bounds.minY - 0.001 && point.y <= bounds.maxY + 0.001
            })
            #expect(contour.point(at: .infinity) == contour.points.first)
            #expect(contour.point(at: -1) == contour.points.first)
            #expect(contour.point(at: 1) == contour.points.last)
        }
    }

    @Test func shapeEditIsPersistedPublishedAndAppliedOnWatch() throws {
        let model = AnyRingViewModel(persistence: store(), dataSource: MockHealthKitDataSource(), requestAuthorization: false)
        var published: AnyRingConfig?
        model.onConfigurationChanged = { published = $0 }
        model.updateShape(.heart)
        #expect(model.globalConfig.shape == .heart)
        #expect(model.persistence.restore()?.global.shape == .heart)
        #expect(published?.global.shape == .heart)
        let snapshot = model.persistence.restoreSnapshot()!
        let decoded = try JSONDecoder().decode(ConfigurationSnapshot.self, from: JSONEncoder().encode(snapshot))
        let watch = AnyRingViewModel(persistence: store(), dataSource: MockHealthKitDataSource(), requestAuthorization: false)
        watch.apply(decoded)
        #expect(watch.globalConfig.shape == .heart)
    }

    @Test func allShapeChoicesSurviveConfigurationRoundTrip() throws {
        for shape in RingShape.allCases {
            var config = UserDefaultsConfigurationPersistence.defaultConfig
            config.global.shape = shape
            #expect(try JSONDecoder().decode(AnyRingConfig.self, from: JSONEncoder().encode(config)).global.shape == shape)
        }
    }

    @Test func compactOverviewKeepsConfiguredGoalAndBaselineDistinct() async throws {
        var config = HealthKitProvider.Configuration(ring: .first, healthKitParams: hrConfiguration,
            appearance: RingAppearance(mainColor: .init(.red)), customName: "Пульс 🫀")
        config.minValue = 42
        config.maxValue = 80
        let ring = HealthKitProvider(dataSource: MockHealthKitDataSource(), config: config,
            configPersistence: store()).viewModel(globalConfig: .Default)
        for _ in 0..<100 where ring.isRefreshing { try await Task.sleep(for: .milliseconds(10)) }
        #expect(!ring.isRefreshing)
        #expect(ring.name == "Пульс 🫀")
        #expect("\(ring.valueText) / \(ring.targetText) \(ring.units)" == "55 / 42 bpm")
        #expect(ring.overviewAccessibilityValue.contains("Goal ≤ 42 bpm"))
        #expect(ring.overviewAccessibilityValue.contains("Lower is better"))
        #expect(ring.overviewAccessibilityValue.contains("From 80 bpm"))
        #expect(ring.configuration.minValue == 42)
        #expect(ring.configuration.maxValue == 80)

        for metric in WorkoutZoneMetric.allCases {
            config.selectWorkoutMetric(metric)
            config.maxValue = 45.75
            let workout = HealthKitProvider(dataSource: MockHealthKitDataSource(), config: config,
                configPersistence: store()).viewModel(globalConfig: .Default)
            #expect(workout.targetText == 45.75.formatted(.number.precision(.fractionLength(0...1))))
            #expect(workout.units == "min")
            #expect(!workout.isReversed)
            #expect(workout.overviewAccessibilityValue.contains("Higher is better"))
        }
    }

    @Test func reversedGoalsAndUnitsUseReadableLabels() {
        let persistence = store()
        let source = MockHealthKitDataSource()
        let reversed = HealthKitProvider.Configuration(ring: .first, healthKitParams: hrConfiguration, appearance: RingAppearance(mainColor: .init(.red)))
        let ring = HealthKitProvider(dataSource: source, config: reversed, configPersistence: persistence).viewModel(globalConfig: .Default)
        #expect(ring.direction == "Lower is better")
        #expect(ring.goalText == "≤ 30 bpm")
        #expect(ring.startingValueText == "From 200 bpm")
        #expect(HKUnitCodable.kilocalorie.displaySymbol(for: .activeEnergyBurned) == "kcal")
        #expect(HKUnitCodable.millisecond.displaySymbol(for: .heartRateVariabilitySDNN) == "ms")
        #expect(HKUnitCodable.count.displaySymbol(for: .stepCount) == "steps")
    }

    @Test func offlineCacheDoesNotPretendToBeANewSync() throws {
        let persistence = store()
        let previousSync = Date(timeIntervalSince1970: 100)
        persistence.persistLastSyncDate(previousSync)
        let transport = FakeWatchTransport(); transport.activationState = .activated
        let snapshot = ConfigurationSnapshot(config: UserDefaultsConfigurationPersistence.defaultConfig, revision: 500)
        transport.receivedApplicationContext = ["snapshot": try JSONEncoder().encode(snapshot)]
        let sync = WatchConnectivityCoordinator(persistence: persistence, transport: transport, role: .watch) { persistence.persist(snapshot: $0) }
        sync.start()
        #expect(sync.lastSyncDate == previousSync)
        let beforeDelivery = Date()
        sync.accept(snapshotData: try JSONEncoder().encode(snapshot), legacyConfig: nil)
        #expect(sync.lastSyncDate! >= beforeDelivery)
        #expect(sync.lastSyncDate == persistence.restoreLastSyncDate())
    }

    @Test func phoneOnlyRecordsAcknowledgementForItsCurrentSettings() {
        let persistence = store()
        let transport = FakeWatchTransport(); transport.activationState = .activated
        let sync = WatchConnectivityCoordinator(persistence: persistence, transport: transport, role: .phone) { _ in }
        sync.start()
        #expect(sync.lastSyncDate == nil)
        let current = persistence.restoreSnapshot()!.revision
        sync.recordAcknowledgement(revision: current - 1)
        #expect(sync.lastSyncDate == nil)
        sync.recordAcknowledgement(revision: current)
        let date = sync.lastSyncDate
        #expect(date != nil)
        #expect(persistence.restoreLastSyncDate() == date)
        let relaunched = WatchConnectivityCoordinator(persistence: persistence, transport: transport, role: .phone) { _ in }
        #expect(relaunched.lastSyncDate == date)
        var changed = UserDefaultsConfigurationPersistence.defaultConfig; changed.global.shape = .circle
        sync.publish(changed)
        sync.recordAcknowledgement(revision: current)
        #expect(sync.lastSyncDate == date)
    }
}


@Suite @MainActor
struct LiveSyncReceiptTests {
    @Test func liveDeliveryAppliesSettingsAndConfirmsBothHeaders() async throws {
        let phoneStore = UserDefaultsConfigurationPersistence(userDefaults: UserDefaults(suiteName: "Receipt.phone.\(UUID().uuidString)")!)
        let watchStore = UserDefaultsConfigurationPersistence(userDefaults: UserDefaults(suiteName: "Receipt.watch.\(UUID().uuidString)")!)
        let phoneTransport = FakeWatchTransport(), watchTransport = FakeWatchTransport()
        phoneTransport.activationState = .activated; watchTransport.activationState = .activated
        phoneTransport.isReachable = true; watchTransport.isReachable = true
        let model = AnyRingViewModel(persistence: watchStore, dataSource: MockHealthKitDataSource(), requestAuthorization: false)
        let phone = WatchConnectivityCoordinator(persistence: phoneStore, transport: phoneTransport, role: .phone) { _ in }
        let watch = WatchConnectivityCoordinator(persistence: watchStore, transport: watchTransport, role: .watch) { model.apply($0) }
        phoneTransport.peer = watch; watchTransport.peer = phone
        phone.start(); watch.start()
        for _ in 0..<100 {
            if phone.lastSyncDate != nil && watch.lastSyncDate != nil { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(phone.lastSyncDate != nil)
        #expect(watch.lastSyncDate != nil)
        var latest = phoneStore.restore()!
        latest.global.shape = .star
        phone.publish(latest)
        for _ in 0..<100 {
            if model.globalConfig.shape == .star { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(model.globalConfig.shape == .star)
        #expect(watchStore.restore()?.global.shape == .star)
    }
}

@Suite @MainActor
struct GlowStyleTests {
    @Test func variantsPreserveOpaqueTubeAndTipPixelsAcrossShapesAndLaps() throws {
        for size in [CGFloat(44), 160, 300] {
            for shape in RingShape.allCases {
                let width = size / (shape.isPointed ? 20 : 12)
                let inset = width / 2 + 0.5
                let contour = RingContour(shape: shape, rect: CGRect(x: inset, y: inset,
                    width: size - 2 * inset, height: size - 2 * inset))
                for progress in [0.001, 0.5, 0.999, 1, 1.2, 2.5] {
                    func pixels(_ glow: RingGlowStyle?) throws -> [UInt8] {
                        let snapshot = RingSnapshot(progress: progress, mainColor: CodableColor(.purple), gradient: true,
                            secondaryColor: CodableColor(Color(hex: 0x834395)), outerGlow: glow != nil, glowStyle: glow)
                        let renderer = ImageRenderer(content: RingDrawing(snapshot: snapshot, kind: shape,
                            lineWidth: width, progress: progress, simplified: size == 44)
                            .frame(width: size, height: size).padding(24))
                        renderer.scale = 2
                        let image = try #require(renderer.cgImage)
                        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
                        try bytes.withUnsafeMutableBytes { buffer in
                            let context = try #require(CGContext(data: buffer.baseAddress, width: image.width, height: image.height,
                                bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
                        }
                        return bytes
                    }
                    let off = try pixels(nil)
                    for style in [RingGlowStyle.softBloom, .focusedRim, .ambient] {
                        let on = try pixels(style)
                        let side = Int((size + 48) * 2)
                        var opaqueSamples = 0
                        for position in [0.1 * min(progress, 1), 0.5 * min(progress, 1), 0.9 * min(progress, 1), RingProgress(progress).head] {
                            let point = contour.point(at: position)
                            let x = Int((24 + point.x) * 2), y = Int((24 + point.y) * 2)
                            let index = (y * side + x) * 4
                            // A subpixel butt endpoint may be translucent: the halo correctly
                            // shows through its antialiasing. Compare only genuinely opaque tube.
                            guard off[index + 3] == 255 else { continue }
                            opaqueSamples += 1
                            for channel in 0..<3 {
                                #expect(abs(Int(off[index + channel]) - Int(on[index + channel])) <= 2,
                                    "Halo must not repaint the tube or tip: \(style), \(shape), \(size), \(progress)")
                            }
                        }
                        if progress > 0.01 { #expect(opaqueSamples >= 1) }
                    }
                }
            }
        }
    }

    @Test func newStylesHonorAlwaysOn() throws {
        for style in [RingGlowStyle.softBloom, .focusedRim, .ambient] {
            func image(glow: Bool, reduced: Bool) throws -> Data {
                let snapshot = RingSnapshot(progress: 0.65, mainColor: CodableColor(.purple), outerGlow: glow, glowStyle: style)
                let renderer = ImageRenderer(content: RingDrawing(snapshot: snapshot, kind: .circle,
                    lineWidth: 12, progress: 0.65).frame(width: 140, height: 140).padding(24).background(.black)
                    .environment(\.isLuminanceReduced, reduced))
                return try #require(renderer.uiImage?.pngData())
            }
            let off = try image(glow: false, reduced: false)
            #expect(try image(glow: true, reduced: true) == off)
        }
    }

    @Test func legacyArchivesAndOlderReadersKeepExplicitChoices() throws {
        struct LegacyAppearance: Codable {
            var mainColor: CodableColor
            var gradient: Bool
            var secondaryColor: CodableColor?
            var outerGlow: Bool
            var innerGlow: Bool
        }
        let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
        for outer in [false, true] {
            for inner in [false, true] {
                let legacy = LegacyAppearance(mainColor: CodableColor(.mint), gradient: false,
                    secondaryColor: nil, outerGlow: outer, innerGlow: inner)
                let bytes = try encoder.encode(legacy)
                var restored = try JSONDecoder().decode(RingAppearance.self, from: bytes)
                #expect(restored.glowStyle == nil)
                #expect(try encoder.encode(restored) == bytes)
                restored.glowStyle = .focusedRim
                let oldReader = try JSONDecoder().decode(LegacyAppearance.self, from: encoder.encode(restored))
                #expect(oldReader.outerGlow == outer)
                #expect(oldReader.innerGlow == inner)
                #expect(!oldReader.gradient)
            }
        }
        let oldSnapshot = RingSnapshot(progress: 1.2, mainColor: CodableColor(.mint), outerGlow: false)
        let bytes = try encoder.encode(oldSnapshot)
        #expect(try encoder.encode(JSONDecoder().decode(RingSnapshot.self, from: bytes)) == bytes)
        #expect(try JSONDecoder().decode(RingGlowStyle.self, from: Data("\"future-style\"".utf8)) == .classic)
    }

    @Test func majorityPaletteDefaultsAreSubtleAndExplicit() throws {
        let flat = Set(["Graphite", "Terracotta", "Classic", "Sea Glass", "Rose Quartz"])
        #expect(RingPalette.all.count == 18)
        for palette in RingPalette.all {
            for ring in palette.snapshots.list {
                let enabled = !flat.contains(palette.name)
                #expect(ring.gradient == enabled, "\(palette.name)")
                #expect(ring.outerGlow == enabled, "\(palette.name)")
                #expect(!ring.innerGlow)
                if enabled {
                    #expect(ring.glowStyle != nil)
                    let second = try #require(ring.secondaryColor)
                    #expect(abs(ring.mainColor.red - second.red) <= 0.15)
                    #expect(abs(ring.mainColor.green - second.green) <= 0.15)
                    #expect(abs(ring.mainColor.blue - second.blue) <= 0.15)
                    #expect(second.alpha == ring.mainColor.alpha)
                }
            }
        }
    }

    @Test func styleFlowsThroughSelectionCacheAndColdSavedRestoration() async throws {
        let suite = "GlowPersistence.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = UserDefaultsConfigurationPersistence(userDefaults: defaults)
        let model = AnyRingViewModel(persistence: store, dataSource: MockHealthKitDataSource(), requestAuthorization: false)
        let original = model.config
        let ring = try #require(model.rings?.first)
        var snapshot = ring.snapshot(); snapshot.glowStyle = .ambient; snapshot.outerGlow = false
        ring.updateFromSnapshot(snapshot: snapshot)
        #expect(ring.configuration.appearance.glowStyle == .ambient)
        #expect(ring.snapshot().glowStyle == .ambient)
        let snapshots = try await model.getSnapshots()
        #expect(snapshots.first.glowStyle == .ambient)
        let readingDate = Date(timeIntervalSince1970: 1_700_000_000)
        store.widgetCache.store(lastSnapshot: snapshots, config: model.config, date: readingDate)
        let cached = try #require(SimpleCache(storage: defaults).restoreReading(config: model.config))
        #expect(cached.rings.first?.glowStyle == .ambient)
        #expect(cached.rings.first?.outerGlow == false)
        #expect(cached.date == readingDate)
        #expect(!ring.snapshot().outerGlow)
        let saved = try model.saveConfiguration(named: "Explicit off")
        ring.updateFromSnapshot(snapshot: RingPalette.all[0].snapshots.first)
        try model.selectConfiguration(id: saved.id)
        let cold = AnyRingViewModel(persistence: UserDefaultsConfigurationPersistence(userDefaults: defaults), dataSource: MockHealthKitDataSource(), requestAuthorization: false)
        #expect(cold.config == saved.config)
        #expect(cold.config.configs[0].appearance.glowStyle == .ambient)
        #expect(!cold.config.configs[0].appearance.outerGlow)
        #expect(cold.config.configs[0].maxValue == original.configs[0].maxValue)
        let restoredSource = try #require(cold.config.configs[0] as? HealthKitProvider.Configuration)
        let originalSource = try #require(original.configs[0] as? HealthKitProvider.Configuration)
        #expect(restoredSource.healthKitParams == originalSource.healthKitParams)
        var readingSettings = cold.config
        readingSettings.configs[0].appearance = original.configs[0].appearance
        #expect(readingSettings == original)
    }

    @Test func variantsHaveDistinctControlledHalos() throws {
        for dark in [false, true] {
            for size in [CGFloat(44), 160, 300] {
                var images: [Data] = []
                for style in RingGlowStyle.allCases {
                    let snapshot = RingSnapshot(progress: 0.65, mainColor: CodableColor(Color(hex: 0x6D5EF5)),
                        outerGlow: true, glowStyle: style)
                    let renderer = ImageRenderer(content: RingDrawing(snapshot: snapshot, kind: .roundedSquare,
                        lineWidth: size / 12, progress: 0.65, simplified: size == 44)
                        .frame(width: size, height: size).padding(24)
                        .background(dark ? Color.black : Color.white))
                    renderer.scale = 3
                    images.append(try #require(renderer.uiImage?.pngData()))
                }
                #expect(Set(images).count == 4, "Classic and three new halos must be visually distinct at \(size)pt")
                let sheet = HStack(spacing: 16) {
                    ForEach(0..<5) { index in
                        VStack {
                            Text(index == 0 ? "Off" : RingGlowStyle.allCases[index - 1].name).font(.caption)
                            let snapshot = RingSnapshot(progress: 0.65, mainColor: CodableColor(Color(hex: 0x6D5EF5)),
                                gradient: true, secondaryColor: CodableColor(Color(hex: 0x5E50E0)),
                                outerGlow: index != 0, glowStyle: index == 0 ? nil : RingGlowStyle.allCases[index - 1])
                            RingDrawing(snapshot: snapshot, kind: .roundedSquare, lineWidth: size / 12,
                                progress: 0.65, simplified: size == 44).frame(width: size, height: size).padding(24)
                        }
                    }
                }.padding(16).foregroundStyle(dark ? .white : .black).background(dark ? Color.black : Color.white)
                let renderer = ImageRenderer(content: sheet); renderer.scale = 3
                Attachment.record(try #require(renderer.uiImage), named: "Variants \(size) \(dark ? "dark" : "light")", as: .png)
            }
        }
    }
    @Test func explicitStyleSurvivesAppearanceAndSnapshotEncoding() throws {
        for style in ["softBloom", "focusedRim", "ambient"] {
            let appearance = RingAppearance(mainColor: CodableColor(.mint), outerGlow: false)
            var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(appearance)) as? [String: Any])
            object["glowStyle"] = style
            let decoded = try JSONDecoder().decode(RingAppearance.self, from: JSONSerialization.data(withJSONObject: object))
            let encoded = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(decoded)) as? [String: Any])
            #expect(encoded["glowStyle"] as? String == style)
            #expect(decoded.outerGlow == false)
            let snapshot = RingSnapshot(progress: 0.65, mainColor: appearance.mainColor, outerGlow: false)
            object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(snapshot)) as? [String: Any])
            object["glowStyle"] = style
            let restored = try JSONDecoder().decode(RingSnapshot.self, from: JSONSerialization.data(withJSONObject: object))
            let result = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(restored)) as? [String: Any])
            #expect(result["glowStyle"] as? String == style)
            #expect(restored.outerGlow == false)
        }
    }
}

@Suite @MainActor
struct RingRenderingTests {
    @Test func glowDiagnosticMatrix() throws {
        for shape in RingShape.allCases {
            for dark in [false, true] {
                let pixels = try (0..<4).map { mode -> Data in
                    let snapshot = RingSnapshot(progress: 0.65, mainColor: CodableColor(Color(hex: 0x9DDFD3)),
                        outerGlow: mode == 1 || mode == 3, innerGlow: mode >= 2)
                    let renderer = ImageRenderer(content: RingDrawing(snapshot: snapshot, kind: shape,
                        lineWidth: 16, progress: 0.65).frame(width: 160, height: 160).padding(24)
                        .background(dark ? Color.black : Color.white))
                    renderer.scale = 2
                    return try #require(renderer.uiImage?.pngData())
                }
                #expect(Set(pixels).count == 4, "Off, outer, inner and combined effects must render differently for \(shape) on \(dark ? "dark" : "light")")
                let sheet = HStack(spacing: 16) {
                    ForEach(0..<4) { mode in
                        VStack {
                            Text(["Off", "Outer", "Inner", "Both"][mode]).font(.caption)
                            let snapshot = RingSnapshot(progress: 0.65, mainColor: CodableColor(Color(hex: 0x9DDFD3)), outerGlow: mode == 1 || mode == 3, innerGlow: mode >= 2)
                            RingDrawing(snapshot: snapshot, kind: shape, lineWidth: 16, progress: 0.65)
                                .frame(width: 160, height: 160).padding(24)
                        }
                    }
                }.padding(16).foregroundStyle(dark ? .white : .black).background(dark ? Color.black : Color.white)
                let renderer = ImageRenderer(content: sheet)
                renderer.scale = 2
                Attachment.record(try #require(renderer.uiImage), named: "Glow diagnostic \(shape.rawValue) \(dark ? "dark" : "light")", as: .png)
            }
        }
    }
    @Test func circularComplicationsKeepEveryShapeInsideTheWatchFaceMask() throws {
        let rings = RingWrapper([
            RingSnapshot(progress: 1, mainColor: CodableColor(.green)),
            RingSnapshot(progress: 1, mainColor: CodableColor(.pink)),
            RingSnapshot(progress: 1, mainColor: CodableColor(.yellow))
        ])
        for diameter in [CGFloat(32), 44] {
            for shape in RingShape.allCases {
                let graphic = CircularRingGraphic(diameter: diameter, rings: rings, shape: shape)
                func pixels(clipped: Bool) throws -> [UInt8] {
                    let content = Group {
                        if clipped { graphic.clipShape(Circle()) }
                        else { graphic }
                    }.padding(10).background(.black)
                    let renderer = ImageRenderer(content: content)
                    renderer.scale = 2
                    let image = try #require(renderer.cgImage)
                    var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
                    try bytes.withUnsafeMutableBytes { buffer in
                        let context = try #require(CGContext(data: buffer.baseAddress, width: image.width, height: image.height,
                            bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
                    }
                    return bytes
                }
                let original = try pixels(clipped: false), masked = try pixels(clipped: true)
                #expect(original.count == masked.count)
                let imageWidth = Int((diameter + 20) * 2)
                var outsideLoss = 0
                var brightestMaskedPixel: UInt8 = 0
                for offset in stride(from: 0, to: original.count, by: 4) {
                    let x = Double((offset / 4) % imageWidth) + 0.5 - Double(imageWidth) / 2
                    let y = Double((offset / 4) / imageWidth) + 0.5 - Double(imageWidth) / 2
                    // At 2× scale, the radius in pixels equals the diameter in points.
                    let outsideCircle = hypot(x, y) >= Double(diameter)
                    for channel in 0..<3 {
                        brightestMaskedPixel = max(brightestMaskedPixel, masked[offset + channel])
                        if outsideCircle {
                            outsideLoss = max(outsideLoss, Int(original[offset + channel]) - Int(masked[offset + channel]))
                        }
                    }
                }
                #expect(outsideLoss <= 8, "The circular mask must not cut off \(shape) rings or their halo at \(diameter) points; lost \(outsideLoss)")
                #expect(brightestMaskedPixel > 200, "The complication still draws its rings")
            }
        }
        let preview = HStack(spacing: 20) {
            VStack(spacing: 12) {
                Text("Before").font(.caption)
                TripleRingView(size: 44, ring1: rings.first, ring2: rings.second, ring3: rings.third, simplified: true)
                    .clipShape(Circle())
            }
            VStack(spacing: 12) {
                Text("Fixed").font(.caption)
                CircularRingGraphic(diameter: 44, rings: rings).clipShape(Circle())
            }
        }.foregroundStyle(.white).padding(20).background(.black)
        let renderer = ImageRenderer(content: preview)
        renderer.scale = 4
        Attachment.record(UIImage(cgImage: try #require(renderer.cgImage)), named: "Circular complication comparison", as: .png)
    }

    @Test func endpointShadingJoinsTheBodyWithoutAnInternalDiscRim() throws {
        // A constant-color tube isolates cap lighting/compositing from the palette gradient.
        let snapshot = RingSnapshot(progress: 0.5, mainColor: CodableColor(Color(red: 0.8, green: 0.4, blue: 0.2)), outerGlow: false)
        let renderer = ImageRenderer(content: RingDrawing(snapshot: snapshot, kind: .roundedSquare, lineWidth: 24, progress: 0.5)
            .frame(width: 200, height: 200).padding(30).background(.white))
        renderer.scale = 4
        let image = try #require(renderer.cgImage)
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        try bytes.withUnsafeMutableBytes { buffer in
            let context = try #require(CGContext(data: buffer.baseAddress, width: image.width, height: image.height,
                bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        // Head is (130,217.5); completed body is to its right. Scan well inside the tube,
        // including the old disc's trailing rim, not the intended leading edge or track.
        var worst = 0
        for y in 858...882 {
            for x in 528...600 {
                for channel in 0..<3 {
                    let offset = (y * image.width + x) * 4 + channel
                    worst = max(worst, abs(Int(bytes[offset]) - Int(bytes[offset + 4])))
                }
            }
        }
        #expect(worst <= 4, "No detached cap rim inside the filled tube; adjacent-pixel jump: \(worst)")
        Attachment.record(UIImage(cgImage: image), named: "Synthetic endpoint continuity", as: .png)
    }

    @Test func gradientEndpointHasNoStraightColorResetInsideTheBody() throws {
        for progress in [0.5, 1.5, 2.5] {
        let snapshot = RingSnapshot(progress: progress, mainColor: CodableColor(.orange), gradient: true,
            secondaryColor: CodableColor(Color(red: 0.65, green: 0.29, blue: 0)), outerGlow: false)
        let renderer = ImageRenderer(content: RingDrawing(snapshot: snapshot, kind: .roundedSquare, lineWidth: 24, progress: progress)
            .frame(width: 200, height: 200).padding(30).background(.white))
        renderer.scale = 4
        let image = try #require(renderer.cgImage)
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        try bytes.withUnsafeMutableBytes { buffer in
            let context = try #require(CGContext(data: buffer.baseAddress, width: image.width, height: image.height,
                bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        var worst = 0
        for y in 858...882 {
            for x in 518...600 {
                for channel in 0..<3 {
                    let offset = (y * image.width + x) * 4 + channel
                    worst = max(worst, abs(Int(bytes[offset]) - Int(bytes[offset + 4])))
                }
            }
        }
        #expect(worst <= 4, "Gradient must not reset to secondary color underneath the tip: \(worst)")
        Attachment.record(UIImage(cgImage: image), named: "Synthetic gradient endpoint continuity \(progress)", as: .png)
        }
    }

    @Test func contourEndpointAndTangentStayOnEveryShapeAcrossLaps() {
        for shape in RingShape.allCases {
            let contour = RingContour(shape: shape, rect: CGRect(x: 10, y: 10, width: 160, height: 160))
            for value in [0.0001, 0.01, 0.25, 0.49, 0.5, 0.51, 0.97, 0.999, 1.0, 1.001, 1.5, 2.5] {
                let state = RingProgress(value)
                let endpoint = contour.point(at: state.head)
                let pathEnd = contour.path(to: state.head).currentPoint!
                #expect(hypot(endpoint.x - pathEnd.x, endpoint.y - pathEnd.y) < 0.00001)
                let tangent = contour.tangent(at: state.head)
                #expect(abs(hypot(tangent.x, tangent.y) - 1) < 0.00001)
                let coverageEnd = contour.path(to: state.coverage).currentPoint!
                let expectedEnd = value < 1 ? endpoint : contour.points[0]
                // CoreGraphics paths store Float coordinates even when CGPoint is Double.
                #expect(hypot(coverageEnd.x - expectedEnd.x, coverageEnd.y - expectedEnd.y) < 0.00002)
            }
        }
    }

    @Test func allShapesRenderEndpointBoundariesAtPhoneWatchAndWidgetScales() throws {
        let start = Date(timeIntervalSince1970: 1000)
        let motion = RingMotion(from: 0, to: 1.25, start: start, duration: 1)
        let frames = (0...8).map { motion.value(at: start.addingTimeInterval(Double($0) / 8)) }
        let values = [0.0, 0.0001, 0.01, 0.49, 0.50, 0.51, 0.97, 0.999, 1, 1.001, 1.25, 2.5] + frames
        for shape in RingShape.allCases {
            for size in [CGFloat(44), 140, 300] {
                var previous: Data?
                for (index, progress) in values.enumerated() {
                    let snapshot = RingSnapshot(progress: progress, mainColor: CodableColor(.orange), gradient: true,
                        secondaryColor: CodableColor(.purple), outerGlow: true, innerGlow: true)
                    let content = RingDrawing(snapshot: snapshot, kind: shape, lineWidth: size / (shape.isPointed ? 20 : 12),
                        progress: progress, simplified: size == 44).frame(width: size, height: size).padding(12).background(.white)
                    let renderer = ImageRenderer(content: content)
                    renderer.scale = 2
                    let image = try #require(renderer.uiImage)
                    let pixels = try #require(image.pngData())
                    #expect(image.size.width == size + 24)
                    if index > 12, let previous { #expect(pixels != previous, "Animation actually redraws \(shape) at \(size)pt") }
                    previous = pixels
                }
                let sheet = HStack(spacing: 8) {
                    ForEach([0.0, 0.001, 0.5, 0.97, 1.0, 1.25], id: \.self) { progress in
                        let snapshot = RingSnapshot(progress: progress, mainColor: CodableColor(.orange), gradient: true,
                            secondaryColor: CodableColor(.purple), outerGlow: true, innerGlow: true)
                        RingDrawing(snapshot: snapshot, kind: shape, lineWidth: size / (shape.isPointed ? 20 : 12),
                            progress: progress, simplified: size == 44).frame(width: size, height: size).padding(12)
                    }
                }.background(.white)
                let renderer = ImageRenderer(content: sheet)
                renderer.scale = 2
                Attachment.record(try #require(renderer.uiImage), named: "Synthetic \(shape.rawValue) \(Int(size))pt 0 near0 half near1 1 over1", as: .png)
            }
        }
    }

    @Test func syntheticEndpointBaseline() throws {
        let colors: [Color] = [.pink, .orange, .yellow]
        let values = [0.48, 0.50, 0.97]
        let fixture = ZStack {
            ForEach(0..<3) { index in
                let color = colors[index]
                let snapshot = RingSnapshot(progress: values[index], mainColor: CodableColor(color), gradient: index > 0,
                    secondaryColor: CodableColor(color.darker(by: 20) ?? color), outerGlow: false)
                RingDrawing(snapshot: snapshot, kind: .roundedSquare, lineWidth: 25, progress: values[index])
                    .frame(width: 300 * [1.0, 0.74, 0.48][index], height: 300 * [1.0, 0.74, 0.48][index])
            }
        }.frame(width: 300, height: 300).padding(30).background(.white)
        let renderer = ImageRenderer(content: fixture)
        renderer.scale = 3
        Attachment.record(UIImage(cgImage: try #require(renderer.cgImage)), named: "Synthetic endpoint baseline", as: .png)
    }

    @Test func reappearingDoesNotRestartTheRingSweep() {
        let now = Date(timeIntervalSince1970: 1000)
        let initial = RingMotion.transition(from: nil, to: 0, at: now, delay: 0.1)
        let sweep = RingMotion.transition(from: initial, to: 0.8, at: now.addingTimeInterval(0.05), delay: 0.1)
        #expect(sweep.start == initial.start)
        let halfway = sweep.start.addingTimeInterval(sweep.duration / 2)
        #expect(RingMotion.transition(from: sweep, to: 0.8, at: halfway, delay: 0.1) == sweep)
        let finished = RingMotion.fixed(0.8)
        let returned = RingMotion.transition(from: finished, to: 0.8, at: now.addingTimeInterval(3), delay: 0.1)
        #expect(returned == finished)
        let updated = RingMotion.transition(from: returned, to: 1.1, at: now.addingTimeInterval(4), delay: 0.1)
        #expect(updated.from == 0.8)
        #expect(updated.to == 1.1)
    }

    @Test func motionDrawsIntermediateValuesAndRetargetsWithoutJumping() {
        let start = Date(timeIntervalSince1970: 1_000)
        let sweep = RingMotion(from: 0, to: 1.2, start: start, duration: 1)
        #expect(sweep.value(at: start.addingTimeInterval(-1)) == 0)
        #expect(sweep.value(at: start.addingTimeInterval(0.5)) == 0.6)
        #expect(sweep.value(at: start.addingTimeInterval(1)) == 1.2)
        let halfway = start.addingTimeInterval(0.5)
        let updated = RingMotion.transition(from: sweep, to: 0.3, at: halfway, delay: 0.1)
        #expect(updated.value(at: halfway) == sweep.value(at: halfway))
        #expect(updated.value(at: halfway.addingTimeInterval(0.3)) < 0.6)
        #expect(updated.value(at: halfway.addingTimeInterval(1)) == 0.3)
    }

    @Test func progressBeyondTheGoalKeepsTheRingFilledAndWrapsTheTip() {
        let progress = RingProgress(1.25)
        #expect(progress.coverage == 1)
        #expect(progress.head == 0.25)
        #expect(progress.overflow == 0.25)
        #expect(RingProgress(2).head == 0)
        #expect(RingProgress(2).coverage == 1)
        #expect(RingProgress(Double.greatestFiniteMagnitude).head.isFinite)
        for invalid in [Double.nan, .infinity, -.infinity, -1] {
            #expect(RingProgress(invalid).coverage == 0)
        }
    }

    @Test func gradientEndsAtTheTipAndRemainsContinuousAcrossLaps() {
        let partial = RingProgress(0.6)
        #expect(partial.gradientLocation(at: 0) == 0)
        #expect(partial.gradientLocation(at: 0.3) == 0.5)
        #expect(partial.gradientLocation(at: 0.6) == 1)
        let extraLap = RingProgress(1.25)
        #expect(extraLap.gradientLocation(at: extraLap.head) == 1)
        #expect(extraLap.gradientLocation(at: 0.75) == 0.5)
        #expect(abs(RingProgress(1.999).gradientLocation(at: 0.5) - RingProgress(2).gradientLocation(at: 0.5)) < 0.002)
    }

    @Test func gradientRingsKeepTheirCenterClearAndTheirTipInThePrimaryColor() throws {
        let primary = CodableColor(Color(.sRGB, red: 0, green: 0.8, blue: 1))
        let secondary = CodableColor(Color(.sRGB, red: 0.8, green: 0, blue: 0.5))
        let snapshot = RingSnapshot(progress: 0.63, mainColor: primary, gradient: true,
                                    secondaryColor: secondary, outerGlow: true, innerGlow: true)
        for shape in RingShape.allCases {
            let renderer = ImageRenderer(content:
                RingDrawing(snapshot: snapshot, kind: shape, lineWidth: 12, progress: snapshot.progress)
                    .frame(width: 128, height: 128).padding(20).background(.white))
            renderer.scale = 1
            let image = try #require(renderer.cgImage)
            var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
            try bytes.withUnsafeMutableBytes { buffer in
                let context = try #require(CGContext(data: buffer.baseAddress, width: image.width, height: image.height,
                    bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            }
            func pixel(_ point: CGPoint) -> [UInt8] {
                let offset = (Int(point.y.rounded()) * image.width + Int(point.x.rounded())) * 4
                return Array(bytes[offset..<(offset + 3)])
            }
            #expect(pixel(CGPoint(x: 84, y: 84)).allSatisfy { $0 > 245 }, "Empty center: \(shape)")
            let contour = RingContour(shape: shape, rect: CGRect(x: 26.5, y: 26.5, width: 115, height: 115))
            let tip = pixel(contour.point(at: snapshot.progress))
            #expect(tip[0] < 70 && tip[1] > 160 && tip[2] > 200, "Primary-colored tip: \(shape), \(tip)")
            let midpoint = pixel(contour.point(at: snapshot.progress / 2))
            #expect(midpoint[0] > 50 && midpoint[1] > 50 && midpoint[2] > 150,
                    "Gradient mixes both colors along the outline: \(shape), \(midpoint)")
            if shape != .rectangular {
                let start = contour.point(at: 0), tangent = contour.tangent(at: 0)
                let cap = pixel(CGPoint(x: start.x - tangent.x * 3, y: start.y - tangent.y * 3))
                #expect(cap[0] > 150 && cap[1] < 80 && cap[2] < 200,
                        "Starting cap stays in the secondary color: \(shape), \(cap)")
            }
        }
    }
}
