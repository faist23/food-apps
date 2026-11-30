//
//  NutritionEnrichmentView.swift
//  BiteLedger
//

import SwiftUI
import SwiftData
import BiteLedgerCore

// MARK: - EnrichmentField

struct EnrichmentField: Identifiable {
    let id = UUID()
    let name: String
    let unit: String
    let newValue: Double
    var isSelected: Bool
}

// MARK: - NutritionEnrichmentView

struct NutritionEnrichmentView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    let foodItem: FoodItem
    let onEnriched: () -> Void

    @State private var searchQuery: String
    @State private var searchResults: [ProductInfo] = []
    @State private var isSearching = false
    @State private var searchError: String?
    @State private var isFetchingDetails = false
    @State private var detailedProduct: ProductInfo?
    @State private var enrichmentFields: [EnrichmentField] = []
    @State private var scaledByCalories = false

    init(foodItem: FoodItem, onEnriched: @escaping () -> Void) {
        self.foodItem = foodItem
        self.onEnriched = onEnriched
        let query = [foodItem.brand, foodItem.name].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
        _searchQuery = State(initialValue: query)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                searchBar
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)

                Divider()

                if isSearching || isFetchingDetails {
                    loadingView
                } else if let error = searchError {
                    errorView(error)
                } else if let product = detailedProduct, !enrichmentFields.isEmpty {
                    confirmationView(product: product)
                } else if detailedProduct != nil && enrichmentFields.isEmpty {
                    noNewFieldsView
                } else if !searchResults.isEmpty {
                    resultsList
                } else {
                    emptyState
                }
            }
            .navigationTitle("Find Nutrition Data")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    // MARK: - Search Bar

    private var searchBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Search foods...", text: $searchQuery)
                    .autocorrectionDisabled()
                    .onSubmit { performSearch() }
                if !searchQuery.isEmpty {
                    Button {
                        searchQuery = ""
                        searchResults = []
                        searchError = nil
                        detailedProduct = nil
                        enrichmentFields = []
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(10)
            .background(Color(.systemGray6))
            .cornerRadius(10)

            Button("Search") {
                performSearch()
            }
            .buttonStyle(.borderedProminent)
            .disabled(searchQuery.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    // MARK: - Results List

    private var resultsList: some View {
        List(searchResults) { product in
            Button {
                fetchDetails(for: product)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(product.displayName)
                        .font(.body)
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                    HStack(spacing: 8) {
                        if let brand = product.brands, !brand.isEmpty {
                            Text(brand)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        sourceBadge(for: product.code)
                        if let serving = product.servingSize {
                            Text(serving)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
    }

    // MARK: - Confirmation View

    @ViewBuilder
    private func confirmationView(product: ProductInfo) -> some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(product.displayName)
                            .font(.headline)
                        HStack(spacing: 8) {
                            if let brand = product.brands, !brand.isEmpty {
                                Text(brand).font(.caption).foregroundStyle(.secondary)
                            }
                            sourceBadge(for: product.code)
                        }
                    }
                    Spacer()
                    Button("Back") {
                        detailedProduct = nil
                        enrichmentFields = []
                    }
                    .font(.caption)
                    .foregroundStyle(Color.brandAccent)
                }

                let selectedCount = enrichmentFields.filter { $0.isSelected }.count
                Text("\(selectedCount) of \(enrichmentFields.count) fields selected")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(16)
            .background(Color(.systemGray6))

            List {
                Section {
                    ForEach($enrichmentFields) { $field in
                        Toggle(isOn: $field.isSelected) {
                            HStack {
                                Text(field.name)
                                    .font(.subheadline)
                                Spacer()
                                Text("\(formatValue(field.newValue)) \(field.unit)")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                } header: {
                    Text("Missing fields to fill in")
                } footer: {
                    if scaledByCalories {
                        Text("This food has no known serving weight, so values are estimated by matching calories: one serving is treated as the amount of \(product.displayName) with the same calories. Only empty fields are shown. Existing values will not be overwritten.")
                    } else {
                        Text("Only empty fields are shown. Existing values will not be overwritten.")
                    }
                }
            }
            .listStyle(.insetGrouped)

            Button {
                applyEnrichment()
            } label: {
                Text("Apply Selected Fields")
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(enrichmentFields.filter { $0.isSelected }.isEmpty ? Color.gray : Color.brandAccent)
                    .foregroundStyle(.white)
                    .cornerRadius(12)
            }
            .disabled(enrichmentFields.filter { $0.isSelected }.isEmpty)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
    }

    // MARK: - Helper Views

    private var loadingView: some View {
        VStack(spacing: 16) {
            Spacer()
            ProgressView()
                .scaleEffect(1.2)
            Text(isFetchingDetails ? "Fetching nutrition details..." : "Searching databases...")
                .foregroundStyle(.secondary)
            Spacer()
        }
    }

    private func errorView(_ error: String) -> some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 44))
                .foregroundStyle(.orange)
            Text(error)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 32)
            Button("Try Again") {
                searchError = nil
                searchResults = []
            }
            .buttonStyle(.borderedProminent)
            Spacer()
        }
    }

    private var noNewFieldsView: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "checkmark.circle")
                .font(.system(size: 44))
                .foregroundStyle(.green)
            Text("No new data available")
                .font(.headline)
            Text("This food already has all the nutrition data that this source provides.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 32)
            Button("Search Again") {
                detailedProduct = nil
                enrichmentFields = []
            }
            .buttonStyle(.borderedProminent)
            Spacer()
        }
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "text.magnifyingglass")
                .font(.system(size: 50))
                .foregroundStyle(.secondary)
            Text("Find a matching food")
                .font(.headline)
            Text("Search to fill in missing nutrition fields. Only empty fields will be updated.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 32)
            Spacer()
        }
    }

    private func sourceBadge(for code: String) -> some View {
        let (label, color): (String, Color) = {
            if code.hasPrefix("usda_") { return ("USDA", .green) }
            if code.hasPrefix("fatsecret_") { return ("FatSecret", .orange) }
            return ("Open Food Facts", .blue)
        }()
        return Text(label)
            .font(.system(size: 10, weight: .semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.15))
            .foregroundStyle(color)
            .cornerRadius(4)
    }

    private func formatValue(_ value: Double) -> String {
        if value >= 10 { return String(format: "%.0f", value) }
        if value >= 1  { return String(format: "%.1f", value) }
        return String(format: "%.2f", value)
    }

    // MARK: - Search & Fetch

    private func performSearch() {
        let query = searchQuery.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return }

        isSearching = true
        searchError = nil
        searchResults = []
        detailedProduct = nil
        enrichmentFields = []

        Task {
            do {
                let results = try await UnifiedFoodSearchService.shared.searchAllDatabases(query: query)
                searchResults = results
                isSearching = false
            } catch {
                searchError = "No results found. Try a different search term."
                isSearching = false
            }
        }
    }

    private func fetchDetails(for product: ProductInfo) {
        isFetchingDetails = true
        detailedProduct = nil
        enrichmentFields = []

        Task {
            do {
                var detailed = product
                // FatSecret search results only have macros; fetch full details for micronutrients
                if product.code.hasPrefix("fatsecret_") {
                    detailed = try await UnifiedFoodSearchService.shared.getProductDetails(code: product.code)
                }
                let fields = buildEnrichmentFields(from: detailed)
                detailedProduct = detailed
                enrichmentFields = fields
                isFetchingDetails = false
            } catch {
                isFetchingDetails = false
                searchError = "Failed to fetch details: \(error.localizedDescription)"
            }
        }
    }

    // MARK: - Enrichment Logic

    private func buildEnrichmentFields(from product: ProductInfo) -> [EnrichmentField] {
        guard let nutriments = product.nutriments else { return [] }

        let extracted = Self.extractValues(from: nutriments, for: foodItem)
        scaledByCalories = extracted.scaledByCalories

        var fields: [EnrichmentField] = []

        func add(name: String, unit: String, current: Double?, proposed: Double?) {
            guard current == nil, let val = proposed, val > 0 else { return }
            fields.append(EnrichmentField(name: name, unit: unit, newValue: val, isSelected: true))
        }

        add(name: "Saturated Fat",       unit: "g",   current: foodItem.saturatedFat,       proposed: extracted.saturatedFat)
        add(name: "Trans Fat",           unit: "g",   current: foodItem.transFat,           proposed: extracted.transFat)
        add(name: "Monounsaturated Fat", unit: "g",   current: foodItem.monounsaturatedFat, proposed: extracted.monounsaturatedFat)
        add(name: "Polyunsaturated Fat", unit: "g",   current: foodItem.polyunsaturatedFat, proposed: extracted.polyunsaturatedFat)
        add(name: "Cholesterol",         unit: "mg",  current: foodItem.cholesterol,        proposed: extracted.cholesterol)
        add(name: "Sodium",              unit: "mg",  current: foodItem.sodium,             proposed: extracted.sodium)
        add(name: "Fiber",               unit: "g",   current: foodItem.fiber,              proposed: extracted.fiber)
        add(name: "Sugar",               unit: "g",   current: foodItem.sugar,              proposed: extracted.sugar)
        add(name: "Vitamin A",           unit: "mcg", current: foodItem.vitaminA,           proposed: extracted.vitaminA)
        add(name: "Vitamin C",           unit: "mg",  current: foodItem.vitaminC,           proposed: extracted.vitaminC)
        add(name: "Vitamin D",           unit: "mcg", current: foodItem.vitaminD,           proposed: extracted.vitaminD)
        add(name: "Vitamin E",           unit: "mg",  current: foodItem.vitaminE,           proposed: extracted.vitaminE)
        add(name: "Vitamin K",           unit: "mcg", current: foodItem.vitaminK,           proposed: extracted.vitaminK)
        add(name: "Vitamin B6",          unit: "mg",  current: foodItem.vitaminB6,          proposed: extracted.vitaminB6)
        add(name: "Vitamin B12",         unit: "mcg", current: foodItem.vitaminB12,         proposed: extracted.vitaminB12)
        add(name: "Folate",              unit: "mcg", current: foodItem.folate,             proposed: extracted.folate)
        add(name: "Choline",             unit: "mg",  current: foodItem.choline,            proposed: extracted.choline)
        add(name: "Calcium",             unit: "mg",  current: foodItem.calcium,            proposed: extracted.calcium)
        add(name: "Iron",                unit: "mg",  current: foodItem.iron,               proposed: extracted.iron)
        add(name: "Potassium",           unit: "mg",  current: foodItem.potassium,          proposed: extracted.potassium)
        add(name: "Magnesium",           unit: "mg",  current: foodItem.magnesium,          proposed: extracted.magnesium)
        add(name: "Zinc",                unit: "mg",  current: foodItem.zinc,               proposed: extracted.zinc)
        add(name: "Caffeine",            unit: "mg",  current: foodItem.caffeine,            proposed: extracted.caffeine)

        return fields
    }

    // MARK: - Unit Extraction

    struct ExtractedValues {
        var saturatedFat: Double?
        var transFat: Double?
        var monounsaturatedFat: Double?
        var polyunsaturatedFat: Double?
        var cholesterol: Double?
        var sodium: Double?
        var fiber: Double?
        var sugar: Double?
        var vitaminA: Double?
        var vitaminC: Double?
        var vitaminD: Double?
        var vitaminE: Double?
        var vitaminK: Double?
        var vitaminB6: Double?
        var vitaminB12: Double?
        var folate: Double?
        var choline: Double?
        var calcium: Double?
        var iron: Double?
        var potassium: Double?
        var magnesium: Double?
        var zinc: Double?
        var caffeine: Double?
        /// True when values were estimated by matching calories (food has no real weight).
        var scaledByCalories = false
    }

    /// Extracts nutrient values from a ProductInfo's Nutriments into the basis the food's
    /// numbers are stored in, so they can be written straight onto the FoodItem.
    ///
    /// Target basis:
    ///   - per100g food WITH a real default-serving weight → per 100 g
    ///   - anything else → per 1 default serving. That includes per100g foods whose
    ///     serving weight is the 100 g placeholder (manual/LoseIt/recipe): their numbers
    ///     are per serving, so per-100g source data must be scaled, not copied.
    ///
    /// Without a real weight, per-100g ↔ per-serving can't be converted by grams, so the
    /// source is scaled by calories (`NutritionCalculator.calorieMatchedScale`).
    static func extractValues(from n: Nutriments, for food: FoodItem) -> ExtractedValues {
        let cal100g     = n.energyKcal100g?.value ?? 0
        let calServing  = n.energyKcalServing?.value ?? 0
        let hasPer100g    = cal100g > 0
        let hasPerServing = calServing > 0
        let realGrams = food.defaultServing?.realGramWeight

        // per100g food with a real weight: target is per 100 g.
        if food.nutritionMode == .per100g, let gw = realGrams {
            if hasPer100g { return fromPer100g(n, factor: 1.0) }
            if hasPerServing { return fromServing(n, factor: 100.0 / gw) }   // FatSecret → scale up
            return ExtractedValues()
        }

        // Target is per serving.
        if let gw = realGrams {
            if hasPerServing { return fromServing(n, factor: 1.0) }
            if hasPer100g { return fromPer100g(n, factor: gw / 100.0) }      // USDA/OFF → scale down
            return ExtractedValues()
        }

        // No real weight: match calories. food.calories is per serving in this basis.
        if hasPer100g,
           let scale = NutritionCalculator.calorieMatchedScale(servingCalories: food.calories, sourceCalories: cal100g) {
            var r = fromPer100g(n, factor: scale); r.scaledByCalories = true; return r
        }
        if hasPerServing,
           let scale = NutritionCalculator.calorieMatchedScale(servingCalories: food.calories, sourceCalories: calServing) {
            var r = fromServing(n, factor: scale); r.scaledByCalories = true; return r
        }
        return ExtractedValues()
    }

    /// Per-100g source (USDA / Open Food Facts). Nutriments stores everything in grams per
    /// 100 g; FoodItem expects g, mg or mcg. `factor` rescales to the target basis.
    private static func fromPer100g(_ n: Nutriments, factor f: Double) -> ExtractedValues {
        var r = ExtractedValues()
        r.saturatedFat       = n.saturatedFat100g.map       { $0.value * f }
        r.transFat           = n.transFat100g.map           { $0.value * f }
        r.monounsaturatedFat = n.monounsaturatedFat100g.map { $0.value * f }
        r.polyunsaturatedFat = n.polyunsaturatedFat100g.map { $0.value * f }
        r.fiber              = n.fiber100g.map              { $0.value * f }
        r.sugar              = n.sugars100g.map             { $0.value * f }
        r.cholesterol        = n.cholesterol100g.map { $0.value * f * 1000 }       // g→mg
        r.sodium             = n.sodium100g.map      { $0.value * f * 1000 }       // g→mg
        r.vitaminA           = n.vitaminA100g.map    { $0.value * f * 1_000_000 }  // g→mcg
        r.vitaminC           = n.vitaminC100g.map    { $0.value * f * 1000 }       // g→mg
        r.vitaminD           = n.vitaminD100g.map    { $0.value * f * 1_000_000 }  // g→mcg
        r.vitaminE           = n.vitaminE100g.map    { $0.value * f * 1000 }       // g→mg
        r.vitaminK           = n.vitaminK100g.map    { $0.value * f * 1_000_000 }  // g→mcg
        r.vitaminB6          = n.vitaminB6100g.map   { $0.value * f * 1000 }       // g→mg
        r.vitaminB12         = n.vitaminB12100g.map  { $0.value * f * 1_000_000 }  // g→mcg
        r.folate             = n.folate100g.map      { $0.value * f * 1_000_000 }  // g→mcg
        r.choline            = n.choline100g.map     { $0.value * f * 1000 }       // g→mg
        r.calcium            = n.calcium100g.map     { $0.value * f * 1000 }       // g→mg
        r.iron               = n.iron100g.map        { $0.value * f * 1000 }       // g→mg
        r.potassium          = n.potassium100g.map   { $0.value * f * 1000 }       // g→mg
        r.magnesium          = n.magnesium100g.map   { $0.value * f * 1000 }       // g→mg
        r.zinc               = n.zinc100g.map        { $0.value * f * 1000 }       // g→mg
        r.caffeine           = n.caffeine100g.map    { $0.value * f * 1000 }       // g→mg
        return r
    }

    /// Per-serving source (FatSecret): sodium is in g, the minerals/vitamins are already
    /// mg/mcg. `factor` rescales to the target basis.
    private static func fromServing(_ n: Nutriments, factor f: Double) -> ExtractedValues {
        var r = ExtractedValues()
        r.saturatedFat = n.saturatedFatServing.map { $0.value * f }
        r.fiber        = n.fiberServing.map        { $0.value * f }
        r.sugar        = n.sugarsServing.map       { $0.value * f }
        r.sodium       = n.sodiumServing.map       { $0.value * f * 1000 }   // g→mg
        r.potassium    = n.potassiumServing.map    { $0.value * f }
        r.cholesterol  = n.cholesterolServing.map  { $0.value * f }
        r.calcium      = n.calciumServing.map      { $0.value * f }
        r.iron         = n.ironServing.map         { $0.value * f }
        r.vitaminA     = n.vitaminAServing.map     { $0.value * f }
        r.vitaminC     = n.vitaminCServing.map     { $0.value * f }
        return r
    }

    // MARK: - Apply

    private func applyEnrichment() {
        for field in enrichmentFields where field.isSelected {
            switch field.name {
            case "Saturated Fat":       foodItem.saturatedFat       = field.newValue
            case "Trans Fat":           foodItem.transFat           = field.newValue
            case "Monounsaturated Fat": foodItem.monounsaturatedFat = field.newValue
            case "Polyunsaturated Fat": foodItem.polyunsaturatedFat = field.newValue
            case "Cholesterol":         foodItem.cholesterol        = field.newValue
            case "Sodium":              foodItem.sodium             = field.newValue
            case "Fiber":               foodItem.fiber              = field.newValue
            case "Sugar":               foodItem.sugar              = field.newValue
            case "Vitamin A":           foodItem.vitaminA           = field.newValue
            case "Vitamin C":           foodItem.vitaminC           = field.newValue
            case "Vitamin D":           foodItem.vitaminD           = field.newValue
            case "Vitamin E":           foodItem.vitaminE           = field.newValue
            case "Vitamin K":           foodItem.vitaminK           = field.newValue
            case "Vitamin B6":          foodItem.vitaminB6          = field.newValue
            case "Vitamin B12":         foodItem.vitaminB12         = field.newValue
            case "Folate":              foodItem.folate             = field.newValue
            case "Choline":             foodItem.choline            = field.newValue
            case "Calcium":             foodItem.calcium            = field.newValue
            case "Iron":                foodItem.iron               = field.newValue
            case "Potassium":           foodItem.potassium          = field.newValue
            case "Magnesium":           foodItem.magnesium          = field.newValue
            case "Zinc":                foodItem.zinc               = field.newValue
            case "Caffeine":            foodItem.caffeine           = field.newValue
            default: break
            }
        }
        try? modelContext.save()
        onEnriched()
        dismiss()
    }
}
