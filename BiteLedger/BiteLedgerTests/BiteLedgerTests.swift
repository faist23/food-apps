//
//  BiteLedgerTests.swift
//  BiteLedgerTests
//

import XCTest
import SwiftData
import BiteLedgerCore
@testable import BiteLedger

// MARK: - NutritionCalculator Tests

final class NutritionCalculatorTests: XCTestCase {

    // MARK: - Helpers

    private func makeFood(
        calories: Double, protein: Double = 0, carbs: Double = 0, fat: Double = 0,
        fiber: Double? = nil, sodium: Double? = nil
    ) -> FoodItem {
        let food = FoodItem(
            name: "Test Food", source: "test", nutritionMode: .per100g,
            calories: calories, protein: protein, carbs: carbs, fat: fat,
            fiber: fiber, sodium: sodium
        )
        return food
    }

    private func makeLog(
        calories: Double, protein: Double = 0, carbs: Double = 0, fat: Double = 0,
        sodium: Double? = nil, daysAgo: Int = 0
    ) -> FoodLog {
        let cal = Calendar.current
        let date = cal.date(byAdding: .day, value: -daysAgo, to: cal.startOfDay(for: Date()))!
        return FoodLog(
            timestamp: date,
            mealType: .lunch,
            quantity: 1,
            caloriesAtLogTime: calories,
            proteinAtLogTime: protein,
            carbsAtLogTime: carbs,
            fatAtLogTime: fat,
            sodiumAtLogTime: sodium
        )
    }

    // MARK: - calculate(food:gramAmount:)

    func testCalculate_scalesByGramFactor() {
        // 200 cal per 100g × 150g factor = 300 cal
        let food = makeFood(calories: 200, protein: 10, carbs: 20, fat: 5)
        let result = NutritionCalculator.calculate(food: food, gramAmount: 150)
        XCTAssertEqual(result.calories, 300, accuracy: 0.001)
        XCTAssertEqual(result.protein,   15, accuracy: 0.001)
        XCTAssertEqual(result.carbs,     30, accuracy: 0.001)
        XCTAssertEqual(result.fat,      7.5, accuracy: 0.001)
    }

    func testCalculate_exactHundredGrams_returnsNutritionDirectly() {
        let food = makeFood(calories: 350, protein: 22, carbs: 15, fat: 18)
        let result = NutritionCalculator.calculate(food: food, gramAmount: 100)
        XCTAssertEqual(result.calories, 350, accuracy: 0.001)
        XCTAssertEqual(result.protein,   22, accuracy: 0.001)
    }

    func testCalculate_zeroGramAmount_returnsZero() {
        let food = makeFood(calories: 200, protein: 10, carbs: 20, fat: 5)
        let result = NutritionCalculator.calculate(food: food, gramAmount: 0)
        XCTAssertEqual(result.calories, 0)
        XCTAssertEqual(result.protein,  0)
        XCTAssertEqual(result.carbs,    0)
        XCTAssertEqual(result.fat,      0)
    }

    func testCalculate_optionalNutrients_scaledWhenPresent() {
        let food = makeFood(calories: 100, fiber: 10, sodium: 400)
        let result = NutritionCalculator.calculate(food: food, gramAmount: 200)
        XCTAssertEqual(result.fiber!,   20, accuracy: 0.001)
        XCTAssertEqual(result.sodium!, 800, accuracy: 0.001)
    }

    func testCalculate_nilOptionalNutrients_remainNil() {
        // fiber and sodium not passed → stay nil
        let food = makeFood(calories: 100)
        let result = NutritionCalculator.calculate(food: food, gramAmount: 100)
        XCTAssertNil(result.fiber)
        XCTAssertNil(result.sodium)
    }

    func testCalculate_fractionalGrams() {
        let food = makeFood(calories: 400)
        let result = NutritionCalculator.calculate(food: food, gramAmount: 50)
        XCTAssertEqual(result.calories, 200, accuracy: 0.001)
    }

    // MARK: - fromLog(_:)

    func testFromLog_returnsFrozenValues() {
        let log = makeLog(calories: 350, protein: 25, carbs: 42, fat: 11, sodium: 820)
        let result = NutritionCalculator.fromLog(log)
        XCTAssertEqual(result.calories, 350)
        XCTAssertEqual(result.protein,   25)
        XCTAssertEqual(result.carbs,     42)
        XCTAssertEqual(result.fat,       11)
        XCTAssertEqual(result.sodium,   820)
    }

    func testFromLog_nilOptionalNutrients_remainNil() {
        let log = makeLog(calories: 200, protein: 10, carbs: 20, fat: 5)
        // sodium not passed → nil
        let result = NutritionCalculator.fromLog(log)
        XCTAssertNil(result.sodium)
        XCTAssertNil(result.fiber)
    }

    // MARK: - dailyTotal(logs:)

    func testDailyTotal_sumsMultipleLogs() {
        let log1 = makeLog(calories: 300, protein: 20, carbs: 40, fat: 8)
        let log2 = makeLog(calories: 200, protein: 15, carbs: 25, fat: 6)
        let result = NutritionCalculator.dailyTotal(logs: [log1, log2])
        XCTAssertEqual(result.calories, 500)
        XCTAssertEqual(result.protein,   35)
        XCTAssertEqual(result.carbs,     65)
        XCTAssertEqual(result.fat,       14)
    }

    func testDailyTotal_emptyLogs_returnsZero() {
        let result = NutritionCalculator.dailyTotal(logs: [])
        XCTAssertEqual(result.calories, 0)
        XCTAssertEqual(result.protein,  0)
    }

    func testDailyTotal_singleLog_equalsFromLog() {
        let log = makeLog(calories: 600, protein: 30, carbs: 80, fat: 15)
        let total  = NutritionCalculator.dailyTotal(logs: [log])
        let single = NutritionCalculator.fromLog(log)
        XCTAssertEqual(total.calories, single.calories)
        XCTAssertEqual(total.protein,  single.protein)
    }

    // MARK: - rollingAverage(logs:days:nutrient:)

    func testRollingAverage_emptyLogs_returnsEmpty() {
        let result = NutritionCalculator.rollingAverage(logs: [], nutrient: .calories)
        XCTAssertTrue(result.isEmpty)
    }

    func testRollingAverage_singleDay_returnsItself() {
        let log = makeLog(calories: 2000)
        let result = NutritionCalculator.rollingAverage(logs: [log], days: 7, nutrient: .calories)
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result[0].average, 2000, accuracy: 0.001)
    }

    func testRollingAverage_twoDays_correctAccumulation() {
        // Day -1: 1000 cal, Day 0: 3000 cal.
        // Day 0 avg (7-day window) = (1000 + 3000) / 2 = 2000
        let log1 = makeLog(calories: 1000, daysAgo: 1)
        let log2 = makeLog(calories: 3000, daysAgo: 0)
        let result = NutritionCalculator.rollingAverage(logs: [log1, log2], days: 7, nutrient: .calories)
        XCTAssertEqual(result.count, 2)
        XCTAssertEqual(result[0].average, 1000, accuracy: 0.001)
        XCTAssertEqual(result[1].average, 2000, accuracy: 0.001)
    }

    func testRollingAverage_gapDay_denominatorUsesLoggedDaysOnly() {
        // Logs on day -2 (1500 cal) and day 0 (500 cal) — gap on day -1.
        // Day -2 avg = 1500/1 = 1500 (just itself).
        // Day 0 avg = (1500 + 500) / 2 = 1000 (denominator = 2 logged days, not 3 calendar days).
        let log1 = makeLog(calories: 1500, daysAgo: 2)
        let log2 = makeLog(calories: 500,  daysAgo: 0)
        let result = NutritionCalculator.rollingAverage(logs: [log1, log2], days: 7, nutrient: .calories)
        XCTAssertEqual(result.count, 2)
        XCTAssertEqual(result[0].average, 1500, accuracy: 0.001)
        XCTAssertEqual(result[1].average, 1000, accuracy: 0.001)
    }

    func testRollingAverage_proteinNutrient() {
        let log = FoodLog(mealType: .breakfast, quantity: 1,
                          caloriesAtLogTime: 500, proteinAtLogTime: 80,
                          carbsAtLogTime: 0, fatAtLogTime: 0)
        // Note: timestamp defaults to Date() which is fine for single-day rolling average test
        let result = NutritionCalculator.rollingAverage(logs: [log], days: 7, nutrient: .protein)
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result[0].average, 80, accuracy: 0.001)
    }

    func testRollingAverage_sortedAscendingByDate() {
        let log1 = makeLog(calories: 1000, daysAgo: 2)
        let log2 = makeLog(calories: 2000, daysAgo: 0)
        let result = NutritionCalculator.rollingAverage(logs: [log1, log2], days: 7, nutrient: .calories)
        XCTAssertEqual(result.count, 2)
        XCTAssertLessThan(result[0].date, result[1].date)
    }

    // MARK: - perPortionCalories (raw per-100g + gram weight → absolute calories,
    // used for display-only math on data that has no FoodItem yet, e.g. raw API results)

    func testPerPortionCalories_scalesByGramWeight() {
        let cal = NutritionCalculator.perPortionCalories(caloriesPer100g: 200, gramWeight: 150)
        XCTAssertEqual(cal, 300, accuracy: 0.001)
    }

    func testPerPortionCalories_zeroGramWeight_returnsZero() {
        let cal = NutritionCalculator.perPortionCalories(caloriesPer100g: 200, gramWeight: 0)
        XCTAssertEqual(cal, 0, accuracy: 0.001)
    }

    // MARK: - per100gValue (absolute value + grams consumed → per-100g equivalent,
    // the inverse of the primary formula — used to build ProductInfo display data
    // from an already-logged amount)

    func testPer100gValue_convertsAbsoluteToPer100gBasis() {
        // 300 cal from 150g → 200 cal/100g
        let value = NutritionCalculator.per100gValue(from: 300, gramAmount: 150)
        XCTAssertEqual(value, 200, accuracy: 0.001)
    }

    func testPer100gValue_zeroGramAmount_returnsZero() {
        let value = NutritionCalculator.per100gValue(from: 300, gramAmount: 0)
        XCTAssertEqual(value, 0, accuracy: 0.001)
    }
}

// MARK: - AddedFoodItem Tests (calorie/macro fields computed once, not per-access)

final class AddedFoodItemTests: XCTestCase {

    func testNutritionFields_matchNutritionCalculator() {
        let food = FoodItem(
            name: "Rice", source: "test", nutritionMode: .per100g,
            calories: 130, protein: 2.7, carbs: 28, fat: 0.3
        )
        let serving = ServingSize(label: "1 cup", gramWeight: 158, isDefault: true, sortOrder: 0, unit: "cup")
        serving.foodItem = food

        let item = AddedFoodItem(foodItem: food, servingSize: serving, quantity: 1.5)
        let expected = NutritionCalculator.calculate(food: food, serving: serving, quantity: 1.5)

        XCTAssertEqual(item.calories, expected.calories, accuracy: 0.001)
        XCTAssertEqual(item.protein, expected.protein, accuracy: 0.001)
        XCTAssertEqual(item.carbs, expected.carbs, accuracy: 0.001)
        XCTAssertEqual(item.fat, expected.fat, accuracy: 0.001)
    }

    func testNutritionFields_areStableAcrossRepeatedAccess() {
        let food = FoodItem(
            name: "Oats", source: "test", nutritionMode: .per100g,
            calories: 389, protein: 17, carbs: 66, fat: 7
        )
        let serving = ServingSize(label: "1/2 cup", gramWeight: 40, isDefault: true, sortOrder: 0, unit: "cup")
        serving.foodItem = food

        let item = AddedFoodItem(foodItem: food, servingSize: serving, quantity: 2)

        // Reading each field twice must return identical values (guards against the
        // fields being recomputed differently across accesses).
        XCTAssertEqual(item.calories, item.calories)
        XCTAssertEqual(item.protein, item.protein)
        XCTAssertEqual(item.carbs, item.carbs)
        XCTAssertEqual(item.fat, item.fat)
    }
}

// MARK: - USDA dataType branching tests (test plan items 1-3)

final class USDAToProductInfoTests: XCTestCase {

    // Helpers

    private func makeEnergyNutrient(kcal: Double) -> USDANutrientDetail {
        USDANutrientDetail(
            nutrient: USDANutrientInfo(id: 1008, number: "208", name: "Energy", unitName: "kcal"),
            amount: kcal
        )
    }

    private func makeDetail(dataType: String, servingSize: Double? = nil, kcalPer100g: Double = 400) -> USDAFoodDetail {
        USDAFoodDetail(
            fdcId: 99999,
            description: "Test \(dataType) Food",
            dataType: dataType,
            foodNutrients: [makeEnergyNutrient(kcal: kcalPer100g)],
            servingSize: servingSize,
            householdServingFullText: servingSize != nil ? "1 serving" : nil
        )
    }

    // Test 1: Branded Foods populate *Serving fields using servingSize
    func testUSDABrandedFoodToProductInfo_hasServingFields() {
        let detail = makeDetail(dataType: "Branded", servingSize: 30.0, kcalPer100g: 400)
        let product = detail.toProductInfo()

        let nutriments = product.nutriments
        XCTAssertNotNil(nutriments?.energyKcalServing, "Branded food must have energyKcalServing")
        // 400 kcal/100g × (30g / 100) = 120 kcal/serving
        XCTAssertEqual(nutriments?.energyKcalServing?.value ?? 0, 120, accuracy: 0.01)
        XCTAssertEqual(product.dataType, "Branded")
    }

    // Test 2: Foundation foods must keep all *Serving fields nil
    func testUSDAFoundationFoodToProductInfo_servingFieldsNil() {
        let detail = makeDetail(dataType: "Foundation")
        let product = detail.toProductInfo()

        let nutriments = product.nutriments
        XCTAssertNil(nutriments?.energyKcalServing, "Foundation food must NOT have energyKcalServing")
        XCTAssertNil(nutriments?.proteinsServing)
        XCTAssertNil(nutriments?.carbohydratesServing)
        XCTAssertNil(nutriments?.fatServing)
        XCTAssertNil(nutriments?.fiberServing)
        XCTAssertNil(nutriments?.sodiumServing)
    }

    // Test 3: SR Legacy foods must keep all *Serving fields nil (regression guard)
    func testUSDASRLegacyFoodToProductInfo_servingFieldsNil() {
        let detail = makeDetail(dataType: "SR Legacy")
        let product = detail.toProductInfo()

        let nutriments = product.nutriments
        XCTAssertNil(nutriments?.energyKcalServing, "SR Legacy food must NOT have energyKcalServing")
        XCTAssertNil(nutriments?.proteinsServing)
        XCTAssertNil(nutriments?.carbohydratesServing)
        XCTAssertNil(nutriments?.fatServing)
        XCTAssertNil(nutriments?.fiberServing)
        XCTAssertNil(nutriments?.sodiumServing)
    }
}

// MARK: - Micro-celebration flag tests (test plan items 4-5)

final class MicroCelebrationFlagTests: XCTestCase {

    // Test 4: New install (nil flag) — verify flag starts nil and can be set to true
    func testMicroCelebration_firesOnFirstLog() {
        let prefs = UserPreferences()
        // Fresh install: flag must be nil
        XCTAssertNil(prefs.hasSeenFirstLogCelebration, "Fresh install: hasSeenFirstLogCelebration must be nil")

        // Simulate the TodayView guard: fires only when nil
        let shouldFire = prefs.hasSeenFirstLogCelebration == nil
        XCTAssertTrue(shouldFire, "Celebration should fire when flag is nil")

        // Mark as seen
        prefs.hasSeenFirstLogCelebration = true
        XCTAssertEqual(prefs.hasSeenFirstLogCelebration, true)
    }

    // Test 5: Flag already set — verify guard prevents double-trigger
    func testMicroCelebration_doesNotFireTwice() {
        let prefs = UserPreferences()
        prefs.hasSeenFirstLogCelebration = true

        // Simulate the TodayView guard
        let shouldFire = prefs.hasSeenFirstLogCelebration == nil
        XCTAssertFalse(shouldFire, "Celebration must NOT fire when flag is already true")
    }
}

// MARK: - NutrientSpotlightEngine Tests (Phase 2, Feature 1)

final class NutrientSpotlightEngineTests: XCTestCase {

    // MARK: - Helpers

    /// Creates a FoodLog `daysAgo` days in the past with optional spotlight nutrient values.
    private func makeSpotlightLog(
        daysAgo: Int,
        sodium: Double? = nil,
        saturatedFat: Double? = nil,
        fat: Double = 0,
        cholesterol: Double? = nil,
        carbs: Double = 0,
        mealType: MealType = .lunch
    ) -> FoodLog {
        let cal = Calendar.current
        let date = cal.date(byAdding: .day, value: -daysAgo, to: cal.startOfDay(for: Date()))!
        return FoodLog(
            timestamp: date,
            mealType: mealType,
            quantity: 1,
            caloriesAtLogTime: 0,
            proteinAtLogTime: 0,
            carbsAtLogTime: carbs,
            fatAtLogTime: fat,
            sodiumAtLogTime: sodium,
            saturatedFatAtLogTime: saturatedFat,
            cholesterolAtLogTime: cholesterol
        )
    }

    // Test 1: Empty logs → empty results
    func testCompute_noLogs_returnsEmpty() {
        XCTAssertTrue(NutrientSpotlightEngine.compute(logs: []).isEmpty)
    }

    // Test 2: Logs on only 2 days (< minDaysAbove=3) → empty results
    func testCompute_insufficientDays_returnsEmpty() {
        let logs = [
            makeSpotlightLog(daysAgo: 0, sodium: 4000),
            makeSpotlightLog(daysAgo: 1, sodium: 4000)
        ]
        XCTAssertTrue(NutrientSpotlightEngine.compute(logs: logs).isEmpty)
    }

    // Test 3: Sodium over 120% DV (2760mg) on exactly 3 days → 1 result for sodium
    func testCompute_oneNutrientAboveThreshold_returnsIt() {
        // FDA DV for sodium = 2300mg; 120% = 2760mg. Use 3000mg to clear threshold.
        let logs = (0..<3).map { makeSpotlightLog(daysAgo: $0, sodium: 3000) }
        let results = NutrientSpotlightEngine.compute(logs: logs)
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results[0].nutrient, .sodium)
        XCTAssertEqual(results[0].daysAboveThreshold, 3)
    }

    // Test 4: Sodium high 5 days, saturated fat high 3 days → sodium ranked first
    func testCompute_twoNutrientsRankedByDaysAbove() {
        // sodium DV = 2300; saturated fat DV = 20g
        var logs: [FoodLog] = []
        for i in 0..<5 { logs.append(makeSpotlightLog(daysAgo: i, sodium: 3000, saturatedFat: 30)) }
        for i in 5..<7 { logs.append(makeSpotlightLog(daysAgo: i, sodium: 3000)) }
        // sodium: 7 days above; saturated fat: 5 days above
        let results = NutrientSpotlightEngine.compute(logs: logs)
        XCTAssertGreaterThanOrEqual(results.count, 2)
        XCTAssertEqual(results[0].nutrient, .sodium, "Sodium (more days) must rank first")
        XCTAssertTrue(results[1].daysAboveThreshold <= results[0].daysAboveThreshold)
    }

    // Test 5: Day where ALL logs have nil sodiumAtLogTime → not counted toward sodium threshold
    func testCompute_nilNutrientDay_excludedFromCount() {
        // 3 days with real sodium above threshold + 1 day with nil sodium = 3 sodium days
        var logs = (0..<3).map { makeSpotlightLog(daysAgo: $0, sodium: 3000) }
        // Day 4: log present but sodium is nil → must NOT count as a sodium day
        logs.append(makeSpotlightLog(daysAgo: 4, sodium: nil))
        let results = NutrientSpotlightEngine.compute(logs: logs)
        // sodium qualifies (3 days above)
        let sodiumResult = results.first { $0.nutrient == .sodium }
        XCTAssertNotNil(sodiumResult)
        XCTAssertEqual(sodiumResult?.daysAboveThreshold, 3, "Nil-sodium day must not inflate the count")
    }

    // Test 6: Injectable params override defaults (minDaysAbove: 1, dvMultiplier: 0.01)
    func testCompute_injectableParamsOverrideDefaults() {
        // One log with sodium 1mg — well below 120% DV but above 1% DV
        let logs = [makeSpotlightLog(daysAgo: 0, sodium: 1)]
        let results = NutrientSpotlightEngine.compute(
            logs: logs,
            minDaysAbove: 1,
            dvMultiplier: 0.01   // threshold = 2300 × 0.01 = 23mg; 1mg is NOT above 23mg
        )
        // 1mg < 23mg threshold → still empty at this multiplier
        // Use an even lower multiplier so 1mg clears the bar
        let results2 = NutrientSpotlightEngine.compute(
            logs: logs,
            minDaysAbove: 1,
            dvMultiplier: 0.0001  // threshold = 2300 × 0.0001 = 0.23mg; 1mg > 0.23mg → qualifies
        )
        XCTAssertFalse(results2.isEmpty, "Injectable params must allow qualifying with very low threshold")
    }

    // Test 7: Nutrient.value(from:) returns the correct *AtLogTime field for each spotlight nutrient
    func testNutrientValueFromLog_allSpotlightNutrients() {
        let log = makeSpotlightLog(
            daysAgo: 0,
            sodium: 500,
            saturatedFat: 10,
            fat: 30,
            cholesterol: 150,
            carbs: 200
        )
        XCTAssertEqual(Nutrient.sodium.value(from: log), 500)
        XCTAssertEqual(Nutrient.saturatedFat.value(from: log), 10)
        XCTAssertEqual(Nutrient.fat.value(from: log), 30)
        XCTAssertEqual(Nutrient.cholesterol.value(from: log), 150)
        XCTAssertEqual(Nutrient.carbs.value(from: log), 200)
        // Non-spotlight nutrient must return nil
        XCTAssertNil(Nutrient.protein.value(from: log))
    }

    // Test 8: User goal overrides FDA default — carbs flagged at FDA DV but not at user's higher goal
    func testUserGoalOverridesSuppressesFalsePositive() {
        // 380g/day carbs × 4 days — above FDA base (250g × 1.2 = 300g) but below user goal (400g × 1.2 = 480g)
        let logs = (0..<4).map { makeSpotlightLog(daysAgo: $0, carbs: 380) }

        // Without user goal: qualifies (380 > 300)
        let withoutGoal = NutrientSpotlightEngine.compute(logs: logs, userGoals: [:])
        XCTAssertTrue(
            withoutGoal.contains { $0.nutrient == .carbs },
            "Carbs should flag at FDA default when no goal is set"
        )

        // With user goal of 400g (maximum): threshold = 480g; 380g < 480g → should NOT qualify
        let carbGoal = NutrientGoal(targetValue: 400, goalType: .maximum)
        let withGoal = NutrientSpotlightEngine.compute(
            logs: logs,
            userGoals: [Nutrient.carbs.rawValue: carbGoal]
        )
        XCTAssertFalse(
            withGoal.contains { $0.nutrient == .carbs },
            "Carbs should NOT flag when daily intake is below user's goal threshold"
        )
    }

    // Test 9: Minimum goal suppresses high-side flag entirely — eating over a floor is intentional
    func testMinimumGoalSuppressesSpotlight() {
        // 380g/day carbs × 4 days — would normally flag at FDA default (300g threshold)
        let logs = (0..<4).map { makeSpotlightLog(daysAgo: $0, carbs: 380) }

        let carbMinGoal = NutrientGoal(targetValue: 300, goalType: .minimum)
        let results = NutrientSpotlightEngine.compute(
            logs: logs,
            userGoals: [Nutrient.carbs.rawValue: carbMinGoal]
        )
        XCTAssertFalse(
            results.contains { $0.nutrient == .carbs },
            "Carbs with a minimum goal should never be flagged as high"
        )
    }
}

// MARK: - FoodHistoryEntry Tests

@MainActor
final class FoodHistoryEntryTests: XCTestCase {

    // MARK: - Helpers

    /// In-memory container with the full V4 model list.
    /// Throws XCTSkip if the test environment cannot initialise SwiftData
    /// (known limitation in iOS 26 simulator unit-test processes — see T-FHE-SKIP).
    private func makeContainer() throws -> ModelContainer {
        let schema = Schema(BiteLedgerSchemaV4.models)
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        do {
            return try ModelContainer(for: schema, configurations: [config])
        } catch {
            throw XCTSkip("SwiftData ModelContainer unavailable in this test environment. Run on a physical device or iOS 17/18 simulator. Error: \(error)")
        }
    }

    private func makeFood(in context: ModelContext, name: String = "Test Food") -> FoodItem {
        let food = FoodItem(
            name: name, source: "test", nutritionMode: .per100g,
            calories: 100, protein: 10, carbs: 20, fat: 5
        )
        context.insert(food)
        return food
    }

    // MARK: - T1: upsert creates a new entry when none exists

    func testUpsert_createsNewEntry_whenNoneExists() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let food = makeFood(in: context)

        FoodHistoryEntry.upsert(food: food, mealType: .breakfast, in: context)
        try context.save()

        let entries = try context.fetch(FetchDescriptor<FoodHistoryEntry>())
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].food?.id, food.id)
        XCTAssertEqual(entries[0].mealType, .breakfast)
        XCTAssertEqual(entries[0].logCount, 1)
    }

    // MARK: - T2: upsert increments logCount on second call for same (food, mealType)

    func testUpsert_incrementsLogCount_onSecondCall() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let food = makeFood(in: context)

        FoodHistoryEntry.upsert(food: food, mealType: .lunch, in: context)
        FoodHistoryEntry.upsert(food: food, mealType: .lunch, in: context)
        try context.save()

        let entries = try context.fetch(FetchDescriptor<FoodHistoryEntry>())
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].logCount, 2)
    }

    // MARK: - T3: upsert creates separate entries for different meal types

    func testUpsert_createsSeparateEntries_perMealType() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let food = makeFood(in: context)

        FoodHistoryEntry.upsert(food: food, mealType: .breakfast, in: context)
        FoodHistoryEntry.upsert(food: food, mealType: .dinner, in: context)
        try context.save()

        let entries = try context.fetch(FetchDescriptor<FoodHistoryEntry>())
        XCTAssertEqual(entries.count, 2)
        let mealTypes = Set(entries.map { $0.mealType })
        XCTAssertTrue(mealTypes.contains(.breakfast))
        XCTAssertTrue(mealTypes.contains(.dinner))
    }

    // MARK: - T4: upsert merges duplicate entries

    func testUpsert_mergesDuplicates_whenTwoExist() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let food = makeFood(in: context)

        // Manually insert two duplicate entries (simulates partial backfill scenario)
        let e1 = FoodHistoryEntry(food: food, mealType: .snack)
        e1.logCount = 3
        let e2 = FoodHistoryEntry(food: food, mealType: .snack)
        e2.logCount = 2
        context.insert(e1)
        context.insert(e2)
        try context.save()

        // upsert should detect the duplicate and merge
        FoodHistoryEntry.upsert(food: food, mealType: .snack, in: context)
        try context.save()

        let entries = try context.fetch(FetchDescriptor<FoodHistoryEntry>())
        XCTAssertEqual(entries.count, 1, "Duplicates should be merged into one entry")
        // merged logCount = e1.logCount + e2.logCount + 1 (for this upsert)
        XCTAssertEqual(entries[0].logCount, 6)
    }

    // MARK: - T5: upsert updates lastLoggedDate on increment

    func testUpsert_updatesLastLoggedDate_onIncrement() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let food = makeFood(in: context)

        FoodHistoryEntry.upsert(food: food, mealType: .breakfast, in: context)
        try context.save()

        let firstDate = try context.fetch(FetchDescriptor<FoodHistoryEntry>())[0].lastLoggedDate
        // Simulate time passing and a second log
        FoodHistoryEntry.upsert(food: food, mealType: .breakfast, in: context)
        try context.save()

        let updatedDate = try context.fetch(FetchDescriptor<FoodHistoryEntry>())[0].lastLoggedDate
        XCTAssertGreaterThanOrEqual(updatedDate, firstDate)
    }

    // MARK: - T6: separate foods get separate entries

    func testUpsert_createsSeparateEntries_forDifferentFoods() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let apple = makeFood(in: context, name: "Apple")
        let banana = makeFood(in: context, name: "Banana")

        FoodHistoryEntry.upsert(food: apple, mealType: .breakfast, in: context)
        FoodHistoryEntry.upsert(food: banana, mealType: .breakfast, in: context)
        try context.save()

        let entries = try context.fetch(FetchDescriptor<FoodHistoryEntry>())
        XCTAssertEqual(entries.count, 2)
    }

    // MARK: - T7: backfill guard — hasBackfilledFoodHistory starts nil

    func testUserPreferences_backfillFlag_startsNil() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let prefs = UserPreferences()
        context.insert(prefs)
        try context.save()

        XCTAssertNil(prefs.hasBackfilledFoodHistory,
                     "Flag must start nil so backfill runs on first launch after migration")
    }

    // MARK: - T8: backfill guard — flag set to true prevents re-run

    func testUserPreferences_backfillFlag_trueBlocksReRun() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let prefs = UserPreferences()
        prefs.hasBackfilledFoodHistory = true
        context.insert(prefs)
        try context.save()

        // Verify the guard condition used in backfillFoodHistory()
        let fetched = try context.fetch(FetchDescriptor<UserPreferences>()).first
        XCTAssertEqual(fetched?.hasBackfilledFoodHistory, true)
    }

    // MARK: - T9: upsert is a no-op when food is already in history for that meal type (count check)

    func testUpsert_thirdCall_logCountIsThree() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let food = makeFood(in: context)

        FoodHistoryEntry.upsert(food: food, mealType: .dinner, in: context)
        FoodHistoryEntry.upsert(food: food, mealType: .dinner, in: context)
        FoodHistoryEntry.upsert(food: food, mealType: .dinner, in: context)
        try context.save()

        let entries = try context.fetch(FetchDescriptor<FoodHistoryEntry>())
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].logCount, 3)
    }

    // MARK: - T10: FoodLog.create() triggers upsert

    func testFoodLogCreate_triggersUpsert() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let food = makeFood(in: context)
        let serving = ServingSize(label: "100g", gramWeight: 100, isDefault: true, sortOrder: 0, unit: "g")
        serving.foodItem = food
        context.insert(serving)
        food.servingSizes.append(serving)
        try context.save()

        let log = FoodLog.create(
            mealType: .lunch, quantity: 1.0,
            food: food, serving: serving,
            context: context
        )
        context.insert(log)
        try context.save()

        let entries = try context.fetch(FetchDescriptor<FoodHistoryEntry>())
        XCTAssertEqual(entries.count, 1,
                       "FoodLog.create() must call FoodHistoryEntry.upsert()")
        XCTAssertEqual(entries[0].mealType, .lunch)
        XCTAssertEqual(entries[0].logCount, 1)
    }

    // MARK: - T11: schema registers FoodHistoryEntry

    func testSchema_registersFoodHistoryEntry() throws {
        // If FoodHistoryEntry isn't in the schema, makeContainer() throws — so reaching this
        // line is the assertion.
        let container = try makeContainer()
        let context = container.mainContext
        let food = makeFood(in: context)
        let entry = FoodHistoryEntry(food: food, mealType: .breakfast)
        context.insert(entry)
        XCTAssertNoThrow(try context.save())
    }

    // MARK: - T12: FoodItem deletion nullifies food reference (no back-reference = no cascade)

    /// FoodHistoryEntry.food has no declared inverse, so a raw `context.delete(food)` does
    /// NOT nullify it (the entry keeps pointing at the deleted object). This test previously
    /// asserted the opposite but never ran (CloudKit-enabled test containers always skipped).
    /// FoodItem.safeDelete removes the entries instead.
    func testFoodItemSafeDelete_removesHistoryEntries() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let food = makeFood(in: context)

        FoodHistoryEntry.upsert(food: food, mealType: .breakfast, in: context)
        try context.save()

        XCTAssertEqual(try context.fetch(FetchDescriptor<FoodHistoryEntry>()).count, 1)

        try FoodItem.safeDelete(food, in: context)
        try context.save()

        XCTAssertEqual(try context.fetch(FetchDescriptor<FoodHistoryEntry>()).count, 0,
                       "safeDelete removes history entries for the deleted food")
    }
}

// MARK: - T-12-RestoreUpdate: CSVExporter Meal Plan Tests

@MainActor
final class T12CSVExporterMealTests: XCTestCase {

    private func makeContainer() throws -> ModelContainer {
        let schema = Schema(BiteLedgerSchemaV5.models)
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        do {
            return try ModelContainer(for: schema, configurations: [config])
        } catch {
            throw XCTSkip("SwiftData unavailable: \(error)")
        }
    }

    /// Deterministic Sunday midnight for assertions.
    private var sunday: Date {
        var c = DateComponents()
        c.year = 2026; c.month = 4; c.day = 5; c.hour = 0; c.minute = 0; c.second = 0
        return Calendar.current.date(from: c)!
    }

    func testExportMealPlans_headersAndColumns() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let plan = MealPlan(weekStartDate: sunday)
        context.insert(plan)
        try context.save()

        let csv = CSVExporter.exportMealPlans([plan])
        let rows = CSVImporter.parseCSV(csv)

        XCTAssertEqual(rows.first, ["id", "weekStartDate"])
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows[1][0], plan.id.uuidString)
        XCTAssertFalse(rows[1][1].isEmpty, "weekStartDate column must be a non-empty ISO8601 string")
    }

    func testExportMealPlans_empty() {
        let csv = CSVExporter.exportMealPlans([])
        let rows = CSVImporter.parseCSV(csv)
        XCTAssertEqual(rows.count, 1, "Empty input must produce only the header row")
    }

    func testExportMealMeals_namePresent() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let plan = MealPlan(weekStartDate: sunday)
        context.insert(plan)
        let meal = MealPlanMeal(mealPlan: plan, date: sunday, mealType: .dinner)
        meal.name = "PB Night"
        context.insert(meal)
        try context.save()

        let csv = CSVExporter.exportMealMeals([meal])
        let rows = CSVImporter.parseCSV(csv)

        XCTAssertEqual(rows.count, 2)
        let nameIdx = rows[0].firstIndex(of: "name")!
        XCTAssertEqual(rows[1][nameIdx], "PB Night")
    }

    func testExportMealMeals_nilNameExportsEmpty() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let plan = MealPlan(weekStartDate: sunday)
        context.insert(plan)
        let meal = MealPlanMeal(mealPlan: plan, date: sunday, mealType: .lunch)
        // name is nil by default
        context.insert(meal)
        try context.save()

        let csv = CSVExporter.exportMealMeals([meal])
        let rows = CSVImporter.parseCSV(csv)

        XCTAssertEqual(rows.count, 2)
        let nameIdx = rows[0].firstIndex(of: "name")!
        XCTAssertEqual(rows[1][nameIdx], "", "nil name must export as empty string, not 'nil' or 'Optional(...)'")
    }

    func testExportMealItems_recipeItem() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let plan = MealPlan(weekStartDate: sunday)
        context.insert(plan)
        let meal = MealPlanMeal(mealPlan: plan, date: sunday, mealType: .dinner)
        context.insert(meal)
        let recipe = Recipe(name: "Pasta Carbonara")
        context.insert(recipe)
        let item = MealPlanMealItem(meal: meal)
        item.recipe = recipe
        context.insert(item)
        try context.save()

        let csv = CSVExporter.exportMealItems([item])
        let rows = CSVImporter.parseCSV(csv)

        XCTAssertEqual(rows.count, 2)
        let recipeIdx = rows[0].firstIndex(of: "recipeId")!
        let foodIdx   = rows[0].firstIndex(of: "foodItemId")!
        let noteIdx   = rows[0].firstIndex(of: "note")!
        XCTAssertEqual(rows[1][recipeIdx], recipe.id.uuidString)
        XCTAssertEqual(rows[1][foodIdx],   "")
        XCTAssertEqual(rows[1][noteIdx],   "")
    }

    func testExportMealItems_foodItem() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let plan = MealPlan(weekStartDate: sunday)
        context.insert(plan)
        let meal = MealPlanMeal(mealPlan: plan, date: sunday, mealType: .lunch)
        context.insert(meal)
        let food = FoodItem(name: "Chicken Breast", source: "test", nutritionMode: .per100g,
                            calories: 165, protein: 31, carbs: 0, fat: 3.6)
        context.insert(food)
        let item = MealPlanMealItem(meal: meal)
        item.foodItem = food
        context.insert(item)
        try context.save()

        let csv = CSVExporter.exportMealItems([item])
        let rows = CSVImporter.parseCSV(csv)

        XCTAssertEqual(rows.count, 2)
        let recipeIdx = rows[0].firstIndex(of: "recipeId")!
        let foodIdx   = rows[0].firstIndex(of: "foodItemId")!
        XCTAssertEqual(rows[1][recipeIdx], "")
        XCTAssertEqual(rows[1][foodIdx],   food.id.uuidString)
    }

    func testExportMealItems_noteOnly() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let plan = MealPlan(weekStartDate: sunday)
        context.insert(plan)
        let meal = MealPlanMeal(mealPlan: plan, date: sunday, mealType: .dinner)
        context.insert(meal)
        let item = MealPlanMealItem(meal: meal)
        item.note = "Taco night at Mario's"
        context.insert(item)
        try context.save()

        let csv = CSVExporter.exportMealItems([item])
        let rows = CSVImporter.parseCSV(csv)

        XCTAssertEqual(rows.count, 2)
        let recipeIdx = rows[0].firstIndex(of: "recipeId")!
        let foodIdx   = rows[0].firstIndex(of: "foodItemId")!
        let noteIdx   = rows[0].firstIndex(of: "note")!
        XCTAssertEqual(rows[1][recipeIdx], "")
        XCTAssertEqual(rows[1][foodIdx],   "")
        XCTAssertEqual(rows[1][noteIdx],   "Taco night at Mario's")
    }

    func testExportMealItems_noteWithCommaIsRFC4180Quoted() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let plan = MealPlan(weekStartDate: sunday)
        context.insert(plan)
        let meal = MealPlanMeal(mealPlan: plan, date: sunday, mealType: .dinner)
        context.insert(meal)
        let item = MealPlanMealItem(meal: meal)
        item.note = "Pasta, garlic bread"
        context.insert(item)
        try context.save()

        let csv = CSVExporter.exportMealItems([item])
        let lines = csv.components(separatedBy: "\n").filter { !$0.isEmpty }
        XCTAssertEqual(lines.count, 2)
        XCTAssertTrue(lines[1].contains("\"Pasta, garlic bread\""),
                      "Note containing a comma must be RFC 4180 quoted in the data row")
    }
}

// MARK: - T-12-RestoreUpdate: CSVImporter Meal Plan Tests

@MainActor
final class T12CSVImporterMealTests: XCTestCase {

    private func makeContainer() throws -> ModelContainer {
        let schema = Schema(BiteLedgerSchemaV5.models)
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        do {
            return try ModelContainer(for: schema, configurations: [config])
        } catch {
            throw XCTSkip("SwiftData unavailable: \(error)")
        }
    }

    // Minimal header-only CSVs required by importBiteLedger.
    private let minFoods    = "id,name,nutritionMode,calories,protein,carbs,fat"
    private let minServings = "id,foodId,label,gramWeight,isDefault,sortOrder,dateAdded,unit"
    private let minLogs     = "id,foodId,servingId,timestamp,mealType,quantity,caloriesAtLogTime,proteinAtLogTime,carbsAtLogTime,fatAtLogTime"

    private var sunday: Date {
        var c = DateComponents()
        c.year = 2026; c.month = 4; c.day = 5; c.hour = 0; c.minute = 0; c.second = 0
        return Calendar.current.date(from: c)!
    }

    private func iso(_ date: Date) -> String { ISO8601DateFormatter().string(from: date) }

    // MARK: - Meal Plan import

    func testImportMealPlans_createsRecord() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let id = UUID()
        let planCSV = "id,weekStartDate\n\(id.uuidString),\(iso(sunday))"

        let result = try CSVImporter.importBiteLedger(
            foodsCSV: minFoods, servingsCSV: minServings, logsCSV: minLogs,
            mealPlansCSV: planCSV, context: context
        )

        let plans = try context.fetch(FetchDescriptor<MealPlan>())
        XCTAssertEqual(plans.count, 1)
        XCTAssertEqual(plans[0].id, id)
        XCTAssertEqual(result.mealPlansCreated, 1)
    }

    func testImportMealPlans_mergeSkipsDuplicate() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let id = UUID()
        let existing = MealPlan(weekStartDate: sunday)
        existing.id = id
        context.insert(existing)
        try context.save()

        let planCSV = "id,weekStartDate\n\(id.uuidString),\(iso(sunday))"
        let result = try CSVImporter.importBiteLedger(
            foodsCSV: minFoods, servingsCSV: minServings, logsCSV: minLogs,
            mealPlansCSV: planCSV, skipExistingUUIDs: true, context: context
        )

        let plans = try context.fetch(FetchDescriptor<MealPlan>())
        XCTAssertEqual(plans.count, 1, "Merge mode must not duplicate existing UUID")
        XCTAssertEqual(result.mealPlansCreated, 0)
    }

    func testImportMealPlans_weekStartDateDedup() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let existingId = UUID()
        let existing = MealPlan(weekStartDate: sunday)
        existing.id = existingId
        context.insert(existing)
        try context.save()

        // Import a row with a different UUID but same weekStartDate.
        let newId = UUID()
        let planCSV = "id,weekStartDate\n\(newId.uuidString),\(iso(sunday))"
        let result = try CSVImporter.importBiteLedger(
            foodsCSV: minFoods, servingsCSV: minServings, logsCSV: minLogs,
            mealPlansCSV: planCSV, skipExistingUUIDs: true, context: context
        )

        let plans = try context.fetch(FetchDescriptor<MealPlan>())
        XCTAssertEqual(plans.count, 1, "Secondary weekStartDate dedup must prevent duplicate week")
        XCTAssertEqual(result.mealPlansCreated, 0, "No new plan created when week already exists")
    }

    // MARK: - MealPlanMeal import

    func testImportMealMeals_linksToPlan() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let planId = UUID()
        let mealId = UUID()
        let planCSV = "id,weekStartDate\n\(planId.uuidString),\(iso(sunday))"
        let mealCSV = "id,planId,date,mealType,name\n\(mealId.uuidString),\(planId.uuidString),\(iso(sunday)),Dinner,"

        _ = try CSVImporter.importBiteLedger(
            foodsCSV: minFoods, servingsCSV: minServings, logsCSV: minLogs,
            mealPlansCSV: planCSV, mealMealsCSV: mealCSV, context: context
        )

        let meals = try context.fetch(FetchDescriptor<MealPlanMeal>())
        XCTAssertEqual(meals.count, 1)
        XCTAssertNotNil(meals[0].mealPlan)
        XCTAssertEqual(meals[0].mealPlan?.id, planId)
    }

    func testImportMealMeals_invalidMealTypeSkipsRow() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let planId = UUID()
        let mealId = UUID()
        let planCSV = "id,weekStartDate\n\(planId.uuidString),\(iso(sunday))"
        let mealCSV = "id,planId,date,mealType,name\n\(mealId.uuidString),\(planId.uuidString),\(iso(sunday)),InvalidType,"

        let result = try CSVImporter.importBiteLedger(
            foodsCSV: minFoods, servingsCSV: minServings, logsCSV: minLogs,
            mealPlansCSV: planCSV, mealMealsCSV: mealCSV, context: context
        )

        let meals = try context.fetch(FetchDescriptor<MealPlanMeal>())
        XCTAssertEqual(meals.count, 0)
        XCTAssertFalse(result.errors.isEmpty, "Invalid mealType must produce an error entry")
    }

    func testImportMealMeals_missingPlanIdSkipsRow() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let unknownPlanId = UUID()
        let mealId = UUID()
        let planCSV = "id,weekStartDate"   // header only — no plans inserted
        let mealCSV = "id,planId,date,mealType,name\n\(mealId.uuidString),\(unknownPlanId.uuidString),\(iso(sunday)),Dinner,"

        let result = try CSVImporter.importBiteLedger(
            foodsCSV: minFoods, servingsCSV: minServings, logsCSV: minLogs,
            mealPlansCSV: planCSV, mealMealsCSV: mealCSV, context: context
        )

        let meals = try context.fetch(FetchDescriptor<MealPlanMeal>())
        XCTAssertEqual(meals.count, 0)
        XCTAssertFalse(result.errors.isEmpty, "Unknown planId must produce an error entry")
    }

    // MARK: - MealPlanMealItem import

    func testImportMealItems_recipeLinked() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let recipe = Recipe(name: "Pasta Carbonara")
        context.insert(recipe)
        try context.save()

        let planId = UUID(); let mealId = UUID(); let itemId = UUID()
        let planCSV = "id,weekStartDate\n\(planId.uuidString),\(iso(sunday))"
        let mealCSV = "id,planId,date,mealType,name\n\(mealId.uuidString),\(planId.uuidString),\(iso(sunday)),Dinner,"
        let itemCSV = "id,mealId,recipeId,foodItemId,servingSizeId,note,servingCount\n" +
                      "\(itemId.uuidString),\(mealId.uuidString),\(recipe.id.uuidString),,,,1"

        // skipExistingUUIDs: true so existingRecipeMap is populated with the pre-inserted recipe.
        _ = try CSVImporter.importBiteLedger(
            foodsCSV: minFoods, servingsCSV: minServings, logsCSV: minLogs,
            mealPlansCSV: planCSV, mealMealsCSV: mealCSV, mealItemsCSV: itemCSV,
            skipExistingUUIDs: true, context: context
        )

        let items = try context.fetch(FetchDescriptor<MealPlanMealItem>())
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].recipe?.id, recipe.id)
        XCTAssertNil(items[0].foodItem)
    }

    func testImportMealItems_foodItemLinked() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let food = FoodItem(name: "Chicken Breast", source: "test", nutritionMode: .per100g,
                            calories: 165, protein: 31, carbs: 0, fat: 3.6)
        context.insert(food)
        try context.save()

        let planId = UUID(); let mealId = UUID(); let itemId = UUID()
        let planCSV = "id,weekStartDate\n\(planId.uuidString),\(iso(sunday))"
        let mealCSV = "id,planId,date,mealType,name\n\(mealId.uuidString),\(planId.uuidString),\(iso(sunday)),Lunch,"
        let itemCSV = "id,mealId,recipeId,foodItemId,servingSizeId,note,servingCount\n" +
                      "\(itemId.uuidString),\(mealId.uuidString),,\(food.id.uuidString),,,1"

        // skipExistingUUIDs: true so existingFoodMap is populated with the pre-inserted food.
        _ = try CSVImporter.importBiteLedger(
            foodsCSV: minFoods, servingsCSV: minServings, logsCSV: minLogs,
            mealPlansCSV: planCSV, mealMealsCSV: mealCSV, mealItemsCSV: itemCSV,
            skipExistingUUIDs: true, context: context
        )

        let items = try context.fetch(FetchDescriptor<MealPlanMealItem>())
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].foodItem?.id, food.id)
        XCTAssertNil(items[0].recipe)
    }

    func testImportMealItems_noteOnlyItem() throws {
        let container = try makeContainer()
        let context = container.mainContext

        let planId = UUID(); let mealId = UUID(); let itemId = UUID()
        let planCSV = "id,weekStartDate\n\(planId.uuidString),\(iso(sunday))"
        let mealCSV = "id,planId,date,mealType,name\n\(mealId.uuidString),\(planId.uuidString),\(iso(sunday)),Dinner,"
        let itemCSV = "id,mealId,recipeId,foodItemId,servingSizeId,note,servingCount\n" +
                      "\(itemId.uuidString),\(mealId.uuidString),,,,Sushi,1"

        _ = try CSVImporter.importBiteLedger(
            foodsCSV: minFoods, servingsCSV: minServings, logsCSV: minLogs,
            mealPlansCSV: planCSV, mealMealsCSV: mealCSV, mealItemsCSV: itemCSV,
            context: context
        )

        let items = try context.fetch(FetchDescriptor<MealPlanMealItem>())
        XCTAssertEqual(items.count, 1)
        XCTAssertTrue(items[0].isNoteOnly)
        XCTAssertEqual(items[0].note, "Sushi")
    }

    func testImportMealItems_xorAllEmptySkipsRow() throws {
        let container = try makeContainer()
        let context = container.mainContext

        let planId = UUID(); let mealId = UUID(); let itemId = UUID()
        let planCSV = "id,weekStartDate\n\(planId.uuidString),\(iso(sunday))"
        let mealCSV = "id,planId,date,mealType,name\n\(mealId.uuidString),\(planId.uuidString),\(iso(sunday)),Dinner,"
        // recipeId, foodItemId, and note are all empty
        let itemCSV = "id,mealId,recipeId,foodItemId,servingSizeId,note,servingCount\n" +
                      "\(itemId.uuidString),\(mealId.uuidString),,,,, 1"

        let result = try CSVImporter.importBiteLedger(
            foodsCSV: minFoods, servingsCSV: minServings, logsCSV: minLogs,
            mealPlansCSV: planCSV, mealMealsCSV: mealCSV, mealItemsCSV: itemCSV,
            context: context
        )

        let items = try context.fetch(FetchDescriptor<MealPlanMealItem>())
        XCTAssertEqual(items.count, 0, "Row with no recipe/food/note must be skipped")
        XCTAssertFalse(result.errors.isEmpty, "XOR-empty row must produce an error entry")
    }

    func testImportMealItems_unknownMealIdSkipsRow() throws {
        let container = try makeContainer()
        let context = container.mainContext

        let planId = UUID(); let unknownMealId = UUID(); let itemId = UUID()
        let planCSV = "id,weekStartDate\n\(planId.uuidString),\(iso(sunday))"
        let mealCSV = "id,planId,date,mealType,name"   // header only — no meals
        let itemCSV = "id,mealId,recipeId,foodItemId,servingSizeId,note,servingCount\n" +
                      "\(itemId.uuidString),\(unknownMealId.uuidString),,,,Sushi,1"

        let result = try CSVImporter.importBiteLedger(
            foodsCSV: minFoods, servingsCSV: minServings, logsCSV: minLogs,
            mealPlansCSV: planCSV, mealMealsCSV: mealCSV, mealItemsCSV: itemCSV,
            context: context
        )

        let items = try context.fetch(FetchDescriptor<MealPlanMealItem>())
        XCTAssertEqual(items.count, 0, "Row with unknown mealId must be skipped")
        XCTAssertFalse(result.errors.isEmpty, "Unknown mealId must produce an error entry")
    }

    // MARK: - Backward compat: missing meal CSVs imports cleanly

    func testImportBiteLedger_withoutMealPlanCSVs_importsCleanly() throws {
        let container = try makeContainer()
        let context = container.mainContext

        let result = try CSVImporter.importBiteLedger(
            foodsCSV: minFoods, servingsCSV: minServings, logsCSV: minLogs,
            context: context
        )

        XCTAssertEqual(result.mealPlansCreated, 0)
        XCTAssertEqual(result.mealMealsCreated, 0)
        XCTAssertEqual(result.mealItemsCreated, 0)
        XCTAssertTrue(result.errors.isEmpty, "No errors expected when meal CSVs are absent")
    }
}

// MARK: - T-12-RestoreUpdate: BackupManifest Tests

final class T12BackupManifestTests: XCTestCase {

    func testStats_decodesOldBackupWithoutMealPlansKey() throws {
        let json = #"{"foods":5,"logs":10,"recipes":2}"#
        let data = Data(json.utf8)
        let decoder = JSONDecoder()
        let stats = try decoder.decode(BackupManifest.Stats.self, from: data)
        XCTAssertEqual(stats.foods, 5)
        XCTAssertEqual(stats.logs, 10)
        XCTAssertEqual(stats.recipes, 2)
        XCTAssertNil(stats.mealPlans,
                     "mealPlans must decode as nil when key is absent (backward compat with pre-SchemaV5 backups)")
    }
}

// MARK: - T-12-RestoreUpdate: BackupService Integration Tests

@MainActor
final class T12BackupServiceIntegrationTests: XCTestCase {

    private func makeContainer() throws -> ModelContainer {
        let schema = Schema(BiteLedgerSchemaV5.models)
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        do {
            return try ModelContainer(for: schema, configurations: [config])
        } catch {
            throw XCTSkip("SwiftData unavailable: \(error)")
        }
    }

    private var sunday: Date {
        var c = DateComponents()
        c.year = 2026; c.month = 4; c.day = 5; c.hour = 0; c.minute = 0; c.second = 0
        return Calendar.current.date(from: c)!
    }

    /// Seeds the minimum data needed: 1 food (satisfies exporter), plus 1 MealPlan /
    /// 1 MealPlanMeal / 1 MealPlanMealItem so the meal plan round-trip tests have
    /// something to verify.
    @discardableResult
    private func seedMealPlanData(in context: ModelContext) throws -> (plan: MealPlan, meal: MealPlanMeal, item: MealPlanMealItem) {
        let food = FoodItem(name: "Seed Food", source: "test", nutritionMode: .per100g,
                            calories: 100, protein: 10, carbs: 20, fat: 5)
        context.insert(food)

        let plan = MealPlan(weekStartDate: sunday)
        context.insert(plan)

        let meal = MealPlanMeal(mealPlan: plan, date: sunday, mealType: .dinner)
        meal.name = "Test Dinner"
        context.insert(meal)

        let item = MealPlanMealItem(meal: meal)
        item.note = "Sushi night"
        context.insert(item)

        try context.save()
        return (plan, meal, item)
    }

    // Verify meal plan CSV files are included in the backup by doing a full round-trip.
    // If meal_plans.csv were absent from the ZIP, mealPlansImported would be 0.
    func testCreateBackup_containsMealPlanCSVFiles_verifiedViaRoundTrip() async throws {
        let container = try makeContainer()
        let context = container.mainContext
        try seedMealPlanData(in: context)

        let zipURL = try await BackupService.createBackup(context: context)
        defer { try? FileManager.default.removeItem(at: zipURL) }

        await BackupService.resetDatabase(scope: .everything, context: context)
        let result = try await BackupService.restoreBackup(
            from: zipURL, conflictMode: .replaceAll, context: context
        )

        XCTAssertEqual(result.mealPlansImported, 1, "meal_plans.csv must be present and contain 1 plan")
        XCTAssertEqual(result.mealMealsImported, 1)
        XCTAssertEqual(result.mealItemsImported, 1)
        let plans = try context.fetch(FetchDescriptor<MealPlan>())
        XCTAssertEqual(plans.count, 1)
    }

    func testRestoreBackup_merge_skipsExistingUUIDs() async throws {
        let container = try makeContainer()
        let context = container.mainContext
        let (plan, _, _) = try seedMealPlanData(in: context)
        let originalPlanId = plan.id

        let zipURL = try await BackupService.createBackup(context: context)
        defer { try? FileManager.default.removeItem(at: zipURL) }

        // Add a second plan to the live store (should survive after merge).
        let nextSunday = Calendar.current.date(byAdding: .day, value: 7, to: sunday)!
        let extraPlan = MealPlan(weekStartDate: nextSunday)
        context.insert(extraPlan)
        try context.save()
        let extraPlanId = extraPlan.id

        // Merge — original UUID already exists, must not be duplicated.
        let result = try await BackupService.restoreBackup(
            from: zipURL, conflictMode: .merge, context: context
        )

        XCTAssertEqual(result.mealPlansImported, 0, "Existing UUID must be skipped in merge mode")
        let plans = try context.fetch(FetchDescriptor<MealPlan>())
        XCTAssertEqual(plans.count, 2, "Extra plan must survive merge")
        XCTAssertTrue(plans.contains { $0.id == originalPlanId })
        XCTAssertTrue(plans.contains { $0.id == extraPlanId })
    }

    func testRoundTrip_exportRestoreProducesIdenticalData() async throws {
        let container = try makeContainer()
        let context = container.mainContext
        let (plan, meal, item) = try seedMealPlanData(in: context)

        let originalPlanId  = plan.id
        let originalMealId  = meal.id
        let originalMealName = meal.name
        let originalItemId  = item.id
        let originalNote    = item.note

        let zipURL = try await BackupService.createBackup(context: context)
        defer { try? FileManager.default.removeItem(at: zipURL) }

        await BackupService.resetDatabase(scope: .everything, context: context)
        _ = try await BackupService.restoreBackup(
            from: zipURL, conflictMode: .replaceAll, context: context
        )

        let plans = try context.fetch(FetchDescriptor<MealPlan>())
        XCTAssertEqual(plans.count, 1)
        XCTAssertEqual(plans[0].id, originalPlanId, "Plan UUID must survive round-trip")

        let meals = try context.fetch(FetchDescriptor<MealPlanMeal>())
        XCTAssertEqual(meals.count, 1)
        XCTAssertEqual(meals[0].id,   originalMealId)
        XCTAssertEqual(meals[0].name, originalMealName)

        let items = try context.fetch(FetchDescriptor<MealPlanMealItem>())
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].id,   originalItemId)
        XCTAssertEqual(items[0].note, originalNote)
    }
}

// MARK: - PendingIngredient Save Round-Trip (T-10)

final class PendingIngredientTests: XCTestCase {

    /// Verifies that RecipeEditorView.PendingIngredient captures food + serving +
    /// quantity faithfully and that the data survives a SwiftData round-trip when
    /// written to RecipeIngredient.
    func testPendingIngredient_roundTrip_preservesAllFields() throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container: ModelContainer
        do {
            container = try ModelContainer(
                for: FoodItem.self, ServingSize.self, Recipe.self, RecipeIngredient.self,
                configurations: config
            )
        } catch {
            throw XCTSkip("SwiftData ModelContainer unavailable in this test environment. Error: \(error)")
        }
        let context = ModelContext(container)

        // Build a minimal per-serving food with one serving size.
        let food = FoodItem(
            name: "Peanut Butter",
            source: "test",
            nutritionMode: .perServing,
            calories: 190, protein: 7, carbs: 6, fat: 16
        )
        let serving = ServingSize(
            label: "2 tbsp",
            gramWeight: 32,
            isDefault: true,
            sortOrder: 0,
            unit: "tbsp"
        )
        serving.foodItem = food
        context.insert(food)
        context.insert(serving)

        // Build a PendingIngredient (the working-copy type in RecipeEditorView).
        var pending = RecipeEditorView.PendingIngredient(
            food: food, serving: serving, quantity: 2.5
        )
        pending.rawText        = "2.5 tbsp peanut butter"
        pending.recipeQuantity = 2.5
        pending.recipeUnit     = "tbsp"

        // Verify the PendingIngredient fields are captured correctly.
        XCTAssertEqual(pending.food.name,    "Peanut Butter")
        XCTAssertEqual(pending.serving.label, "2 tbsp")
        XCTAssertEqual(pending.quantity,      2.5, accuracy: 0.001)
        XCTAssertEqual(pending.rawText,       "2.5 tbsp peanut butter")
        XCTAssertEqual(pending.recipeQuantity, 2.5)
        XCTAssertEqual(pending.recipeUnit,    "tbsp")

        // Write through to RecipeIngredient (mirrors RecipeEditorView.saveChanges()).
        let recipe = Recipe(name: "Test Recipe", servingsYield: 4, sourceURL: nil, directions: [])
        context.insert(recipe)

        let ingredient = RecipeIngredient(quantity: pending.quantity, sortOrder: 0)
        ingredient.foodItem       = pending.food
        ingredient.servingSize    = pending.serving
        ingredient.rawText        = pending.rawText
        ingredient.recipeQuantity = pending.recipeQuantity
        ingredient.recipeUnit     = pending.recipeUnit
        ingredient.recipe         = recipe
        context.insert(ingredient)
        try context.save()

        // Fetch back and verify all fields survived the round-trip.
        let fetched = try context.fetch(FetchDescriptor<RecipeIngredient>())
        XCTAssertEqual(fetched.count, 1)
        let ri = fetched[0]
        XCTAssertEqual(ri.quantity,      2.5, accuracy: 0.001)
        XCTAssertEqual(ri.foodItem?.name, "Peanut Butter")
        XCTAssertEqual(ri.servingSize?.label, "2 tbsp")
        XCTAssertEqual(ri.rawText,        "2.5 tbsp peanut butter")
        XCTAssertEqual(ri.recipeQuantity, 2.5)
        XCTAssertEqual(ri.recipeUnit,     "tbsp")
    }

    /// Verifies that PendingIngredient.id is unique for each instance (Identifiable conformance).
    func testPendingIngredient_ids_areUnique() throws {
        let food = FoodItem(
            name: "Apple", source: "test", nutritionMode: .per100g,
            calories: 52, protein: 0.3, carbs: 14, fat: 0.2
        )
        let serving = ServingSize(
            label: "1 medium", gramWeight: 182, isDefault: true, sortOrder: 0, unit: nil
        )
        serving.foodItem = food

        let p1 = RecipeEditorView.PendingIngredient(food: food, serving: serving, quantity: 1.0)
        let p2 = RecipeEditorView.PendingIngredient(food: food, serving: serving, quantity: 1.0)
        XCTAssertNotEqual(p1.id, p2.id, "Each PendingIngredient must have a distinct UUID")
    }
}

// MARK: - ServingSize.safeDelete Tests (RecipeIngredient nullify crash fix)

@MainActor
final class ServingSizeSafeDeleteTests: XCTestCase {

    private func makeContainer() throws -> ModelContainer {
        let schema = Schema(BiteLedgerSchemaV4.models)
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        do {
            return try ModelContainer(for: schema, configurations: [config])
        } catch {
            throw XCTSkip("SwiftData ModelContainer unavailable in this test environment. Error: \(error)")
        }
    }

    func testSafeDelete_nullifiesRecipeIngredientReference() throws {
        let container = try makeContainer()
        let context = container.mainContext

        let food = FoodItem(
            name: "Peanut Butter", source: "test", nutritionMode: .per100g,
            calories: 588, protein: 25, carbs: 20, fat: 50
        )
        context.insert(food)

        let serving = ServingSize(label: "1 tbsp", gramWeight: 16, isDefault: true, sortOrder: 0, unit: "tbsp")
        serving.foodItem = food
        context.insert(serving)
        food.servingSizes.append(serving)

        let recipe = Recipe(name: "PB Toast")
        context.insert(recipe)

        let ingredient = RecipeIngredient(quantity: 2.0)
        ingredient.recipe = recipe
        ingredient.foodItem = food
        ingredient.servingSize = serving
        context.insert(ingredient)
        recipe.ingredients.append(ingredient)

        try context.save()

        try ServingSize.safeDelete(serving, in: context)
        try context.save()

        let ingredients = try context.fetch(FetchDescriptor<RecipeIngredient>())
        XCTAssertEqual(ingredients.count, 1, "Deleting a ServingSize must not delete the RecipeIngredient that referenced it")
        XCTAssertNil(
            ingredients[0].servingSize,
            "RecipeIngredient.servingSize must be nullified before the ServingSize is deleted — this relationship has no declared inverse, so SwiftData won't do it automatically"
        )

        let servingSizes = try context.fetch(FetchDescriptor<ServingSize>())
        XCTAssertTrue(servingSizes.isEmpty, "ServingSize should actually be deleted")
    }

    func testSafeDelete_withNoReferencingIngredients_stillDeletes() throws {
        let container = try makeContainer()
        let context = container.mainContext

        let food = FoodItem(
            name: "Banana", source: "test", nutritionMode: .per100g,
            calories: 89, protein: 1.1, carbs: 23, fat: 0.3
        )
        context.insert(food)
        let serving = ServingSize(label: "1 medium", gramWeight: 118, isDefault: true, sortOrder: 0, unit: nil)
        serving.foodItem = food
        context.insert(serving)
        food.servingSizes.append(serving)
        try context.save()

        try ServingSize.safeDelete(serving, in: context)
        try context.save()

        let servingSizes = try context.fetch(FetchDescriptor<ServingSize>())
        XCTAssertTrue(servingSizes.isEmpty)
    }
}

// MARK: - MyFoodsQuery Tests (My Foods search perf fix — SQL predicate instead of full-table scan)

@MainActor
final class MyFoodsQueryTests: XCTestCase {

    private func makeContainer() throws -> ModelContainer {
        let schema = Schema(BiteLedgerSchemaV4.models)
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        do {
            return try ModelContainer(for: schema, configurations: [config])
        } catch {
            throw XCTSkip("SwiftData ModelContainer unavailable in this test environment. Error: \(error)")
        }
    }

    @discardableResult
    private func makeFood(
        in context: ModelContext, name: String, brand: String? = nil, source: String = "Manual"
    ) -> FoodItem {
        let food = FoodItem(
            name: name, brand: brand, source: source, nutritionMode: .per100g,
            calories: 100, protein: 5, carbs: 10, fat: 2
        )
        context.insert(food)
        return food
    }

    func testFetch_emptySearch_excludesCatalogSeeds() throws {
        let container = try makeContainer()
        let context = container.mainContext
        makeFood(in: context, name: "Homemade Chili", source: "Manual")
        makeFood(in: context, name: "Seeded Apple", source: "usda_seed_123")
        try context.save()

        let results = MyFoodsQuery.fetch(searchText: "", sortOrder: .dateAdded, context: context)
        XCTAssertEqual(results.map(\.name), ["Homemade Chili"])
    }

    func testFetch_searchText_matchesNameSubstring() throws {
        let container = try makeContainer()
        let context = container.mainContext
        makeFood(in: context, name: "Greek Yogurt", source: "Manual")
        makeFood(in: context, name: "Chicken Breast", source: "Manual")
        try context.save()

        let results = MyFoodsQuery.fetch(searchText: "greek", sortOrder: .dateAdded, context: context)
        XCTAssertEqual(results.map(\.name), ["Greek Yogurt"])
    }

    func testFetch_searchText_matchesBrandSubstring() throws {
        let container = try makeContainer()
        let context = container.mainContext
        makeFood(in: context, name: "Cereal", brand: "Life", source: "Manual")
        makeFood(in: context, name: "Cereal", brand: "Cheerios", source: "Manual")
        try context.save()

        let results = MyFoodsQuery.fetch(searchText: "life", sortOrder: .dateAdded, context: context)
        XCTAssertEqual(results.map(\.brand), ["Life"])
    }

    func testFetch_apiSourcedFood_requiresLoggedHistory() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let logged = makeFood(in: context, name: "USDA Apple Logged", source: "usda_12345")
        makeFood(in: context, name: "USDA Apple Ghost", source: "usda_67890")
        try context.save()

        FoodHistoryEntry.upsert(food: logged, mealType: .breakfast, in: context)
        try context.save()

        let results = MyFoodsQuery.fetch(searchText: "usda apple", sortOrder: .dateAdded, context: context)
        XCTAssertEqual(results.map(\.name), ["USDA Apple Logged"],
                       "API-sourced foods must require personal log history to appear (ghost-food guard)")
    }

    func testFetch_userCreatedSource_alwaysIncluded_evenUnlogged() throws {
        let container = try makeContainer()
        let context = container.mainContext
        makeFood(in: context, name: "My Custom Soup", source: "Manual")
        try context.save()

        let results = MyFoodsQuery.fetch(searchText: "soup", sortOrder: .dateAdded, context: context)
        XCTAssertEqual(results.map(\.name), ["My Custom Soup"])
    }

    func testFetch_sortOrderLastUsed_ordersByHistoryDateDescending() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let older = makeFood(in: context, name: "Older Food", source: "Manual")
        let newer = makeFood(in: context, name: "Newer Food", source: "Manual")
        try context.save()

        FoodHistoryEntry.upsert(food: older, mealType: .breakfast, in: context)
        try context.save()
        let entries = try context.fetch(FetchDescriptor<FoodHistoryEntry>())
        entries.first { $0.food?.id == older.id }?.lastLoggedDate = Date().addingTimeInterval(-86400)

        FoodHistoryEntry.upsert(food: newer, mealType: .breakfast, in: context)
        try context.save()

        let results = MyFoodsQuery.fetch(searchText: "", sortOrder: .lastUsed, context: context)
        XCTAssertEqual(results.map(\.name), ["Newer Food", "Older Food"])
    }
}

// MARK: - FoodItem.safeDelete Tests (no dangling refs from no-inverse relationships)

@MainActor
final class FoodItemSafeDeleteTests: XCTestCase {

    private func makeContainer() throws -> ModelContainer {
        let schema = Schema(BiteLedgerSchemaV4.models)
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        do {
            return try ModelContainer(for: schema, configurations: [config])
        } catch {
            throw XCTSkip("SwiftData ModelContainer unavailable in this test environment. Error: \(error)")
        }
    }

    func testSafeDelete_foodUsedByRecipe_clearsIngredientRefsAndKeepsLogs() throws {
        let container = try makeContainer()
        let context = container.mainContext

        let food = FoodItem(name: "Peanut Butter", source: "Manual", nutritionMode: .per100g,
                            calories: 588, protein: 25, carbs: 20, fat: 50)
        context.insert(food)
        let serving = ServingSize(label: "1 tbsp", gramWeight: 16, isDefault: true, unit: "tbsp")
        context.insert(serving)
        serving.foodItem = food

        let recipe = Recipe(name: "PB Toast")
        context.insert(recipe)
        let ingredient = RecipeIngredient(quantity: 2)
        context.insert(ingredient)
        ingredient.foodItem = food
        ingredient.servingSize = serving
        recipe.ingredients.append(ingredient)

        let log = FoodLog.create(mealType: .breakfast, quantity: 1, food: food, serving: serving,
                                 context: context)
        context.insert(log)
        try context.save()
        let loggedCalories = log.caloriesAtLogTime

        XCTAssertEqual(try context.fetchCount(FetchDescriptor<FoodHistoryEntry>()), 1)

        try FoodItem.safeDelete(food, in: context)
        try context.save()

        XCTAssertEqual(try context.fetchCount(FetchDescriptor<FoodItem>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<ServingSize>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<FoodHistoryEntry>()), 0)

        let ingredients = try context.fetch(FetchDescriptor<RecipeIngredient>())
        XCTAssertEqual(ingredients.count, 1)
        XCTAssertNil(ingredients[0].foodItem)
        XCTAssertNil(ingredients[0].servingSize)

        let logs = try context.fetch(FetchDescriptor<FoodLog>())
        XCTAssertEqual(logs.count, 1, "Logs must survive food deletion")
        XCTAssertNil(logs[0].foodItem)
        XCTAssertEqual(logs[0].caloriesAtLogTime, loggedCalories, accuracy: 0.001)
    }
}

// MARK: - StreakCalculator Tests

@MainActor
final class StreakCalculatorTests: XCTestCase {

    private let calendar = Calendar.current
    // Fixed "now": noon, so day arithmetic never crosses a DST boundary edge.
    private lazy var now: Date = {
        var c = calendar.dateComponents([.year, .month, .day], from: Date())
        c.hour = 12
        return calendar.date(from: c)!
    }()

    private func makeContainer() throws -> ModelContainer {
        let schema = Schema(BiteLedgerSchemaV4.models)
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        do {
            return try ModelContainer(for: schema, configurations: [config])
        } catch {
            throw XCTSkip("SwiftData ModelContainer unavailable in this test environment. Error: \(error)")
        }
    }

    private func day(_ offset: Int) -> Date {
        calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now))!
    }

    private func addLog(daysAgo: Int, in context: ModelContext) {
        let ts = calendar.date(byAdding: .hour, value: 12, to: day(-daysAgo))!
        context.insert(FoodLog(timestamp: ts, mealType: .lunch, quantity: 1, caloriesAtLogTime: 100,
                               proteinAtLogTime: 0, carbsAtLogTime: 0, fatAtLogTime: 0))
    }

    func testNoLogsToday_doesNotBreakStreak() throws {
        let container = try makeContainer()
        let context = container.mainContext
        addLog(daysAgo: 1, in: context)
        addLog(daysAgo: 2, in: context)
        let prefs = UserPreferences(); context.insert(prefs)

        XCTAssertEqual(StreakCalculator.currentStreak(prefs: prefs, context: context, now: now), 2)
        XCTAssertEqual(prefs.cachedStreak, 2)
        XCTAssertEqual(prefs.streakCachedDate, day(-1), "Anchor is the last logged day")
    }

    /// Bug #2: HistoryView used to write cachedStreak = 0 dated today before today's first
    /// log, and TodayView trusted it — the streak collapsed to 1 on the next log.
    func testPoisonedZeroCacheForToday_isIgnored() throws {
        let container = try makeContainer()
        let context = container.mainContext
        addLog(daysAgo: 1, in: context)
        addLog(daysAgo: 2, in: context)
        addLog(daysAgo: 3, in: context)
        let prefs = UserPreferences(); context.insert(prefs)
        prefs.cachedStreak = 0
        prefs.streakCachedDate = now

        XCTAssertEqual(StreakCalculator.currentStreak(prefs: prefs, context: context, now: now), 3)

        // First log of today extends the cache, and a recompute agrees.
        StreakCalculator.recordFirstLogToday(prefs: prefs, now: now)
        addLog(daysAgo: 0, in: context)
        XCTAssertEqual(prefs.cachedStreak, 4)
        XCTAssertEqual(StreakCalculator.currentStreak(prefs: prefs, context: context, now: now), 4)
    }

    /// Legacy poison: old code incremented a 0 cache to 1 on today's first log.
    func testUndercountedCache_isDetectedAndRecomputed() throws {
        let container = try makeContainer()
        let context = container.mainContext
        for d in 0...4 { addLog(daysAgo: d, in: context) }
        let prefs = UserPreferences(); context.insert(prefs)
        prefs.cachedStreak = 1
        prefs.streakCachedDate = now

        XCTAssertEqual(StreakCalculator.currentStreak(prefs: prefs, context: context, now: now), 5)
    }

    /// Bug #3: a cache written on a day that never got a log must not bridge that gap.
    func testCacheAnchoredOnMissedDay_doesNotBridgeGap() throws {
        let container = try makeContainer()
        let context = container.mainContext
        // Logged 4, 3, 2 days ago; nothing yesterday; logged today.
        addLog(daysAgo: 4, in: context)
        addLog(daysAgo: 3, in: context)
        addLog(daysAgo: 2, in: context)
        addLog(daysAgo: 0, in: context)
        let prefs = UserPreferences(); context.insert(prefs)
        // Old-style cache written yesterday morning before any log: streak-through-2-days-ago = 3.
        prefs.cachedStreak = 3
        prefs.streakCachedDate = calendar.date(byAdding: .hour, value: 8, to: day(-1))!

        XCTAssertEqual(StreakCalculator.currentStreak(prefs: prefs, context: context, now: now), 1)
    }

    func testValidCache_isUsedAndExtended() throws {
        let container = try makeContainer()
        let context = container.mainContext
        for d in 0...3 { addLog(daysAgo: d, in: context) }
        let prefs = UserPreferences(); context.insert(prefs)
        prefs.cachedStreak = 3            // days 3, 2, 1
        prefs.streakCachedDate = day(-1)

        XCTAssertEqual(StreakCalculator.currentStreak(prefs: prefs, context: context, now: now), 4)
        XCTAssertEqual(prefs.streakCachedDate, day(0))
        XCTAssertEqual(prefs.cachedStreak, 4)
    }

    func testRecordTodayCleared_rollsBackToYesterday() throws {
        let container = try makeContainer()
        let context = container.mainContext
        for d in 1...2 { addLog(daysAgo: d, in: context) }
        let prefs = UserPreferences(); context.insert(prefs)
        prefs.cachedStreak = 3
        prefs.streakCachedDate = day(0)   // today's only log was just deleted

        StreakCalculator.recordTodayCleared(prefs: prefs, now: now)
        XCTAssertEqual(prefs.cachedStreak, 2)
        XCTAssertEqual(prefs.streakCachedDate, day(-1))
        XCTAssertEqual(StreakCalculator.currentStreak(prefs: prefs, context: context, now: now), 2)
    }

    func testNoLogsAtAll_isZeroAndClearsCache() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let prefs = UserPreferences(); context.insert(prefs)
        prefs.cachedStreak = 7
        prefs.streakCachedDate = day(-1)

        XCTAssertEqual(StreakCalculator.currentStreak(prefs: prefs, context: context, now: now), 0)
        XCTAssertNil(prefs.streakCachedDate)
    }
}

// MARK: - FoodLog.duplicate Tests ("Copy yesterday")

@MainActor
final class FoodLogDuplicateTests: XCTestCase {

    private func makeContainer() throws -> ModelContainer {
        let schema = Schema(BiteLedgerSchemaV4.models)
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        do {
            return try ModelContainer(for: schema, configurations: [config])
        } catch {
            throw XCTSkip("SwiftData ModelContainer unavailable in this test environment. Error: \(error)")
        }
    }

    private func makeFoodAndServing(in context: ModelContext) -> (FoodItem, ServingSize) {
        let food = FoodItem(name: "Oats", source: "Manual", nutritionMode: .per100g,
                            calories: 380, protein: 13, carbs: 68, fat: 7)
        context.insert(food)
        let serving = ServingSize(label: "1 cup", gramWeight: 80, isDefault: true, unit: "cup")
        context.insert(serving)
        serving.foodItem = food
        return (food, serving)
    }

    func testDuplicate_preservesLoggedAmountUnitAndFrozenNutrition() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let (food, serving) = makeFoodAndServing(in: context)

        // "150 g" logged against a 1-cup (80 g) serving → quantity 1.875.
        let original = FoodLog.create(mealType: .breakfast, quantity: 1.875, food: food,
                                      serving: serving, loggedAmount: 150, loggedUnit: "g")
        context.insert(original)
        original.caloriesAtLogTime = 999      // simulate a snapshot that differs from today's food
        original.vitaminDAtLogTime = 4.2

        let copy = try XCTUnwrap(FoodLog.duplicate(original, mealType: .lunch, timestamp: Date()))
        XCTAssertEqual(copy.mealType, .lunch)
        XCTAssertEqual(copy.loggedAmount, 150)
        XCTAssertEqual(copy.loggedUnit, "g", "must not drift to the serving's unit")
        XCTAssertEqual(copy.quantity, 1.875, accuracy: 0.0001)
        XCTAssertEqual(copy.gramAmount, original.gramAmount, accuracy: 0.0001)
        XCTAssertEqual(copy.caloriesAtLogTime, 999, accuracy: 0.0001)
        XCTAssertEqual(copy.vitaminDAtLogTime ?? -1, 4.2, accuracy: 0.0001)
        XCTAssertTrue(copy.servingSize === serving)
    }

    func testDuplicate_deletedServing_stillCopies() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let (food, serving) = makeFoodAndServing(in: context)
        let original = FoodLog.create(mealType: .breakfast, quantity: 1, food: food, serving: serving)
        context.insert(original)
        original.servingSize = nil

        let copy = try XCTUnwrap(FoodLog.duplicate(original, mealType: .breakfast, timestamp: Date()))
        XCTAssertNil(copy.servingSize)
        XCTAssertEqual(copy.caloriesAtLogTime, original.caloriesAtLogTime, accuracy: 0.0001)
    }

    func testDuplicate_deletedFood_returnsNil() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let (food, serving) = makeFoodAndServing(in: context)
        let original = FoodLog.create(mealType: .breakfast, quantity: 1, food: food, serving: serving)
        context.insert(original)
        original.foodItem = nil

        XCTAssertNil(FoodLog.duplicate(original, mealType: .breakfast, timestamp: Date()))
    }
}

// MARK: - Nominal (placeholder) serving weight Tests — SchemaV5 isNominalWeight

@MainActor
final class NominalWeightTests: XCTestCase {

    private func makeContainer() throws -> ModelContainer {
        let schema = Schema(BiteLedgerSchemaV4.models)
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        do {
            return try ModelContainer(for: schema, configurations: [config])
        } catch {
            throw XCTSkip("SwiftData ModelContainer unavailable in this test environment. Error: \(error)")
        }
    }

    /// A food entered as "1 sandwich = 300 cal" with no weight, stored like ManualFoodEntryView does.
    private func makePlaceholderFood(in context: ModelContext, label: String = "1 sandwich",
                                     source: String = "Manual") -> (FoodItem, ServingSize) {
        let food = FoodItem(name: "Club Sandwich", source: source, nutritionMode: .perServing,
                            calories: 300, protein: 20, carbs: 30, fat: 10)
        food.normalizeToPerHundredGrams(gramWeightPerServing: nil)
        context.insert(food)
        let serving = ServingSize.nominal(label: label)
        context.insert(serving)
        serving.foodItem = food
        return (food, serving)
    }

    private func perServingCalories(_ food: FoodItem) -> Double {
        NutritionCalculator.preview(food: food, serving: food.defaultServing, quantity: 1).calories
    }

    func testPlaceholder_isNotARealWeight() throws {
        let container = try makeContainer()
        let (food, serving) = makePlaceholderFood(in: container.mainContext)
        XCTAssertNil(serving.realGramWeight)
        XCTAssertFalse(food.hasKnownWeight)
        XCTAssertEqual(serving.displayLabel, "1 sandwich", "placeholder must not show as (100g)")
        XCTAssertEqual(perServingCalories(food), 300, accuracy: 0.001)
    }

    func testSetWeight_placeholderToReal_keepsPerServingCalories() throws {
        let container = try makeContainer()
        let (food, serving) = makePlaceholderFood(in: container.mainContext)

        food.setDefaultServingWeight(150)

        XCTAssertEqual(serving.realGramWeight, 150)
        XCTAssertEqual(serving.isNominalWeight, false)
        XCTAssertTrue(food.hasKnownWeight)
        XCTAssertEqual(food.calories, 200, accuracy: 0.001, "300 cal / 150 g = 200 cal per 100 g")
        XCTAssertEqual(perServingCalories(food), 300, accuracy: 0.001)
    }

    func testSetWeight_realToBlank_keepsPerServingCaloriesAndBecomesPlaceholder() throws {
        let container = try makeContainer()
        let (food, serving) = makePlaceholderFood(in: container.mainContext)
        food.setDefaultServingWeight(150)

        food.setDefaultServingWeight(nil)

        XCTAssertEqual(serving.isNominalWeight, true)
        XCTAssertEqual(serving.gramWeight, 100)
        XCTAssertNil(serving.realGramWeight)
        XCTAssertEqual(perServingCalories(food), 300, accuracy: 0.001)
    }

    func testSetWeight_realToReal_keepsPer100g() throws {
        let container = try makeContainer()
        let (food, _) = makePlaceholderFood(in: container.mainContext)
        food.setDefaultServingWeight(150)       // 200 cal/100g

        food.setDefaultServingWeight(75)

        XCTAssertEqual(food.calories, 200, accuracy: 0.001)
        XCTAssertEqual(perServingCalories(food), 150, accuracy: 0.001)
    }

    func testSetWeight_placeholderToBlank_isNoOp() throws {
        let container = try makeContainer()
        let (food, serving) = makePlaceholderFood(in: container.mainContext)
        food.setDefaultServingWeight(nil)
        XCTAssertEqual(serving.isNominalWeight, true)
        XCTAssertEqual(food.calories, 300, accuracy: 0.001)
    }

    func testBackfill_classifiesLegacy100gServings() throws {
        let container = try makeContainer()
        let context = container.mainContext

        func legacy(_ label: String, source: String, grams: Double = 100) -> ServingSize {
            let food = FoodItem(name: label, source: source, nutritionMode: .per100g,
                                calories: 100, protein: 1, carbs: 1, fat: 1)
            context.insert(food)
            let s = ServingSize(label: label, gramWeight: grams, isDefault: true)  // isNominalWeight nil
            context.insert(s); s.foodItem = food
            return s
        }
        let manualSandwich = legacy("1 sandwich", source: "Manual")
        let loseItCup      = legacy("1 cup", source: "LoseIt Import")
        let manual100g     = legacy("100g", source: "Manual")
        let usda           = legacy("1 cup", source: "usda_12345")
        let recipe         = legacy("1 serving", source: "recipe_ABC")
        let notHundred     = legacy("1 bar", source: "Manual", grams: 40)
        try context.save()

        XCTAssertEqual(try NominalWeightBackfill.run(in: context), 5)
        XCTAssertEqual(manualSandwich.isNominalWeight, true)
        XCTAssertEqual(loseItCup.isNominalWeight, true)
        XCTAssertEqual(recipe.isNominalWeight, true)
        XCTAssertEqual(manual100g.isNominalWeight, false, "a weight label is a real weight")
        XCTAssertEqual(usda.isNominalWeight, false, "API foods have real weights")
        XCTAssertNil(notHundred.isNominalWeight, "only 100 g servings are candidates")

        try context.save()
        XCTAssertEqual(try NominalWeightBackfill.run(in: context), 0, "idempotent")
    }

    func testCSVExport_includesNominalFlag() throws {
        let container = try makeContainer()
        let (_, serving) = makePlaceholderFood(in: container.mainContext)
        let csv = CSVExporter.exportServings([serving])
        let lines = csv.split(separator: "\n")
        XCTAssertTrue(lines[0].hasSuffix("isNominalWeight"))
        XCTAssertTrue(lines[1].hasSuffix("true"))
    }

    // Picker remapping for foods with no real weight.
    func testPickerNoWeightStart_gramsConvertThroughPlaceholder() {
        let r = ImprovedServingPicker.noWeightStart(amount: 50, unit: .gram, ownUnit: nil, servingGrams: 100)
        XCTAssertEqual(r.unit, .serving)
        XCTAssertEqual(r.amount, 0.5, accuracy: 0.0001)
    }

    func testPickerNoWeightStart_ownUnitAndServingKept() {
        XCTAssertEqual(ImprovedServingPicker.noWeightStart(amount: 2, unit: .cup, ownUnit: .cup, servingGrams: 100).unit, .cup)
        XCTAssertEqual(ImprovedServingPicker.noWeightStart(amount: 2, unit: .serving, ownUnit: nil, servingGrams: 100).amount, 2)
    }

    func testPickerNoWeightStart_otherUnitBecomesServingCount() {
        let r = ImprovedServingPicker.noWeightStart(amount: 3, unit: .tablespoon, ownUnit: .cup, servingGrams: 100)
        XCTAssertEqual(r.unit, .serving)
        XCTAssertEqual(r.amount, 3)
    }

    func testPickerOwnUnit_excludesWeightUnits() {
        XCTAssertNil(ImprovedServingPicker.noWeightOwnUnit(.gram))
        XCTAssertNil(ImprovedServingPicker.noWeightOwnUnit(.ounce))
        XCTAssertNil(ImprovedServingPicker.noWeightOwnUnit(.serving))
        XCTAssertEqual(ImprovedServingPicker.noWeightOwnUnit(.cup), .cup)
    }
}

// MARK: - Nutrition enrichment basis Tests (placeholder-weight foods)

@MainActor
final class NutritionEnrichmentExtractTests: XCTestCase {

    private func makeContainer() throws -> ModelContainer {
        let schema = Schema(BiteLedgerSchemaV4.models)
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        do {
            return try ModelContainer(for: schema, configurations: [config])
        } catch {
            throw XCTSkip("SwiftData ModelContainer unavailable in this test environment. Error: \(error)")
        }
    }

    /// 300 cal per serving, no known weight (stored like ManualFoodEntryView / LoseIt import).
    private func placeholderFood(in ctx: ModelContext, calories: Double = 300) -> FoodItem {
        let food = FoodItem(name: "Club Sandwich", source: "Manual", nutritionMode: .perServing,
                            calories: calories, protein: 20, carbs: 30, fat: 10)
        food.normalizeToPerHundredGrams(gramWeightPerServing: nil)
        ctx.insert(food)
        let s = ServingSize.nominal(label: "1 sandwich"); ctx.insert(s); s.foodItem = food
        return food
    }

    /// per-100g food with a real 50 g serving: 200 cal / 100 g.
    private func realWeightFood(in ctx: ModelContext) -> FoodItem {
        let food = FoodItem(name: "Granola Bar", source: "usda_1", nutritionMode: .per100g,
                            calories: 200, protein: 5, carbs: 30, fat: 8)
        ctx.insert(food)
        let s = ServingSize(label: "1 bar", gramWeight: 50, isDefault: true); ctx.insert(s); s.foodItem = food
        return food
    }

    /// USDA-style per-100 g source: 250 cal, 0.5 g sodium (= 500 mg), 0.000002 g vit D (= 2 mcg).
    private let usda = Nutriments(energyKcal100g: FlexibleDouble(250),
                                  sodium100g: FlexibleDouble(0.5),
                                  vitaminD100g: FlexibleDouble(0.000002))

    func testPlaceholderFood_per100gSource_isScaledByCalories() throws {
        let container = try makeContainer()
        let food = placeholderFood(in: container.mainContext)

        let r = NutritionEnrichmentView.extractValues(from: usda, for: food)

        // 300 cal serving ≡ 120 g of a 250 cal/100 g food → ×1.2
        XCTAssertTrue(r.scaledByCalories)
        XCTAssertEqual(r.sodium ?? -1, 600, accuracy: 0.001, "was copied as 500 (per 100 g) before the fix")
        XCTAssertEqual(r.vitaminD ?? -1, 2.4, accuracy: 0.0001)
    }

    func testRealWeightPer100gFood_per100gSource_isCopiedUnscaled() throws {
        let container = try makeContainer()
        let food = realWeightFood(in: container.mainContext)

        let r = NutritionEnrichmentView.extractValues(from: usda, for: food)

        XCTAssertFalse(r.scaledByCalories)
        XCTAssertEqual(r.sodium ?? -1, 500, accuracy: 0.001)
    }

    func testRealWeightPer100gFood_perServingSource_scalesUpByGrams() throws {
        let container = try makeContainer()
        let food = realWeightFood(in: container.mainContext)   // 50 g serving
        let fatSecret = Nutriments(energyKcalServing: FlexibleDouble(100),
                                   sodiumServing: FlexibleDouble(0.1))  // 100 mg per serving

        let r = NutritionEnrichmentView.extractValues(from: fatSecret, for: food)

        XCTAssertEqual(r.sodium ?? -1, 200, accuracy: 0.001, "100 mg per 50 g → 200 mg per 100 g")
    }

    func testPlaceholderFood_perServingSource_isScaledByCalories() throws {
        let container = try makeContainer()
        let food = placeholderFood(in: container.mainContext)   // 300 cal
        let fatSecret = Nutriments(energyKcalServing: FlexibleDouble(150),
                                   sodiumServing: FlexibleDouble(0.2))  // 200 mg per 150 cal serving

        let r = NutritionEnrichmentView.extractValues(from: fatSecret, for: food)

        XCTAssertTrue(r.scaledByCalories)
        XCTAssertEqual(r.sodium ?? -1, 400, accuracy: 0.001)
    }

    func testPlaceholderFood_withNoCalories_extractsNothing() throws {
        let container = try makeContainer()
        let food = placeholderFood(in: container.mainContext, calories: 0)

        let r = NutritionEnrichmentView.extractValues(from: usda, for: food)

        XCTAssertNil(r.sodium, "no calorie basis → no guess")
    }

    func testCalorieMatchedScale() {
        XCTAssertEqual(NutritionCalculator.calorieMatchedScale(servingCalories: 300, sourceCalories: 250) ?? -1, 1.2, accuracy: 0.0001)
        XCTAssertNil(NutritionCalculator.calorieMatchedScale(servingCalories: 0, sourceCalories: 250))
        XCTAssertNil(NutritionCalculator.calorieMatchedScale(servingCalories: 300, sourceCalories: 0))
    }
}

// MARK: - FoodLog.backfillMissingNutrients Tests (#6: don't rewrite history from edited foods)

@MainActor
final class FoodLogNutrientBackfillTests: XCTestCase {

    private func makeContainer() throws -> ModelContainer {
        let schema = Schema(BiteLedgerSchemaV4.models)
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        do {
            return try ModelContainer(for: schema, configurations: [config])
        } catch {
            throw XCTSkip("SwiftData ModelContainer unavailable in this test environment. Error: \(error)")
        }
    }

    /// Logs 1 cup (80 g) of oats, then clears its micronutrients (as an old/LoseIt log would be).
    private func makeLoggedOats(in ctx: ModelContext) -> (FoodItem, FoodLog) {
        let food = FoodItem(name: "Oats", source: "Manual", nutritionMode: .per100g,
                            calories: 380, protein: 13, carbs: 68, fat: 7)
        ctx.insert(food)
        let s = ServingSize(label: "1 cup", gramWeight: 80, isDefault: true); ctx.insert(s); s.foodItem = food
        let log = FoodLog.create(mealType: .breakfast, quantity: 1, food: food, serving: s)
        ctx.insert(log)
        log.ironAtLogTime = nil
        return (food, log)
    }

    func testUnchangedFood_fillsMissingFields() throws {
        let container = try makeContainer()
        let (food, log) = makeLoggedOats(in: container.mainContext)
        food.iron = 4.0   // per 100 g — e.g. added later by enrichment; macros untouched

        XCTAssertEqual(log.backfillMissingNutrients(from: food), .filled)
        XCTAssertEqual(log.ironAtLogTime ?? -1, 3.2, accuracy: 0.0001, "4 mg/100 g × 80 g")
    }

    func testEditedFood_isSkipped_historyUntouched() throws {
        let container = try makeContainer()
        let (food, log) = makeLoggedOats(in: container.mainContext)
        food.iron = 4.0
        food.calories = 420   // recipe changed after logging

        XCTAssertEqual(log.backfillMissingNutrients(from: food), .foodChanged)
        XCTAssertNil(log.ironAtLogTime)
        XCTAssertEqual(log.caloriesAtLogTime, 304, accuracy: 0.001)
    }

    func testServingWeightChangedLater_stillMatchesViaStoredGramAmount() throws {
        let container = try makeContainer()
        let (food, log) = makeLoggedOats(in: container.mainContext)
        food.iron = 4.0
        food.defaultServing?.gramWeight = 90   // serving re-weighed; per-100 g unchanged

        XCTAssertEqual(log.backfillMissingNutrients(from: food), .filled)
        XCTAssertEqual(log.ironAtLogTime ?? -1, 3.2, accuracy: 0.0001)
    }

    func testNothingMissing() throws {
        let container = try makeContainer()
        let (food, log) = makeLoggedOats(in: container.mainContext)
        XCTAssertEqual(log.backfillMissingNutrients(from: food), .nothingMissing)
    }
}

// MARK: - HistoryView.summarize Tests (background whole-history stats)

final class HistorySummaryTests: XCTestCase {
    private let cal = Calendar(identifier: .gregorian)
    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 9) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }

    func testSummarize_daysTopFoodsAndFilters() {
        let now = date(2026, 11, 29)
        let since = date(2024, 11, 29, 0)
        let facts: [HistoryView.LogFact] = [
            .init(timestamp: date(2026, 11, 28), mealType: .breakfast, foodName: "Oats"),
            .init(timestamp: date(2026, 11, 28, 15), mealType: .snack, foodName: "Apple"),   // same day
            .init(timestamp: date(2026, 3, 1), mealType: .breakfast, foodName: "Oats"),
            .init(timestamp: date(2025, 6, 1), mealType: .lunch, foodName: "Salad"),
            .init(timestamp: date(2022, 1, 1), mealType: .lunch, foodName: "Old Soup"),     // > 2 years
            .init(timestamp: date(2026, 1, 2), mealType: .dinner, foodName: nil),           // food deleted
        ]

        let s = HistoryView.summarize(facts, topFoodsSince: since, now: now, calendar: cal)

        XCTAssertEqual(s.totalUniqueDays, 5, "all-time unique days, including > 2 years and deleted foods")
        let all = s.topFoodsByFilter["all"]!
        XCTAssertEqual(all.allTime.first?.name, "Oats")
        XCTAssertEqual(all.allTime.first?.count, 2)
        XCTAssertFalse(all.allTime.contains { $0.name == "Old Soup" }, "top foods stay within 2 years")
        XCTAssertEqual(all.thisYear.map(\.name), ["Oats", "Apple"])
        XCTAssertEqual(all.lastYear.map(\.name), ["Salad"])

        XCTAssertEqual(s.topFoodsByFilter[MealType.breakfast.rawValue]!.allTime.map(\.name), ["Oats"])
        XCTAssertEqual(s.topFoodsByFilter[MealType.snack.rawValue]!.allTime.map(\.name), ["Apple"])
        XCTAssertTrue(s.topFoodsByFilter[MealType.dinner.rawValue]!.allTime.isEmpty)
    }
}

// MARK: - NutritionCalculator.macroSplit Tests

final class MacroSplitTests: XCTestCase {
    func testMacroSplit_usesFourFourNine() {
        // 25 g protein (100 kcal), 50 g carbs (200 kcal), 20 g fat (180 kcal) → 480 kcal
        let s = NutritionCalculator.macroSplit(protein: 25, carbs: 50, fat: 20)
        XCTAssertEqual(s.protein, 100.0 / 480, accuracy: 1e-9)
        XCTAssertEqual(s.carbs, 200.0 / 480, accuracy: 1e-9)
        XCTAssertEqual(s.fat, 180.0 / 480, accuracy: 1e-9)
        XCTAssertEqual(s.protein + s.carbs + s.fat, 1, accuracy: 1e-9)
    }

    func testMacroSplit_zero() {
        let s = NutritionCalculator.macroSplit(protein: 0, carbs: 0, fat: 0)
        XCTAssertEqual([s.protein, s.carbs, s.fat], [0, 0, 0])
    }
}

// MARK: - Recipe ingredient matching with placeholder-weight foods

@MainActor
final class IngredientWeightMatchingTests: XCTestCase {
    private func makeContainer() throws -> ModelContainer {
        let schema = Schema(BiteLedgerSchemaV4.models)
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        do { return try ModelContainer(for: schema, configurations: [config]) }
        catch { throw XCTSkip("SwiftData ModelContainer unavailable. Error: \(error)") }
    }

    func testGrams_onFoodWithoutRealWeight_areNotConverted() throws {
        let container = try makeContainer(); let ctx = container.mainContext
        let food = FoodItem(name: "Chicken Salad", source: "LoseIt Import", nutritionMode: .perServing,
                            calories: 300, protein: 20, carbs: 5, fat: 20)
        food.normalizeToPerHundredGrams(gramWeightPerServing: nil)
        ctx.insert(food)
        let s = ServingSize.nominal(label: "1 serving"); ctx.insert(s); s.foodItem = food

        let (grams, serving) = resolveGrams(quantity: 200, unit: "g", food: food)
        XCTAssertNil(grams, "200 g must not become 2 servings via the 100 g placeholder")
        XCTAssertTrue(serving === s)
        XCTAssertTrue(weightUnitNeedsKnownWeight(unit: "g", food: food))
        XCTAssertFalse(weightUnitNeedsKnownWeight(unit: "serving", food: food))
    }

    func testGrams_onFoodWithRealWeight_stillConvert() throws {
        let container = try makeContainer(); let ctx = container.mainContext
        let food = FoodItem(name: "Oats", source: "usda_1", nutritionMode: .per100g,
                            calories: 380, protein: 13, carbs: 68, fat: 7)
        ctx.insert(food)
        let s = ServingSize(label: "1 cup", gramWeight: 80, isDefault: true); ctx.insert(s); s.foodItem = food

        XCTAssertEqual(resolveGrams(quantity: 200, unit: "g", food: food).gramAmount, 200)
        XCTAssertFalse(weightUnitNeedsKnownWeight(unit: "g", food: food))
    }
}

// MARK: - Add Food lookups (perf: built once instead of per row / per match)

@MainActor
final class AddFoodLookupTests: XCTestCase {

    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }

    override func setUpWithError() throws {
        let schema = Schema(BiteLedgerSchemaV4.models)
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        container = try ModelContainer(for: schema, configurations: [config])
    }

    override func tearDown() { container = nil }

    private let calendar = Calendar(identifier: .gregorian)
    private let now = Date(timeIntervalSince1970: 1_780_000_000)
    private func daysAgo(_ n: Int, hour: Int = 9) -> Date {
        let day = calendar.date(byAdding: .day, value: -n, to: calendar.startOfDay(for: now))!
        return calendar.date(byAdding: .hour, value: hour, to: day)!
    }

    private func food(_ name: String) -> FoodItem {
        let f = FoodItem(name: name, source: "Manual", nutritionMode: .per100g,
                         calories: 100, protein: 1, carbs: 1, fat: 1)
        let s = ServingSize(label: "1 serving", gramWeight: 100, isDefault: true, sortOrder: 0)
        context.insert(f); context.insert(s)
        s.foodItem = f
        f.servingSizes.append(s)
        return f
    }

    private func log(_ f: FoodItem, _ meal: MealType, at date: Date) -> FoodLog {
        let l = FoodLog.create(mealType: meal, quantity: 1, food: f, serving: f.servingSizes[0])
        l.timestamp = date
        context.insert(l)
        return l
    }

    func testSummarize_ranksByFrequency_excludesToday_andKeepsLastLogs() throws {
        let oats = food("Oats"), eggs = food("Eggs"), toast = food("Toast"), soup = food("Soup")
        let eggsLatest = log(eggs, .breakfast, at: daysAgo(1))
        _ = log(eggs, .breakfast, at: daysAgo(2))
        _ = log(eggs, .breakfast, at: daysAgo(3))
        _ = log(oats, .breakfast, at: daysAgo(4))
        _ = log(oats, .breakfast, at: daysAgo(5))
        _ = log(toast, .breakfast, at: daysAgo(0))   // logged today → excluded
        _ = log(toast, .breakfast, at: daysAgo(6))
        let soupLunch = log(soup, .lunch, at: daysAgo(0))  // other meal → not ranked
        try context.save()
        let logs = try context.fetch(FetchDescriptor<FoodLog>(sortBy: [SortDescriptor(\.timestamp, order: .reverse)]))

        let summary = RecentFoodsForMealView.summarize(
            logs: logs, mealType: .breakfast, excludedFoodIDs: [], now: now, calendar: calendar)

        XCTAssertEqual(summary.foods.map(\.name), ["Eggs", "Oats"])
        XCTAssertTrue(summary.lastLogs[eggs.id] === eggsLatest)
        XCTAssertTrue(summary.lastLogs[soup.id] === soupLunch, "last logs cover every meal")

        let excluding = RecentFoodsForMealView.summarize(
            logs: logs, mealType: .breakfast, excludedFoodIDs: [eggs.id], now: now, calendar: calendar)
        XCTAssertEqual(excluding.foods.map(\.name), ["Oats"])
    }

    func testSummarize_breaksTiesByRecency_andRespectsLimit() throws {
        let names = ["A", "B", "C"]
        let foods = names.map(food)
        for (i, f) in foods.enumerated() { _ = log(f, .dinner, at: daysAgo(i + 1)) }
        try context.save()
        let logs = try context.fetch(FetchDescriptor<FoodLog>(sortBy: [SortDescriptor(\.timestamp, order: .reverse)]))

        let summary = RecentFoodsForMealView.summarize(
            logs: logs, mealType: .dinner, excludedFoodIDs: [], now: now, calendar: calendar, limit: 2)
        XCTAssertEqual(summary.foods.map(\.name), ["A", "B"])
    }

    func testLatestLogByFoodID_keepsNewestLogPerFood() throws {
        let a = food("A"), b = food("B")
        let aNew = log(a, .lunch, at: daysAgo(1))
        _ = log(a, .lunch, at: daysAgo(3))
        let bOnly = log(b, .snack, at: daysAgo(2))
        try context.save()
        let logs = try context.fetch(FetchDescriptor<FoodLog>(sortBy: [SortDescriptor(\.timestamp, order: .reverse)]))

        let map = FoodSearchView.latestLogByFoodID(logs)
        XCTAssertEqual(map.count, 2)
        XCTAssertTrue(map[a.id] === aNew)
        XCTAssertTrue(map[b.id] === bOnly)
    }

    func testLatestHistoryDate_takesNewestAcrossMealTypes_withPrefetchedFood() throws {
        let a = food("A")
        let breakfast = FoodHistoryEntry(food: a, mealType: .breakfast)
        breakfast.lastLoggedDate = daysAgo(5)
        let dinner = FoodHistoryEntry(food: a, mealType: .dinner)
        dinner.lastLoggedDate = daysAgo(1)
        context.insert(breakfast); context.insert(dinner)
        try context.save()

        let entries = try context.fetch(FoodSearchView.foodHistoryDescriptor())
        XCTAssertEqual(entries.first?.lastLoggedDate, daysAgo(1), "newest first")
        XCTAssertEqual(FoodSearchView.latestHistoryDateByFoodID(entries)[a.id], daysAgo(1))
    }

    func testMerging_insertsNewLogsInOrder_skipsDuplicates_andCaps() throws {
        let a = food("A")
        let l3 = log(a, .lunch, at: daysAgo(3))
        let l1 = log(a, .lunch, at: daysAgo(1))
        let past = log(a, .lunch, at: daysAgo(2))      // logged onto a past day
        let today = log(a, .lunch, at: daysAgo(0))
        try context.save()

        let merged = FoodSearchView.merging([today, past, l1], into: [l1, l3], limit: 10)
        XCTAssertEqual(merged.map(\.timestamp), [today, l1, past, l3].map(\.timestamp))

        let capped = FoodSearchView.merging([today], into: [l1, l3], limit: 2)
        XCTAssertEqual(capped.map(\.timestamp), [today, l1].map(\.timestamp))

        let unchanged = FoodSearchView.merging([l1], into: [l1, l3], limit: 10)
        XCTAssertEqual(unchanged.count, 2)
    }

    func testHistoryDayTotals_groupsByDay_perNutrient() throws {
        let a = food("A")   // 100 cal, 1 g protein per log
        _ = log(a, .breakfast, at: daysAgo(1, hour: 8))
        _ = log(a, .dinner, at: daysAgo(1, hour: 19))
        _ = log(a, .lunch, at: daysAgo(0, hour: 12))
        try context.save()
        let logs = try context.fetch(FetchDescriptor<FoodLog>())

        let totals = HistoryView.buildDayTotals(logs, nutrients: [.calories, .protein], calendar: calendar)
        XCTAssertEqual(totals.map(\.day), [daysAgo(1, hour: 0), daysAgo(0, hour: 0)])
        XCTAssertEqual(totals[0].values[.calories] ?? -1, 200, accuracy: 0.001)
        XCTAssertEqual(totals[0].values[.protein] ?? -1, 2, accuracy: 0.001)
        XCTAssertEqual(totals[1].values[.calories] ?? -1, 100, accuracy: 0.001)
        XCTAssertNil(totals[0].values[.fat], "only requested nutrients are totalled")
        XCTAssertEqual(HistoryView.averageCalories(totals, since: daysAgo(1, hour: 15), calendar: calendar), 150)
        XCTAssertEqual(HistoryView.averageCalories(totals, since: daysAgo(0, hour: 15), calendar: calendar), 100)
        XCTAssertEqual(HistoryView.averageCalories([], since: daysAgo(30), calendar: calendar), 0)
    }
}

// MARK: - LoseIt bulk import (speed fixes + history dates)

@MainActor
final class LoseItBulkImportTests: XCTestCase {

    private func makeContainer() throws -> ModelContainer {
        let schema = Schema(BiteLedgerSchemaV5.models)
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        do {
            return try ModelContainer(for: schema, configurations: [config])
        } catch {
            throw XCTSkip("SwiftData unavailable: \(error)")
        }
    }

    private let header = "Date,Name,Icon,Meal,Quantity,Units,Calories,Deleted,Fat (g),Protein (g),Carbohydrates (g),Saturated Fat (g),Sugars (g),Fiber (g),Cholesterol (mg),Sodium (mg)"

    private func row(_ date: String, _ name: String, meal: String = "Breakfast", qty: String = "1.0", units: String = "Cup") -> String {
        "\(date),\(name),Cereal,\(meal),\(qty),\(units),160,0,2,4,33,0,8,2,0,200"
    }

    private func day(_ y: Int, _ m: Int, _ d: Int) -> Date {
        Calendar.current.date(from: DateComponents(year: y, month: m, day: d))!
    }

    /// Old imports must never look recently eaten: history dates come from the log rows.
    func testImport_historyUsesLogDates_notNow() async throws {
        let container = try makeContainer()
        let context = container.mainContext
        let csv = [header,
                   row("05/03/2014", "Oats"),
                   row("12/31/2023", "Oats"),
                   row("06/01/2016", "Oats", meal: "Dinner")].joined(separator: "\n")

        _ = try await CSVImporter.importLoseIt(csvString: csv, context: context)

        let entries = try context.fetch(FetchDescriptor<FoodHistoryEntry>())
        XCTAssertEqual(entries.count, 2)
        let breakfast = try XCTUnwrap(entries.first { $0.mealType == .breakfast })
        XCTAssertEqual(breakfast.logCount, 2)
        XCTAssertEqual(Calendar.current.startOfDay(for: breakfast.lastLoggedDate), day(2023, 12, 31))
        let dinner = try XCTUnwrap(entries.first { $0.mealType == .dinner })
        XCTAssertEqual(Calendar.current.startOfDay(for: dinner.lastLoggedDate), day(2016, 6, 1))
    }

    /// Importing older logs for a food eaten recently keeps the recent date.
    func testImport_olderLogsNeverMoveRecentDateBack() async throws {
        let container = try makeContainer()
        let context = container.mainContext
        _ = try await CSVImporter.importLoseIt(csvString: [header, row("11/29/2026", "Oats")].joined(separator: "\n"), context: context)
        _ = try await CSVImporter.importLoseIt(csvString: [header, row("05/03/2014", "Oats")].joined(separator: "\n"), context: context)

        let entries = try context.fetch(FetchDescriptor<FoodHistoryEntry>())
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].logCount, 2)
        XCTAssertEqual(Calendar.current.startOfDay(for: entries[0].lastLoggedDate), day(2026, 11, 29))
    }

    /// A second import reuses the foods the first one created ("Cup" → "1 cup" serving)
    /// instead of making duplicates; a different unit stays a separate food.
    func testImport_reusesFoodsFromEarlierImport() async throws {
        let container = try makeContainer()
        let context = container.mainContext
        _ = try await CSVImporter.importLoseIt(csvString: [header, row("01/02/2024", "Oats")].joined(separator: "\n"), context: context)
        let second = try await CSVImporter.importLoseIt(
            csvString: [header, row("05/03/2014", "Oats"), row("05/04/2014", "Oats", units: "Grams")].joined(separator: "\n"),
            context: context)

        XCTAssertEqual(second.foodsCreated, 1, "Only the Grams variant is new")
        let foods = try context.fetch(FetchDescriptor<FoodItem>())
        XCTAssertEqual(foods.count, 2)
        let cupFood = try XCTUnwrap(foods.first { $0.servingSizes.contains { $0.label == "1 cup" } })
        XCTAssertEqual(cupFood.foodLogs.count, 2)
    }

    /// Logs created unattached and linked in bulk must persist both relationships.
    func testImport_linksLogsToFoodAndServing() async throws {
        let container = try makeContainer()
        let csv = [header] + (1...30).map { row("05/\(String(format: "%02d", $0 % 28 + 1))/2014", $0 % 2 == 0 ? "Oats" : "Rice", qty: "2.0") }
        _ = try await CSVImporter.importLoseIt(csvString: csv.joined(separator: "\n"), context: container.mainContext)

        let fresh = ModelContext(container)
        let logs = try fresh.fetch(FetchDescriptor<FoodLog>())
        XCTAssertEqual(logs.count, 30)
        XCTAssertTrue(logs.allSatisfy { $0.foodItem != nil && $0.servingSize != nil })
        let foods = try fresh.fetch(FetchDescriptor<FoodItem>())
        XCTAssertEqual(foods.reduce(0) { $0 + $1.foodLogs.count }, 30)
        XCTAssertTrue(logs.allSatisfy { $0.caloriesAtLogTime == 160 }, "Nutrition frozen for the logged quantity")
    }

    /// An unreadable date is skipped with a warning — never logged as "now".
    func testImport_unreadableDateIsSkipped() async throws {
        let container = try makeContainer()
        let context = container.mainContext
        let result = try await CSVImporter.importLoseIt(
            csvString: [header, row("not a date", "Oats"), row("05/03/2014", "Rice")].joined(separator: "\n"),
            context: context)

        XCTAssertEqual(result.logsCreated, 1)
        XCTAssertEqual(result.errors.count, 1)
        let entries = try context.fetch(FetchDescriptor<FoodHistoryEntry>())
        XCTAssertTrue(entries.allSatisfy { $0.lastLoggedDate < day(2015, 1, 1) })
    }

    /// Progress reports rows processed and finishes at (total, total).
    func testImport_reportsProgress() async throws {
        let container = try makeContainer()
        let context = container.mainContext
        let csv = [header] + (0..<1_200).map { _ in row("05/03/2014", "Oats") }
        var updates: [(Int, Int)] = []
        _ = try await CSVImporter.importLoseIt(csvString: csv.joined(separator: "\n"), context: context) {
            updates.append(($0, $1))
        }
        XCTAssertEqual(updates.first?.0, 0)
        XCTAssertEqual(updates.last?.0, 1_200)
        XCTAssertTrue(updates.allSatisfy { $0.1 == 1_200 })
    }

    /// The bulk index merges duplicate rows and keeps the newest date.
    func testFoodHistoryIndex_mergesDuplicatesAndKeepsNewest() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let food = FoodItem(name: "Oats", source: "test", nutritionMode: .perServing,
                            calories: 100, protein: 1, carbs: 1, fat: 1)
        context.insert(food)
        context.insert(FoodHistoryEntry(food: food, mealType: .lunch, lastLoggedDate: day(2025, 1, 1)))
        context.insert(FoodHistoryEntry(food: food, mealType: .lunch, lastLoggedDate: day(2026, 1, 1)))

        let index = try FoodHistoryIndex(context: context)
        index.record(food: food, mealType: .lunch, loggedAt: day(2014, 5, 3))

        let entries = try context.fetch(FetchDescriptor<FoodHistoryEntry>())
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].logCount, 3)
        XCTAssertEqual(entries[0].lastLoggedDate, day(2026, 1, 1))
    }

    /// Restoring a backup keeps each food's real recency (it used to stamp restore time).
    func testRestore_historyUsesLogTimestamps() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let foodID = UUID()
        let iso = ISO8601DateFormatter()
        let foods = "id,name,nutritionMode,calories,protein,carbs,fat\n\(foodID.uuidString),Oats,perServing,100,1,1,1"
        let servings = "id,foodId,label,gramWeight,isDefault,sortOrder,dateAdded,unit"
        let logs = "id,foodId,servingId,timestamp,mealType,quantity,caloriesAtLogTime,proteinAtLogTime,carbsAtLogTime,fatAtLogTime\n"
            + "\(UUID().uuidString),\(foodID.uuidString),,\(iso.string(from: day(2015, 3, 1))),Breakfast,1,100,1,1,1"

        _ = try CSVImporter.importBiteLedger(foodsCSV: foods, servingsCSV: servings, logsCSV: logs, context: context)

        let entries = try context.fetch(FetchDescriptor<FoodHistoryEntry>())
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].lastLoggedDate, day(2015, 3, 1))
        let log = try XCTUnwrap(context.fetch(FetchDescriptor<FoodLog>()).first)
        XCTAssertEqual(log.foodItem?.id, foodID)
    }
}

// MARK: - Pinned day header date

final class HeaderDateTextTests: XCTestCase {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "America/New_York")!; return c
    }
    private func date(_ y: Int, _ m: Int, _ d: Int) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: 12))!
    }

    func testRelativeDays() {
        let now = date(2026, 11, 30)
        XCTAssertEqual(TodayView.dateDisplayText(for: now, now: now, calendar: calendar), "Today")
        XCTAssertEqual(TodayView.dateDisplayText(for: date(2026, 11, 29), now: now, calendar: calendar), "Yesterday")
        XCTAssertEqual(TodayView.dateDisplayText(for: date(2026, 12, 1), now: now, calendar: calendar), "Tomorrow")
    }

    /// Another year drops the weekday so the pinned header fits ("Wed, Dec 13, 2017" was cut off).
    func testOtherYear_omitsWeekday() {
        let text = TodayView.dateDisplayText(for: date(2017, 12, 13), now: date(2026, 11, 30), calendar: calendar)
        XCTAssertTrue(text.contains("2017"))
        XCTAssertTrue(text.contains("13"))
        XCTAssertFalse(text.contains("Wed"))
    }

    func testSameYear_showsWeekdayWithoutYear() {
        let text = TodayView.dateDisplayText(for: date(2026, 3, 4), now: date(2026, 11, 30), calendar: calendar)
        XCTAssertTrue(text.contains("Wed"))
        XCTAssertFalse(text.contains("2026"))
    }
}
