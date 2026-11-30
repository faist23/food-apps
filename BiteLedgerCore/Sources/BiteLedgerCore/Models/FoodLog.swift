//
//  FoodLog.swift
//  BiteLedger
//
//  Created by Craig Faist on 2/16/26.
//

import SwiftData
import Foundation

// MARK: - FoodLog

@Model
public final class FoodLog {

    // MARK: Identity
    // CloudKit requires all stored properties to be optional or have default values.
    public var id: UUID = UUID()
    public var timestamp: Date = Date()
    public var mealType: MealType = MealType.breakfast

    // MARK: Quantity

    /// Number of servings logged. e.g., 1.5 means 1.5 × the selected ServingSize.
    /// DEPRECATED: Use gramAmount for all new nutrition math. Kept for migration backfill.
    public var quantity: Double = 1

    /// Grams consumed. This is the canonical amount stored in every log entry.
    /// Set once by FoodLog.create() and never recalculated.
    /// Formula: gramAmount = servingSize.gramWeight × quantity (or density estimate when gramWeight is nil)
    public var gramAmount: Double = 0

    /// The numeric amount the user typed in the serving picker (e.g. 3 for "3 tbsp").
    /// Stored for display only — nutrition is always calculated from gramAmount.
    public var loggedAmount: Double? = nil

    /// The unit string the user selected (e.g. "tbsp", "cup", "oz").
    /// Stored for display only — nutrition is always calculated from gramAmount.
    public var loggedUnit: String? = nil

    // MARK: Relationships
    /// The food that was eaten. Nullified (not deleted) if food is removed.
    public var foodItem: FoodItem?

    /// The specific serving size used. nil means the food's default serving was used.
    public var servingSize: ServingSize?

    // MARK: Frozen Nutrition — SET ONCE AT LOG TIME, NEVER RECALCULATED
    //
    // These values are calculated by NutritionCalculator at the moment the user
    // confirms the log entry and are NEVER updated afterward.
    //
    // This ensures that editing a FoodItem later does not rewrite log history.
    // Always read these fields when displaying a logged entry's nutrition.
    // Never call NutritionCalculator on a FoodLog that already exists.

    public var caloriesAtLogTime: Double = 0
    public var proteinAtLogTime: Double = 0
    public var carbsAtLogTime: Double = 0
    public var fatAtLogTime: Double = 0
    public var fiberAtLogTime: Double?
    public var sodiumAtLogTime: Double?
    public var sugarAtLogTime: Double?
    public var saturatedFatAtLogTime: Double?
    public var transFatAtLogTime: Double?
    public var monounsaturatedFatAtLogTime: Double?
    public var polyunsaturatedFatAtLogTime: Double?
    public var cholesterolAtLogTime: Double?
    public var potassiumAtLogTime: Double?
    public var calciumAtLogTime: Double?
    public var ironAtLogTime: Double?
    public var magnesiumAtLogTime: Double?
    public var zincAtLogTime: Double?
    public var vitaminAAtLogTime: Double?
    public var vitaminCAtLogTime: Double?
    public var vitaminDAtLogTime: Double?
    public var vitaminEAtLogTime: Double?
    public var vitaminKAtLogTime: Double?
    public var vitaminB6AtLogTime: Double?
    public var vitaminB12AtLogTime: Double?
    public var folateAtLogTime: Double?
    public var cholineAtLogTime: Double?
    public var caffeineAtLogTime: Double?

    // MARK: Init
    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        mealType: MealType,
        quantity: Double,
        gramAmount: Double = 0,
        loggedAmount: Double? = nil,
        loggedUnit: String? = nil,
        foodItem: FoodItem? = nil,
        servingSize: ServingSize? = nil,
        caloriesAtLogTime: Double,
        proteinAtLogTime: Double,
        carbsAtLogTime: Double,
        fatAtLogTime: Double,
        fiberAtLogTime: Double? = nil,
        sodiumAtLogTime: Double? = nil,
        sugarAtLogTime: Double? = nil,
        saturatedFatAtLogTime: Double? = nil,
        transFatAtLogTime: Double? = nil,
        monounsaturatedFatAtLogTime: Double? = nil,
        polyunsaturatedFatAtLogTime: Double? = nil,
        cholesterolAtLogTime: Double? = nil,
        potassiumAtLogTime: Double? = nil,
        calciumAtLogTime: Double? = nil,
        ironAtLogTime: Double? = nil,
        magnesiumAtLogTime: Double? = nil,
        zincAtLogTime: Double? = nil,
        vitaminAAtLogTime: Double? = nil,
        vitaminCAtLogTime: Double? = nil,
        vitaminDAtLogTime: Double? = nil,
        vitaminEAtLogTime: Double? = nil,
        vitaminKAtLogTime: Double? = nil,
        vitaminB6AtLogTime: Double? = nil,
        vitaminB12AtLogTime: Double? = nil,
        folateAtLogTime: Double? = nil,
        cholineAtLogTime: Double? = nil,
        caffeineAtLogTime: Double? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.mealType = mealType
        self.quantity = quantity
        self.gramAmount = gramAmount
        self.loggedAmount = loggedAmount
        self.loggedUnit = loggedUnit
        self.foodItem = foodItem
        self.servingSize = servingSize
        self.caloriesAtLogTime = caloriesAtLogTime
        self.proteinAtLogTime = proteinAtLogTime
        self.carbsAtLogTime = carbsAtLogTime
        self.fatAtLogTime = fatAtLogTime
        self.fiberAtLogTime = fiberAtLogTime
        self.sodiumAtLogTime = sodiumAtLogTime
        self.sugarAtLogTime = sugarAtLogTime
        self.saturatedFatAtLogTime = saturatedFatAtLogTime
        self.transFatAtLogTime = transFatAtLogTime
        self.monounsaturatedFatAtLogTime = monounsaturatedFatAtLogTime
        self.polyunsaturatedFatAtLogTime = polyunsaturatedFatAtLogTime
        self.cholesterolAtLogTime = cholesterolAtLogTime
        self.potassiumAtLogTime = potassiumAtLogTime
        self.calciumAtLogTime = calciumAtLogTime
        self.ironAtLogTime = ironAtLogTime
        self.magnesiumAtLogTime = magnesiumAtLogTime
        self.zincAtLogTime = zincAtLogTime
        self.vitaminAAtLogTime = vitaminAAtLogTime
        self.vitaminCAtLogTime = vitaminCAtLogTime
        self.vitaminDAtLogTime = vitaminDAtLogTime
        self.vitaminEAtLogTime = vitaminEAtLogTime
        self.vitaminKAtLogTime = vitaminKAtLogTime
        self.vitaminB6AtLogTime = vitaminB6AtLogTime
        self.vitaminB12AtLogTime = vitaminB12AtLogTime
        self.folateAtLogTime = folateAtLogTime
        self.cholineAtLogTime = cholineAtLogTime
        self.caffeineAtLogTime = caffeineAtLogTime
    }

    // MARK: Computed Display Helpers

    public var servingLabel: String {
        servingSize?.label ?? foodItem?.defaultServing?.label ?? "1 serving"
    }

    public var quantityDescription: String {
        // Format a Double for display: integer if whole, otherwise up to 2 decimal places,
        // no trailing zeros, no scientific notation.
        func fmt(_ v: Double) -> String {
            if v.truncatingRemainder(dividingBy: 1) == 0 { return String(Int(v)) }
            let s = String(format: "%.2f", v)
            return s.replacingOccurrences(of: #"\.?0+$"#, with: "", options: .regularExpression)
        }

        // If label already includes a number (e.g. "1 cup (42g)", "8 fl oz"), scale it.
        // e.g. quantity=1.5, label="1 cup (42g)" → "1.5 cup (42g)"
        if let firstChar = servingLabel.first, firstChar.isNumber {
            if quantity == 1.0 {
                return servingLabel
            } else if let spaceIdx = servingLabel.firstIndex(of: " "),
                      let labelAmount = Double(servingLabel[servingLabel.startIndex..<spaceIdx]) {
                let unitPart = String(servingLabel[servingLabel.index(after: spaceIdx)...])
                return "\(fmt(labelAmount * quantity)) \(unitPart)"
            } else {
                return "\(fmt(quantity)) \(servingLabel)"
            }
        }

        // Bare unit or named serving (e.g. "cup", "g", "fl oz", "slice").
        if quantity == 1.0 { return servingLabel }
        return "\(fmt(quantity)) \(servingLabel)"
    }
}

// MARK: - FoodLog Factory

extension FoodLog {
    /// Creates a FoodLog and freezes nutrition at creation time.
    /// This is the ONLY way a FoodLog should be created.
    ///
    /// - Parameters:
    ///   - loggedAmount: The numeric amount the user typed (e.g. 3 for "3 tbsp"). Stored for display.
    ///   - loggedUnit:   The unit the user selected (e.g. "tbsp"). Stored for display.
    ///   - context:      ModelContext to upsert the FoodHistoryEntry index record. Pass the
    ///                   same context you will insert this FoodLog into.
    ///   - attach:       false leaves `foodItem`/`servingSize` unset so a bulk import can
    ///                   attach thousands of logs per food in one step (`FoodLogLinker`).
    ///                   Linking one at a time costs O(logs already on that food) each.
    public static func create(
        mealType: MealType,
        quantity: Double,
        food: FoodItem,
        serving: ServingSize?,
        timestamp: Date = Date(),
        loggedAmount: Double? = nil,
        loggedUnit: String? = nil,
        context: ModelContext? = nil,
        attach: Bool = true
    ) -> FoodLog {
        // Update the personal food history index.
        // Pass nil to defer the upsert to a background task (avoids blocking the UI).
        if let context {
            // Live logging: "recent" means recently used, so the default `loggedAt` (now)
            // applies. Bulk paths (imports, restore) use FoodHistoryIndex with log dates.
            FoodHistoryEntry.upsert(food: food, mealType: mealType, in: context)
        }

        // Resolve gram amount via the calculator's canonical resolution logic.
        let gramAmount = NutritionCalculator.resolveGramAmount(food: food, serving: serving, quantity: quantity)

        // Freeze nutrition using the single gram-based formula.
        let nutrition = NutritionCalculator.calculate(food: food, gramAmount: gramAmount)

        let resolvedServing = serving ?? food.defaultServing

        return FoodLog(
            timestamp: timestamp,
            mealType: mealType,
            quantity: quantity,
            gramAmount: gramAmount,
            loggedAmount: loggedAmount ?? quantity,
            loggedUnit: loggedUnit ?? resolvedServing?.unit,
            foodItem: attach ? food : nil,
            servingSize: attach ? serving : nil,
            caloriesAtLogTime: nutrition.calories,
            proteinAtLogTime: nutrition.protein,
            carbsAtLogTime: nutrition.carbs,
            fatAtLogTime: nutrition.fat,
            fiberAtLogTime: nutrition.fiber,
            sodiumAtLogTime: nutrition.sodium,
            sugarAtLogTime: nutrition.sugar,
            saturatedFatAtLogTime: nutrition.saturatedFat,
            transFatAtLogTime: nutrition.transFat,
            monounsaturatedFatAtLogTime: nutrition.monounsaturatedFat,
            polyunsaturatedFatAtLogTime: nutrition.polyunsaturatedFat,
            cholesterolAtLogTime: nutrition.cholesterol,
            potassiumAtLogTime: nutrition.potassium,
            calciumAtLogTime: nutrition.calcium,
            ironAtLogTime: nutrition.iron,
            magnesiumAtLogTime: nutrition.magnesium,
            zincAtLogTime: nutrition.zinc,
            vitaminAAtLogTime: nutrition.vitaminA,
            vitaminCAtLogTime: nutrition.vitaminC,
            vitaminDAtLogTime: nutrition.vitaminD,
            vitaminEAtLogTime: nutrition.vitaminE,
            vitaminKAtLogTime: nutrition.vitaminK,
            vitaminB6AtLogTime: nutrition.vitaminB6,
            vitaminB12AtLogTime: nutrition.vitaminB12,
            folateAtLogTime: nutrition.folate,
            cholineAtLogTime: nutrition.choline,
            caffeineAtLogTime: nutrition.caffeine
        )
    }
}

extension FoodLog {
    /// Creates a copy of an existing log at a new meal/time (e.g. "Copy yesterday").
    ///
    /// Goes through `FoodLog.create` (so the history index is updated), then carries the
    /// original's frozen snapshot over verbatim: every `*AtLogTime` value, `gramAmount`,
    /// and the display `loggedAmount`/`loggedUnit` — a "150 g" log stays "150 g" rather
    /// than being re-derived as "1.5 serving". A log whose serving was deleted is still
    /// copied (serving stays nil; the frozen nutrition doesn't need it).
    ///
    /// Returns nil only when the original's food was deleted — `create` requires a food.
    /// The caller inserts the returned log.
    public static func duplicate(
        _ original: FoodLog,
        mealType: MealType,
        timestamp: Date,
        context: ModelContext? = nil
    ) -> FoodLog? {
        guard let food = original.foodItem else { return nil }

        let copy = FoodLog.create(
            mealType: mealType,
            quantity: original.quantity,
            food: food,
            serving: original.servingSize,
            timestamp: timestamp,
            loggedAmount: original.loggedAmount,
            loggedUnit: original.loggedUnit,
            context: context
        )

        copy.gramAmount = original.gramAmount
        copy.caloriesAtLogTime = original.caloriesAtLogTime
        copy.proteinAtLogTime = original.proteinAtLogTime
        copy.carbsAtLogTime = original.carbsAtLogTime
        copy.fatAtLogTime = original.fatAtLogTime
        copy.fiberAtLogTime = original.fiberAtLogTime
        copy.sodiumAtLogTime = original.sodiumAtLogTime
        copy.sugarAtLogTime = original.sugarAtLogTime
        copy.saturatedFatAtLogTime = original.saturatedFatAtLogTime
        copy.transFatAtLogTime = original.transFatAtLogTime
        copy.monounsaturatedFatAtLogTime = original.monounsaturatedFatAtLogTime
        copy.polyunsaturatedFatAtLogTime = original.polyunsaturatedFatAtLogTime
        copy.cholesterolAtLogTime = original.cholesterolAtLogTime
        copy.potassiumAtLogTime = original.potassiumAtLogTime
        copy.calciumAtLogTime = original.calciumAtLogTime
        copy.ironAtLogTime = original.ironAtLogTime
        copy.magnesiumAtLogTime = original.magnesiumAtLogTime
        copy.zincAtLogTime = original.zincAtLogTime
        copy.vitaminAAtLogTime = original.vitaminAAtLogTime
        copy.vitaminCAtLogTime = original.vitaminCAtLogTime
        copy.vitaminDAtLogTime = original.vitaminDAtLogTime
        copy.vitaminEAtLogTime = original.vitaminEAtLogTime
        copy.vitaminKAtLogTime = original.vitaminKAtLogTime
        copy.vitaminB6AtLogTime = original.vitaminB6AtLogTime
        copy.vitaminB12AtLogTime = original.vitaminB12AtLogTime
        copy.folateAtLogTime = original.folateAtLogTime
        copy.cholineAtLogTime = original.cholineAtLogTime
        copy.caffeineAtLogTime = original.caffeineAtLogTime
        return copy
    }
}

extension FoodLog {
    public enum NutrientBackfillOutcome: Equatable {
        /// At least one missing field was filled.
        case filled
        /// Nothing to fill (all fields present, or the food has no value for them).
        case nothingMissing
        /// The food's nutrition no longer matches this log's frozen snapshot — it was edited
        /// after the log was created, so its values would rewrite history. Left untouched.
        case foodChanged
    }

    /// Fills this log's missing `*AtLogTime` micronutrient fields from `food`, but only when
    /// the food still reproduces the log's frozen calories and macros. That match is the
    /// evidence the food hasn't been edited since logging; without it, filling from the
    /// current food would write today's values into history.
    ///
    /// Uses the stored `gramAmount` (falling back to serving × quantity for old logs) so a
    /// later change to the food's serving sizes doesn't break the comparison.
    public func backfillMissingNutrients(from food: FoodItem) -> NutrientBackfillOutcome {
        let n = gramAmount > 0
            ? NutritionCalculator.calculate(food: food, gramAmount: gramAmount)
            : NutritionCalculator.calculate(food: food, serving: servingSize ?? food.defaultServing, quantity: quantity)

        func close(_ a: Double, _ b: Double, abs absTol: Double, rel: Double) -> Bool {
            Swift.abs(a - b) <= max(absTol, rel * max(Swift.abs(a), Swift.abs(b)))
        }
        guard close(n.calories, caloriesAtLogTime, abs: 1.0, rel: 0.01),
              close(n.protein, proteinAtLogTime, abs: 0.5, rel: 0.02),
              close(n.carbs, carbsAtLogTime, abs: 0.5, rel: 0.02),
              close(n.fat, fatAtLogTime, abs: 0.5, rel: 0.02)
        else { return .foodChanged }

        var changed = false
        func fill(_ field: ReferenceWritableKeyPath<FoodLog, Double?>, _ value: Double?) {
            if self[keyPath: field] == nil, let value { self[keyPath: field] = value; changed = true }
        }
        fill(\.fiberAtLogTime, n.fiber)
        fill(\.sugarAtLogTime, n.sugar)
        fill(\.saturatedFatAtLogTime, n.saturatedFat)
        fill(\.transFatAtLogTime, n.transFat)
        fill(\.monounsaturatedFatAtLogTime, n.monounsaturatedFat)
        fill(\.polyunsaturatedFatAtLogTime, n.polyunsaturatedFat)
        fill(\.sodiumAtLogTime, n.sodium)
        fill(\.cholesterolAtLogTime, n.cholesterol)
        fill(\.potassiumAtLogTime, n.potassium)
        fill(\.calciumAtLogTime, n.calcium)
        fill(\.ironAtLogTime, n.iron)
        fill(\.magnesiumAtLogTime, n.magnesium)
        fill(\.zincAtLogTime, n.zinc)
        fill(\.vitaminAAtLogTime, n.vitaminA)
        fill(\.vitaminCAtLogTime, n.vitaminC)
        fill(\.vitaminDAtLogTime, n.vitaminD)
        fill(\.vitaminEAtLogTime, n.vitaminE)
        fill(\.vitaminKAtLogTime, n.vitaminK)
        fill(\.vitaminB6AtLogTime, n.vitaminB6)
        fill(\.vitaminB12AtLogTime, n.vitaminB12)
        fill(\.folateAtLogTime, n.folate)
        fill(\.cholineAtLogTime, n.choline)
        fill(\.caffeineAtLogTime, n.caffeine)
        return changed ? .filled : .nothingMissing
    }
}

// MARK: - Bulk linking

/// Attaches many logs to their food and serving with one relationship write per food.
///
/// Setting `log.foodItem` makes SwiftData update the inverse `food.foodLogs`, which costs
/// time proportional to the logs already on that food — quadratic over an import where one
/// food has thousands of logs (~55 s of a 59k-row LoseIt import). Create logs unattached
/// (`FoodLog.create(..., attach: false)` or `foodItem: nil`), insert them, `add` them here,
/// then call `link()` once before saving.
@MainActor
public struct FoodLogLinker {
    private var byFood: [ObjectIdentifier: (FoodItem, [FoodLog])] = [:]
    private var byServing: [ObjectIdentifier: (ServingSize, [FoodLog])] = [:]

    public init() {}

    public mutating func add(_ log: FoodLog, food: FoodItem, serving: ServingSize?) {
        byFood[ObjectIdentifier(food), default: (food, [])].1.append(log)
        if let serving {
            byServing[ObjectIdentifier(serving), default: (serving, [])].1.append(log)
        }
    }

    public mutating func link() {
        for (food, logs) in byFood.values { food.foodLogs.append(contentsOf: logs) }
        for (serving, logs) in byServing.values { serving.foodLogs.append(contentsOf: logs) }
        byFood = [:]
        byServing = [:]
    }
}
