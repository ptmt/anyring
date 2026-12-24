import Foundation
import HealthKit

/// Immutable bridge for legacy WidgetKit and WatchConnectivity completion handlers.
/// These APIs deliver on arbitrary queues; the closure must arrange any actor-bound work itself.
final class SendableCallback<Value>: @unchecked Sendable {
    private let callback: (Value) -> Void
    init(_ callback: @escaping (Value) -> Void) { self.callback = callback }
    func call(_ value: Value) { callback(value) }
}

@MainActor
final class DeviceHealthKitDataSource: HealthKitDataSource {
    let healthStore = HKHealthStore()
    private let requireSamples: Bool

    init(requireSamples: Bool = false) { self.requireSamples = requireSamples }
    private var observerQueries: [HKObserverQuery] = []

    func isAvailable() -> Bool { HKHealthStore.isHealthDataAvailable() }

    func requestPermissions(permissions: Set<HKObjectType>) async throws -> Bool {
        try Task.checkCancellation()
        guard Bundle.main.bundleURL.pathExtension != "appex" else { return true }
        // Preserve the completion's Bool: it is not permission to read private Health data.
        let success: Bool = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Bool, Error>) in
            healthStore.requestAuthorization(toShare: [], read: permissions) { success, error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume(returning: success) }
            }
        }
        try Task.checkCancellation()
        return success
    }

    func fetchWorkouts(from start: Date, to end: Date) async throws -> [WorkoutZoneRecord] {
        try Task.checkCancellation()
        guard #available(iOS 27.0, watchOS 27.0, macOS 27.0, *) else { throw WorkoutZoneError.unavailable }
        // No strict-start option: discover workouts crossing either boundary, then fail
        // coverage explicitly; aggregate durations cannot be clipped proportionally.
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: [])
        let query = HKSampleQueryDescriptor(predicates: [.workout(predicate)],
            sortDescriptors: [SortDescriptor(\HKWorkout.startDate)])
        let workouts = try await query.result(for: healthStore)
        try Task.checkCancellation()
        return workouts.map { workout in
            let group = workout.zoneGroupsByType?[HKQuantityType(.heartRate)]
            // Do not combine activity groups with the parent aggregate. Preserve invalid
            // duplicate indices as missing instead of trapping Dictionary(uniqueKeysWithValues:).
            var durations: [Int: TimeInterval] = [:]
            var valid = true
            for value in group?.zoneDurations ?? [] {
                if durations.updateValue(value.duration, forKey: value.zone.index) != nil { valid = false }
            }
            return WorkoutZoneRecord(id: workout.uuid.uuidString, start: workout.startDate,
                end: workout.endDate, activeDuration: workout.duration,
                configurationIndices: group?.configuration.zones.map(\.index) ?? [],
                durations: group != nil && valid ? durations : nil)
        }
    }

    nonisolated static func statisticsOption(for aggregation: Aggregation) -> HKStatisticsOptions {
        switch aggregation {
        case .sum: .cumulativeSum
        case .avg: .discreteAverage
        case .min: .discreteMin
        case .max: .discreteMax
        }
    }

    private static func quantityType(_ type: HKSampleType, aggregation: Aggregation) throws -> HKQuantityType {
        guard let quantityType = type as? HKQuantityType else { throw HealthDataError.unsupportedType }
        guard (quantityType.aggregationStyle == .cumulative) == (aggregation == .sum) else {
            throw HealthDataError.unsupportedAggregation
        }
        return quantityType
    }

    nonisolated private static func quantity(from result: HKStatistics?, aggregation: Aggregation) -> HKQuantity? {
        switch aggregation {
        case .sum: result?.sumQuantity()
        case .avg: result?.averageQuantity()
        case .min: result?.minimumQuantity()
        case .max: result?.maximumQuantity()
        }
    }

    func fetchHistory(for metric: HealthKitProvider.HealthKitConfiguration, in window: TrendWindow) async throws -> [TrendReading] {
        try Task.checkCancellation()
        let type = try Self.quantityType(metric.sampleType.hkSampleType, aggregation: metric.aggregation)
        let predicate = HKQuery.predicateForSamples(withStart: window.start, end: window.end, options: .strictStartDate)
        let query = HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(type: type, predicate: predicate),
            options: Self.statisticsOption(for: metric.aggregation),
            anchorDate: window.start, intervalComponents: window.period.interval)
        do {
            let collection = try await query.result(for: healthStore)
            try Task.checkCancellation()
            return try window.readings { date in
                let result = collection.statistics(for: date)
                guard let quantity = Self.quantity(from: result, aggregation: metric.aggregation) else { return nil }
                return try Self.quantityValue(quantity, unit: metric.units.hkunit, requireSamples: true)
            }
        } catch HKError.errorNoData {
            return window.readings { _ in nil }
        }
    }

    func fetchStatistics(withStart startDate: Date, to endDate: Date, ofType sampleType: HKSampleType,
                         unit: HKUnit, aggregation: Aggregation) async throws -> Double {
        try Task.checkCancellation()
        let quantityType = try Self.quantityType(sampleType, aggregation: aggregation)
        let predicate = HKQuery.predicateForSamples(withStart: startDate, end: endDate, options: .strictStartDate)
        // The native one-shot query owns execution and cancellation; no retained callback/query pair.
        let query = HKStatisticsQueryDescriptor(predicate: .quantitySample(type: quantityType, predicate: predicate),
                                               options: Self.statisticsOption(for: aggregation))
        let result = try await query.result(for: healthStore)
        try Task.checkCancellation()
        let quantity = Self.quantity(from: result, aggregation: aggregation)
        return try Self.quantityValue(quantity, unit: unit, requireSamples: requireSamples)
    }

    nonisolated static func quantityValue(_ quantity: HKQuantity?, unit: HKUnit, requireSamples: Bool = false) throws -> Double {
        guard let quantity else {
            if requireSamples { throw HealthDataError.noSamples }
            return 0
        }
        guard quantity.is(compatibleWith: unit) else { throw HealthDataError.incompatibleUnit }
        return quantity.doubleValue(for: unit)
    }

    func observe(types: Set<HKSampleType>, onChange: @escaping @Sendable () -> Void) {
        observerQueries.forEach { healthStore.stop($0) }
        observerQueries = types.map { type in
            HKObserverQuery(sampleType: type, predicate: nil) { _, completion, error in
                if error == nil { onChange() }
                completion()
            }
        }
        observerQueries.forEach { healthStore.execute($0) }
    }
}

enum HealthDataError: LocalizedError {
    case unsupportedType, unsupportedAggregation, incompatibleUnit, noSamples
    var errorDescription: String? {
        switch self {
        case .noSamples: "No readable health samples. Open AnyProgress to check Health access."
        case .incompatibleUnit: "The unit does not match the selected health metric."
        case .unsupportedType: "This health data type does not support statistics."
        case .unsupportedAggregation: "This aggregation is unavailable for the selected health data. Choose Sum for cumulative data, or Average, Minimum, or Maximum for discrete data."
        }
    }
}
