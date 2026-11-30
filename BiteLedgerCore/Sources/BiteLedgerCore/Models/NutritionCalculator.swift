//
//  NutritionCalculator.swift
//  BiteLedger
//
//  Created by Craig Faist on 2/27/26.
//


import Foundation

// MARK: - NutritionCalculator
//
// THIS IS THE ONLY PLACE NUTRITION MATH IS PERFORMED.
//
// Rules:
//   - Views never calculate nutrition
//   - Pickers never calculate nutrition
//   - Models never calculate nutrition
//   - Extensions never calculate nutrition
//   - Only this file calculates nutrition
//
// Single formula (Phase 2+):
//   nutrition = (gramAmount / 100) × nutrientPer100g
//
// gramAmount is the number of grams consumed. For all foods:
//   - per100g foods with gramWeight:  gramAmount = quantity × gramWeight
//   - perServing foods (transitional): gramAmount = quantity × 100 (nominal, until Phase 3 normalizes)
//
// Usage:
//   // From a log already created:
//   let result = NutritionCalculator.fromLog(log)
//
//   // Live preview in a picker (not stored):
//   let result = NutritionCalculator.preview(food: food, serving: serving, quantity: 1.5)
//
//   // Creating a new FoodLog (pass pre-computed gramAmount):
//   let result = NutritionCalculator.calculate(food: food, gramAmount: 240.0)

public struct NutritionCalculator {

    // MARK: - Result

    public struct Result {
        public var calories: Double
        public var protein: Double
        public var carbs: Double
        public var fat: Double
        public var fiber: Double?
        public var sugar: Double?
        public var saturatedFat: Double?
        public var transFat: Double?
        public var monounsaturatedFat: Double?
        public var polyunsaturatedFat: Double?
        public var sodium: Double?
        public var cholesterol: Double?
        public var potassium: Double?
        public var calcium: Double?
        public var iron: Double?
        public var magnesium: Double?
        public var zinc: Double?
        public var vitaminA: Double?
        public var vitaminC: Double?
        public var vitaminD: Double?
        public var vitaminE: Double?
        public var vitaminK: Double?
        public var vitaminB6: Double?
        public var vitaminB12: Double?
        public var folate: Double?
        public var choline: Double?
        public var caffeine: Double?

        public init(
            calories: Double, protein: Double, carbs: Double, fat: Double,
            fiber: Double? = nil, sugar: Double? = nil,
            saturatedFat: Double? = nil, transFat: Double? = nil,
            monounsaturatedFat: Double? = nil, polyunsaturatedFat: Double? = nil,
            sodium: Double? = nil, cholesterol: Double? = nil,
            potassium: Double? = nil, calcium: Double? = nil,
            iron: Double? = nil, magnesium: Double? = nil, zinc: Double? = nil,
            vitaminA: Double? = nil, vitaminC: Double? = nil,
            vitaminD: Double? = nil, vitaminE: Double? = nil, vitaminK: Double? = nil,
            vitaminB6: Double? = nil, vitaminB12: Double? = nil,
            folate: Double? = nil, choline: Double? = nil, caffeine: Double? = nil
        ) {
            self.calories = calories; self.protein = protein
            self.carbs = carbs; self.fat = fat
            self.fiber = fiber; self.sugar = sugar
            self.saturatedFat = saturatedFat; self.transFat = transFat
            self.monounsaturatedFat = monounsaturatedFat; self.polyunsaturatedFat = polyunsaturatedFat
            self.sodium = sodium; self.cholesterol = cholesterol
            self.potassium = potassium; self.calcium = calcium
            self.iron = iron; self.magnesium = magnesium; self.zinc = zinc
            self.vitaminA = vitaminA; self.vitaminC = vitaminC
            self.vitaminD = vitaminD; self.vitaminE = vitaminE; self.vitaminK = vitaminK
            self.vitaminB6 = vitaminB6; self.vitaminB12 = vitaminB12
            self.folate = folate; self.choline = choline; self.caffeine = caffeine
        }

        public static var zero: Result {
            Result(calories: 0, protein: 0, carbs: 0, fat: 0)
        }

        /// Adds two results together (for daily totals).
        public static func + (lhs: Result, rhs: Result) -> Result {
            Result(
                calories:            lhs.calories + rhs.calories,
                protein:             lhs.protein + rhs.protein,
                carbs:               lhs.carbs + rhs.carbs,
                fat:                 lhs.fat + rhs.fat,
                fiber:               add(lhs.fiber, rhs.fiber),
                sugar:               add(lhs.sugar, rhs.sugar),
                saturatedFat:        add(lhs.saturatedFat, rhs.saturatedFat),
                transFat:            add(lhs.transFat, rhs.transFat),
                monounsaturatedFat:  add(lhs.monounsaturatedFat, rhs.monounsaturatedFat),
                polyunsaturatedFat:  add(lhs.polyunsaturatedFat, rhs.polyunsaturatedFat),
                sodium:              add(lhs.sodium, rhs.sodium),
                cholesterol:         add(lhs.cholesterol, rhs.cholesterol),
                potassium:           add(lhs.potassium, rhs.potassium),
                calcium:             add(lhs.calcium, rhs.calcium),
                iron:                add(lhs.iron, rhs.iron),
                magnesium:           add(lhs.magnesium, rhs.magnesium),
                zinc:                add(lhs.zinc, rhs.zinc),
                vitaminA:            add(lhs.vitaminA, rhs.vitaminA),
                vitaminC:            add(lhs.vitaminC, rhs.vitaminC),
                vitaminD:            add(lhs.vitaminD, rhs.vitaminD),
                vitaminE:            add(lhs.vitaminE, rhs.vitaminE),
                vitaminK:            add(lhs.vitaminK, rhs.vitaminK),
                vitaminB6:           add(lhs.vitaminB6, rhs.vitaminB6),
                vitaminB12:          add(lhs.vitaminB12, rhs.vitaminB12),
                folate:              add(lhs.folate, rhs.folate),
                choline:             add(lhs.choline, rhs.choline),
                caffeine:            add(lhs.caffeine, rhs.caffeine)
            )
        }

        /// Scales all nutrition values by a factor (e.g., 1/yield for per-serving conversion).
        public func scaled(by factor: Double) -> Result {
            Result(
                calories:            calories * factor,
                protein:             protein * factor,
                carbs:               carbs * factor,
                fat:                 fat * factor,
                fiber:               fiber.map { $0 * factor },
                sugar:               sugar.map { $0 * factor },
                saturatedFat:        saturatedFat.map { $0 * factor },
                transFat:            transFat.map { $0 * factor },
                monounsaturatedFat:  monounsaturatedFat.map { $0 * factor },
                polyunsaturatedFat:  polyunsaturatedFat.map { $0 * factor },
                sodium:              sodium.map { $0 * factor },
                cholesterol:         cholesterol.map { $0 * factor },
                potassium:           potassium.map { $0 * factor },
                calcium:             calcium.map { $0 * factor },
                iron:                iron.map { $0 * factor },
                magnesium:           magnesium.map { $0 * factor },
                zinc:                zinc.map { $0 * factor },
                vitaminA:            vitaminA.map { $0 * factor },
                vitaminC:            vitaminC.map { $0 * factor },
                vitaminD:            vitaminD.map { $0 * factor },
                vitaminE:            vitaminE.map { $0 * factor },
                vitaminK:            vitaminK.map { $0 * factor },
                vitaminB6:           vitaminB6.map { $0 * factor },
                vitaminB12:          vitaminB12.map { $0 * factor },
                folate:              folate.map { $0 * factor },
                choline:             choline.map { $0 * factor },
                caffeine:            caffeine.map { $0 * factor }
            )
        }

        private static func add(_ a: Double?, _ b: Double?) -> Double? {
            switch (a, b) {
            case let (x?, y?): return x + y
            case let (x?, nil): return x
            case let (nil, y?): return y
            default: return nil
            }
        }
    }

    // MARK: - Primary Calculation (gram-based)

    /// The canonical calculation method. Call this when creating a new FoodLog.
    ///
    /// Single formula: `(gramAmount / 100) × nutrientPer100g`
    ///
    /// All FoodItem nutrition fields store per-100g values. For perServing foods that
    /// haven't been normalized yet (Phase 3), gramAmount is computed as quantity × 100
    /// (nominal), which preserves the same result as the legacy perServing formula.
    ///
    /// - Parameters:
    ///   - food:       The FoodItem. All nutrition fields are treated as per-100g.
    ///   - gramAmount: Total grams consumed (quantity × serving gramWeight, or estimated).
    public static func calculate(food: FoodItem, gramAmount: Double) -> Result {
        guard gramAmount > 0 else { return .zero }
        let factor = gramAmount / 100.0
        return Result(
            calories:            food.calories * factor,
            protein:             food.protein * factor,
            carbs:               food.carbs * factor,
            fat:                 food.fat * factor,
            fiber:               food.fiber.map { $0 * factor },
            sugar:               food.sugar.map { $0 * factor },
            saturatedFat:        food.saturatedFat.map { $0 * factor },
            transFat:            food.transFat.map { $0 * factor },
            monounsaturatedFat:  food.monounsaturatedFat.map { $0 * factor },
            polyunsaturatedFat:  food.polyunsaturatedFat.map { $0 * factor },
            sodium:              food.sodium.map { $0 * factor },
            cholesterol:         food.cholesterol.map { $0 * factor },
            potassium:           food.potassium.map { $0 * factor },
            calcium:             food.calcium.map { $0 * factor },
            iron:                food.iron.map { $0 * factor },
            magnesium:           food.magnesium.map { $0 * factor },
            zinc:                food.zinc.map { $0 * factor },
            vitaminA:            food.vitaminA.map { $0 * factor },
            vitaminC:            food.vitaminC.map { $0 * factor },
            vitaminD:            food.vitaminD.map { $0 * factor },
            vitaminE:            food.vitaminE.map { $0 * factor },
            vitaminK:            food.vitaminK.map { $0 * factor },
            vitaminB6:           food.vitaminB6.map { $0 * factor },
            vitaminB12:          food.vitaminB12.map { $0 * factor },
            folate:              food.folate.map { $0 * factor },
            choline:             food.choline.map { $0 * factor },
            caffeine:            food.caffeine.map { $0 * factor }
        )
    }

    // MARK: - Calculate from FoodLog (reads frozen values)

    /// Returns frozen nutrition from an existing FoodLog.
    /// Use this when displaying logged entries. Never recalculate from the food.
    public static func fromLog(_ log: FoodLog) -> Result {
        Result(
            calories:            log.caloriesAtLogTime,
            protein:             log.proteinAtLogTime,
            carbs:               log.carbsAtLogTime,
            fat:                 log.fatAtLogTime,
            fiber:               log.fiberAtLogTime,
            sugar:               log.sugarAtLogTime,
            saturatedFat:        log.saturatedFatAtLogTime,
            transFat:            log.transFatAtLogTime,
            monounsaturatedFat:  log.monounsaturatedFatAtLogTime,
            polyunsaturatedFat:  log.polyunsaturatedFatAtLogTime,
            sodium:              log.sodiumAtLogTime,
            cholesterol:         log.cholesterolAtLogTime,
            potassium:           log.potassiumAtLogTime,
            calcium:             log.calciumAtLogTime,
            iron:                log.ironAtLogTime,
            magnesium:           log.magnesiumAtLogTime,
            zinc:                log.zincAtLogTime,
            vitaminA:            log.vitaminAAtLogTime,
            vitaminC:            log.vitaminCAtLogTime,
            vitaminD:            log.vitaminDAtLogTime,
            vitaminE:            log.vitaminEAtLogTime,
            vitaminK:            log.vitaminKAtLogTime,
            vitaminB6:           log.vitaminB6AtLogTime,
            vitaminB12:          log.vitaminB12AtLogTime,
            folate:              log.folateAtLogTime,
            choline:             log.cholineAtLogTime,
            caffeine:            log.caffeineAtLogTime
        )
    }

    // MARK: - Daily Totals

    /// Sums nutrition across multiple FoodLogs for a given day.
    /// Always reads frozen AtLogTime values — never recalculates.
    /// Share of macro calories from each macronutrient (fractions summing to 1, or all 0).
    public struct MacroSplit: Equatable, Sendable {
        public let protein: Double
        public let carbs: Double
        public let fat: Double
    }

    /// Splits macro calories using 4 kcal/g (protein, carbs) and 9 kcal/g (fat).
    /// Based on macro calories, not label calories, so the three shares always sum to 100 %.
    public static func macroSplit(protein: Double, carbs: Double, fat: Double) -> MacroSplit {
        let p = protein * 4, c = carbs * 4, f = fat * 9
        let total = p + c + f
        guard total > 0 else { return MacroSplit(protein: 0, carbs: 0, fat: 0) }
        return MacroSplit(protein: p / total, carbs: c / total, fat: f / total)
    }

    public static func dailyTotal(logs: [FoodLog]) -> Result {
        logs.reduce(.zero) { total, log in
            total + fromLog(log)
        }
    }

    /// Sums nutrition for a specific meal type.
    public static func mealTotal(logs: [FoodLog], mealType: MealType) -> Result {
        dailyTotal(logs: logs.filter { $0.mealType == mealType })
    }

    // MARK: - Preview (for serving pickers, before logging)

    /// Calculates nutrition for display in a serving picker or live edit view.
    /// This result is NOT stored — it's only for live preview in the UI.
    ///
    /// Computes gramAmount from serving + quantity, then delegates to `calculate(food:gramAmount:)`.
    public static func preview(
        food: FoodItem,
        serving: ServingSize?,
        quantity: Double
    ) -> Result {
        let gramAmount = resolveGramAmount(food: food, serving: serving, quantity: quantity)
        return calculate(food: food, gramAmount: gramAmount)
    }

    /// Transitional alias so existing view callers of `calculate(food:serving:quantity:)`
    /// continue to compile unchanged. Equivalent to `preview()`.
    ///
    /// Prefer `preview()` at call sites — the name makes clear the result is not stored.
    public static func calculate(
        food: FoodItem,
        serving: ServingSize?,
        quantity: Double
    ) -> Result {
        preview(food: food, serving: serving, quantity: quantity)
    }

    // MARK: - Recipe Nutrition

    /// Calculates per-serving nutrition for a recipe by summing all ingredients
    /// and dividing by the recipe's servings yield.
    ///
    /// Call this when saving or editing a recipe to write nutrition onto its FoodItem.
    /// Ingredients whose `foodItem` is nil (deleted food) are skipped.
    ///
    /// - Parameters:
    ///   - ingredients: The recipe's ingredient list.
    ///   - yield: How many servings the recipe makes.
    /// - Returns: Per-serving nutrition for the whole recipe.
    public static func calculateRecipeNutrition(
        ingredients: [RecipeIngredient],
        yield: Double
    ) -> Result {
        guard yield > 0 else { return .zero }
        let total = ingredients.reduce(Result.zero) { sum, ingredient in
            guard let food = ingredient.foodItem else { return sum }
            return sum + preview(food: food, serving: ingredient.servingSize, quantity: ingredient.quantity)
        }
        return total.scaled(by: 1.0 / yield)
    }

    // MARK: - Rolling Average (for trend charts)

    /// Returns (date, rolling average) pairs for a specified nutrient over the last `days`-day
    /// trailing window. Groups logs by calendar day, sums each day's nutrient, then computes
    /// a trailing N-day rolling average (using only days with logged data as the denominator).
    ///
    /// Only days that have at least one log produce an output point. Zero-log days within
    /// the window are included in the sum (as 0) but not in the denominator.
    ///
    /// - Parameters:
    ///   - logs:     FoodLog entries to analyse. Caller applies date filtering before passing in.
    ///   - days:     Rolling window size (default 7).
    ///   - nutrient: The nutrient to aggregate.
    /// - Returns: Array sorted by date. Empty if `logs` is empty.
    public static func rollingAverage(
        logs: [FoodLog],
        days: Int = 7,
        nutrient: Nutrient
    ) -> [(date: Date, average: Double)] {
        guard !logs.isEmpty, days > 0 else { return [] }
        let calendar = Calendar.current

        // Sum the nutrient per calendar day
        var dailyTotals: [Date: Double] = [:]
        for log in logs {
            let day = calendar.startOfDay(for: log.timestamp)
            dailyTotals[day, default: 0] += nutrientValue(log: log, nutrient: nutrient)
        }
        guard !dailyTotals.isEmpty else { return [] }

        // Build a contiguous day array covering the full date range
        let sortedDays = dailyTotals.keys.sorted()
        guard let firstDay = sortedDays.first, let lastDay = sortedDays.last else { return [] }
        var allDays: [Date] = []
        var cursor = firstDay
        while cursor <= lastDay {
            allDays.append(cursor)
            cursor = calendar.date(byAdding: .day, value: 1, to: cursor) ?? cursor.addingTimeInterval(86400)
        }

        // Compute trailing N-day average, emitting a point only on days with data
        var result: [(date: Date, average: Double)] = []
        for (i, day) in allDays.enumerated() {
            guard dailyTotals[day] != nil else { continue }
            let startIdx = max(0, i - (days - 1))
            let window = allDays[startIdx...i]
            let sum = window.reduce(0.0) { $0 + (dailyTotals[$1] ?? 0) }
            let count = window.filter { dailyTotals[$0] != nil }.count
            guard count > 0 else { continue }
            result.append((date: day, average: sum / Double(count)))
        }
        return result
    }

    /// Extracts a single nutrient value from a FoodLog's frozen AtLogTime fields.
    private static func nutrientValue(log: FoodLog, nutrient: Nutrient) -> Double {
        switch nutrient {
        case .calories:          return log.caloriesAtLogTime
        case .protein:           return log.proteinAtLogTime
        case .carbs:             return log.carbsAtLogTime
        case .fat:               return log.fatAtLogTime
        case .fiber:             return log.fiberAtLogTime ?? 0
        case .sugar:             return log.sugarAtLogTime ?? 0
        case .saturatedFat:      return log.saturatedFatAtLogTime ?? 0
        case .transFat:          return log.transFatAtLogTime ?? 0
        case .monounsaturatedFat: return log.monounsaturatedFatAtLogTime ?? 0
        case .polyunsaturatedFat: return log.polyunsaturatedFatAtLogTime ?? 0
        case .sodium:            return log.sodiumAtLogTime ?? 0
        case .cholesterol:       return log.cholesterolAtLogTime ?? 0
        case .potassium:         return log.potassiumAtLogTime ?? 0
        case .calcium:           return log.calciumAtLogTime ?? 0
        case .iron:              return log.ironAtLogTime ?? 0
        case .magnesium:         return log.magnesiumAtLogTime ?? 0
        case .zinc:              return log.zincAtLogTime ?? 0
        case .vitaminA:          return log.vitaminAAtLogTime ?? 0
        case .vitaminC:          return log.vitaminCAtLogTime ?? 0
        case .vitaminD:          return log.vitaminDAtLogTime ?? 0
        case .vitaminE:          return log.vitaminEAtLogTime ?? 0
        case .vitaminK:          return log.vitaminKAtLogTime ?? 0
        case .vitaminB6:         return log.vitaminB6AtLogTime ?? 0
        case .vitaminB12:        return log.vitaminB12AtLogTime ?? 0
        case .folate:            return log.folateAtLogTime ?? 0
        case .choline:           return log.cholineAtLogTime ?? 0
        case .caffeine:          return log.caffeineAtLogTime ?? 0
        }
    }

    // MARK: - Raw Display Conversions (no FoodItem — for pre-selection API/search results)

    /// Converts a raw per-100g calorie value + a gram weight into absolute calories.
    /// Same formula as `calculate(food:gramAmount:)` but for data that isn't a
    /// `FoodItem` yet (e.g. a raw API search result being shown before the user
    /// selects it), so `calculate()` can't be used directly.
    public static func perPortionCalories(caloriesPer100g: Double, gramWeight: Double) -> Double {
        guard gramWeight > 0 else { return 0 }
        return caloriesPer100g * gramWeight / 100.0
    }

    /// Scale factor that maps a reference food's nutrients onto one serving of a food
    /// whose serving weight is unknown, by matching calories: one serving is treated as
    /// the amount of the reference food with the same calories.
    ///
    /// `sourceCalories` is the reference amount's calories (per 100 g, or per its serving);
    /// multiply that amount's nutrients by the result to get per-serving values.
    /// Returns nil when either calorie value is missing/zero (no basis to scale on).
    /// Same approach as the LoseIt enrichment import (`calPerServing / caloriesPer100g`).
    public static func calorieMatchedScale(servingCalories: Double, sourceCalories: Double) -> Double? {
        guard servingCalories > 0, sourceCalories > 0 else { return nil }
        return servingCalories / sourceCalories
    }

    /// Converts an absolute nutrient value consumed over `gramAmount` grams into its
    /// per-100g equivalent. The inverse of `perPortionCalories` — used to build
    /// per-100g `ProductInfo` display data from an already-logged amount.
    public static func per100gValue(from value: Double, gramAmount: Double) -> Double {
        guard gramAmount > 0 else { return 0 }
        return (value / gramAmount) * 100.0
    }

    // MARK: - Private Helpers

    /// Converts food + serving + quantity into a gram amount for `calculate(food:gramAmount:)`.
    ///
    /// Resolution order:
    ///   1. serving.gramWeight (or defaultServing.gramWeight) × quantity — exact
    ///   2. Density table estimate when unit is known but gramWeight is nil
    ///   3. quantity × 100 nominal (perServing foods without gram data, until Phase 3)
    ///
    /// Called by `FoodLog.create()` and `preview()`. Not private so the factory can call it.
    public static func resolveGramAmount(
        food: FoodItem,
        serving: ServingSize?,
        quantity: Double
    ) -> Double {
        guard quantity > 0 else { return 0 }
        let resolvedServing = serving ?? food.defaultServing

        // Path 1: gram weight known — exact
        if let gw = resolvedServing?.gramWeight {
            return quantity * gw
        }

        // Path 2: unit known — density estimate
        let unitStr = resolvedServing?.unit
        if let unitStr,
           let su = ServingUnit.fromAbbreviation(unitStr),
           su != .serving, su != .container {
            let amount = resolvedServing?.amount ?? 1.0
            let density = ServingUnit.densityFor(foodType: FoodType.infer(from: food.name))
            return su.toGrams(amount: amount * quantity, density: density)
        }

        // Path 3: no gram data — 100g/serving nominal (perServing transitional)
        // Math: (quantity × 100 / 100) × nutrient = quantity × nutrient ≡ old scaledPerServing
        return quantity * 100.0
    }
}
