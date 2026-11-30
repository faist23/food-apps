//
//  HistoryView.swift
//  BiteLedger
//
//  Created by Craig Faist on 2/16/26.
//

import SwiftUI
import SwiftData
import Charts
import BiteLedgerCore

struct HistoryView: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var preferences: [UserPreferences]
    @State private var allLogs: [FoodLog] = []
    @State private var selectedMealFilter: MealType? = nil // nil = all meals
    @State private var isLoading = true
    @State private var calculatedStreak = 0
    @State private var oldestLogDate: Date?
    @State private var totalUniqueDaysAllTime = 0
    @State private var selectedTimeRange: TimeRange = .thirtyDays
    @AppStorage("historyExtraNutrients") private var extraNutrientKeys: String = ""
    @State private var shareItems: [Any] = []
    @State private var showShareSheet = false

    // MARK: - Nutrient Spotlight (Phase 2, Feature 1)

    // MARK: - Nutrient Spotlight state (cached to avoid recompute on every body pass)
    @State private var spotlightResults: [SpotlightResult] = []
    @State private var sevenDayLogs: [FoodLog] = []

    struct TopFoods {
        var allTime: [(name: String, count: Int)] = []
        var thisYear: [(name: String, count: Int)] = []
        var lastYear: [(name: String, count: Int)] = []
    }
    @State private var topFoods = TopFoods()
    /// Top foods per meal filter ("all" or MealType.rawValue), computed off the main actor.
    @State private var topFoodsByFilter: [String: TopFoods] = [:]
    /// Per-day totals for the charted nutrients, built once per load / chart-set change.
    /// The charts used to regroup ~2,500 logs per nutrient on every body pass.
    @State private var dayTotals: [DayTotals] = []

    struct DayTotals {
        let day: Date
        let values: [Nutrient: Double]
    }

    /// One pass: group logs by day and total each nutrient. Sorted oldest first.
    static func buildDayTotals(_ logs: [FoodLog], nutrients: [Nutrient], calendar: Calendar) -> [DayTotals] {
        Dictionary(grouping: logs) { calendar.startOfDay(for: $0.timestamp) }
            .map { day, dayLogs in
                DayTotals(day: day, values: Dictionary(uniqueKeysWithValues: nutrients.map {
                    ($0, totalValue(for: $0, in: dayLogs))
                }))
            }
            .sorted { $0.day < $1.day }
    }

    private func rebuildDayTotals() {
        dayTotals = Self.buildDayTotals(allLogs, nutrients: activeGoals, calendar: .current)
    }

    private func computeSpotlightResults() {
        let calendar = Calendar.current
        // value: -6 = today + 6 previous days = 7 calendar days inclusive
        let sixDaysAgo = calendar.date(
            byAdding: .day, value: -6,
            to: calendar.startOfDay(for: Date())
        ) ?? Date()
        sevenDayLogs = allLogs.filter { $0.timestamp >= sixDaysAgo }
        let store = SpotlightFrequencyStore.shared
        let all = NutrientSpotlightEngine.compute(
            logs: sevenDayLogs,
            userGoals: preferences.first?.goals ?? [:]
        )
        let filtered = all.filter { store.shouldShow($0.nutrient) }
        filtered.forEach { store.recordShown($0.nutrient) }
        spotlightResults = filtered
    }

    // MARK: - Persistence helpers

    private var selectedExtraSet: Set<Nutrient> {
        Set(extraNutrientKeys.split(separator: ",").compactMap { Nutrient(rawValue: String($0)) })
    }

    private func saveExtraSet(_ set: Set<Nutrient>) {
        extraNutrientKeys = set.map { $0.rawValue }.sorted().joined(separator: ",")
    }

    var body: some View {
        NavigationStack {
            ZStack {
                if isLoading {
                    VStack(spacing: 20) {
                        ProgressView()
                            .scaleEffect(1.5)
                        Text("Loading your food history...")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    VStack(spacing: 0) {
                        // Sticky trends header — stays visible while scrolling
                        if !allLogs.isEmpty {
                            trendsHeader
                        }

                        ScrollView {
                            VStack(spacing: 24) {
                                statsRow

                                if !spotlightResults.isEmpty {
                                    NutrientSpotlightCard(
                                        results: Array(spotlightResults.prefix(2)),
                                        logs: sevenDayLogs
                                    )
                                }

                                if !allLogs.isEmpty {
                                    goalChartsSection
                                }

                                mealFilterButtons
                                mostLoggedFoodsSection
                            }
                            .padding(.horizontal, 20)
                            .padding(.top, 20)
                        }
                    }
                }
            }
            .background(Color.surfacePrimary)
            .navigationTitle("History")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        generateAndShareRecap()
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .accessibilityLabel("Share weekly recap")
                    .disabled(allLogs.isEmpty)
                }
            }
            .sheet(isPresented: $showShareSheet) {
                ShareSheet(items: shareItems)
                    .presentationDetents([.medium, .large])
            }
            .onAppear {
                loadRecentLogs()
                computeSpotlightResults()
            }
            .onChange(of: allLogs) { _, _ in
                computeSpotlightResults()
            }
            .onChange(of: activeGoals) { _, _ in
                // A pill toggle or goal change adds/removes a chart.
                rebuildDayTotals()
            }
            .onChange(of: selectedMealFilter) { _, _ in
                recomputeTopFoods()
            }
        }
    }

    // MARK: - Share Weekly Recap (NEW-1)

    @MainActor
    private func generateAndShareRecap() {
        let calendar = Calendar(identifier: .iso8601)
        // Last complete ISO week: Monday of (today - 7 days)
        let lastWeekAny = calendar.date(byAdding: .day, value: -7, to: Date()) ?? Date()
        let weekStart = calendar.date(
            from: calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: lastWeekAny)
        ) ?? lastWeekAny

        let recapData = WeeklyRecapData.build(
            from: allLogs,
            weekStart: weekStart,
            streak: calculatedStreak
        )

        guard let image = renderWeeklyRecapCard(recapData) else { return }

        // Mark the week as shared on UserPreferences
        if let prefs = preferences.first {
            prefs.lastShareCardGeneratedWeek = weekStart
            modelContext.saveOrLog()
        }

        shareItems = [image]
        showShareSheet = true
    }

    // MARK: - Sticky Trends Header

    private var trendsHeader: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Trends")
                    .font(.title2)
                    .fontWeight(.bold)
                    .foregroundStyle(Color.textPrimary)

                Spacer()

                Picker("Range", selection: $selectedTimeRange) {
                    ForEach(TimeRange.allCases, id: \.self) { range in
                        Text(range.rawValue).tag(range)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 180)
            }
            .padding(.horizontal, 20)

            if !extraNutrientsForPills.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        // "All" toggle
                        let allOn = extraNutrientsForPills.allSatisfy { selectedExtraSet.contains($0) }
                        Button {
                            if allOn {
                                var updated = selectedExtraSet
                                extraNutrientsForPills.forEach { updated.remove($0) }
                                saveExtraSet(updated)
                            } else {
                                var updated = selectedExtraSet
                                extraNutrientsForPills.forEach { updated.insert($0) }
                                saveExtraSet(updated)
                            }
                        } label: {
                            Text("All")
                                .font(.caption)
                                .fontWeight(.medium)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(allOn ? Color.brandPrimary : Color.surfacePrimary)
                                .foregroundStyle(allOn ? Color.white : Color.textPrimary)
                                .cornerRadius(16)
                                .shadow(color: .black.opacity(0.05), radius: 4, y: 2)
                        }

                        ForEach(extraNutrientsForPills, id: \.rawValue) { nutrient in
                            let isOn = selectedExtraSet.contains(nutrient)
                            Button {
                                var updated = selectedExtraSet
                                if isOn { updated.remove(nutrient) } else { updated.insert(nutrient) }
                                saveExtraSet(updated)
                            } label: {
                                Text(nutrient.rawValue)
                                    .font(.caption)
                                    .fontWeight(.medium)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(isOn ? Color.brandPrimary : Color.surfacePrimary)
                                    .foregroundStyle(isOn ? Color.white : Color.textPrimary)
                                    .cornerRadius(16)
                                    .shadow(color: .black.opacity(0.05), radius: 4, y: 2)
                            }
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 2)
                }
            }
        }
        .padding(.vertical, 12)
        .background(Color.surfacePrimary)
        .shadow(color: .black.opacity(0.06), radius: 4, y: 2)
    }
    
    private func loadRecentLogs() {
        Task {
            let calendar = Calendar.current
            let prefs = preferences.first

            // --- Streak (shared with TodayView; verifies the cache before trusting it) ---
            let streak = StreakCalculator.currentStreak(prefs: prefs, context: modelContext)
            if modelContext.hasChanges {
                modelContext.saveOrLog()
            }

            // --- Oldest log date (1-row fetch) ---
            var allTimeOldestDate: Date? = nil
            var oldestDescriptor = FetchDescriptor<FoodLog>(
                sortBy: [SortDescriptor(\FoodLog.timestamp, order: .forward)]
            )
            oldestDescriptor.fetchLimit = 1
            allTimeOldestDate = (try? modelContext.fetch(oldestDescriptor))?.first?.timestamp

            // --- On-screen window: everything displayed from model objects (7-day spotlight,
            // 7/30/90-day charts, 30-day average, last week's recap) needs ≤ 100 days. ---
            let windowStart = calendar.startOfDay(
                for: calendar.date(byAdding: .day, value: -Self.displayWindowDays, to: Date()) ?? Date())
            let windowDescriptor = FetchDescriptor<FoodLog>(
                predicate: #Predicate { $0.timestamp >= windowStart },
                sortBy: [SortDescriptor(\FoodLog.timestamp, order: .reverse)]
            )
            let windowLogs = (try? modelContext.fetch(windowDescriptor)) ?? []
            allLogs = windowLogs
            rebuildDayTotals()
            oldestLogDate = allTimeOldestDate
            calculatedStreak = streak
            isLoading = false

            // --- Whole-history stats (total days logged, top foods for every meal filter)
            // in one pass on a background context. Used to be a 2-year fetch of model objects
            // on the main actor, recounted on every meal-filter change. ---
            let twoYearsAgo = calendar.startOfDay(for: calendar.date(byAdding: .year, value: -2, to: Date()) ?? Date())
            let container = modelContext.container
            let summary = await Task.detached(priority: .userInitiated) { () -> HistorySummary in
                let ctx = ModelContext(container)
                var descriptor = FetchDescriptor<FoodLog>()
                descriptor.relationshipKeyPathsForPrefetching = [\.foodItem]
                let logs = (try? ctx.fetch(descriptor)) ?? []
                return Self.summarize(
                    logs.map { LogFact(timestamp: $0.timestamp, mealType: $0.mealType, foodName: $0.foodItem?.name) },
                    topFoodsSince: twoYearsAgo,
                    now: Date(),
                    calendar: Calendar.current
                )
            }.value

            totalUniqueDaysAllTime = summary.totalUniqueDays
            topFoodsByFilter = summary.topFoodsByFilter
            recomputeTopFoods()
            // Streak can never logically exceed total unique days logged
            // (display-only clamp; the cache is owned by StreakCalculator)
            calculatedStreak = min(streak, summary.totalUniqueDays)
        }
    }

    /// Days of logs kept as model objects for on-screen charts (90-day chart + last week).
    static let displayWindowDays = 100

    struct LogFact: Sendable {
        let timestamp: Date
        let mealType: MealType
        let foodName: String?
    }

    struct HistorySummary {
        var totalUniqueDays = 0
        var topFoodsByFilter: [String: TopFoods] = [:]
    }

    static func filterKey(_ meal: MealType?) -> String { meal?.rawValue ?? "all" }

    /// Pure summary over every log: unique logged days (all time) and the top-food lists
    /// for each meal filter. "All Time" top foods cover logs since `topFoodsSince`
    /// (2 years, as before); "This Year" / "Last Year" are calendar years.
    static func summarize(
        _ facts: [LogFact], topFoodsSince: Date, now: Date, calendar: Calendar
    ) -> HistorySummary {
        var days = Set<Date>()
        let currentYear = calendar.component(.year, from: now)
        var all: [String: [String: Int]] = [:], thisYear: [String: [String: Int]] = [:], lastYear: [String: [String: Int]] = [:]

        for f in facts {
            days.insert(calendar.startOfDay(for: f.timestamp))
            guard f.timestamp >= topFoodsSince, let name = f.foodName else { continue }
            let year = calendar.component(.year, from: f.timestamp)
            for key in [filterKey(nil), filterKey(f.mealType)] {
                all[key, default: [:]][name, default: 0] += 1
                if year == currentYear { thisYear[key, default: [:]][name, default: 0] += 1 }
                if year == currentYear - 1 { lastYear[key, default: [:]][name, default: 0] += 1 }
            }
        }

        func top(_ counts: [String: Int]?, _ limit: Int) -> [(name: String, count: Int)] {
            (counts ?? [:]).sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
                .prefix(limit).map { (name: $0.key, count: $0.value) }
        }
        var byFilter: [String: TopFoods] = [:]
        for key in [filterKey(nil)] + MealType.allCases.map({ filterKey($0) }) {
            byFilter[key] = TopFoods(allTime: top(all[key], 10), thisYear: top(thisYear[key], 5), lastYear: top(lastYear[key], 5))
        }
        return HistorySummary(totalUniqueDays: days.count, topFoodsByFilter: byFilter)
    }
    
    // MARK: - Meal Filter Buttons
    
    private var mealFilterButtons: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                MealFilterButton(
                    title: "All",
                    icon: "square.grid.2x2.fill",
                    isSelected: selectedMealFilter == nil
                ) {
                    selectedMealFilter = nil
                }
                
                MealFilterButton(
                    title: "Breakfast",
                    icon: "sunrise.fill",
                    isSelected: selectedMealFilter == .breakfast
                ) {
                    selectedMealFilter = .breakfast
                }
                
                MealFilterButton(
                    title: "Lunch",
                    icon: "sun.max.fill",
                    isSelected: selectedMealFilter == .lunch
                ) {
                    selectedMealFilter = .lunch
                }
                
                MealFilterButton(
                    title: "Dinner",
                    icon: "moon.stars.fill",
                    isSelected: selectedMealFilter == .dinner
                ) {
                    selectedMealFilter = .dinner
                }
                
                MealFilterButton(
                    title: "Snacks",
                    icon: "fork.knife",
                    isSelected: selectedMealFilter == .snack
                ) {
                    selectedMealFilter = .snack
                }
            }
            .padding(.horizontal, 20)
        }
    }
    
    // MARK: - Charts List

    private var goalChartsSection: some View {
        VStack(spacing: 16) {
            ForEach(activeGoals, id: \.rawValue) { nutrient in
                let data = dailyTotals(for: nutrient)
                let isPillSelected = selectedExtraSet.contains(nutrient)
                if data.contains(where: { $0.1 > 0 }) || isPillSelected {
                    GoalChartCard(
                        nutrient: nutrient,
                        goal: userGoals[nutrient.rawValue],
                        dailyData: data,
                        timeRange: selectedTimeRange
                    )
                }
            }
        }
    }

    private static let nutritionLabelOrder: [Nutrient] = [
        .calories,
        .fat, .saturatedFat, .transFat, .polyunsaturatedFat, .monounsaturatedFat,
        .cholesterol, .sodium,
        .carbs, .fiber, .sugar,
        .protein,
        .vitaminD, .calcium, .iron, .potassium,
        .magnesium, .zinc,
        .vitaminA, .vitaminC, .vitaminE, .vitaminK,
        .vitaminB6, .vitaminB12, .folate, .choline,
        .caffeine
    ]

    private var activeGoals: [Nutrient] {
        let pinnedNutrient = preferences.first?.pinnedNutrient.flatMap { Nutrient(rawValue: $0) }
        let core = Set([Nutrient.calories, .protein, .carbs, .fat, pinnedNutrient].compactMap { $0 })
        let withGoals = Set(preferences.first?.activeGoalNutrients ?? [])
        let visible = core.union(withGoals).union(selectedExtraSet)
        return Self.nutritionLabelOrder.filter { visible.contains($0) }
    }

    private var extraNutrientsForPills: [Nutrient] {
        let pinnedNutrient = preferences.first?.pinnedNutrient.flatMap { Nutrient(rawValue: $0) }
        let core = Set([Nutrient.calories, .protein, .carbs, .fat, pinnedNutrient].compactMap { $0 })
        let withGoals = Set(preferences.first?.activeGoalNutrients ?? [])
        // Caffeine is always available as a pill regardless of goal settings
        let alwaysShown = core.union(withGoals).subtracting([Nutrient.caffeine])
        return Self.nutritionLabelOrder.filter { !alwaysShown.contains($0) }
    }
    
    private var userGoals: [String: NutrientGoal] {
        guard let prefs = preferences.first else { return [:] }
        return prefs.goals
    }
    
    private func dailyTotals(for nutrient: Nutrient) -> [(Date, Double)] {
        let calendar = Calendar.current
        let days: Int
        switch selectedTimeRange {
        case .sevenDays: days = 7
        case .thirtyDays: days = 30
        case .ninetyDays: days = 90
        }
        let startDay = calendar.startOfDay(
            for: calendar.date(byAdding: .day, value: -days, to: Date()) ?? Date())
        return dayTotals
            .filter { $0.day >= startDay }
            .map { ($0.day, $0.values[nutrient] ?? 0) }
    }
    
    static func totalValue(for nutrient: Nutrient, in logs: [FoodLog]) -> Double {
        switch nutrient {
        case .calories:
            return logs.reduce(0) { $0 + $1.caloriesAtLogTime }
        case .protein:
            return logs.reduce(0) { $0 + $1.proteinAtLogTime }
        case .carbs:
            return logs.reduce(0) { $0 + $1.carbsAtLogTime }
        case .fat:
            return logs.reduce(0) { $0 + $1.fatAtLogTime }
        case .fiber:
            return logs.reduce(0) { $0 + ($1.fiberAtLogTime ?? 0) }
        case .sugar:
            return logs.reduce(0) { $0 + ($1.sugarAtLogTime ?? 0) }
        case .saturatedFat:
            return logs.reduce(0) { $0 + ($1.saturatedFatAtLogTime ?? 0) }
        case .sodium:
            return logs.reduce(0) { $0 + ($1.sodiumAtLogTime ?? 0) }
        case .potassium:
            return logs.reduce(0) { $0 + ($1.potassiumAtLogTime ?? 0) }
        case .calcium:
            return logs.reduce(0) { $0 + ($1.calciumAtLogTime ?? 0) }
        case .iron:
            return logs.reduce(0) { $0 + ($1.ironAtLogTime ?? 0) }
        case .magnesium:
            return logs.reduce(0) { $0 + ($1.magnesiumAtLogTime ?? 0) }
        case .zinc:
            return logs.reduce(0) { $0 + ($1.zincAtLogTime ?? 0) }
        case .vitaminC:
            return logs.reduce(0) { $0 + ($1.vitaminCAtLogTime ?? 0) }
        case .vitaminD:
            return logs.reduce(0) { $0 + ($1.vitaminDAtLogTime ?? 0) }
        case .vitaminE:
            return logs.reduce(0) { $0 + ($1.vitaminEAtLogTime ?? 0) }
        case .vitaminB6:
            return logs.reduce(0) { $0 + ($1.vitaminB6AtLogTime ?? 0) }
        case .choline:
            return logs.reduce(0) { $0 + ($1.cholineAtLogTime ?? 0) }
        case .caffeine:
            return logs.reduce(0) { $0 + ($1.caffeineAtLogTime ?? 0) }
        case .cholesterol:
            return logs.reduce(0) { $0 + ($1.cholesterolAtLogTime ?? 0) }
        case .vitaminA:
            return logs.reduce(0) { $0 + ($1.vitaminAAtLogTime ?? 0) }
        case .vitaminK:
            return logs.reduce(0) { $0 + ($1.vitaminKAtLogTime ?? 0) }
        case .vitaminB12:
            return logs.reduce(0) { $0 + ($1.vitaminB12AtLogTime ?? 0) }
        case .folate:
            return logs.reduce(0) { $0 + ($1.folateAtLogTime ?? 0) }
        default:
            return 0
        }
    }
    
    // MARK: - Stats Row

    private var statsRow: some View {
        HStack(spacing: 12) {
            StatCard(
                title: "Streak",
                value: "\(currentStreak)",
                unit: "days",
                icon: "flame.fill",
                color: .orange
            )
            
            StatCard(
                title: "Total Days",
                value: "\(totalUniqueDaysAllTime)",
                unit: "\(loggingPercentage)% logged",
                icon: "calendar.badge.checkmark",
                color: .green
            )
            
            StatCard(
                title: "Avg Cal/Day",
                value: "\(averageCaloriesLast30Days)",
                unit: "last 30d",
                icon: "chart.line.uptrend.xyaxis",
                color: .blue
            )
        }
    }
    
    // MARK: - Most Logged Foods
    
    private var mostLoggedFoodsSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Most Logged Foods")
                .font(.title2)
                .fontWeight(.bold)
                .foregroundStyle(Color.textPrimary)
                .padding(.horizontal, 4)
            
            // All Time
            FoodFrequencyCard(
                title: "All Time",
                foods: topFoodsAllTime,
                icon: "trophy.fill",
                color: .orange
            )
            
            // This Year
            FoodFrequencyCard(
                title: "This Year",
                foods: topFoodsThisYear,
                icon: "calendar",
                color: .blue
            )
            
            // Last Year
            if !topFoodsLastYear.isEmpty {
                FoodFrequencyCard(
                    title: "Last Year",
                    foods: topFoodsLastYear,
                    icon: "clock.arrow.circlepath",
                    color: .purple
                )
            }
        }
    }
    
    // MARK: - Computed Properties
    
    private var currentStreak: Int {
        // Use pre-calculated streak from full database scan
        return calculatedStreak
    }
    
    private var totalDaysSinceStart: Int {
        guard let oldestDate = oldestLogDate else { return 0 }
        let calendar = Calendar.current
        let startDay = calendar.startOfDay(for: oldestDate)
        let today = calendar.startOfDay(for: Date())
        let components = calendar.dateComponents([.day], from: startDay, to: today)
        return (components.day ?? 0) + 1
    }
    
    private var loggingPercentage: Int {
        guard totalDaysSinceStart > 0 else { return 0 }
        return Int((Double(totalUniqueDaysAllTime) / Double(totalDaysSinceStart)) * 100)
    }
    
    private var averageCaloriesLast30Days: Int {
        Self.averageCalories(dayTotals, since: Calendar.current.date(byAdding: .day, value: -30, to: Date()) ?? Date())
    }

    /// Average calories per logged day, from the precomputed day totals (not a regroup
    /// of the window's logs on every body pass).
    static func averageCalories(_ totals: [DayTotals], since start: Date, calendar: Calendar = .current) -> Int {
        let startDay = calendar.startOfDay(for: start)
        let days = totals.filter { $0.day >= startDay }
        guard !days.isEmpty else { return 0 }
        let total = days.reduce(0.0) { $0 + ($1.values[.calories] ?? 0) }
        return Int(total / Double(days.count))
    }
    
    private var topFoodsAllTime: [(name: String, count: Int)] { topFoods.allTime }
    private var topFoodsThisYear: [(name: String, count: Int)] { topFoods.thisYear }
    private var topFoodsLastYear: [(name: String, count: Int)] { topFoods.lastYear }

    /// Looks up the precomputed top-food lists for the current meal filter.
    private func recomputeTopFoods() {
        topFoods = topFoodsByFilter[Self.filterKey(selectedMealFilter)] ?? TopFoods()
    }
}

// MARK: - Stat Card

struct StatCard: View {
    let title: String
    let value: String
    let unit: String
    let icon: String
    let color: Color
    
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(color)
            
            Text(value)
                .font(.system(size: 24, weight: .bold, design: .rounded))
                .foregroundStyle(Color.textPrimary)
            
            VStack(spacing: 2) {
                Text(title)
                    .font(.caption)
                    .fontWeight(.semibold)
                    .foregroundStyle(Color.textSecondary)
                
                Text(unit)
                    .font(.caption2)
                    .foregroundStyle(Color.textTertiary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
        .background(Color.surfacePrimary)
        .cornerRadius(16)
        .shadow(color: .black.opacity(0.05), radius: 8, y: 4)
    }
}

// MARK: - Time Range

enum TimeRange: String, CaseIterable {
    case sevenDays = "7D"
    case thirtyDays = "30D"
    case ninetyDays = "90D"
}

// MARK: - Goal Chart Card

struct GoalChartCard: View {
    let nutrient: Nutrient
    let goal: NutrientGoal?
    let dailyData: [(Date, Double)]
    let timeRange: TimeRange

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Header
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(nutrient.rawValue)
                        .font(.headline)
                        .foregroundStyle(Color.textPrimary)

                    if let goalDescription {
                        Text(goalDescription)
                            .font(.caption)
                            .foregroundStyle(Color.textSecondary)
                    }
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 4) {
                    Text(averageValueFormatted)
                        .font(.title3)
                        .fontWeight(.bold)
                        .foregroundStyle(Color.textPrimary)

                    Text("avg \(nutrient.unit)/day")
                        .font(.caption2)
                        .foregroundStyle(Color.textSecondary)
                }
            }

            // Rolling average status — only when a goal is set
            if let goal {
                HStack(spacing: 8) {
                    Image(systemName: weeklyAverageOnTarget(goal: goal) ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                        .foregroundStyle(weeklyAverageOnTarget(goal: goal) ? .green : .orange)
                        .font(.caption)

                    Text(weeklyAverageStatusText(goal: goal))
                        .font(.caption)
                        .foregroundStyle(Color.textSecondary)
                }
            }

            // Chart
            Chart {
                ForEach(dailyData, id: \.0) { date, value in
                    AreaMark(
                        x: .value("Date", date),
                        y: .value("Amount", value)
                    )
                    .foregroundStyle(
                        LinearGradient(
                            colors: [Color.brandPrimary.opacity(0.2), Color.brandPrimary.opacity(0.0)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .interpolationMethod(.catmullRom)
                }

                ForEach(rollingAverageData, id: \.0) { date, avgValue in
                    LineMark(
                        x: .value("Date", date),
                        y: .value("Average", avgValue)
                    )
                    .foregroundStyle(Color.brandPrimary)
                    .lineStyle(StrokeStyle(lineWidth: 3))
                    .interpolationMethod(.catmullRom)
                }

                if let goal {
                    switch goal.goalType {
                    case .minimum, .maximum:
                        RuleMark(y: .value("Goal", goal.targetValue))
                            .foregroundStyle(.green.opacity(0.6))
                            .lineStyle(StrokeStyle(lineWidth: 2, dash: [5, 5]))
                    case .range:
                        RuleMark(y: .value("Min", goal.targetValue))
                            .foregroundStyle(.green.opacity(0.6))
                            .lineStyle(StrokeStyle(lineWidth: 2, dash: [5, 5]))
                        RuleMark(y: .value("Max", goal.rangeMax ?? goal.targetValue * 1.1))
                            .foregroundStyle(.orange.opacity(0.6))
                            .lineStyle(StrokeStyle(lineWidth: 2, dash: [5, 5]))
                    }
                } else if let dv = fdaDailyValue {
                    RuleMark(y: .value("FDA DV", dv))
                        .foregroundStyle(.secondary.opacity(0.5))
                        .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
                }
            }
            .frame(height: 180)
            .chartXAxis {
                AxisMarks(values: .stride(by: .day, count: xAxisStrideDays)) { value in
                    if let date = value.as(Date.self) {
                        AxisValueLabel {
                            Text(date, format: .dateTime.month(.abbreviated).day())
                                .font(.caption2)
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks { value in
                    AxisValueLabel {
                        if let amount = value.as(Double.self) {
                            Text(formatValue(amount))
                                .font(.caption2)
                        }
                    }
                }
            }

            // Legend
            HStack(spacing: 16) {
                HStack(spacing: 4) {
                    Rectangle()
                        .fill(Color.brandPrimary.opacity(0.2))
                        .frame(width: 16, height: 12)
                    Text("Daily")
                        .font(.caption2)
                        .foregroundStyle(Color.textSecondary)
                }

                HStack(spacing: 4) {
                    Rectangle()
                        .fill(Color.brandPrimary)
                        .frame(width: 16, height: 3)
                    Text("7-Day Avg")
                        .font(.caption2)
                        .foregroundStyle(Color.textSecondary)
                }

                if let goal {
                    HStack(spacing: 4) {
                        Rectangle()
                            .fill(.green.opacity(0.6))
                            .frame(width: 16, height: 2)
                        Text(goal.goalType == .range ? "Target Range" : "Goal")
                            .font(.caption2)
                            .foregroundStyle(Color.textSecondary)
                    }
                } else if fdaDailyValue != nil {
                    HStack(spacing: 4) {
                        Rectangle()
                            .fill(Color.secondary.opacity(0.5))
                            .frame(width: 16, height: 2)
                        Text("FDA DV")
                            .font(.caption2)
                            .foregroundStyle(Color.textSecondary)
                    }
                }
            }
            .padding(.top, 8)
        }
        .padding(16)
        .background(Color.surfaceCard)
        .cornerRadius(16)
        .shadow(color: .black.opacity(0.05), radius: 8, y: 4)
    }
    
    // MARK: - Computed Properties
    
    private var rollingAverageData: [(Date, Double)] {
        guard dailyData.count >= 2 else { return dailyData }
        
        let sortedData = dailyData.sorted { $0.0 < $1.0 }
        var result: [(Date, Double)] = []
        
        for i in 0..<sortedData.count {
            // Calculate 7-day rolling average (or fewer days if not enough data)
            let startIndex = max(0, i - 6)
            let window = sortedData[startIndex...i]
            let average = window.reduce(0.0) { $0 + $1.1 } / Double(window.count)
            result.append((sortedData[i].0, average))
        }
        
        return result
    }
    
    private var overallAverage: Double {
        guard !dailyData.isEmpty else { return 0 }
        return dailyData.reduce(0.0) { $0 + $1.1 } / Double(dailyData.count)
    }
    
    private var averageValueFormatted: String {
        formatValue(overallAverage)
    }
    
    private func weeklyAverageOnTarget(goal: NutrientGoal) -> Bool {
        guard let latestAverage = rollingAverageData.suffix(7).last?.1 else { return false }
        switch goal.goalType {
        case .minimum: return latestAverage >= goal.targetValue
        case .maximum: return latestAverage <= goal.targetValue
        case .range:
            let rangeMax = goal.rangeMax ?? goal.targetValue * 1.1
            return latestAverage >= goal.targetValue && latestAverage <= rangeMax
        }
    }

    private func weeklyAverageStatusText(goal: NutrientGoal) -> String {
        if weeklyAverageOnTarget(goal: goal) {
            return "7-day rolling average on target"
        }
        switch goal.goalType {
        case .minimum: return "7-day average below target"
        case .maximum: return "7-day average above target"
        case .range:
            return overallAverage < goal.targetValue ? "7-day average below range" : "7-day average above range"
        }
    }

    private var goalDescription: String? {
        if let goal {
            switch goal.goalType {
            case .minimum: return "Goal: at least \(formatValue(goal.targetValue)) \(nutrient.unit)"
            case .maximum: return "Goal: under \(formatValue(goal.targetValue)) \(nutrient.unit)"
            case .range:
                let max = goal.rangeMax ?? goal.targetValue * 1.1
                return "Goal: \(formatValue(goal.targetValue))–\(formatValue(max)) \(nutrient.unit)"
            }
        }
        if let dv = fdaDailyValue {
            return "FDA DV: \(formatValue(dv)) \(nutrient.unit)"
        }
        return nil
    }
    
    
    private var xAxisStrideDays: Int {
        switch timeRange {
        case .sevenDays:  return 1
        case .thirtyDays: return 7
        case .ninetyDays: return 15
        }
    }
    
    private func formatValue(_ value: Double) -> String {
        if value >= 10 {
            return "\(Int(value.rounded()))"
        } else if value >= 1 {
            return String(format: "%.1f", value)
        } else {
            return String(format: "%.2f", value)
        }
    }

    /// FDA daily values in the units BiteLedger uses for each nutrient.
    private var fdaDailyValue: Double? {
        switch nutrient {
        case .calories:        return 2000
        case .protein:         return 50
        case .carbs:           return 275
        case .fat:             return 78
        case .fiber:           return 28
        case .sugar:           return nil  // BiteLedger tracks total sugar; FDA DV is for added sugars only
        case .saturatedFat:    return 20
        case .cholesterol:     return 300   // mg
        case .sodium:          return 2300
        case .potassium:       return 4700
        case .calcium:         return 1300
        case .iron:            return 18
        case .magnesium:       return 420
        case .zinc:            return 11
        case .vitaminA:        return 900   // mcg RAE
        case .vitaminC:        return 90
        case .vitaminD:        return 20
        case .vitaminE:        return 15
        case .vitaminK:        return 120   // mcg
        case .vitaminB6:       return 1.7
        case .vitaminB12:      return 2.4   // mcg
        case .folate:          return 400   // mcg DFE
        case .choline:         return 550
        default:               return nil
        }
    }
}

// MARK: - Meal Filter Button

struct MealFilterButton: View {
    let title: String
    let icon: String
    let isSelected: Bool
    let action: () -> Void
    
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 14))
                Text(title)
                    .font(.subheadline)
                    .fontWeight(.medium)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(isSelected ? Color.orange : Color.surfacePrimary)
            .foregroundStyle(isSelected ? .white : Color.textPrimary)
            .cornerRadius(20)
            .shadow(color: .black.opacity(0.05), radius: 4, y: 2)
        }
    }
}

// MARK: - Food Frequency Card

struct FoodFrequencyCard: View {
    let title: String
    let foods: [(name: String, count: Int)]
    let icon: String
    let color: Color
    
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: icon)
                    .foregroundStyle(color)
                Text(title)
                    .font(.headline)
                    .foregroundStyle(Color.textPrimary)
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            
            if foods.isEmpty {
                Text("No data yet")
                    .font(.subheadline)
                    .foregroundStyle(Color.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 20)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(foods.enumerated()), id: \.offset) { index, food in
                        HStack {
                            Text("\(index + 1)")
                                .font(.caption)
                                .fontWeight(.bold)
                                .foregroundStyle(color)
                                .frame(width: 24)
                            
                            Text(food.name)
                                .font(.subheadline)
                                .foregroundStyle(Color.textPrimary)
                                .lineLimit(1)
                            
                            Spacer()
                            
                            Text("\(food.count)×")
                                .font(.caption)
                                .fontWeight(.semibold)
                                .foregroundStyle(Color.textSecondary)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        
                        if index < foods.count - 1 {
                            Divider()
                                .padding(.leading, 48)
                        }
                    }
                }
                .padding(.bottom, 12)
            }
        }
        .background(Color.surfacePrimary)
        .cornerRadius(16)
        .shadow(color: .black.opacity(0.05), radius: 8, y: 4)
    }
}
