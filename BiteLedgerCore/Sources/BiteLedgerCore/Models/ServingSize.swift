//
//  ServingSize.swift
//  BiteLedger
//
//  Created by Craig Faist on 2/25/26.
//

import SwiftData
import Foundation

// MARK: - ServingSize

@Model
public final class ServingSize {

    // MARK: Identity
    // CloudKit requires all stored properties to be optional or have default values.
    public var id: UUID = UUID()
    public var dateAdded: Date = Date()

    // MARK: Display
    /// Human-readable label shown in the UI.
    /// Examples: "1 cup", "1 medium banana", "1 sandwich", "2 cookies", "1 slice"
    /// Kept for display and backward compatibility. `amount` + `unit` are the source of truth.
    public var label: String = ""

    /// The numeric amount for this serving (e.g. 1 for "1 cup", 2 for "2 cookies", 8 for "8 fl oz").
    /// Defaults to 1.0. Backfilled from label by `backfillServingAmounts()` on first launch.
    /// gramsPerUnit = gramWeight / amount (when both are set).
    public var amount: Double = 1.0

    /// Weight in grams for this serving. nil when unknown or not applicable.
    ///
    /// Rules:
    ///   - Set for per100g foods when gram weight is known from a data source
    ///   - Never estimated using generic density tables
    ///   - When the real weight is unknown but the food is stored per-100g (manual entry,
    ///     LoseIt/CSV import, recipes), this holds a **100 g placeholder** so
    ///     `NutritionCalculator` math stays correct (1 serving ≡ 100 g of per-serving values),
    ///     and `isNominalWeight` is true. Use `hasRealGramWeight` / `realGramWeight` for
    ///     anything shown to the user or used for unit conversion.
    public var gramWeight: Double?

    /// True when `gramWeight` is the 100 g placeholder, not a real weight.
    /// nil = not yet classified (legacy rows; see `NominalWeightBackfill`) or a real weight.
    /// Added in SchemaV5 (nullable → lightweight migration).
    public var isNominalWeight: Bool? = nil

    /// True for the serving shown by default in search results and log pickers.
    /// Exactly one ServingSize per FoodItem should have isDefault = true.
    public var isDefault: Bool = false

    /// Controls display order in serving pickers. Lower = shown first.
    public var sortOrder: Int = 0

    /// The `ServingUnit.rawValue` for this serving, stored at creation time.
    /// Populated on all new records. `nil` for records created before schema V2
    /// (use `ServingSizeParser` on `label` as a fallback when `nil`).
    public var unit: String? = nil

    // MARK: Relationships
    public var foodItem: FoodItem?

    @Relationship(deleteRule: .nullify) public var foodLogs: [FoodLog] = []

    // MARK: Init
    public init(
        id: UUID = UUID(),
        label: String,
        gramWeight: Double? = nil,
        isDefault: Bool = false,
        sortOrder: Int = 0,
        dateAdded: Date = Date(),
        unit: String? = nil,
        amount: Double = 1.0,
        isNominalWeight: Bool? = nil
    ) {
        self.id = id
        self.label = label
        self.gramWeight = gramWeight
        self.isDefault = isDefault
        self.sortOrder = sortOrder
        self.dateAdded = dateAdded
        self.unit = unit
        self.amount = amount
        self.isNominalWeight = isNominalWeight
    }

    // MARK: Computed

    /// True when this serving has a real (not placeholder) gram weight.
    public var hasRealGramWeight: Bool { realGramWeight != nil }

    /// The gram weight if it's real; nil when unknown or the 100 g placeholder.
    public var realGramWeight: Double? {
        guard let gw = gramWeight, gw > 0, isNominalWeight != true else { return nil }
        return gw
    }

    /// Creates the 100 g placeholder serving for a food whose real serving weight is
    /// unknown but whose nutrition is stored per-100g with factor 1 (values = per serving).
    public static func nominal(
        label: String,
        isDefault: Bool = true,
        sortOrder: Int = 0,
        unit: String? = nil
    ) -> ServingSize {
        ServingSize(label: label, gramWeight: 100.0, isDefault: isDefault,
                    sortOrder: sortOrder, unit: unit, isNominalWeight: true)
    }

    /// Grams per single unit of this serving.
    /// e.g. for "2 cookies (30g)": gramWeight=30, amount=2 → gramsPerUnit=15
    /// nil when gramWeight is unknown.
    public var gramsPerUnit: Double? {
        guard let gw = realGramWeight, amount > 0 else { return nil }
        return gw / amount
    }

    /// Supplementary display string showing gram weight if known.
    /// Example: "1 cup (42g)" or just "1 sandwich"
    public var displayLabel: String {
        if let grams = realGramWeight {
            let formatted = grams.truncatingRemainder(dividingBy: 1) == 0
                ? String(Int(grams))
                : String(format: "%.1f", grams)
            return "\(label) (\(formatted)g)"
        }
        return label
    }

    /// Safely deletes a ServingSize, nullifying every reference to it first.
    ///
    /// `FoodLog.servingSize` pairs with the declared `ServingSize.foodLogs` relationship,
    /// so SwiftData should nullify it automatically — this loop is a defensive no-op that
    /// preserves the safety net that existed before this method was extracted.
    /// `RecipeIngredient.servingSize` has **no** declared inverse — SwiftData cannot
    /// propagate the delete, and touching an ingredient that still points at a deleted
    /// ServingSize crashes with "model instance was invalidated". Nullify it explicitly
    /// before every delete.
    public static func safeDelete(_ servingSize: ServingSize, in context: ModelContext) throws {
        let servingSizeId = servingSize.id

        let affectedLogs = try context.fetch(
            FetchDescriptor<FoodLog>(
                predicate: #Predicate<FoodLog> { $0.servingSize?.id == servingSizeId }
            )
        )
        for log in affectedLogs {
            log.servingSize = nil
        }

        let affectedIngredients = try context.fetch(
            FetchDescriptor<RecipeIngredient>(
                predicate: #Predicate<RecipeIngredient> { $0.servingSize?.id == servingSizeId }
            )
        )
        for ingredient in affectedIngredients {
            ingredient.servingSize = nil
        }

        // Meal-plan slots also reference ServingSize with no declared inverse.
        let affectedEntries = try context.fetch(
            FetchDescriptor<MealPlanEntry>(
                predicate: #Predicate<MealPlanEntry> { $0.servingSize?.id == servingSizeId }
            )
        )
        for entry in affectedEntries {
            entry.servingSize = nil
        }

        let affectedMealItems = try context.fetch(
            FetchDescriptor<MealPlanMealItem>(
                predicate: #Predicate<MealPlanMealItem> { $0.servingSize?.id == servingSizeId }
            )
        )
        for item in affectedMealItems {
            item.servingSize = nil
        }

        context.delete(servingSize)
    }
}
