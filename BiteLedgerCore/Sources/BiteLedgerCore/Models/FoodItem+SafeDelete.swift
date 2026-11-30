import Foundation
import SwiftData

extension FoodItem {
    /// Safely deletes a FoodItem, clearing every reference that SwiftData cannot
    /// clear on its own.
    ///
    /// Deleting a FoodItem cascades to its ServingSizes. Several models point at
    /// FoodItem or ServingSize with **no declared inverse** (RecipeIngredient,
    /// MealPlanEntry, MealPlanMealItem, FoodHistoryEntry), so SwiftData leaves them
    /// pointing at a deleted object, which crashes with "model instance was
    /// invalidated" the next time they're read.
    ///
    /// Use this for every FoodItem deletion instead of `context.delete(food)`.
    /// FoodLogs survive (their `foodItem` is nullified via the declared inverse and
    /// their frozen `*AtLogTime` nutrition is untouched).
    public static func safeDelete(_ food: FoodItem, in context: ModelContext) throws {
        let foodID = food.id

        // 1. Servings first — ServingSize.safeDelete clears FoodLog, RecipeIngredient,
        //    MealPlanEntry and MealPlanMealItem references to each one.
        for serving in food.servingSizes {
            try ServingSize.safeDelete(serving, in: context)
        }

        // 2. References to the food itself.
        let ingredients = try context.fetch(
            FetchDescriptor<RecipeIngredient>(
                predicate: #Predicate<RecipeIngredient> { $0.foodItem?.id == foodID }
            )
        )
        for ingredient in ingredients { ingredient.foodItem = nil }

        let entries = try context.fetch(
            FetchDescriptor<MealPlanEntry>(
                predicate: #Predicate<MealPlanEntry> { $0.foodItem?.id == foodID }
            )
        )
        for entry in entries { entry.foodItem = nil }

        let mealItems = try context.fetch(
            FetchDescriptor<MealPlanMealItem>(
                predicate: #Predicate<MealPlanMealItem> { $0.foodItem?.id == foodID }
            )
        )
        for item in mealItems { item.foodItem = nil }

        // History entries are meaningless without their food — remove them rather
        // than leaving a dangling reference.
        let history = try context.fetch(
            FetchDescriptor<FoodHistoryEntry>(
                predicate: #Predicate<FoodHistoryEntry> { $0.food?.id == foodID }
            )
        )
        for entry in history { context.delete(entry) }

        // 3. Detach from a generating Recipe so the Recipe isn't left pointing at it.
        if let recipe = food.recipe, recipe.foodItem?.id == foodID {
            recipe.foodItem = nil
        }

        context.delete(food)
    }
}
