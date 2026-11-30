import Foundation
import SwiftData

/// Classifies legacy 100 g servings as placeholder (`isNominalWeight = true`) or real
/// (`false`). Servings created before SchemaV5 have `isNominalWeight == nil`.
///
/// Idempotent and cheap after the first run: it only fetches servings that are still
/// unclassified AND weigh exactly 100 g, and it classifies every one it fetches.
///
/// Heuristic: a 100 g serving is a placeholder when its food comes from a user/import
/// source that never has real weights (Manual, Quick Add, LoseIt, CSV Import, recipes)
/// and its label isn't itself a weight ("100g", "3.5 oz"). API foods (USDA, FatSecret,
/// Open Food Facts) keep real weights.
///
/// A misclassification is harmless to nutrition: at exactly 100 g the placeholder and a
/// real weight produce identical math. Only the "(100g)" label and the unit choices differ.
public enum NominalWeightBackfill {

    @discardableResult
    public static func run(in context: ModelContext) throws -> Int {
        let descriptor = FetchDescriptor<ServingSize>(
            predicate: #Predicate { $0.isNominalWeight == nil && $0.gramWeight == 100.0 }
        )
        let servings = try context.fetch(descriptor)
        for serving in servings {
            serving.isNominalWeight = isLikelyPlaceholder(serving)
        }
        return servings.count
    }

    static func isLikelyPlaceholder(_ serving: ServingSize) -> Bool {
        guard let source = serving.foodItem?.source else { return false }
        guard isUserOrImportSource(source) else { return false }
        return !labelIsWeight(serving.label)
    }

    static func isUserOrImportSource(_ source: String) -> Bool {
        let s = source.lowercased()
        return s.isEmpty
            || s == "manual"
            || s == "quick add"
            || s.hasPrefix("recipe")
            || s.hasPrefix("loseit")
            || s.hasPrefix("csv import")
    }

    static func labelIsWeight(_ label: String) -> Bool {
        let unit = ServingSizeParser.parse(label)?.unit ?? ServingSizeParser.parseUnit(label)
        switch unit {
        case .gram?, .ounce?, .pound?: return true
        default: return false
        }
    }
}
