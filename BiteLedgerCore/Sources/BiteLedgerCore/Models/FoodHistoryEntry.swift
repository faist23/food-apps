//
//  FoodHistoryEntry.swift
//  BiteLedgerCore
//
//  Personal food history index — one record per (FoodItem, MealType) pair.
//
//  Purpose: Replace the O(N) FoodLog scan in RecentFoodsForMealView with an
//  indexed O(1) query. Each record tracks the last logged date and total log
//  count for a (food, mealType) combination.
//
//  Lifecycle:
//  - Created/updated by FoodHistoryEntry.upsert(), called from FoodLog.create().
//  - Backfilled from existing FoodLogs on first launch after SchemaV2 migration
//    (guarded by UserPreferences.hasBackfilledFoodHistory flag).
//  - When a FoodItem is deleted, SwiftData nullifies food → nil (default .nullify rule).
//    Orphaned entries (food == nil) are filtered at display time via compactMap { $0.food }.
//    No back-reference on FoodItem — avoids "Duplicate version checksums" in migration plan.
//
//  Schema: Added in BiteLedgerSchemaV2 / BitePlanSchemaV2 (lightweight migration).
//

import SwiftData
import Foundation

// MARK: - FoodHistoryEntry

@Model
public final class FoodHistoryEntry {

    // MARK: Identity
    public var id: UUID = UUID()

    // MARK: Relationships
    /// The food this entry tracks. Nil if FoodItem was deleted (should not occur
    /// in normal use — cascade delete on FoodItem.historyEntries removes this record).
    public var food: FoodItem?

    // MARK: Index Key
    /// The meal type context — part of the composite key with food.
    public var mealType: MealType = MealType.breakfast

    // MARK: Metrics
    /// Timestamp of the most recent log for this (food, mealType).
    public var lastLoggedDate: Date = Date()

    /// Total number of times this food has been logged for this meal type.
    public var logCount: Int = 1

    // MARK: Init
    public init(food: FoodItem, mealType: MealType, lastLoggedDate: Date = Date()) {
        self.food = food
        self.mealType = mealType
        self.lastLoggedDate = lastLoggedDate
        self.logCount = 1
    }
}

// MARK: - Upsert

extension FoodHistoryEntry {
    /// All history entries for one (food, mealType) pair.
    ///
    /// Filters `mealType` in memory: iOS 26's SwiftData rejects captured enum values in
    /// `#Predicate` ("Captured/constant values of type 'MealType' are not supported"),
    /// and `$0.mealType.rawValue` crashes schema validation. iOS 27 accepts the enum, which
    /// hid the bug — on iOS 26 every upsert silently did nothing. The food-ID fetch returns
    /// at most one row per meal type, so filtering in memory is free.
    public static func entries(
        forFoodID foodID: UUID, mealType: MealType, in context: ModelContext
    ) throws -> [FoodHistoryEntry] {
        let descriptor = FetchDescriptor<FoodHistoryEntry>(
            predicate: #Predicate { $0.food?.id == foodID }
        )
        return try context.fetch(descriptor).filter { $0.mealType == mealType }
    }

    /// Updates the history index for a logged food.
    ///
    /// Called by `FoodLog.create()` after creating the log entry.
    /// Finds the existing `FoodHistoryEntry` for this (food, mealType) pair and
    /// increments it, or inserts a new entry if none exists.
    ///
    /// Safe to call multiple times with the same arguments — idempotent in the
    /// sense that it never creates duplicates. If duplicates exist (e.g., from
    /// an interrupted backfill), they are merged: logCounts summed, latest
    /// lastLoggedDate kept, older records deleted.
    ///
    /// `loggedAt` is the log's own timestamp, not the time of the call. `lastLoggedDate`
    /// only moves forward (`max`), so importing or restoring old logs never makes a food
    /// look recently eaten.
    ///
    /// Runs on @MainActor (same as all SwiftData mutations in this app).
    public static func upsert(
        food: FoodItem, mealType: MealType, loggedAt: Date = Date(), in context: ModelContext
    ) {
        let existing: [FoodHistoryEntry]
        do {
            existing = try entries(forFoodID: food.id, mealType: mealType, in: context)
        } catch {
            print("⚠️ FoodHistoryEntry.upsert fetch failed: \(error)")
            return
        }

        switch existing.count {
        case 0:
            // First log for this (food, mealType) — create a new entry.
            let entry = FoodHistoryEntry(food: food, mealType: mealType, lastLoggedDate: loggedAt)
            context.insert(entry)

        case 1:
            // Normal case — increment the existing entry.
            existing[0].logCount += 1
            existing[0].lastLoggedDate = max(existing[0].lastLoggedDate, loggedAt)

        default:
            // Duplicate entries (should not happen in normal use).
            // Merge: sum logCounts, keep latest lastLoggedDate, delete extras.
            let primary = existing[0]
            primary.logCount = existing.reduce(0) { $0 + $1.logCount } + 1
            primary.lastLoggedDate = max(existing.map(\.lastLoggedDate).max() ?? loggedAt, loggedAt)
            for duplicate in existing.dropFirst() {
                context.delete(duplicate)
            }
        }
    }
}

// MARK: - Bulk index (imports / restores)

/// In-memory view of the history index for bulk work (imports, restores, backfill).
///
/// `upsert` runs one fetch per call; with tens of thousands of unsaved inserts in the
/// context every fetch also has to scan the pending objects, which made a 59k-row LoseIt
/// import take close to an hour. This loads every entry once and then records logs with
/// dictionary lookups. Same rules as `upsert`: dates come from the log, never move back.
@MainActor
public final class FoodHistoryIndex {
    private struct Key: Hashable { let foodID: UUID; let meal: MealType }
    private var entries: [Key: FoodHistoryEntry] = [:]
    private let context: ModelContext

    public init(context: ModelContext) throws {
        self.context = context
        for entry in try context.fetch(FetchDescriptor<FoodHistoryEntry>()) {
            guard let foodID = entry.food?.id else { continue }
            let key = Key(foodID: foodID, meal: entry.mealType)
            if let primary = entries[key] {
                // Duplicate (food, meal) rows: merge, as `upsert` does.
                primary.logCount += entry.logCount
                primary.lastLoggedDate = max(primary.lastLoggedDate, entry.lastLoggedDate)
                context.delete(entry)
            } else {
                entries[key] = entry
            }
        }
    }

    public func record(food: FoodItem, mealType: MealType, loggedAt: Date) {
        let key = Key(foodID: food.id, meal: mealType)
        if let entry = entries[key] {
            entry.logCount += 1
            entry.lastLoggedDate = max(entry.lastLoggedDate, loggedAt)
        } else {
            let entry = FoodHistoryEntry(food: food, mealType: mealType, lastLoggedDate: loggedAt)
            context.insert(entry)
            entries[key] = entry
        }
    }
}
