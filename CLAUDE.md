# CLAUDE.md — Food Apps Workspace

Two standalone iOS apps sharing a common data layer:

- **BiteLedger** (`BiteLedger/`) — privacy-first food & nutrition tracker
- **BiteRecipe** (`BiteRecipe/`) — recipe manager and importer
- **BiteLedgerCore** (`BiteLedgerCore/`) — shared Swift package (models, services, calculators)

Platform: iOS 26.0+, SwiftUI + SwiftData, Xcode 26 (`SWIFT_VERSION = 5.0` language mode).

Both apps ship independently on the App Store. When both are installed they share
the same SwiftData store via App Groups and can read each other's data.

Each app has its own `CLAUDE.md` for app-specific rules. This file covers everything
that applies to both.

---

## Shared Data Store (Critical)

- **App Group ID:** `group.com.ridepro.biteledger`
- **Store file:** `biteledger.store`

Both `BiteLedgerApp.swift` and `BiteRecipeApp.swift` open the same physical store,
each via `Schema(versionedSchema:)`. The versioned schemas in `BiteLedgerSchema.swift`
and `BiteRecipeSchema.swift` **must list identical models in the same order, at the
same version**. If one app registers a model the other does not, the shared store will
fail to open on whichever app launches second.

**Any schema change requires a coordinated release of both apps.**

### Current schema (14 models — must match in both apps)

| Model | Purpose |
|---|---|
| `FoodItem` | Food definition with nutrition data (per100g or perServing mode) |
| `ServingSize` | A serving option for a food (label + optional gramWeight) |
| `FoodLog` | Logged meal entry with frozen nutrition snapshot |
| `UserPreferences` | Goals, pinned nutrients, display settings (JSON-encoded) |
| `Recipe` | A saved recipe with yield and source URL |
| `RecipeIngredient` | One ingredient line in a recipe, linked to a FoodItem |
| `CanonicalFood` | Reference food with authoritative serving → gram conversions (e.g. "Peanut Butter": 1 tbsp = 16g). Seeded once by `CanonicalFoodSeeder`. |
| `ServingConversion` | Unit → gram mapping for a CanonicalFood (e.g. tbsp = 16g, cup = 258g) |
| `FallbackSource` | Links a FoodItem to its enrichment source (USDA or FatSecret) for provenance and future re-enrichment |
| `FoodHistoryEntry` | Personal food history index — one record per (FoodItem, MealType), tracking `lastLoggedDate` and `logCount`. Powers the "Recent" section in FoodSearchView without scanning FoodLogs. Added in SchemaV2. |
| `MealPlan` | One record per calendar week, anchored to Sunday midnight local time. Added in SchemaV3. |
| `MealPlanEntry` | Legacy single-item meal slot (SchemaV3). Retained in schema for backward compat; cleared on first V4 launch. Not populated by V4 UI. |
| `MealPlanMeal` | Named cluster for one meal slot (mealType + date). e.g. "PB Night". Added in SchemaV4. |
| `MealPlanMealItem` | One item in a MealPlanMeal cluster (recipe XOR foodItem XOR note). Added in SchemaV4. |

### Relationships
- `FoodItem` → `ServingSize[]` (cascade delete)
- `FoodItem` → `FoodLog[]` (nullify on delete — logs survive food deletion)
- `ServingSize` → `FoodLog[]` (nullify on delete)
- `Recipe` → `RecipeIngredient[]` (cascade delete)
- `RecipeIngredient` → `FoodItem` (nullify on delete)
- `RecipeIngredient` → `ServingSize` (nullify on delete — **no declared inverse**;
  must be manually nullified before deleting ServingSizes or the app will crash
  with "model instance was invalidated". Use `ServingSize.safeDelete(_:in:)`
  (`BiteLedgerCore/Models/ServingSize.swift`) for every ServingSize deletion —
  it nullifies both `FoodLog.servingSize` and `RecipeIngredient.servingSize`
  before deleting. Do not call `modelContext.delete(servingSize)` directly.)
- **FoodItem deletion:** use `FoodItem.safeDelete(_:in:)` (`BiteLedgerCore/Models/FoodItem+SafeDelete.swift`)
  for every FoodItem deletion (including a Recipe's synthetic food). Deleting a FoodItem cascades to
  its ServingSizes, and RecipeIngredient / MealPlanEntry / MealPlanMealItem / FoodHistoryEntry point
  at FoodItem or ServingSize with no inverse — they'd be left dangling. Do not call
  `modelContext.delete(food)` directly.
- `FoodHistoryEntry.food` → `FoodItem` (**not auto-nullified** — **unidirectional, no back-reference on FoodItem**;
  FoodItem intentionally has no `historyEntries` property — adding one would cause SwiftData to follow
  the relationship edge when computing schema checksums, making SchemaV1 and SchemaV2 produce identical
  fingerprints and crash with "Duplicate version checksums detected". Because there is no inverse,
  a raw `context.delete(food)` does **not** nullify `entry.food` — it is left pointing at the deleted
  object (verified by test). `FoodItem.safeDelete` deletes the entries first. Display code still
  filters `food == nil` via `compactMap { $0.food }` as a fallback.)

### Schema Migration Policy (Critical — Read Before Any Schema Change)

**Schema version roadmap:**
- **SchemaV1** — shipping baseline (9 models)
- **SchemaV2** — `FoodHistoryEntry` added (shipped feature/v1-ship); lightweight migration from V1. BiteRecipe registers it but never queries it.
- **SchemaV3** — `MealPlan` + `MealPlanEntry` added (shipped feature/v1-ship); lightweight migration from V2.
- **SchemaV4** — `MealPlanMeal` + `MealPlanMealItem` added (shipped feature/v1-ship 2026-03-30); lightweight migration from V3. 14 models total.
- **SchemaV5** — defined in both apps (adds `id: UUID` to `MealPlan`, `MealPlanMeal`, `MealPlanMealItem` for the CSV meal-plan round-trip, and `isNominalWeight: Bool?` to `ServingSize`) but not yet opened: both apps still open SchemaV4. Note the version enums list the same **live** model types, so the store shape follows the live models as soon as either app is rebuilt — any build containing these fields must ship in a coordinated 2-app release.

**Current state:** both apps define `VersionedSchema`s and a `SchemaMigrationPlan`
(`BiteLedgerMigrationPlan` / `BiteRecipeMigrationPlan`) and open the store with
SchemaV4. Data is never deleted on mismatch — an error screen + Retry is shown instead.

**Migration plan status:** `BiteLedgerMigrationPlan` / `BiteRecipeMigrationPlan` are
defined but **NOT passed to `ModelContainer`**. SwiftData auto-migrates lightweight
changes (new entity, new nullable fields) without an explicit plan. Passing the plan
causes "Duplicate version checksums detected" because SwiftData generates identical
CoreData MOMs for all schema versions that share live `@Model` types (implicit CoreData
inverse relationships are included even when not declared in Swift, making V1 and V2
fingerprint identically).

**Required for all future schema changes:**
- **Lightweight changes** (nullable field additions, new entity, removing properties):
  define a new `BiteLedgerSchemaVN` enum with the new model types. The migration plan
  is NOT wired in — SwiftData handles these automatically. Mirror in `BiteRecipeSchema.swift`.
- **Breaking changes** (rename, type change, required field with non-nil default):
  define FROZEN nested `@Model` types inside the old schema enum so SwiftData sees
  distinct fingerprints; use `MigrationStage.custom` with a data transform; re-introduce
  `migrationPlan:` in `ModelContainer` at that time.
- Migrations must be non-destructive: add nullable fields, migrate data forward,
  never drop columns with live data
- Both apps must ship the migration in the same release
- Export via CSV before any schema change during development (developer safety net)

### SwiftData `#Predicate` on iOS 26 (Do Not Regress)

iOS 26 (the deployment minimum) rejects captured enum values in `#Predicate`
("Captured/constant values of type 'MealType' are not supported"); iOS 27 accepts them,
which hides the bug. `$0.mealType.rawValue` is not a workaround — it crashes schema
validation. Fetch by an ID/date predicate and filter enums in memory
(see `FoodHistoryEntry.entries(forFoodID:mealType:in:)`). Never wrap such fetches in a
silent `try?` that turns a thrown error into a no-op.

**Saving:** use `context.saveOrLog()` (`BiteLedgerCore/Utilities/ModelContext+SaveOrLog.swift`),
never `try? context.save()` — it logs failures with the call site (subsystem
`com.ridepro.biteledger`, category `persistence`). Use `try context.save()` where the caller
should react to the error.

**Run unit tests on an iOS 26.0 simulator as well as the newest one** — `name=iPhone 17`
resolves to the newest runtime and will not catch iOS 26-only failures.

---

## Architecture Rules (Enforced — Do Not Deviate)

### Nutrition Math Lives Only in `NutritionCalculator.swift`
- Zero nutrition math in views, pickers, models, or extensions
- **per100g formula:** `(gramWeight / 100) × nutritionPer100g × quantity`
- **perServing formula:** `nutritionPerServing × quantity`
- Use `NutritionCalculator.preview()` for live picker previews (not stored)
- Use `NutritionCalculator.calculate()` only when creating a new `FoodLog`
- Use `NutritionCalculator.fromLog()` when displaying existing log entries
- Use `NutritionCalculator.perPortionCalories(caloriesPer100g:gramWeight:)` for
  display-only math on data that isn't a `FoodItem` yet (e.g. a raw API search
  result shown before the user selects it)
- Use `NutritionCalculator.per100gValue(from:gramAmount:)` to convert an
  absolute nutrient amount back to its per-100g equivalent (e.g. building
  `ProductInfo` display data from an already-logged amount)

### FoodItem Nutrition Modes
- `NutritionMode.per100g` — USDA, OpenFoodFacts, packaged foods with known gram
  weights. Nutrition values are per 100g.
- `NutritionMode.perServing` — manual entry, recipes, FatSecret no-gram items,
  LoseIt imports. Nutrition values are per 1 default serving.
- `100g` is **never shown to users** — it is internal storage only.

### ServingSize Rules
- `label` has the quantity baked in (`"1 cup"`, `"2 cookies"`) — never store
  quantity separately
- `gramWeight` is **never estimated** from density tables
- **100 g placeholder:** when a serving's real weight is unknown (manual entry without a
  weight, LoseIt/CSV import, recipes), the food is stored per-100g with factor 1 (values =
  per serving) and the serving gets `gramWeight = 100` with `isNominalWeight = true`
  (`ServingSize.nominal(...)`). The calculator math is then exact per serving.
- Anything shown to the user or used for unit conversion must use `realGramWeight` /
  `hasRealGramWeight` (placeholder → nil). Foods with `!hasKnownWeight` are loggable only in
  their own servings — the serving picker and log editor hide g/oz/volume units for them.
- Changing a default serving's weight in an editor must go through
  `FoodItem.setDefaultServingWeight(_:)`, which rescales nutrition across the
  placeholder ↔ real transition. Never assign `gramWeight` directly there.
- `NominalWeightBackfill` classifies legacy 100 g servings (`isNominalWeight == nil`) at launch
- Copying reference nutrients (USDA/OFF per-100g, FatSecret per-serving) onto a food without a
  real weight must scale by calories (`NutritionCalculator.calorieMatchedScale`), never copy
  per-100g values — its numbers are per serving. See `NutritionEnrichmentView.extractValues`.
- No multipliers stored anywhere — all math is done at calculation time
- `unit: String?` — stored explicitly at creation time so views never parse it back
  out of `label`. All creation paths must populate this when the unit is known.
  `ServingSizeParser` is the fallback for records where `unit` is `nil`.

### FoodLog Nutrition is Frozen at Log Time
- `*AtLogTime` fields are set **once** by `FoodLog.create()` and never recalculated
- Editing a `FoodItem` never rewrites log history
- Always use `FoodLog.create(mealType:quantity:food:serving:)` — it is the only
  correct way to create a log entry
- When displaying a log entry, read `*AtLogTime` fields (directly or via
  `NutritionCalculator.fromLog()`); never recompute an existing log with
  `calculate()` or `preview()`

---

## Food Data Sources

`UnifiedFoodSearchService` fans out to three APIs in parallel and merges results:

1. **USDA FoodData Central** — whole foods, fruits, vegetables (prefix: `usda_`)
2. **FatSecret** — restaurant foods, OAuth 1.0, credentials in `fatsecret.plist`
   (prefix: `fatsecret_`)
3. **Open Food Facts** — packaged/barcoded products (no prefix)

Result ordering: USDA → FatSecret → OpenFoodFacts, then sorted by relevance
(exact brand match > exact name match > starts-with > contains).
OpenFoodFacts results with no serving size or only "100g" data are filtered out.

### Key Credentials
- **FatSecret:** OAuth 1.0 credentials in `BiteLedger/fatsecret.plist`
  (not committed — create from template if missing)
- **USDA API key:** hardcoded in `USDAFoodDataService.swift`

---

## Nutrition Display — FDA Label Format (Enforced)

Every view showing nutrition for a food, meal, or day must resemble an FDA
nutrition facts label. Do not regress this pattern.

- "Nutrition Facts" header in large black bold text, followed by a heavy black divider
- Serving description line (`"1 cup (240g)"`, `"Today's Diary"`, etc.)
- Calories displayed extra-large (32–44pt, black weight), value right-aligned
- Heavy divider after Calories
- "% Daily Value*" right-aligned header before nutrient rows
- Thin black dividers (`height: 1`) between every row
- Top-level nutrients (Total Fat, Cholesterol, Sodium, Total Carbohydrate, Protein)
  in **bold**
- Sub-nutrients (Saturated Fat, Trans Fat, Dietary Fiber, Total Sugars) indented
  `padding(.leading, 20)`, regular weight
- % DV column: right-aligned, uses user goals if set, FDA 2000-cal defaults otherwise
- Heavy divider (`height: 8`) before the vitamins/minerals section
- FDA disclaimer footnote at the bottom (full labels only)

**FDA daily values:**
Total Fat 78g, Saturated Fat 20g, Cholesterol 300mg, Sodium 2300mg,
Total Carbohydrate 275g, Dietary Fiber 28g, Protein 50g, Vitamin D 20mcg,
Calcium 1300mg, Iron 18mg, Potassium 4700mg.

---

## Nutrient Tracking

`Nutrient` enum in `UserPreferences.swift` is the canonical list of all trackable
nutrients. It defines units, categories (macros/minerals/vitamins/special), and
default goal types (minimum/maximum/range). When adding new nutrients, update
`FoodItem`, `FoodLog`, and `NutritionCalculator` together — they must stay in sync.


## gstack
Use /browse from gstack for all web browsing. Never use mcp__claude-in-chrome__* tools.
