//
//  CSVImporter.swift
//  BiteLedger
//
//  Created by Craig Faist on 2/27/26.
//


import Foundation
import SwiftData

// MARK: - CSVImporter
//
// Handles two import formats:
//   1. LoseIt export (single CSV with daily logs)
//   2. BiteLedger full export (three CSVs: foods, servings, logs)

/// Rows processed so far and total rows; called on the main actor.
public typealias LoseItProgress = @MainActor (_ done: Int, _ total: Int) -> Void

public struct CSVImporter {

    // MARK: - Errors

    public enum ImportError: LocalizedError {
        case fileNotFound
        case invalidFormat(String)
        case missingRequiredColumn(String)
        case parseError(row: Int, message: String)

        public var errorDescription: String? {
            switch self {
            case .fileNotFound:
                return "File not found."
            case .invalidFormat(let detail):
                return "Invalid format: \(detail)"
            case .missingRequiredColumn(let col):
                return "Missing required column: \(col)"
            case .parseError(let row, let msg):
                return "Parse error on row \(row): \(msg)"
            }
        }
    }

    // MARK: - Import Result

    public struct ImportResult: Sendable {
        public var foodsCreated: Int = 0
        public var foodsSkipped: Int = 0
        public var servingsCreated: Int = 0
        public var logsCreated: Int = 0
        public var recipesCreated: Int = 0
        public var ingredientsCreated: Int = 0
        public var mealPlansCreated: Int = 0
        public var mealMealsCreated: Int = 0
        public var mealItemsCreated: Int = 0
        public var errors: [String] = []

        public init() {}

        public var summary: String {
            var parts = ["Imported \(foodsCreated) foods, \(logsCreated) log entries"]
            if recipesCreated > 0 { parts.append("\(recipesCreated) recipes") }
            if ingredientsCreated > 0 { parts.append("\(ingredientsCreated) ingredients") }
            if mealPlansCreated > 0 { parts.append("\(mealPlansCreated) meal plans") }
            return parts.joined(separator: ", ") + "."
                + (errors.isEmpty ? "" : " \(errors.count) warnings.")
        }
    }

    // MARK: - Auto-Detect Import
    
    /// Auto-detects format and imports accordingly
    @MainActor
    public static func importAuto(
        csvString: String,
        context: ModelContext,
        progress: LoseItProgress? = nil
    ) async throws -> ImportResult {
        // parseCSV auto-detects separator (tab vs comma)
        let rows = parseCSV(csvString)
        guard !rows.isEmpty else {
            throw ImportError.invalidFormat("File appears to be empty.")
        }

        let headers = rows[0].map { $0.lowercased().trimmingCharacters(in: .whitespaces) }
        
        // Check if it's LoseIt format (has "protein (g)" column)
        if headers.contains("protein (g)") {
            return try await importLoseIt(csvString: csvString, context: context, progress: progress)
        }
        
        // Check if it's legacy BiteLedger format (has "date" and "time" as separate columns, or has "grams" column)
        if (headers.contains("date") && headers.contains("time")) || headers.contains("grams") {
            return try importLegacyBiteLedger(csvString: csvString, context: context)
        }
        
        // Default to LoseIt
        return try await importLoseIt(csvString: csvString, context: context, progress: progress)
    }
    
    // MARK: - LoseIt Import

    /// Imports a LoseIt export CSV file.
    ///
    /// LoseIt format (tab-separated, columns matched by header name):
    ///   Date, Name, Icon, Meal, Quantity, Units, Calories, Deleted,
    ///   Fat (g), Protein (g), Carbohydrates (g), Saturated Fat (g),
    ///   Sugars (g), Fiber (g), Cholesterol (mg), Sodium (mg)
    ///
    /// - All LoseIt foods are imported as nutritionMode = .perServing
    /// - Nutrition in each row is the total for the logged quantity;
    ///   it is normalized to per-1-serving on import
    /// - No gram weights (LoseIt doesn't provide them)
    /// - Rows with Deleted = 1 are skipped
    ///
    /// All-or-nothing: autosave is paused for the duration and a failure rolls back every
    /// pending insert, so an interrupted import never leaves half its rows in the store.
    /// Yields to the main run loop every `progressInterval` rows so the UI stays live;
    /// `progress(done, total)` reports rows processed, then `(total, total)` while saving.
    @MainActor
    public static func importLoseIt(
        csvString: String,
        context: ModelContext,
        progress: LoseItProgress? = nil
    ) async throws -> ImportResult {
        let wasAutosaving = context.autosaveEnabled
        context.autosaveEnabled = false
        defer { context.autosaveEnabled = wasAutosaving }
        do {
            return try await importLoseItRows(csvString: csvString, context: context, progress: progress)
        } catch {
            context.rollback()
            throw error
        }
    }

    /// Rows processed between progress updates / run-loop yields.
    static let progressInterval = 500

    @MainActor
    private static func importLoseItRows(
        csvString: String,
        context: ModelContext,
        progress: LoseItProgress?
    ) async throws -> ImportResult {
        var result = ImportResult()
        // parseCSV auto-detects tab vs comma separator
        let rows = parseCSV(csvString)
        guard !rows.isEmpty else {
            throw ImportError.invalidFormat("File appears to be empty.")
        }

        let headers = rows[0].map { $0.lowercased().trimmingCharacters(in: .whitespaces) }

        // Required columns
        guard
            let nameIdx  = headers.firstIndex(of: "name"),
            let calIdx   = headers.firstIndex(of: "calories"),
            let protIdx  = headers.firstIndex(of: "protein (g)"),
            let carbIdx  = headers.firstIndex(of: "carbohydrates (g)"),
            let fatIdx   = headers.firstIndex(of: "fat (g)"),
            let qtyIdx   = headers.firstIndex(of: "quantity"),
            let unitsIdx = headers.firstIndex(of: "units"),
            let dateIdx  = headers.firstIndex(of: "date")
        else {
            throw ImportError.missingRequiredColumn(
                "Expected LoseIt columns not found (name, calories, protein, carbs, fat, quantity, units, date).")
        }

        // Optional columns — present in modern LoseIt exports
        let mealIdx        = headers.firstIndex(of: "meal")
        let deletedIdx     = headers.firstIndex(of: "deleted")
        let sodiumIdx      = headers.firstIndex(of: "sodium (mg)")
        let cholesterolIdx = headers.firstIndex(of: "cholesterol (mg)")
        let saturatedFatIdx = headers.firstIndex(of: "saturated fat (g)")
        let sugarIdx       = headers.firstIndex(of: "sugars (g)")
        let fiberIdx       = headers.firstIndex(of: "fiber (g)")

        var foodCache: [String: FoodItem] = [:]
        let dateFormatter = DateFormatter()
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")

        // Fetch canonical foods once — used to set canonicalFoodID on new FoodItems.
        let canonicalFoods = (try? context.fetch(FetchDescriptor<CanonicalFood>())) ?? []
        // Load existing foods and the history index once: a fetch per row slows to a
        // crawl as unsaved inserts pile up (59k rows took ~an hour).
        var existingFoods = try LoseItFoodIndex(context: context)
        let history = try FoodHistoryIndex(context: context)
        var linker = FoodLogLinker()

        let minIdx = max(nameIdx, calIdx, protIdx, carbIdx, fatIdx, qtyIdx, unitsIdx, dateIdx)

        let totalRows = rows.count - 1
        var dateCache: [String: Date] = [:]
        for (rowIndex, row) in rows.dropFirst().enumerated() {
            let rowNum = rowIndex + 2
            if rowIndex % progressInterval == 0 {
                progress?(rowIndex, totalRows)
                // A real suspension (not Task.yield) so the run loop draws the progress.
                try await Task.sleep(for: .milliseconds(1))
            }
            guard row.count > minIdx else {
                result.errors.append("Row \(rowNum): not enough columns, skipped.")
                continue
            }

            // Skip rows the user deleted in LoseIt
            if let dIdx = deletedIdx,
               row[safe: dIdx]?.trimmingCharacters(in: .whitespaces) == "1" {
                continue
            }

            let name    = row[nameIdx].trimmingCharacters(in: .whitespaces)
            let units   = row[unitsIdx].trimmingCharacters(in: .whitespaces)
            let qtyStr  = row[qtyIdx].trimmingCharacters(in: .whitespaces)
            let dateStr = row[dateIdx].trimmingCharacters(in: .whitespaces)

            guard !name.isEmpty else { continue }

            let qty     = Double(qtyStr) ?? 1.0
            let divisor = qty > 0 ? qty : 1.0

            // LoseIt nutrition values are totals for the logged quantity.
            // parseLoseItDouble handles "n/a" → nil gracefully.
            let rawCal    = parseLoseItDouble(row[calIdx])  ?? 0
            let rawProt   = parseLoseItDouble(row[protIdx]) ?? 0
            let rawCarb   = parseLoseItDouble(row[carbIdx]) ?? 0
            let rawFat    = parseLoseItDouble(row[fatIdx])  ?? 0
            let rawSod    = sodiumIdx.flatMap       { parseLoseItDouble(row[safe: $0] ?? "") }
            let rawChol   = cholesterolIdx.flatMap  { parseLoseItDouble(row[safe: $0] ?? "") }
            let rawSatFat = saturatedFatIdx.flatMap { parseLoseItDouble(row[safe: $0] ?? "") }
            let rawSugar  = sugarIdx.flatMap        { parseLoseItDouble(row[safe: $0] ?? "") }
            let rawFiber  = fiberIdx.flatMap        { parseLoseItDouble(row[safe: $0] ?? "") }

            // Normalize to per-1-serving
            let calPer1    = rawCal  / divisor
            let protPer1   = rawProt / divisor
            let carbPer1   = rawCarb / divisor
            let fatPer1    = rawFat  / divisor
            let sodPer1    = rawSod.map    { $0 / divisor }
            let cholPer1   = rawChol.map   { $0 / divisor }
            let satFatPer1 = rawSatFat.map { $0 / divisor }
            let sugarPer1  = rawSugar.map  { $0 / divisor }
            let fiberPer1  = rawFiber.map  { $0 / divisor }

            // Cache key = name + units (e.g., "oatmeal|cups" vs "oatmeal|grams")
            let cacheKey = "\(name.lowercased())|\(units.lowercased())"

            let food: FoodItem
            if let cached = foodCache[cacheKey] {
                food = cached
                result.foodsSkipped += 1
            } else {
                // Match on both name AND units so "Life Cereal (Cups)" and
                // "Life Cereal (Grams)" are kept as separate FoodItems.
                let existingFood = existingFoods.food(name: name, units: units)
                if let existing = existingFood {
                    food = existing
                    result.foodsSkipped += 1
                } else {
                    food = FoodItem(
                        name: name,
                        source: "LoseIt Import",
                        nutritionMode: .perServing,
                        calories: calPer1,
                        protein: protPer1,
                        carbs: carbPer1,
                        fat: fatPer1,
                        fiber: fiberPer1,
                        sugar: sugarPer1,
                        saturatedFat: satFatPer1,
                        sodium: sodPer1,
                        cholesterol: cholPer1
                    )
                    // No gram data from LoseIt — normalize with 100g nominal (factor = 1.0)
                    food.normalizeToPerHundredGrams(gramWeightPerServing: nil)
                    food.canonicalFoodID = CanonicalFoodMatcher.match(
                        foodName: name, in: canonicalFoods
                    )?.id
                    context.insert(food)

                    let (servingLabel, servingUnit) = loseItServing(units: units)
                    let serving = ServingSize.nominal(label: servingLabel, unit: servingUnit)
                    serving.foodItem = food
                    context.insert(serving)
                    existingFoods.add(food, name: name, servingLabel: servingLabel)
                    result.servingsCreated += 1
                    result.foodsCreated += 1
                }
                foodCache[cacheKey] = food
            }

            // Parse date — LoseIt uses M/d/yy (two-digit year)
            // Cached: a few thousand distinct days across 60k rows, and DateFormatter is slow.
            // Unreadable date → skip; never fall back to "now" (it would look recently eaten).
            let timestamp: Date
            if let cached = dateCache[dateStr] {
                timestamp = cached
            } else if let parsed = parseDate(dateStr, formatter: dateFormatter) {
                timestamp = parsed
                dateCache[dateStr] = parsed
            } else {
                result.errors.append("Row \(rowNum): unreadable date \"\(dateStr)\", skipped.")
                continue
            }

            // Meal type from "Meal" column (Breakfast / Lunch / Dinner / Snacks)
            let mealStr  = mealIdx.flatMap { row[safe: $0]?.trimmingCharacters(in: .whitespaces) } ?? ""
            let mealType = mealTypeFromLoseIt(mealStr)

            let serving = food.defaultServing ?? food.servingSizes.first
            let log = FoodLog.create(
                mealType: mealType,
                quantity: qty,
                food: food,
                serving: serving,
                timestamp: timestamp,
                attach: false
            )
            context.insert(log)
            linker.add(log, food: food, serving: serving)
            // The log's own date — old imports must never look recently eaten.
            history.record(food: food, mealType: mealType, loggedAt: timestamp)
            result.logsCreated += 1
        }

        progress?(totalRows, totalRows)
        try await Task.sleep(for: .milliseconds(1))
        linker.link()
        try context.save()
        return result
    }

    // MARK: - LoseIt Enriched Import

    /// Same as importLoseIt but applies USDA micronutrients to each FoodItem
    /// before FoodLog.create() is called, so *AtLogTime fields capture the full
    /// nutrition naturally — no retroactive patching needed.
    ///
    /// - Parameter enrichmentMap: keyed by "name|units" (lowercased), value is
    ///   the accepted USDAFoodItem whose per-100g nutrients will be scaled to
    ///   the LoseIt per-serving calorie ratio.
    @MainActor
    public static func importLoseItEnriched(
        csvString: String,
        enrichmentMap: [String: USDAFoodItem],
        fatSecretMap: [String: FatSecretServingData] = [:],
        manualMap: [String: ManualNutrientOverride] = [:],
        fallbackSourceMap: [String: FallbackSourceInfo] = [:],
        context: ModelContext
    ) throws -> ImportResult {
        var result = ImportResult()
        let rows = parseCSV(csvString)
        guard !rows.isEmpty else {
            throw ImportError.invalidFormat("File appears to be empty.")
        }

        let headers = rows[0].map { $0.lowercased().trimmingCharacters(in: .whitespaces) }

        guard
            let nameIdx  = headers.firstIndex(of: "name"),
            let calIdx   = headers.firstIndex(of: "calories"),
            let protIdx  = headers.firstIndex(of: "protein (g)"),
            let carbIdx  = headers.firstIndex(of: "carbohydrates (g)"),
            let fatIdx   = headers.firstIndex(of: "fat (g)"),
            let qtyIdx   = headers.firstIndex(of: "quantity"),
            let unitsIdx = headers.firstIndex(of: "units"),
            let dateIdx  = headers.firstIndex(of: "date")
        else {
            throw ImportError.missingRequiredColumn(
                "Expected LoseIt columns not found.")
        }

        let mealIdx         = headers.firstIndex(of: "meal")
        let deletedIdx      = headers.firstIndex(of: "deleted")
        let sodiumIdx       = headers.firstIndex(of: "sodium (mg)")
        let cholesterolIdx  = headers.firstIndex(of: "cholesterol (mg)")
        let saturatedFatIdx = headers.firstIndex(of: "saturated fat (g)")
        let sugarIdx        = headers.firstIndex(of: "sugars (g)")
        let fiberIdx        = headers.firstIndex(of: "fiber (g)")

        var foodCache: [String: FoodItem] = [:]
        let dateFormatter = DateFormatter()
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")

        // Fetch canonical foods once — used to set canonicalFoodID on new FoodItems.
        let canonicalFoodsEnriched = (try? context.fetch(FetchDescriptor<CanonicalFood>())) ?? []
        var existingFoods = try LoseItFoodIndex(context: context)
        let history = try FoodHistoryIndex(context: context)
        var linker = FoodLogLinker()

        let minIdx = max(nameIdx, calIdx, protIdx, carbIdx, fatIdx, qtyIdx, unitsIdx, dateIdx)

        for (rowIndex, row) in rows.dropFirst().enumerated() {
            let rowNum = rowIndex + 2
            guard row.count > minIdx else {
                result.errors.append("Row \(rowNum): not enough columns, skipped.")
                continue
            }

            if let dIdx = deletedIdx,
               row[safe: dIdx]?.trimmingCharacters(in: .whitespaces) == "1" { continue }

            let name    = row[nameIdx].trimmingCharacters(in: .whitespaces)
            let units   = row[unitsIdx].trimmingCharacters(in: .whitespaces)
            let qtyStr  = row[qtyIdx].trimmingCharacters(in: .whitespaces)
            let dateStr = row[dateIdx].trimmingCharacters(in: .whitespaces)

            guard !name.isEmpty else { continue }

            let qty     = Double(qtyStr) ?? 1.0
            let divisor = qty > 0 ? qty : 1.0

            let rawCal    = parseLoseItDouble(row[calIdx])  ?? 0
            let rawProt   = parseLoseItDouble(row[protIdx]) ?? 0
            let rawCarb   = parseLoseItDouble(row[carbIdx]) ?? 0
            let rawFat    = parseLoseItDouble(row[fatIdx])  ?? 0
            let rawSod    = sodiumIdx.flatMap       { parseLoseItDouble(row[safe: $0] ?? "") }
            let rawChol   = cholesterolIdx.flatMap  { parseLoseItDouble(row[safe: $0] ?? "") }
            let rawSatFat = saturatedFatIdx.flatMap { parseLoseItDouble(row[safe: $0] ?? "") }
            let rawSugar  = sugarIdx.flatMap        { parseLoseItDouble(row[safe: $0] ?? "") }
            let rawFiber  = fiberIdx.flatMap        { parseLoseItDouble(row[safe: $0] ?? "") }

            let calPer1    = rawCal  / divisor
            let protPer1   = rawProt / divisor
            let carbPer1   = rawCarb / divisor
            let fatPer1    = rawFat  / divisor
            let sodPer1    = rawSod.map    { $0 / divisor }
            let cholPer1   = rawChol.map   { $0 / divisor }
            let satFatPer1 = rawSatFat.map { $0 / divisor }
            let sugarPer1  = rawSugar.map  { $0 / divisor }
            let fiberPer1  = rawFiber.map  { $0 / divisor }

            let cacheKey = "\(name.lowercased())|\(units.lowercased())"

            let food: FoodItem
            if let cached = foodCache[cacheKey] {
                food = cached
                result.foodsSkipped += 1
            } else {
                let existingFood = existingFoods.food(name: name, units: units)
                if let existing = existingFood {
                    food = existing
                    result.foodsSkipped += 1
                } else {
                    food = FoodItem(
                        name: name,
                        source: "LoseIt Import",
                        nutritionMode: .perServing,
                        calories: calPer1,
                        protein: protPer1,
                        carbs: carbPer1,
                        fat: fatPer1,
                        fiber: fiberPer1,
                        sugar: sugarPer1,
                        saturatedFat: satFatPer1,
                        sodium: sodPer1,
                        cholesterol: cholPer1
                    )
                    context.insert(food)

                    // Apply USDA micronutrients if a match was accepted.
                    // Scale factor = loseIt_cal_per_serving / usda_cal_per_100g
                    // This estimates grams per serving without needing a gramWeight.
                    if let usdaFood = enrichmentMap[cacheKey] {
                        let micros = usdaFood.microsPer100g
                        if micros.caloriesPer100g > 0 && calPer1 > 0 {
                            let scale = calPer1 / micros.caloriesPer100g
                            food.potassium  = micros.potassium.map  { $0 * scale }
                            food.calcium    = micros.calcium.map    { $0 * scale }
                            food.iron       = micros.iron.map       { $0 * scale }
                            food.magnesium  = micros.magnesium.map  { $0 * scale }
                            food.zinc       = micros.zinc.map       { $0 * scale }
                            food.vitaminA   = micros.vitaminA.map   { $0 * scale }
                            food.vitaminC   = micros.vitaminC.map   { $0 * scale }
                            food.vitaminD   = micros.vitaminD.map   { $0 * scale }
                            food.vitaminE   = micros.vitaminE.map   { $0 * scale }
                            food.vitaminK   = micros.vitaminK.map   { $0 * scale }
                            food.vitaminB6  = micros.vitaminB6.map  { $0 * scale }
                            food.vitaminB12 = micros.vitaminB12.map { $0 * scale }
                            food.folate     = micros.folate.map     { $0 * scale }
                            food.choline    = micros.choline.map    { $0 * scale }
                            food.caffeine   = micros.caffeine.map   { $0 * scale }
                        }
                    }

                    // FatSecret fallback: potassium + vitamins via % DV conversion
                    if enrichmentMap[cacheKey] == nil,
                       let fsData = fatSecretMap[cacheKey] {
                        food.potassium = fsData.potassiumMg
                        food.calcium   = fsData.calciumMg
                        food.iron      = fsData.ironMg
                        food.vitaminA  = fsData.vitaminAMcg
                        food.vitaminC  = fsData.vitaminCMg
                    }

                    // Manual override: user-entered per-serving values applied directly
                    if enrichmentMap[cacheKey] == nil, fatSecretMap[cacheKey] == nil,
                       let manual = manualMap[cacheKey] {
                        food.potassium  = manual.potassium
                        food.calcium    = manual.calcium
                        food.iron       = manual.iron
                        food.magnesium  = manual.magnesium
                        food.zinc       = manual.zinc
                        food.vitaminA   = manual.vitaminA
                        food.vitaminC   = manual.vitaminC
                        food.vitaminD   = manual.vitaminD
                        food.vitaminE   = manual.vitaminE
                        food.vitaminK   = manual.vitaminK
                        food.vitaminB6  = manual.vitaminB6
                        food.vitaminB12 = manual.vitaminB12
                        food.folate     = manual.folate
                        food.choline    = manual.choline
                        food.caffeine   = manual.caffeine
                    }

                    // Normalize to per-100g after all enrichment writes.
                    // 100g nominal: factor = 1.0, values unchanged, mode → per100g.
                    food.normalizeToPerHundredGrams(gramWeightPerServing: nil)
                    food.canonicalFoodID = CanonicalFoodMatcher.match(
                        foodName: name, in: canonicalFoodsEnriched
                    )?.id

                    // Persist a FallbackSource record so data provenance survives the import.
                    if let info = fallbackSourceMap[cacheKey] {
                        let source = FallbackSource(
                            sourceType: info.sourceType,
                            externalID: info.externalID,
                            externalName: info.externalName,
                            confidence: info.confidence
                        )
                        context.insert(source)
                        food.fallbackSourceID = source.id
                    }

                    let (servingLabel, servingUnit) = loseItServing(units: units)
                    let serving = ServingSize.nominal(label: servingLabel, unit: servingUnit)
                    serving.foodItem = food
                    context.insert(serving)
                    existingFoods.add(food, name: name, servingLabel: servingLabel)
                    result.servingsCreated += 1
                    result.foodsCreated += 1
                }
                foodCache[cacheKey] = food
            }

            // Unreadable date → skip; never fall back to "now" (it would look recently eaten).
            guard let timestamp = parseDate(dateStr, formatter: dateFormatter) else {
                result.errors.append("Row \(rowNum): unreadable date \"\(dateStr)\", skipped.")
                continue
            }
            let mealStr   = mealIdx.flatMap { row[safe: $0]?.trimmingCharacters(in: .whitespaces) } ?? ""
            let mealType  = mealTypeFromLoseIt(mealStr)
            let serving   = food.defaultServing ?? food.servingSizes.first
            let log = FoodLog.create(
                mealType: mealType,
                quantity: qty,
                food: food,
                serving: serving,
                timestamp: timestamp,
                attach: false
            )
            context.insert(log)
            linker.add(log, food: food, serving: serving)
            // The log's own date — old imports must never look recently eaten.
            history.record(food: food, mealType: mealType, loggedAt: timestamp)
            result.logsCreated += 1
        }

        linker.link()
        try context.save()
        return result
    }

    // MARK: - BiteLedger Full Import

    /// Imports BiteLedger's own export format for full round-trip restore.
    ///
    /// Pass the contents of all CSV files. recipesCSV and ingredientsCSV are optional
    /// for backward compatibility with 3-file exports from earlier versions.
    ///
    /// Import order: foods → servings → logs → recipes → ingredients
    /// (maintains referential integrity throughout)
    @MainActor
    public static func importBiteLedger(
        foodsCSV: String,
        servingsCSV: String,
        logsCSV: String,
        recipesCSV: String? = nil,
        ingredientsCSV: String? = nil,
        mealPlansCSV: String? = nil,
        mealMealsCSV: String? = nil,
        mealItemsCSV: String? = nil,
        /// Keyed by recipe UUID string → JPEG data. Populated from {uuid}.jpg files
        /// in the export package. nil = no images included in this import.
        imageMap: [String: Data] = [:],
        /// When true (merge mode), items whose UUIDs already exist in the store
        /// are skipped. Existing objects are pre-fetched into seed maps so that
        /// servings, logs, and ingredients can still link to them.
        skipExistingUUIDs: Bool = false,
        context: ModelContext
    ) throws -> ImportResult {
        var result = ImportResult()

        // Pre-fetch existing objects for merge mode (O(n) pre-fetch, O(1) lookup per row)
        var existingFoodMap: [UUID: FoodItem] = [:]
        var existingServingMap: [UUID: ServingSize] = [:]
        var existingRecipeMap: [UUID: Recipe] = [:]
        var existingPlanMap: [UUID: MealPlan] = [:]
        var existingMealMap: [UUID: MealPlanMeal] = [:]

        if skipExistingUUIDs {
            let foods = (try? context.fetch(FetchDescriptor<FoodItem>())) ?? []
            existingFoodMap = Dictionary(uniqueKeysWithValues: foods.map { ($0.id, $0) })
            let servings = (try? context.fetch(FetchDescriptor<ServingSize>())) ?? []
            existingServingMap = Dictionary(uniqueKeysWithValues: servings.map { ($0.id, $0) })
            let recipes = (try? context.fetch(FetchDescriptor<Recipe>())) ?? []
            existingRecipeMap = Dictionary(uniqueKeysWithValues: recipes.map { ($0.id, $0) })
            let plans = (try? context.fetch(FetchDescriptor<MealPlan>())) ?? []
            existingPlanMap = Dictionary(uniqueKeysWithValues: plans.map { ($0.id, $0) })
            let meals = (try? context.fetch(FetchDescriptor<MealPlanMeal>())) ?? []
            existingMealMap = Dictionary(uniqueKeysWithValues: meals.map { ($0.id, $0) })
        }

        // 1. Import foods first (seed map ensures existing foods are linkable)
        let foodMap = try importBiteLedgerFoods(
            csv: foodsCSV,
            seedMap: existingFoodMap,
            context: context,
            result: &result
        )

        // 2. Import servings, linking to foods by ID
        let servingMap = try importBiteLedgerServings(
            csv: servingsCSV,
            foodMap: foodMap,
            seedMap: existingServingMap,
            context: context,
            result: &result
        )

        // 3. Import logs (always imported in merge mode — logs are naturally cumulative)
        try importBiteLedgerLogs(csv: logsCSV, foodMap: foodMap, servingMap: servingMap, context: context, result: &result)

        // 4. Import recipes (optional — absent in legacy 3-file exports)
        var recipeMap: [UUID: Recipe] = existingRecipeMap
        if let recipesCSV {
            recipeMap = try importBiteLedgerRecipes(
                csv: recipesCSV,
                foodMap: foodMap,
                imageMap: imageMap,
                seedMap: existingRecipeMap,
                context: context,
                result: &result
            )

            // 5. Import ingredients; skip for recipes that already existed
            if let ingredientsCSV {
                try importBiteLedgerIngredients(
                    csv: ingredientsCSV,
                    recipeMap: recipeMap,
                    foodMap: foodMap,
                    servingMap: servingMap,
                    existingRecipeIDs: Set(existingRecipeMap.keys),
                    context: context,
                    result: &result
                )
            }
        }

        // 6. Import meal plans (optional — absent in pre-SchemaV5 backups)
        if let mealPlansCSV {
            let planMap = try importBiteLedgerMealPlans(
                csv: mealPlansCSV,
                existingPlanMap: existingPlanMap,
                skipExistingUUIDs: skipExistingUUIDs,
                context: context,
                result: &result
            )

            if let mealMealsCSV {
                let mealMap = try importBiteLedgerMealMeals(
                    csv: mealMealsCSV,
                    planMap: planMap,
                    existingMealMap: existingMealMap,
                    skipExistingUUIDs: skipExistingUUIDs,
                    context: context,
                    result: &result
                )

                if let mealItemsCSV {
                    try importBiteLedgerMealItems(
                        csv: mealItemsCSV,
                        mealMap: mealMap,
                        recipeMap: recipeMap,
                        foodMap: foodMap,
                        servingMap: servingMap,
                        context: context,
                        result: &result
                    )
                }
            }
        }

        try context.save()
        return result
    }

    // MARK: - BiteLedger Foods Import

    @MainActor
    private static func importBiteLedgerFoods(
        csv: String,
        seedMap: [UUID: FoodItem] = [:],
        context: ModelContext,
        result: inout ImportResult
    ) throws -> [UUID: FoodItem] {
        let rows = parseCSV(csv)
        guard !rows.isEmpty else { return seedMap }

        let headers = rows[0].map { $0.lowercased().trimmingCharacters(in: .whitespaces) }

        // Required columns
        guard
            let idIdx       = headers.firstIndex(of: "id"),
            let nameIdx     = headers.firstIndex(of: "name"),
            let modeIdx     = headers.firstIndex(of: "nutritionmode"),
            let calIdx      = headers.firstIndex(of: "calories"),
            let protIdx     = headers.firstIndex(of: "protein"),
            let carbIdx     = headers.firstIndex(of: "carbs"),
            let fatIdx      = headers.firstIndex(of: "fat")
        else {
            throw ImportError.missingRequiredColumn("foods.csv missing required columns")
        }

        // Start with seed map (existing objects for merge mode)
        var foodMap: [UUID: FoodItem] = seedMap

        for row in rows.dropFirst() {
            guard row.count > max(idIdx, nameIdx, modeIdx, calIdx, protIdx, carbIdx, fatIdx) else { continue }

            guard
                let id = UUID(uuidString: row[idIdx]),
                !row[nameIdx].isEmpty
            else { continue }

            // Merge mode: skip creation if UUID already in map
            if foodMap[id] != nil {
                result.foodsSkipped += 1
                continue
            }

            let mode: NutritionMode = row[modeIdx] == "per100g" ? .per100g : .perServing

            func col(_ name: String) -> Double? {
                headers.firstIndex(of: name).flatMap { Double(row[safe: $0] ?? "") }
            }

            let food = FoodItem(
                id: id,
                name: row[nameIdx],
                brand: headers.firstIndex(of: "brand").flatMap { row[safe: $0] }.flatMap { $0.isEmpty ? nil : $0 },
                barcode: headers.firstIndex(of: "barcode").flatMap { row[safe: $0] }.flatMap { $0.isEmpty ? nil : $0 },
                source: headers.firstIndex(of: "source").flatMap { row[safe: $0] } ?? "CSV Import",
                nutritionMode: mode,
                calories: Double(row[calIdx]) ?? 0,
                protein: Double(row[protIdx]) ?? 0,
                carbs: Double(row[carbIdx]) ?? 0,
                fat: Double(row[fatIdx]) ?? 0,
                fiber:               col("fiber"),
                sugar:               col("sugar"),
                saturatedFat:        col("saturatedfat"),
                transFat:            col("transfat"),
                polyunsaturatedFat:  col("polyunsaturatedfat"),
                monounsaturatedFat:  col("monounsaturatedfat"),
                sodium:              col("sodium"),
                cholesterol:         col("cholesterol"),
                potassium:           col("potassium"),
                calcium:             col("calcium"),
                iron:                col("iron"),
                magnesium:           col("magnesium"),
                zinc:                col("zinc"),
                vitaminA:            col("vitamina"),
                vitaminC:            col("vitaminc"),
                vitaminD:            col("vitamind"),
                vitaminE:            col("vitamine"),
                vitaminK:            col("vitamink"),
                vitaminB6:           col("vitaminb6"),
                vitaminB12:          col("vitaminb12"),
                folate:              col("folate"),
                choline:             col("choline"),
                caffeine:            col("caffeine")
            )
            context.insert(food)
            foodMap[id] = food
            result.foodsCreated += 1
        }

        return foodMap
    }

    // MARK: - BiteLedger Servings Import

    @MainActor
    private static func importBiteLedgerServings(
        csv: String,
        foodMap: [UUID: FoodItem],
        seedMap: [UUID: ServingSize] = [:],
        context: ModelContext,
        result: inout ImportResult
    ) throws -> [UUID: ServingSize] {
        let rows = parseCSV(csv)
        guard !rows.isEmpty else { return seedMap }

        let headers = rows[0].map { $0.lowercased().trimmingCharacters(in: .whitespaces) }

        guard
            let idIdx       = headers.firstIndex(of: "id"),
            let foodIdIdx   = headers.firstIndex(of: "foodid"),
            let labelIdx    = headers.firstIndex(of: "label"),
            let defaultIdx  = headers.firstIndex(of: "isdefault"),
            let orderIdx    = headers.firstIndex(of: "sortorder")
        else {
            throw ImportError.missingRequiredColumn("servings.csv missing required columns")
        }

        let gramIdx = headers.firstIndex(of: "gramweight")
        let unitIdx = headers.firstIndex(of: "unit")
        // SchemaV5 column; absent in older exports → nil (classified at next launch).
        let nominalIdx = headers.firstIndex(of: "isnominalweight")
        var servingMap: [UUID: ServingSize] = seedMap  // Start with existing objects

        for row in rows.dropFirst() {
            guard row.count > max(idIdx, foodIdIdx, labelIdx, defaultIdx, orderIdx) else { continue }
            guard
                let id = UUID(uuidString: row[idIdx]),
                let foodId = UUID(uuidString: row[foodIdIdx]),
                let food = foodMap[foodId]
            else { continue }

            // Merge mode: skip if already exists
            if servingMap[id] != nil { continue }

            let storedUnit = unitIdx.flatMap { row[safe: $0] }.flatMap { $0.isEmpty ? nil : $0 }
            let serving = ServingSize(
                id: id,
                label: row[labelIdx],
                gramWeight: gramIdx.flatMap { Double(row[safe: $0] ?? "") },
                isDefault: row[defaultIdx].lowercased() == "true",
                sortOrder: Int(row[orderIdx]) ?? 0,
                unit: storedUnit,
                isNominalWeight: nominalIdx.flatMap { row[safe: $0] }.flatMap {
                    switch $0.lowercased() { case "true": true; case "false": false; default: nil }
                }
            )
            serving.foodItem = food
            context.insert(serving)
            servingMap[id] = serving
            result.servingsCreated += 1
        }

        return servingMap
    }

    // MARK: - BiteLedger Logs Import

    @MainActor
    private static func importBiteLedgerLogs(
        csv: String,
        foodMap: [UUID: FoodItem],
        servingMap: [UUID: ServingSize],
        context: ModelContext,
        result: inout ImportResult
    ) throws {
        let rows = parseCSV(csv)
        guard !rows.isEmpty else { return }

        let headers = rows[0].map { $0.lowercased().trimmingCharacters(in: .whitespaces) }

        guard
            let foodIdIdx = headers.firstIndex(of: "foodid"),
            let mealIdx   = headers.firstIndex(of: "mealtype"),
            let qtyIdx    = headers.firstIndex(of: "quantity"),
            let tsIdx     = headers.firstIndex(of: "timestamp"),
            let calIdx    = headers.firstIndex(of: "caloriesatlogtime"),
            let protIdx   = headers.firstIndex(of: "proteinatlogtime"),
            let carbIdx   = headers.firstIndex(of: "carbsatlogtime"),
            let fatIdx    = headers.firstIndex(of: "fatatlogtime")
        else {
            throw ImportError.missingRequiredColumn("logs.csv missing required columns")
        }

        let servingIdIdx = headers.firstIndex(of: "servingid")
        let dateFormatter = ISO8601DateFormatter()
        let history = try FoodHistoryIndex(context: context)
        var linker = FoodLogLinker()

        func col(_ name: String, row: [String]) -> Double? {
            headers.firstIndex(of: name).flatMap { Double(row[safe: $0] ?? "") }
        }

        for row in rows.dropFirst() {
            guard row.count > max(foodIdIdx, mealIdx, qtyIdx, tsIdx, calIdx, protIdx, carbIdx, fatIdx) else { continue }
            guard
                let foodId = UUID(uuidString: row[foodIdIdx]),
                let food = foodMap[foodId]
            else { continue }

            let mealType  = MealType(rawValue: row[mealIdx]) ?? .snack
            let quantity  = Double(row[qtyIdx]) ?? 1.0
            guard let timestamp = dateFormatter.date(from: row[tsIdx]) else {
                result.errors.append("logs.csv: unreadable timestamp \"\(row[tsIdx])\", skipped.")
                continue
            }

            // Resolve the serving that was active when the log was created
            let serving: ServingSize? = servingIdIdx.flatMap { idx in
                guard let uuidStr = row[safe: idx], !uuidStr.isEmpty,
                      let uuid = UUID(uuidString: uuidStr) else { return nil }
                return servingMap[uuid]
            }

            // Restore frozen nutrition directly — do NOT recalculate
            let log = FoodLog(
                timestamp: timestamp,
                mealType: mealType,
                quantity: quantity,
                foodItem: nil,      // attached in bulk by `linker` — see FoodLogLinker
                servingSize: nil,
                caloriesAtLogTime:            Double(row[calIdx]) ?? 0,
                proteinAtLogTime:             Double(row[protIdx]) ?? 0,
                carbsAtLogTime:               Double(row[carbIdx]) ?? 0,
                fatAtLogTime:                 Double(row[fatIdx]) ?? 0,
                fiberAtLogTime:               col("fiberatlogtime", row: row),
                sodiumAtLogTime:              col("sodiumatlogtime", row: row),
                sugarAtLogTime:               col("sugaratlogtime", row: row),
                saturatedFatAtLogTime:        col("saturatedfatatlogtime", row: row),
                transFatAtLogTime:            col("transfatatlogtime", row: row),
                monounsaturatedFatAtLogTime:  col("monounsaturatedfatatlogtime", row: row),
                polyunsaturatedFatAtLogTime:  col("polyunsaturatedfatatlogtime", row: row),
                cholesterolAtLogTime:         col("cholesterolatlogtime", row: row),
                potassiumAtLogTime:           col("potassiumatlogtime", row: row),
                calciumAtLogTime:             col("calciumatlogtime", row: row),
                ironAtLogTime:                col("ironatlogtime", row: row),
                magnesiumAtLogTime:           col("magnesiumatlogtime", row: row),
                zincAtLogTime:                col("zincatlogtime", row: row),
                vitaminAAtLogTime:            col("vitaminaatlogtime", row: row),
                vitaminCAtLogTime:            col("vitamincatlogtime", row: row),
                vitaminDAtLogTime:            col("vitamindatlogtime", row: row),
                vitaminEAtLogTime:            col("vitamineatlogtime", row: row),
                vitaminKAtLogTime:            col("vitaminkatlogtime", row: row),
                vitaminB6AtLogTime:           col("vitaminb6atlogtime", row: row),
                vitaminB12AtLogTime:          col("vitaminb12atlogtime", row: row),
                folateAtLogTime:              col("folateatlogtime", row: row),
                cholineAtLogTime:             col("cholineatlogtime", row: row),
                caffeineAtLogTime:            col("caffeineatlogtime", row: row)
            )
            context.insert(log)
            linker.add(log, food: food, serving: serving)
            // Update the history index with the log's own date, so restored logs keep
            // their real recency instead of all looking eaten at restore time.
            history.record(food: food, mealType: mealType, loggedAt: timestamp)
            result.logsCreated += 1
        }
        linker.link()
    }

    // MARK: - BiteLedger Recipes Import

    /// Imports recipes.csv from a BiteLedger 5-file export.
    ///
    /// JSON array fields (directions, keywords, dietTags, importedNutrition) are stored
    /// as base64-encoded Data in the CSV and decoded back here.
    ///
    /// Returns a [UUID: Recipe] map keyed by the original recipe ID so ingredients
    /// can be linked in the next pass.
    @MainActor
    private static func importBiteLedgerRecipes(
        csv: String,
        foodMap: [UUID: FoodItem],
        imageMap: [String: Data],
        seedMap: [UUID: Recipe] = [:],
        context: ModelContext,
        result: inout ImportResult
    ) throws -> [UUID: Recipe] {
        let rows = parseCSV(csv)
        guard !rows.isEmpty else { return seedMap }

        let headers = rows[0].map { $0.lowercased().trimmingCharacters(in: .whitespaces) }

        guard
            let idIdx   = headers.firstIndex(of: "id"),
            let nameIdx = headers.firstIndex(of: "name")
        else {
            throw ImportError.missingRequiredColumn("recipes.csv missing required columns (id, name)")
        }

        let iso = ISO8601DateFormatter()

        func col(_ name: String, row: [String]) -> String? {
            headers.firstIndex(of: name).flatMap { row[safe: $0] }.flatMap { $0.isEmpty ? nil : $0 }
        }

        func colData(_ name: String, row: [String]) -> Data? {
            guard let b64 = col(name, row: row) else { return nil }
            return Data(base64Encoded: b64)
        }

        var recipeMap: [UUID: Recipe] = seedMap  // Start with existing recipes

        for row in rows.dropFirst() {
            guard row.count > max(idIdx, nameIdx) else { continue }
            guard
                let id = UUID(uuidString: row[idIdx]),
                !row[nameIdx].isEmpty
            else { continue }

            // Merge mode: skip if recipe already exists
            if recipeMap[id] != nil {
                result.recipesCreated += 0  // not creating, not an error
                continue
            }

            let recipe = Recipe(
                id: id,
                name: row[nameIdx],
                servingsYield: headers.firstIndex(of: "servingsyield").flatMap { Double(row[safe: $0] ?? "") } ?? 1.0,
                sourceURL: col("sourceurl", row: row),
                dateAdded: headers.firstIndex(of: "dateadded")
                    .flatMap { iso.date(from: row[safe: $0] ?? "") } ?? Date()
            )

            // Rich metadata
            recipe.prepMinutes    = headers.firstIndex(of: "prepminutes").flatMap { Int(row[safe: $0] ?? "") }
            recipe.cookMinutes    = headers.firstIndex(of: "cookminutes").flatMap { Int(row[safe: $0] ?? "") }
            recipe.totalMinutes   = headers.firstIndex(of: "totalminutes").flatMap { Int(row[safe: $0] ?? "") }

            // Restore image:
            // - Check imageMap for a matching JPEG (keyed by recipe UUID string).
            //   If found, write it to Documents and point imageURL at the new file:// path.
            // - Otherwise fall back to the exported imageURL string for https:// URLs.
            //   Dead file:// paths without a matching image file are left nil.
            if let jpegData = imageMap[id.uuidString],
               let restoredURL = RecipeImportService.saveImageDataLocally(jpegData) {
                recipe.imageURL = restoredURL
            } else if let urlString = col("imageurl", row: row),
                      urlString.hasPrefix("https://") {
                recipe.imageURL = urlString
            }
            recipe.recipeDescription = col("recipedescription", row: row)
            recipe.recipeCategory = col("recipecategory", row: row)
            recipe.recipeCuisine  = col("recipecuisine", row: row)
            recipe.author         = col("author", row: row)
            recipe.ratingValue    = headers.firstIndex(of: "ratingvalue").flatMap { Double(row[safe: $0] ?? "") }
            recipe.ratingCount    = headers.firstIndex(of: "ratingcount").flatMap { Int(row[safe: $0] ?? "") }
            recipe.notes          = col("notes", row: row)

            // JSON array fields stored as base64 Data
            recipe.keywordsData         = colData("keywords", row: row)
            recipe.dietTagsData         = colData("diettags", row: row)
            recipe.directionsData       = colData("directions", row: row)
            recipe.importedNutritionData = colData("importednutrition", row: row)

            // Re-link the synthetic FoodItem if it was in the foods export
            if let foodItemIdStr = col("fooditemid", row: row),
               let foodItemId = UUID(uuidString: foodItemIdStr),
               let food = foodMap[foodItemId] {
                recipe.foodItem = food
                food.recipe = recipe
            }

            context.insert(recipe)
            recipeMap[id] = recipe
            result.recipesCreated += 1
        }

        return recipeMap
    }

    // MARK: - BiteLedger Ingredients Import

    /// Imports ingredients.csv from a BiteLedger 5-file export.
    @MainActor
    private static func importBiteLedgerIngredients(
        csv: String,
        recipeMap: [UUID: Recipe],
        foodMap: [UUID: FoodItem],
        servingMap: [UUID: ServingSize],
        existingRecipeIDs: Set<UUID> = [],
        context: ModelContext,
        result: inout ImportResult
    ) throws {
        let rows = parseCSV(csv)
        guard !rows.isEmpty else { return }

        let headers = rows[0].map { $0.lowercased().trimmingCharacters(in: .whitespaces) }

        guard
            let idIdx       = headers.firstIndex(of: "id"),
            let recipeIdIdx = headers.firstIndex(of: "recipeid"),
            let qtyIdx      = headers.firstIndex(of: "quantity"),
            let orderIdx    = headers.firstIndex(of: "sortorder")
        else {
            throw ImportError.missingRequiredColumn("ingredients.csv missing required columns (id, recipeId, quantity, sortOrder)")
        }

        for row in rows.dropFirst() {
            guard row.count > max(idIdx, recipeIdIdx, qtyIdx, orderIdx) else { continue }
            guard
                let id = UUID(uuidString: row[idIdx]),
                let recipeId = UUID(uuidString: row[recipeIdIdx]),
                let recipe = recipeMap[recipeId]
            else { continue }

            // Merge mode: skip ingredients for recipes that already existed
            if existingRecipeIDs.contains(recipeId) { continue }
            _ = id  // id is parsed for future use (dedup)

            let ingredient = RecipeIngredient(
                id: id,
                quantity: Double(row[qtyIdx]) ?? 1.0,
                sortOrder: Int(row[orderIdx]) ?? 0,
                recipeQuantity: headers.firstIndex(of: "recipequantity").flatMap { Double(row[safe: $0] ?? "") },
                recipeUnit: headers.firstIndex(of: "recipeunit").flatMap { row[safe: $0] }.flatMap { $0.isEmpty ? nil : $0 }
            )
            ingredient.rawText = headers.firstIndex(of: "rawtext").flatMap { row[safe: $0] }.flatMap { $0.isEmpty ? nil : $0 }
            ingredient.recipe = recipe

            // Link food item (may be nil if food was deleted or not found)
            if let foodIdStr = headers.firstIndex(of: "fooditemid").flatMap({ row[safe: $0] }),
               let foodId = UUID(uuidString: foodIdStr) {
                ingredient.foodItem = foodMap[foodId]
            }

            // Link serving size (may be nil — falls back to food's default)
            if let servIdStr = headers.firstIndex(of: "servingsizeid").flatMap({ row[safe: $0] }),
               !servIdStr.isEmpty,
               let servId = UUID(uuidString: servIdStr) {
                ingredient.servingSize = servingMap[servId]
            }

            context.insert(ingredient)
            result.ingredientsCreated += 1
        }
    }

    // MARK: - Meal Plans Import (SchemaV5 — T-12-RestoreUpdate)

    /// Imports meal_plans.csv. Returns a map of CSV id string → MealPlan for meal linking.
    /// Secondary dedup: if the destination already has a MealPlan for the same weekStartDate,
    /// the existing plan is reused and the imported UUID is mapped to it so its meals link correctly.
    @MainActor
    private static func importBiteLedgerMealPlans(
        csv: String,
        existingPlanMap: [UUID: MealPlan],
        skipExistingUUIDs: Bool,
        context: ModelContext,
        result: inout ImportResult
    ) throws -> [String: MealPlan] {
        let rows = parseCSV(csv)
        guard rows.count > 1 else { return [:] }
        let headers = rows[0].map { $0.lowercased().trimmingCharacters(in: .whitespaces) }
        guard let idIdx = headers.firstIndex(of: "id"),
              let wsdIdx = headers.firstIndex(of: "weekstartdate") else { return [:] }

        let iso = ISO8601DateFormatter()
        // Build a weekStartDate → existing plan map for secondary dedup
        var existingByWeek: [Date: MealPlan] = [:]
        for plan in existingPlanMap.values {
            existingByWeek[plan.weekStartDate] = plan
        }

        var planMap: [String: MealPlan] = [:]

        for row in rows.dropFirst() {
            guard row.count > max(idIdx, wsdIdx),
                  let id = UUID(uuidString: row[idIdx]),
                  let weekStartDate = iso.date(from: row[wsdIdx]) else { continue }

            // UUID-based skip
            if skipExistingUUIDs, let existing = existingPlanMap[id] {
                planMap[id.uuidString] = existing
                continue
            }

            // Secondary dedup: same weekStartDate already exists under a different UUID
            if skipExistingUUIDs, let existing = existingByWeek[weekStartDate] {
                planMap[id.uuidString] = existing
                continue
            }

            let plan = MealPlan(weekStartDate: weekStartDate)
            plan.id = id
            context.insert(plan)
            planMap[id.uuidString] = plan
            existingByWeek[weekStartDate] = plan
            result.mealPlansCreated += 1
        }

        return planMap
    }

    /// Imports meal_meals.csv. Returns a map of CSV id string → MealPlanMeal for item linking.
    @MainActor
    private static func importBiteLedgerMealMeals(
        csv: String,
        planMap: [String: MealPlan],
        existingMealMap: [UUID: MealPlanMeal],
        skipExistingUUIDs: Bool,
        context: ModelContext,
        result: inout ImportResult
    ) throws -> [String: MealPlanMeal] {
        let rows = parseCSV(csv)
        guard rows.count > 1 else { return [:] }
        let headers = rows[0].map { $0.lowercased().trimmingCharacters(in: .whitespaces) }
        guard let idIdx   = headers.firstIndex(of: "id"),
              let planIdx = headers.firstIndex(of: "planid"),
              let dateIdx = headers.firstIndex(of: "date"),
              let typeIdx = headers.firstIndex(of: "mealtype") else { return [:] }
        let nameIdx = headers.firstIndex(of: "name")

        let iso = ISO8601DateFormatter()
        var mealMap: [String: MealPlanMeal] = [:]

        for row in rows.dropFirst() {
            guard row.count > max(idIdx, planIdx, dateIdx, typeIdx),
                  let id = UUID(uuidString: row[idIdx]) else { continue }

            // UUID-based skip
            if skipExistingUUIDs, let existing = existingMealMap[id] {
                mealMap[id.uuidString] = existing
                continue
            }

            guard let plan = planMap[row[planIdx]] else {
                result.errors.append("meal_meals: unknown planId \(row[planIdx]) — row skipped")
                continue
            }
            guard let date = iso.date(from: row[dateIdx]) else {
                result.errors.append("meal_meals: invalid date \(row[dateIdx]) — row skipped")
                continue
            }
            guard let mealType = MealType(rawValue: row[typeIdx]) else {
                result.errors.append("meal_meals: invalid mealType \(row[typeIdx]) — row skipped")
                continue
            }

            let meal = MealPlanMeal(mealPlan: plan, date: date, mealType: mealType)
            meal.id = id
            if let ni = nameIdx, row[safe: ni].map({ !$0.isEmpty }) == true {
                meal.name = row[ni]
            }
            context.insert(meal)
            mealMap[id.uuidString] = meal
            result.mealMealsCreated += 1
        }

        return mealMap
    }

    /// Imports meal_items.csv.
    /// XOR rule: rows where recipeId, foodItemId, and note are all empty are skipped.
    @MainActor
    private static func importBiteLedgerMealItems(
        csv: String,
        mealMap: [String: MealPlanMeal],
        recipeMap: [UUID: Recipe],
        foodMap: [UUID: FoodItem],
        servingMap: [UUID: ServingSize],
        context: ModelContext,
        result: inout ImportResult
    ) throws {
        let rows = parseCSV(csv)
        guard rows.count > 1 else { return }
        let headers = rows[0].map { $0.lowercased().trimmingCharacters(in: .whitespaces) }
        guard let idIdx     = headers.firstIndex(of: "id"),
              let mealIdx   = headers.firstIndex(of: "mealid") else { return }
        let recipeIdx   = headers.firstIndex(of: "recipeid")
        let foodIdx     = headers.firstIndex(of: "fooditemid")
        let servIdx     = headers.firstIndex(of: "servingsizeid")
        let noteIdx     = headers.firstIndex(of: "note")
        let countIdx    = headers.firstIndex(of: "servingcount")

        for row in rows.dropFirst() {
            guard row.count > max(idIdx, mealIdx),
                  UUID(uuidString: row[idIdx]) != nil else { continue }

            guard let meal = mealMap[row[mealIdx]] else {
                result.errors.append("meal_items: unknown mealId \(row[mealIdx]) — row skipped")
                continue
            }

            let recipeIdStr   = recipeIdx.flatMap { row[safe: $0] } ?? ""
            let foodItemIdStr = foodIdx.flatMap { row[safe: $0] } ?? ""
            let noteStr       = noteIdx.flatMap { row[safe: $0] } ?? ""

            // XOR validation: skip rows with nothing useful
            if recipeIdStr.isEmpty && foodItemIdStr.isEmpty && noteStr.isEmpty {
                result.errors.append("meal_items: row with no recipe/food/note — skipped")
                continue
            }

            let item = MealPlanMealItem(meal: meal)
            item.id = UUID(uuidString: row[idIdx])!
            item.servingCount = countIdx.flatMap { Double(row[safe: $0] ?? "") } ?? 1.0

            if !recipeIdStr.isEmpty, let rid = UUID(uuidString: recipeIdStr) {
                item.recipe = recipeMap[rid]
            } else if !foodItemIdStr.isEmpty, let fid = UUID(uuidString: foodItemIdStr) {
                item.foodItem = foodMap[fid]
                if let si = servIdx, let sidStr = row[safe: si], !sidStr.isEmpty,
                   let sid = UUID(uuidString: sidStr) {
                    item.servingSize = servingMap[sid]
                }
            } else {
                item.note = noteStr.isEmpty ? nil : noteStr
            }

            context.insert(item)
            result.mealItemsCreated += 1
        }
    }

    // MARK: - CSV Parsing

    /// Parses a CSV string into rows of fields.
    /// Accepts an explicit separator, or pass nil to auto-detect (tab vs comma).
    public static func parseCSV(_ csv: String, separator: Character? = nil) -> [[String]] {
        let sep: Character = separator ?? {
            let first = csv.components(separatedBy: .newlines).first ?? ""
            return first.filter({ $0 == "\t" }).count > first.filter({ $0 == "," }).count ? "\t" : ","
        }()

        var rows: [[String]] = []
        for line in csv.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            rows.append(parseCSVLine(trimmed, separator: sep))
        }
        return rows
    }

    private static func parseCSVLine(_ line: String, separator: Character = ",") -> [String] {
        // Tab-delimited files don't use quoting — fast path
        if separator == "\t" {
            return line.components(separatedBy: "\t")
                .map { $0.trimmingCharacters(in: .whitespaces) }
        }
        var fields: [String] = []
        var current = ""
        var inQuotes = false
        for char in line {
            if char == "\"" {
                inQuotes.toggle()
            } else if char == separator && !inQuotes {
                fields.append(current)
                current = ""
            } else {
                current.append(char)
            }
        }
        fields.append(current)
        return fields
    }

    /// Parses a numeric string from a LoseIt CSV cell.
    /// Returns nil for empty, "n/a", or any non-numeric value.
    private static func parseLoseItDouble(_ s: String) -> Double? {
        let t = s.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, t.lowercased() != "n/a" else { return nil }
        return Double(t)
    }

    // MARK: - Legacy BiteLedger Import
    
    /// Imports old single-file BiteLedger CSV exports (before 3-file format)
    /// Each CSV row represents a complete food log entry with nutrition already calculated
    @MainActor
    public static func importLegacyBiteLedger(
        csvString: String,
        context: ModelContext
    ) throws -> ImportResult {
        var result = ImportResult()
        let rows = parseCSV(csvString)
        guard !rows.isEmpty else {
            throw ImportError.invalidFormat("File appears to be empty.")
        }
        
        let headers = rows[0].map { $0.lowercased().trimmingCharacters(in: .whitespaces) }
        
        // Map required columns - be flexible with column names
        guard
            let nameIdx = headers.firstIndex(where: { $0.contains("foodname") || $0 == "name" }),
            let calIdx = headers.firstIndex(where: { $0.contains("calorie") }),
            let protIdx = headers.firstIndex(where: { $0.contains("protein") }),
            let carbIdx = headers.firstIndex(where: { $0.contains("carb") }),
            let fatIdx = headers.firstIndex(where: { $0 == "fat" || ($0.contains("fat") && !$0.contains("saturated") && !$0.contains("trans") && !$0.contains("monounsaturated") && !$0.contains("polyunsaturated")) }),
            let dateIdx = headers.firstIndex(where: { $0.contains("timestamp") || $0 == "date" }),
            let qtyIdx = headers.firstIndex(where: { $0.contains("quantity") || $0 == "qty" || $0 == "amount" })
        else {
            throw ImportError.missingRequiredColumn("Expected BiteLedger columns not found. Need: name, calories, protein, carbs, fat, date, amount")
        }
        
        // Optional columns
        let timeIdx = headers.firstIndex(where: { $0 == "time" })
        let brandIdx = headers.firstIndex(where: { $0.contains("brand") })
        let mealIdx = headers.firstIndex(where: { $0.contains("meal") })
        let gramsIdx = headers.firstIndex(where: { $0 == "grams" })
        let fiberIdx = headers.firstIndex(where: { $0.contains("fiber") })
        let sugarIdx = headers.firstIndex(where: { $0.contains("sugar") })
        let sodiumIdx = headers.firstIndex(where: { $0.contains("sodium") })
        let saturatedFatIdx = headers.firstIndex(where: { $0.contains("saturated") })
        let transFatIdx = headers.firstIndex(where: { $0.contains("trans") })
        let monounsaturatedFatIdx = headers.firstIndex(where: { $0.contains("monounsaturated") })
        let polyunsaturatedFatIdx = headers.firstIndex(where: { $0.contains("polyunsaturated") })
        let cholesterolIdx = headers.firstIndex(where: { $0.contains("cholesterol") })
        let vitaminAIdx = headers.firstIndex(where: { $0.contains("vitamin a") })
        let vitaminCIdx = headers.firstIndex(where: { $0.contains("vitamin c") })
        let vitaminDIdx = headers.firstIndex(where: { $0.contains("vitamin d") })
        let vitaminEIdx = headers.firstIndex(where: { $0.contains("vitamin e") })
        let vitaminKIdx = headers.firstIndex(where: { $0.contains("vitamin k") })
        let vitaminB6Idx = headers.firstIndex(where: { $0.contains("vitamin b6") || $0.contains("vitaminb6") })
        let vitaminB12Idx = headers.firstIndex(where: { $0.contains("vitamin b12") || $0.contains("vitaminb12") })
        let folateIdx = headers.firstIndex(where: { $0.contains("folate") })
        let cholineIdx = headers.firstIndex(where: { $0.contains("choline") })
        let calciumIdx = headers.firstIndex(where: { $0.contains("calcium") })
        let ironIdx = headers.firstIndex(where: { $0.contains("iron") })
        let potassiumIdx = headers.firstIndex(where: { $0.contains("potassium") })
        let magnesiumIdx = headers.firstIndex(where: { $0.contains("magnesium") })
        let zincIdx = headers.firstIndex(where: { $0.contains("zinc") })
        let caffeineIdx = headers.firstIndex(where: { $0.contains("caffeine") })
        
        // Debug: Print what vitamin columns we found
        print("🔍 CSV Column Mapping:")
        print("   Vitamin A index: \(vitaminAIdx?.description ?? "nil")")
        print("   Vitamin C index: \(vitaminCIdx?.description ?? "nil")")
        print("   Vitamin D index: \(vitaminDIdx?.description ?? "nil")")
        print("   Calcium index: \(calciumIdx?.description ?? "nil")")
        print("   Iron index: \(ironIdx?.description ?? "nil")")
        
        var foodCache: [String: FoodItem] = [:]
        var servingCache: [String: ServingSize] = [:]
        let dateFormatter = DateFormatter()
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")
        
        for (rowIndex, row) in rows.dropFirst().enumerated() {
            let rowNum = rowIndex + 2
            guard row.count > max(nameIdx, calIdx, protIdx, carbIdx, fatIdx, dateIdx, qtyIdx) else {
                result.errors.append("Row \(rowNum): Not enough columns, skipped.")
                continue
            }
            
            let name = row[nameIdx].trimmingCharacters(in: .whitespaces)
            let brand = brandIdx.flatMap { row[safe: $0]?.trimmingCharacters(in: .whitespaces) }
            let servingDescription = row[qtyIdx].trimmingCharacters(in: .whitespaces) // e.g., "80 g", "2 cup", "1 Each"
            
            // Parse the serving description to extract quantity and unit
            // e.g., "80 g" → quantity=80, unit="g"
            // e.g., "2 caplet" → quantity=2, unit="caplet"
            let (parsedQuantity, parsedUnit) = parseServingDescription(servingDescription)
            let dateStr = row[dateIdx].trimmingCharacters(in: .whitespaces)
            let timeStr = timeIdx.flatMap { row[safe: $0]?.trimmingCharacters(in: .whitespaces) } ?? ""
            
            guard !name.isEmpty else { continue }
            
            // Parse nutrition - these are the TOTAL values for this specific log entry
            let cal = Double(row[calIdx]) ?? 0
            let prot = Double(row[protIdx]) ?? 0
            let carb = Double(row[carbIdx]) ?? 0
            let fat = Double(row[fatIdx]) ?? 0
            let fiber = fiberIdx.flatMap { Double(row[safe: $0] ?? "") }
            let sugar = sugarIdx.flatMap { Double(row[safe: $0] ?? "") }
            let sodium = sodiumIdx.flatMap { Double(row[safe: $0] ?? "") }
            let saturatedFat = saturatedFatIdx.flatMap { Double(row[safe: $0] ?? "") }
            let transFat = transFatIdx.flatMap { Double(row[safe: $0] ?? "") }
            let monounsaturatedFat = monounsaturatedFatIdx.flatMap { Double(row[safe: $0] ?? "") }
            let polyunsaturatedFat = polyunsaturatedFatIdx.flatMap { Double(row[safe: $0] ?? "") }
            let cholesterol = cholesterolIdx.flatMap { Double(row[safe: $0] ?? "") }
            let vitaminA = vitaminAIdx.flatMap { Double(row[safe: $0] ?? "") }
            let vitaminC = vitaminCIdx.flatMap { Double(row[safe: $0] ?? "") }
            let vitaminD = vitaminDIdx.flatMap { Double(row[safe: $0] ?? "") }
            let vitaminE = vitaminEIdx.flatMap { Double(row[safe: $0] ?? "") }
            let vitaminK = vitaminKIdx.flatMap { Double(row[safe: $0] ?? "") }
            let vitaminB6 = vitaminB6Idx.flatMap { Double(row[safe: $0] ?? "") }
            let vitaminB12 = vitaminB12Idx.flatMap { Double(row[safe: $0] ?? "") }
            let folate = folateIdx.flatMap { Double(row[safe: $0] ?? "") }
            let choline = cholineIdx.flatMap { Double(row[safe: $0] ?? "") }
            let calcium = calciumIdx.flatMap { Double(row[safe: $0] ?? "") }
            let iron = ironIdx.flatMap { Double(row[safe: $0] ?? "") }
            let potassium = potassiumIdx.flatMap { Double(row[safe: $0] ?? "") }
            let magnesium = magnesiumIdx.flatMap { Double(row[safe: $0] ?? "") }
            let zinc = zincIdx.flatMap { Double(row[safe: $0] ?? "") }
            let caffeine = caffeineIdx.flatMap { Double(row[safe: $0] ?? "") }
            
            // Debug: Print parsed values for Centrum
            if name.contains("Centrum") {
                print("🔍 Parsing Centrum row:")
                print("   Raw Vitamin A: \(vitaminAIdx.flatMap { row[safe: $0] } ?? "nil")")
                print("   Parsed Vitamin A: \(vitaminA?.description ?? "nil")")
                print("   Raw Vitamin C: \(vitaminCIdx.flatMap { row[safe: $0] } ?? "nil")")
                print("   Parsed Vitamin C: \(vitaminC?.description ?? "nil")")
                print("   Raw Calcium: \(calciumIdx.flatMap { row[safe: $0] } ?? "nil")")
                print("   Parsed Calcium: \(calcium?.description ?? "nil")")
            }
            
            // Create a simple FoodItem for this log (one per unique food name+brand)
            let cacheKey = "\(name.lowercased())|\(brand?.lowercased() ?? "")"
            
            let food: FoodItem
            if let cached = foodCache[cacheKey] {
                food = cached
            } else {
                // Create a placeholder FoodItem with minimal info
                food = FoodItem(
                    name: name,
                    brand: brand?.isEmpty == false ? brand : nil,
                    source: "CSV Import (Legacy)",
                    nutritionMode: .per100g,
                    calories: 0, // Placeholder — nutrition is frozen in log AtLogTime fields
                    protein: 0,
                    carbs: 0,
                    fat: 0
                )
                context.insert(food)
                foodCache[cacheKey] = food
                result.foodsCreated += 1
            }
            
            // Parse date and time
            var timestamp: Date
            if !timeStr.isEmpty {
                let combinedStr = "\(dateStr) \(timeStr)"
                timestamp = parseDateTime(combinedStr, formatter: dateFormatter) ?? parseDate(dateStr, formatter: dateFormatter) ?? Date()
            } else {
                timestamp = parseDate(dateStr, formatter: dateFormatter) ?? Date()
            }
            
            // Determine meal type
            let mealStr = mealIdx.flatMap { row[safe: $0] } ?? ""
            let mealType = mealTypeFromLoseIt(mealStr)
            
            // Create or reuse a ServingSize for the base unit (without quantity)
            // e.g., "80 g" creates serving "g", "2 caplet" creates serving "caplet"
            let servingCacheKey = "\(cacheKey)|\(parsedUnit.lowercased())"
            let servingForThisLog: ServingSize
            
            if let cached = servingCache[servingCacheKey] {
                servingForThisLog = cached
            } else {
                servingForThisLog = ServingSize(
                    label: parsedUnit,
                    gramWeight: nil, // We don't know gram weights from CSV
                    isDefault: food.servingSizes.isEmpty, // First one is default
                    sortOrder: food.servingSizes.count,
                    unit: ServingSizeParser.parseUnit(parsedUnit)?.rawValue
                )
                servingForThisLog.foodItem = food
                context.insert(servingForThisLog)
                food.servingSizes.append(servingForThisLog)
                servingCache[servingCacheKey] = servingForThisLog
            }
            
            // Create FoodLog with frozen nutrition values directly from CSV
            let log = FoodLog(
                timestamp: timestamp,
                mealType: mealType,
                quantity: parsedQuantity, // Use the parsed quantity (e.g., 80 for "80 g", 2 for "2 caplet")
                foodItem: food,
                servingSize: servingForThisLog, // Use the base unit serving
                caloriesAtLogTime: cal,
                proteinAtLogTime: prot,
                carbsAtLogTime: carb,
                fatAtLogTime: fat,
                fiberAtLogTime: fiber,
                sodiumAtLogTime: sodium,
                sugarAtLogTime: sugar,
                saturatedFatAtLogTime: saturatedFat,
                transFatAtLogTime: transFat,
                monounsaturatedFatAtLogTime: monounsaturatedFat,
                polyunsaturatedFatAtLogTime: polyunsaturatedFat,
                cholesterolAtLogTime: cholesterol,
                potassiumAtLogTime: potassium,
                calciumAtLogTime: calcium,
                ironAtLogTime: iron,
                magnesiumAtLogTime: magnesium,
                zincAtLogTime: zinc,
                vitaminAAtLogTime: vitaminA,
                vitaminCAtLogTime: vitaminC,
                vitaminDAtLogTime: vitaminD,
                vitaminEAtLogTime: vitaminE,
                vitaminKAtLogTime: vitaminK,
                vitaminB6AtLogTime: vitaminB6,
                vitaminB12AtLogTime: vitaminB12,
                folateAtLogTime: folate,
                cholineAtLogTime: choline,
                caffeineAtLogTime: caffeine
            )
            context.insert(log)
            result.logsCreated += 1
        }
        
        try context.save()
        
        // CRITICAL FIX: After importing all logs, backfill FoodItem nutrition values
        // Legacy CSV creates placeholder FoodItems with 0 values because each row only has
        // total nutrition for that log entry. We need to calculate per-serving nutrition.
        backfillFoodItemNutrition(from: foodCache, context: context)
        
        return result
    }
    
    // MARK: - Backfill Nutrition
    
    /// Calculates and sets FoodItem nutrition values based on their food logs
    /// For legacy imports, FoodItems are created with 0 values and nutrition is only in logs
    @MainActor
    private static func backfillFoodItemNutrition(from foodCache: [String: FoodItem], context: ModelContext) {
        print("🔧 Backfilling nutrition for \(foodCache.count) imported foods...")
        
        for (_, food) in foodCache {
            // Get all logs for this food
            let foodId = food.id
            let descriptor = FetchDescriptor<FoodLog>(
                predicate: #Predicate { $0.foodItem?.id == foodId }
            )
            
            guard let logs = try? context.fetch(descriptor), !logs.isEmpty else {
                print("⚠️ No logs found for \(food.name)")
                continue
            }
            
            // Calculate average per-serving nutrition from all logs
            // Strategy: Use the log with quantity closest to 1.0 as the base serving
            let closestToOne = logs.min { abs($0.quantity - 1.0) < abs($1.quantity - 1.0) }
            
            if let baseLog = closestToOne {
                // Calculate per-serving values by dividing by quantity
                let divisor = baseLog.quantity > 0 ? baseLog.quantity : 1.0
                
                food.calories = baseLog.caloriesAtLogTime / divisor
                food.protein = baseLog.proteinAtLogTime / divisor
                food.carbs = baseLog.carbsAtLogTime / divisor
                food.fat = baseLog.fatAtLogTime / divisor
                food.fiber = baseLog.fiberAtLogTime.map { $0 / divisor }
                food.sugar = baseLog.sugarAtLogTime.map { $0 / divisor }
                food.sodium = baseLog.sodiumAtLogTime.map { $0 / divisor }
                food.saturatedFat = baseLog.saturatedFatAtLogTime.map { $0 / divisor }
                food.transFat = baseLog.transFatAtLogTime.map { $0 / divisor }
                food.monounsaturatedFat = baseLog.monounsaturatedFatAtLogTime.map { $0 / divisor }
                food.polyunsaturatedFat = baseLog.polyunsaturatedFatAtLogTime.map { $0 / divisor }
                food.cholesterol = baseLog.cholesterolAtLogTime.map { $0 / divisor }
                food.potassium = baseLog.potassiumAtLogTime.map { $0 / divisor }
                food.calcium = baseLog.calciumAtLogTime.map { $0 / divisor }
                food.iron = baseLog.ironAtLogTime.map { $0 / divisor }
                food.magnesium = baseLog.magnesiumAtLogTime.map { $0 / divisor }
                food.zinc = baseLog.zincAtLogTime.map { $0 / divisor }
                food.vitaminA = baseLog.vitaminAAtLogTime.map { $0 / divisor }
                food.vitaminC = baseLog.vitaminCAtLogTime.map { $0 / divisor }
                food.vitaminD = baseLog.vitaminDAtLogTime.map { $0 / divisor }
                food.vitaminE = baseLog.vitaminEAtLogTime.map { $0 / divisor }
                food.vitaminK = baseLog.vitaminKAtLogTime.map { $0 / divisor }
                food.vitaminB6 = baseLog.vitaminB6AtLogTime.map { $0 / divisor }
                food.vitaminB12 = baseLog.vitaminB12AtLogTime.map { $0 / divisor }
                food.folate = baseLog.folateAtLogTime.map { $0 / divisor }
                food.choline = baseLog.cholineAtLogTime.map { $0 / divisor }
                food.caffeine = baseLog.caffeineAtLogTime.map { $0 / divisor }
                
                print("✅ \(food.name): \(Int(food.calories)) cal per serving (from log with qty=\(String(format: "%.2f", baseLog.quantity)))")
            }
        }
        
        context.saveOrLog()
        print("✅ Backfill complete")
    }
    
    // MARK: - Helpers

    private static func findFood(name: String, brand: String?, context: ModelContext) -> FoodItem? {
        let descriptor = FetchDescriptor<FoodItem>(
            predicate: #Predicate { $0.name == name }
        )
        return try? context.fetch(descriptor).first
    }

    /// Serving label/unit a LoseIt import gives a new food for this "Units" value.
    static func loseItServing(units: String) -> (label: String, unit: String?) {
        if units.isEmpty {
            return ("1 serving", ServingUnit.serving.rawValue)
        } else if let knownUnit = ServingSizeParser.parseUnit(units) {
            return ("1 \(knownUnit.abbreviation)", knownUnit.rawValue)
        } else {
            return ("1 \(units)", nil)
        }
    }

    /// Existing foods keyed by name + serving label, loaded once per import.
    ///
    /// Matches on name AND serving so "Life Cereal (Cups)" and "Life Cereal (Grams)"
    /// stay separate FoodItems. A food matches when one of its servings is labelled
    /// with the raw LoseIt unit ("Cups") or the label this importer creates ("1 cup"),
    /// so re-importing reuses the foods an earlier import made instead of duplicating them.
    struct LoseItFoodIndex {
        private var foods: [String: FoodItem] = [:]

        @MainActor
        init(context: ModelContext) throws {
            var descriptor = FetchDescriptor<FoodItem>()
            descriptor.relationshipKeyPathsForPrefetching = [\.servingSizes]
            for food in try context.fetch(descriptor) {
                for serving in food.servingSizes {
                    let key = Self.key(food.name, serving.label)
                    if foods[key] == nil { foods[key] = food }
                }
            }
        }

        func food(name: String, units: String) -> FoodItem? {
            foods[Self.key(name, units)]
                ?? foods[Self.key(name, CSVImporter.loseItServing(units: units).label)]
        }

        mutating func add(_ food: FoodItem, name: String, servingLabel: String) {
            foods[Self.key(name, servingLabel)] = food
        }

        private static func key(_ name: String, _ label: String) -> String {
            "\(name)|\(label.lowercased())"
        }
    }

    private static func mealTypeFromLoseIt(_ type: String) -> MealType {
        switch type.lowercased() {
        case "breakfast": return .breakfast
        case "lunch":     return .lunch
        case "dinner":    return .dinner
        default:          return .snack
        }
    }

    private static func parseDate(_ string: String, formatter: DateFormatter) -> Date? {
        // Anchor 2-digit years to the 21st century (00 → 2000, 99 → 2099)
        formatter.defaultDate = Date(timeIntervalSince1970: 946684800) // Jan 1, 2000

        // LoseIt uses M/d/yy — try 2-digit year formats first so "1/1/24" → 2024, not 1901
        let formats = [
            "M/d/yy", "MM/dd/yy", "dd/MM/yy",          // 2-digit year (LoseIt)
            "M/d/yyyy", "MM/dd/yyyy", "yyyy-MM-dd", "dd/MM/yyyy"  // 4-digit year
        ]
        for format in formats {
            formatter.dateFormat = format
            if let date = formatter.date(from: string) { return date }
        }
        return nil
    }
    
    private static func parseDateTime(_ string: String, formatter: DateFormatter) -> Date? {
        // Set default century for 2-digit years (00-99 → 2000-2099)
        formatter.defaultDate = Date(timeIntervalSince1970: 946684800) // Jan 1, 2000
        
        // Try common date+time formats
        let formats = [
            "MM/dd/yyyy HH:mm:ss", "MM/dd/yyyy HH:mm", "MM/dd/yyyy h:mm:ss a", "MM/dd/yyyy h:mm a",
            "M/d/yyyy HH:mm:ss", "M/d/yyyy HH:mm", "M/d/yyyy h:mm:ss a", "M/d/yyyy h:mm a",
            "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm", "yyyy-MM-dd'T'HH:mm:ss",
            "MM/dd/yy HH:mm:ss", "MM/dd/yy HH:mm", "MM/dd/yy h:mm:ss a", "MM/dd/yy h:mm a",
            "M/d/yy HH:mm:ss", "M/d/yy HH:mm", "M/d/yy h:mm:ss a", "M/d/yy h:mm a"
        ]
        for format in formats {
            formatter.dateFormat = format
            if let date = formatter.date(from: string) { return date }
        }
        return nil
    }
    
    /// Parse serving description like "80 g", "2 caplet", "1.5 cup" into (quantity, unit)
    private static func parseServingDescription(_ description: String) -> (quantity: Double, unit: String) {
        let trimmed = description.trimmingCharacters(in: .whitespaces)
        
        // Extract leading number (including decimals)
        var numberStr = ""
        var remainingStr = trimmed
        
        for char in trimmed {
            if char.isNumber || char == "." {
                numberStr.append(char)
            } else if char == " " {
                // Skip space between number and unit
                remainingStr = String(trimmed.dropFirst(numberStr.count)).trimmingCharacters(in: .whitespaces)
                break
            } else {
                // Hit non-numeric, non-space character
                remainingStr = String(trimmed.dropFirst(numberStr.count)).trimmingCharacters(in: .whitespaces)
                break
            }
        }
        
        let quantity = Double(numberStr) ?? 1.0
        let unit = remainingStr.isEmpty ? "serving" : remainingStr
        
        return (quantity, unit)
    }
}

// MARK: - Safe Array Subscript

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
