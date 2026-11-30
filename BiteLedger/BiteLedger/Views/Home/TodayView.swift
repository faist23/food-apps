//
//  TodayView.swift
//  BiteLedger
//

import SwiftUI
import SwiftData
import BiteLedgerCore

struct TodayView: View {

    @Binding var selectedTab: Int

    @Environment(\.modelContext) private var modelContext
    @State private var logs: [FoodLog] = []
    @State private var preferences: UserPreferences?

    @State private var selectedMeal: MealType?
    @State private var editingLog: FoodLog?
    @State private var copySkippedMessage: String?
    @State private var showingDailyNutrition = false
    @State private var showingMealNutrition: MealType?
    @State private var selectedDate = Date()
    @State private var showingDatePicker = false
    @State private var currentStreak = 0
    @State private var yesterdayLogs: [FoodLog] = []
    @AppStorage("firstRunBannerDismissed") private var firstRunBannerDismissed: Bool = false
    @State private var streakMilestoneToast: Int?  // T-03
    @State private var showFirstLogCelebration = false  // T-08

    // MARK: - Nutrient Spotlight (Phase 2, Feature 1)
    @State private var spotlightResults: [SpotlightResult] = []
    @AppStorage("spotlightChipDismissedDate") private var spotlightChipDismissedDate: String = ""

    // MARK: - Computed

    private var todayLogs: [FoodLog] {
        logs
    }

    private static let dayFormatter: DateFormatter = {
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd"
        return fmt
    }()

    private var isChipDismissedToday: Bool {
        spotlightChipDismissedDate == Self.dayFormatter.string(from: Date())
    }

    private var showSpotlightChip: Bool {
        !spotlightResults.isEmpty &&
        Set(todayLogs.map { $0.mealType }).count >= 2 &&
        !isChipDismissedToday
    }

    private var logsByMealType: [MealType: [FoodLog]] {
        Dictionary(grouping: todayLogs, by: \.mealType)
    }

    // MARK: - Body

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Pinned day header (date, calories, streak) — outside the ScrollView
                headerSection
                    .padding(.horizontal, 14)
                    .padding(.vertical, 4)
                    .background(Color.surfacePrimary)
                
                ScrollView {
                    VStack(spacing: 16) {
                        // D-5: First-run banner — shown until dismissed, hidden once any food is logged
                        if !firstRunBannerDismissed && todayLogs.isEmpty
                            && (preferences == nil || preferences?.goals.isEmpty == true) {
                            firstRunBanner
                                .padding(.horizontal, 20)
                        }

                        NutritionDashboard(
                            logs: todayLogs,
                            preferences: preferences,
                            onTap: {
                                showingDailyNutrition = true
                            }
                        )
                        .padding(.horizontal, 20)

                        // Nutrient Spotlight chip (Phase 2, Feature 1)
                        if showSpotlightChip, let top = spotlightResults.first {
                            spotlightChip(top: top)
                                .padding(.horizontal, 20)
                                .transition(.opacity.combined(with: .scale(0.95, anchor: .top)))
                        }

                        mealSections

                        Spacer(minLength: 60)
                    }
                    .padding(.top, 16)
                    .animation(.spring(response: 0.35, dampingFraction: 0.85), value: showSpotlightChip)
                }
            }
            .background(Color.surfacePrimary)
            .navigationBarHidden(true)
            .gesture(
                DragGesture(minimumDistance: 50)
                    .onEnded { value in
                        if value.translation.width > 0 {
                            // Swipe right - go to previous day
                            selectedDate = Calendar.current.date(byAdding: .day, value: -1, to: selectedDate) ?? selectedDate
                            loadLogsForSelectedDate()
                        } else if value.translation.width < 0 {
                            // Swipe left - go to next day (unless today)
                            if !Calendar.current.isDateInToday(selectedDate) {
                                selectedDate = Calendar.current.date(byAdding: .day, value: 1, to: selectedDate) ?? selectedDate
                                loadLogsForSelectedDate()
                            }
                        }
                    }
            )
            .onAppear {
                loadLogsForSelectedDate()
                loadPreferences()  // must run before loadStreak so cache is available
                loadStreak()
                loadSevenDayLogs()
            }
            .onChange(of: currentStreak) { _, newStreak in
                checkStreakMilestone(newStreak)
            }
        }
        .overlay(alignment: .top) {
            // T-03: Streak milestone toast — auto-dismisses after 2 seconds
            if let milestone = streakMilestoneToast {
                StreakMilestoneToast(days: milestone)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .padding(.top, 12)
                    .zIndex(999)
            }
        }
        .overlay(alignment: .top) {
            // T-08: First-log micro-celebration — fires exactly once, auto-dismisses after 2s
            if showFirstLogCelebration {
                FirstLogCelebrationToast {
                    withAnimation { showFirstLogCelebration = false }
                }
                .transition(.move(edge: .top).combined(with: .opacity))
                .padding(.top, 12)
                .zIndex(1000)
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: streakMilestoneToast)
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: showFirstLogCelebration)
        .sheet(item: $selectedMeal) { meal in
            FoodSearchView(
                mealType: meal,
                // Whole meal at once → one save + one reload (see commitLogs).
                onFoodsBatchAdded: { items in
                    let staged = items.map { item -> (food: FoodItem, meal: MealType, isNew: Bool) in
                        let s = stageLog(item, meal: meal)
                        return (food: s.food, meal: meal, isNew: s.isNew)
                    }
                    commitLogs(staged)
                }
            ) { addedItem in
                let s = stageLog(addedItem, meal: meal)
                commitLogs([(food: s.food, meal: meal, isNew: s.isNew)])
            }
        }
        .alert(
            "Some items weren't copied",
            isPresented: Binding(
                get: { copySkippedMessage != nil },
                set: { if !$0 { copySkippedMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) { copySkippedMessage = nil }
        } message: {
            Text(copySkippedMessage ?? "")
        }
        .sheet(item: $editingLog) { log in
            if let foodItem = log.foodItem {
                FoodLogEditView(log: log, foodItem: foodItem) { updatedLog in
                    log.quantity = updatedLog.quantity
                    log.servingSize = updatedLog.servingSize
                    modelContext.saveOrLog()
                    loadLogsForSelectedDate()
                }
            }
        }
        .sheet(isPresented: $showingDailyNutrition) {
            DetailedNutritionView(title: "Daily Nutrition", logs: todayLogs, preferences: preferences)
        }
        .sheet(item: $showingMealNutrition) { meal in
            DetailedNutritionView(
                title: "\(meal.rawValue) Nutrition",
                logs: todayLogs.filter { $0.mealType == meal },
                preferences: preferences
            )
        }
        .sheet(isPresented: $showingDatePicker) {
            NavigationStack {
                VStack {
                    DatePicker("Select Date", selection: $selectedDate, displayedComponents: .date)
                        .datePickerStyle(.graphical)
                        .padding()
                    Spacer()
                }
                .navigationTitle("Select Date")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Today") {
                            selectedDate = Date()
                            showingDatePicker = false
                            loadLogsForSelectedDate()
                        }
                        .disabled(Calendar.current.isDateInToday(selectedDate))
                        .foregroundStyle(Calendar.current.isDateInToday(selectedDate) ? Color.secondary : Color.brandPrimary)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") {
                            showingDatePicker = false
                            loadLogsForSelectedDate()
                        }
                    }
                }
            }
            .presentationDetents([.medium])
        }
    }
    
    // MARK: - Logging

    /// Synchronous, cheap part of logging a food: creates + inserts the FoodLog and does
    /// the optimistic `logs` insert so the entry renders immediately. Does NOT save or
    /// reload — the caller batches that via `commitLogs` so a multi-item meal triggers a
    /// single save + reload instead of one per item. Returns what `commitLogs` needs.
    private func stageLog(_ addedItem: AddedFoodItem, meal: MealType) -> (food: FoodItem, isNew: Bool) {
        let timestamp: Date
        if Calendar.current.isDateInToday(selectedDate) {
            timestamp = Date()
        } else {
            var components = Calendar.current.dateComponents([.year, .month, .day], from: selectedDate)
            components.hour = 12
            timestamp = Calendar.current.date(from: components) ?? selectedDate
        }

        // Insert FoodItem if new — no intermediate save needed.
        let isNewFood = addedItem.foodItem.modelContext == nil
        if isNewFood {
            modelContext.insert(addedItem.foodItem)
        }

        // context: nil — FoodHistoryEntry.upsert deferred to commitLogs.
        let foodLog = FoodLog.create(
            mealType: meal,
            quantity: addedItem.quantity,
            food: addedItem.foodItem,
            serving: addedItem.servingSize,
            timestamp: timestamp,
            loggedAmount: addedItem.loggedAmount,
            loggedUnit: addedItem.loggedUnit
        )
        modelContext.insert(foodLog)

        var triggerCelebration = false
        if let prefs = preferences, prefs.hasSeenFirstLogCelebration == nil {
            prefs.hasSeenFirstLogCelebration = true
            triggerCelebration = true
        }
        // Keep the streak cache current instead of invalidating it. Nil'ing
        // streakCachedDate here made loadStreak() (in commitLogs) walk the whole
        // streak — one COUNT query per day, synchronously on the main actor — right
        // as the add sheet dismissed, which delayed taps on FoodSearchView's
        // checkmark. The first log of today extends a cache anchored on yesterday
        // by one; any later log leaves the streak unchanged. `logs` holds today's entries
        // here (selectedDate is today), so empty == today wasn't counted yet.
        if Calendar.current.isDateInToday(selectedDate), let prefs = preferences, logs.isEmpty {
            StreakCalculator.recordFirstLogToday(prefs: prefs)
        }

        // Optimistic: insert at correct sorted position without a fetch round-trip.
        let insertIdx = logs.firstIndex(where: { $0.timestamp <= foodLog.timestamp }) ?? logs.count
        logs.insert(foodLog, at: insertIdx)

        // T-08: First-log micro-celebration (only the first staged item trips this).
        if triggerCelebration {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            withAnimation { showFirstLogCelebration = true }
            Task {
                try? await Task.sleep(for: .seconds(2))
                withAnimation { showFirstLogCelebration = false }
            }
        }

        return (addedItem.foodItem, isNewFood)
    }

    /// Deferred, heavier part of logging — runs once for a whole batch after the optimistic
    /// UI has rendered: history upsert + canonical match per item, then a single
    /// `modelContext.save()` and a single `loadSevenDayLogs()` / `loadStreak()`.
    private func commitLogs(_ staged: [(food: FoodItem, meal: MealType, isNew: Bool)]) {
        guard !staged.isEmpty else { return }
        Task { @MainActor in
            for entry in staged {
                FoodHistoryEntry.upsert(food: entry.food, mealType: entry.meal, in: modelContext)
                if entry.isNew, entry.food.canonicalFoodID == nil {
                    entry.food.canonicalFoodID = CanonicalFoodMatcher.match(
                        foodName: entry.food.name, context: modelContext
                    )?.id
                }
            }
            modelContext.saveOrLog()
            loadSevenDayLogs()
            loadStreak()
        }
    }

    // MARK: - Data Loading

    /// Loads the rolling 7-day window anchored to real today (not selectedDate).
    /// value: -6 = today + 6 previous days = 7 calendar days inclusive.
    /// Called on appear and after every food log creation.
    private func loadSevenDayLogs() {
        let calendar = Calendar.current
        let sixDaysAgo = calendar.date(
            byAdding: .day, value: -6,
            to: calendar.startOfDay(for: Date())
        ) ?? Date()
        let descriptor = FetchDescriptor<FoodLog>(
            predicate: #Predicate { $0.timestamp >= sixDaysAgo }
        )
        let fetched = (try? modelContext.fetch(descriptor)) ?? []
        let store = SpotlightFrequencyStore.shared
        let all = NutrientSpotlightEngine.compute(logs: fetched)
        let filtered = all.filter { store.shouldShow($0.nutrient) }
        filtered.forEach { store.recordShown($0.nutrient) }
        spotlightResults = filtered
    }

    private func dismissChip() {
        spotlightChipDismissedDate = Self.dayFormatter.string(from: Date())
    }

    private func loadLogsForSelectedDate() {
        let calendar = Calendar.current
        let startOfDay = calendar.startOfDay(for: selectedDate)
        let endOfDay = calendar.date(byAdding: .day, value: 1, to: startOfDay)!
        let startOfYesterday = calendar.date(byAdding: .day, value: -1, to: startOfDay)!

        let todayDescriptor = FetchDescriptor<FoodLog>(
            predicate: #Predicate { log in
                log.timestamp >= startOfDay && log.timestamp < endOfDay
            },
            sortBy: [SortDescriptor(\FoodLog.timestamp, order: .reverse)]
        )

        let yesterdayDescriptor = FetchDescriptor<FoodLog>(
            predicate: #Predicate { log in
                log.timestamp >= startOfYesterday && log.timestamp < startOfDay
            }
        )

        do {
            logs = try modelContext.fetch(todayDescriptor)
            yesterdayLogs = try modelContext.fetch(yesterdayDescriptor)
        } catch {
            logs = []
            yesterdayLogs = []
        }
    }

    private func hasYesterdayMeal(_ meal: MealType) -> Bool {
        yesterdayLogs.contains { $0.mealType == meal }
    }

    private func yesterdayCalories(for meal: MealType) -> Double {
        yesterdayLogs.filter { $0.mealType == meal }.reduce(0) { $0 + $1.caloriesAtLogTime }
    }
    
    private func loadStreak() {
        // StreakCalculator verifies the cache with ~3 indexed COUNT queries and only
        // walks backward day-by-day when the cache is missing or inconsistent.
        // Deferred a main-actor hop so it stays off the add-sheet dismiss path.
        Task {
            currentStreak = StreakCalculator.currentStreak(prefs: preferences, context: modelContext)
            if modelContext.hasChanges {
                modelContext.saveOrLog()
            }
        }
    }
    
    // T-03: Check if the new streak value hits a milestone that hasn't been celebrated yet.
    private func checkStreakMilestone(_ streak: Int) {
        let milestones = [3, 7, 14, 30, 60, 100]
        guard let milestone = milestones.last(where: { streak >= $0 }) else { return }
        let alreadyCelebrated = preferences?.lastCelebratedMilestone ?? 0
        guard milestone > alreadyCelebrated else { return }

        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        withAnimation { streakMilestoneToast = milestone }
        preferences?.lastCelebratedMilestone = milestone
        modelContext.saveOrLog()

        Task {
            try? await Task.sleep(for: .seconds(2))
            withAnimation { streakMilestoneToast = nil }
        }
    }

    private func loadPreferences() {
        let descriptor = FetchDescriptor<UserPreferences>()
        do {
            let results = try modelContext.fetch(descriptor)
            if let existing = results.first {
                preferences = existing
            } else {
                // Create default preferences
                let newPreferences = UserPreferences()
                modelContext.insert(newPreferences)
                modelContext.saveOrLog()
                preferences = newPreferences
            }
        } catch {
            print("Error loading preferences: \(error)")
            let newPreferences = UserPreferences()
            modelContext.insert(newPreferences)
            modelContext.saveOrLog()
            preferences = newPreferences
        }
    }
    
    private func copyMealFromYesterday(meal: MealType) {
        let calendar = Calendar.current
        let yesterday = calendar.date(byAdding: .day, value: -1, to: selectedDate) ?? selectedDate
        let startOfYesterday = calendar.startOfDay(for: yesterday)
        let endOfYesterday = calendar.date(byAdding: .day, value: 1, to: startOfYesterday)!
        
        // Fetch all logs from yesterday, then filter by meal in memory
        // (SwiftData predicates can't use captured MealType values)
        let descriptor = FetchDescriptor<FoodLog>(
            predicate: #Predicate { log in
                log.timestamp >= startOfYesterday && 
                log.timestamp < endOfYesterday
            }
        )
        
        do {
            let allYesterdayLogs = try modelContext.fetch(descriptor)
            let yesterdayLogs = allYesterdayLogs.filter { $0.mealType == meal }
            
            let timestamp: Date
            if Calendar.current.isDateInToday(selectedDate) {
                timestamp = Date()
            } else {
                var components = Calendar.current.dateComponents([.year, .month, .day], from: selectedDate)
                components.hour = 12
                timestamp = Calendar.current.date(from: components) ?? selectedDate
            }

            // FoodLog.duplicate carries the frozen nutrition and loggedAmount/loggedUnit over
            // verbatim; it only fails when the original's food was deleted.
            var skipped = 0
            for oldLog in yesterdayLogs {
                guard let newLog = FoodLog.duplicate(
                    oldLog, mealType: meal, timestamp: timestamp, context: modelContext
                ) else {
                    skipped += 1
                    continue
                }
                modelContext.insert(newLog)
            }
            if skipped > 0 {
                copySkippedMessage = skipped == yesterdayLogs.count
                    ? "None of these items could be copied — their foods have been deleted."
                    : "\(skipped) of \(yesterdayLogs.count) items couldn't be copied — their foods have been deleted."
            }
            
            modelContext.saveOrLog()
            loadLogsForSelectedDate()
            // StreakCalculator re-verifies the cache, so no need to invalidate it
            // (which would force a full day-by-day walk).
            loadStreak()
        } catch {
            print("Error copying meals: \(error)")
        }
    }

    // MARK: - Header

    /// Pinned day header: ‹ date › on the left, calories eaten and the streak on the right.
    /// Lives outside the ScrollView, so it stays visible while the meal list scrolls.
    private var headerSection: some View {
        HStack(spacing: 12) {
            HStack(spacing: 6) {
                Button {
                    selectedDate = Calendar.current.date(byAdding: .day, value: -1, to: selectedDate) ?? selectedDate
                    loadLogsForSelectedDate()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Color.textSecondary)
                        .frame(width: 32, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Previous day")

                Button {
                    showingDatePicker = true
                } label: {
                    Text(dateDisplayText)
                        .font(.system(size: 20, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .accessibilityHint("Choose a date")
                .layoutPriority(1)  // the date shrinks last; calories/streak give way first

                Button {
                    selectedDate = Calendar.current.date(byAdding: .day, value: 1, to: selectedDate) ?? selectedDate
                    loadLogsForSelectedDate()
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Color.textSecondary)
                        .frame(width: 32, height: 44)
                        .contentShape(Rectangle())
                }
                .disabled(Calendar.current.isDateInToday(selectedDate))
                .opacity(Calendar.current.isDateInToday(selectedDate) ? 0.3 : 1)
                .accessibilityLabel("Next day")
            }

            Spacer(minLength: 8)

            HStack(spacing: 12) {
                Text("\(headerCalories.formatted(.number.precision(.fractionLength(0)))) cal")
                    .font(.system(size: 17, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.textPrimary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .contentTransition(.numericText())
                    .accessibilityLabel("\(Int(headerCalories.rounded())) calories eaten")

                if currentStreak > 0 {
                    HStack(spacing: 3) {
                        Image(systemName: "flame.fill")
                            .font(.system(size: 12))
                        Text("\(currentStreak)")
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                    }
                    .foregroundStyle(.orange)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(currentStreak) day streak")
                }
            }
            .animation(.default, value: headerCalories)
        }
    }

    /// Calories logged on the selected day — same source as the dashboard and meal rows.
    private var headerCalories: Double {
        NutritionCalculator.dailyTotal(logs: logs).calories
    }

    // MARK: - Meals

    // MARK: - First-Run Banner (D-5)

    private var firstRunBanner: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "leaf.fill")
                .font(.system(size: 18))
                .foregroundStyle(Color.brandPrimary)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 4) {
                Text("Welcome to BiteLedger")
                    .font(.headline)
                    .foregroundStyle(Color.textPrimary)
                Text("Tap any meal below to log your first food. No judgment — just awareness.")
                    .font(.subheadline)
                    .foregroundStyle(Color.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer()

            Button {
                withAnimation(.easeOut(duration: 0.2)) {
                    firstRunBannerDismissed = true
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .accessibilityLabel("Dismiss welcome message")
        }
        .padding(14)
        .background(Color.surfaceCard)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.dividerSubtle, lineWidth: 1)
        )
    }

    private var mealSections: some View {
        // Grouped once per render instead of filtering todayLogs from scratch for
        // every meal type (this previously ran an O(n) filter per meal, twice over).
        let grouped = logsByMealType
        return VStack(spacing: 16) {
            ForEach(MealType.allCases, id: \.self) { meal in
                let mealLogs = grouped[meal] ?? []
                MealDiarySection(
                    meal: meal,
                    logs: mealLogs,
                    calories: NutritionCalculator.dailyTotal(logs: mealLogs).calories,
                    selectedDate: selectedDate,
                    hasYesterdayMeal: hasYesterdayMeal(meal),
                    yesterdayCalories: yesterdayCalories(for: meal),
                    onAddFood: { selectedMeal = meal },
                    onEditLog: { editingLog = $0 },
                    onDeleteLog: { log in
                        modelContext.delete(log)
                        modelContext.saveOrLog()
                        loadLogsForSelectedDate()
                        // Deleting today's last log un-counts today: roll the cache back
                        // to yesterday so the next first log extends it correctly.
                        if Calendar.current.isDateInToday(selectedDate), logs.isEmpty,
                           let prefs = preferences {
                            StreakCalculator.recordTodayCleared(prefs: prefs)
                            loadStreak()
                        }
                    },
                    onTapMeal: {
                        if !mealLogs.isEmpty {
                            showingMealNutrition = meal
                        }
                    },
                    onCopyYesterday: {
                        copyMealFromYesterday(meal: meal)
                    }
                )
            }
        }
    }

    // MARK: - Nutrient Spotlight Chip

    @ViewBuilder
    private func spotlightChip(top: SpotlightResult) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "eye.fill")
                .font(.system(size: 13))
                .foregroundStyle(Color.brandPrimary)

            Text(top.message)
                .font(.subheadline)
                .foregroundStyle(Color.textPrimary)
                .lineLimit(2)

            Spacer(minLength: 4)

            Button {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                    dismissChip()
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.textSecondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(
            Capsule()
                .fill(Color.surfaceCard)
        )
        .overlay(
            Capsule()
                .stroke(Color.dividerSubtle, lineWidth: 1)
        )
        .onTapGesture {
            selectedTab = 1
        }
        .gesture(
            DragGesture(minimumDistance: 20)
                .onEnded { _ in
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                        dismissChip()
                    }
                }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(top.message). Tap to see details in History.")
        .accessibilityAction(.default) { selectedTab = 1 }
        .accessibilityAction(named: "Dismiss") {
            dismissChip()
        }
    }

    // MARK: - Date Formatting

    private var dateDisplayText: String {
        Self.dateDisplayText(for: selectedDate)
    }

    /// Pinned-header date. Another year drops the weekday ("Dec 13, 2017"): with the
    /// weekday, "Wed, Dec 13, 2017" plus the arrows, calories and streak overflowed an
    /// iPhone-width header and was truncated.
    static func dateDisplayText(
        for date: Date, now: Date = Date(), calendar: Calendar = .current
    ) -> String {
        let startOfDate = calendar.startOfDay(for: date)
        let startOfNow = calendar.startOfDay(for: now)
        switch calendar.dateComponents([.day], from: startOfNow, to: startOfDate).day {
        case 0: return "Today"
        case -1: return "Yesterday"
        case 1: return "Tomorrow"
        default: break
        }

        var style = Date.FormatStyle(date: .omitted, time: .omitted)
        style.timeZone = calendar.timeZone
        if calendar.component(.year, from: date) != calendar.component(.year, from: now) {
            return date.formatted(style.month(.abbreviated).day().year())
        }
        return date.formatted(style.weekday(.abbreviated).month(.abbreviated).day())
    }
}

// MARK: - T-03: Streak Milestone Toast

private struct StreakMilestoneToast: View {
    let days: Int

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "flame.fill")
                .foregroundStyle(.orange)
            Text("\(days) day streak! Keep it going")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.textPrimary)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(
            Capsule().fill(Color.surfaceElevated)
                .shadow(color: .black.opacity(0.12), radius: 8, y: 4)
        )
        .accessibilityLabel("\(days) day logging streak milestone")
    }
}

// T-08: First-log micro-celebration — shown exactly once after the user's first ever food log.
private struct FirstLogCelebrationToast: View {
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "star.fill")
                .foregroundStyle(.yellow)
            Text("You logged your first meal!")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.textPrimary)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(
            Capsule().fill(Color.surfaceElevated)
                .shadow(color: .black.opacity(0.12), radius: 8, y: 4)
        )
        .onTapGesture { onDismiss() }
        .accessibilityLabel("You logged your first meal")
    }
}

