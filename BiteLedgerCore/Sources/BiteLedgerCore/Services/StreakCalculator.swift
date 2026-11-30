import Foundation
import SwiftData

/// Single source of truth for the logging streak (used by TodayView and HistoryView).
///
/// ## Cache semantics
/// - `UserPreferences.streakCachedDate` — start of the most recent day **verified to
///   have at least one FoodLog**.
/// - `UserPreferences.cachedStreak` — consecutive logged days ending on (and including)
///   that day.
///
/// The cache is only trusted after a cheap consistency check (3 indexed COUNT
/// queries): the anchor day and the streak's first day have logs, and the day before
/// the first day does not. Caches written under older, different rules (e.g. a 0
/// written before today's first log, or an anchor day that never got a log) fail the
/// check and are recomputed instead of being trusted.
///
/// Today is "in progress": no logs yet today never breaks the streak.
public enum StreakCalculator {

    /// Returns the current streak and refreshes the cache on `prefs` (caller saves).
    @discardableResult
    public static func currentStreak(
        prefs: UserPreferences?,
        context: ModelContext,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> Int {
        let today = calendar.startOfDay(for: now)
        let yesterday = day(-1, from: today, calendar)

        func hasLogs(_ day: Date) -> Bool {
            let next = Self.day(1, from: day, calendar)
            let count = (try? context.fetchCount(
                FetchDescriptor<FoodLog>(predicate: #Predicate {
                    $0.timestamp >= day && $0.timestamp < next
                })
            )) ?? 0
            return count > 0
        }

        // Validate the cache before trusting it.
        var cache: (anchor: Date, value: Int)? = nil
        if let prefs, let cachedDate = prefs.streakCachedDate, prefs.cachedStreak > 0 {
            let anchor = calendar.startOfDay(for: cachedDate)
            let value = prefs.cachedStreak
            let start = day(-(value - 1), from: anchor, calendar)
            let beforeStart = day(-1, from: start, calendar)
            if anchor <= today, hasLogs(anchor), hasLogs(start), !hasLogs(beforeStart) {
                cache = (anchor, value)
            }
        }

        if let cache, cache.anchor == today {
            return cache.value
        }

        let todayLogged = hasLogs(today)
        var streak = todayLogged ? 1 : 0
        var checkDate = yesterday

        while true {
            if let cache, checkDate == cache.anchor {
                streak += cache.value
                break
            }
            guard hasLogs(checkDate) else { break }
            streak += 1
            checkDate = day(-1, from: checkDate, calendar)
        }

        if let prefs {
            if streak > 0 {
                prefs.cachedStreak = streak
                prefs.streakCachedDate = todayLogged ? today : yesterday
            } else {
                prefs.cachedStreak = 0
                prefs.streakCachedDate = nil
            }
        }
        return streak
    }

    /// Call when the first log of today is staged (before it's saved). Extends a cache
    /// anchored on yesterday by one day so the next `currentStreak` call is a fast path.
    /// Any other cache state is left alone for `currentStreak` to verify.
    public static func recordFirstLogToday(
        prefs: UserPreferences,
        now: Date = Date(),
        calendar: Calendar = .current
    ) {
        let today = calendar.startOfDay(for: now)
        guard let cachedDate = prefs.streakCachedDate, prefs.cachedStreak > 0 else { return }
        if calendar.startOfDay(for: cachedDate) == day(-1, from: today, calendar) {
            prefs.cachedStreak += 1
            prefs.streakCachedDate = today
        }
    }

    /// Call when today's last log is deleted. Rolls a cache anchored on today back to
    /// yesterday instead of discarding it (which would force a full backward walk).
    public static func recordTodayCleared(
        prefs: UserPreferences,
        now: Date = Date(),
        calendar: Calendar = .current
    ) {
        let today = calendar.startOfDay(for: now)
        guard let cachedDate = prefs.streakCachedDate,
              calendar.startOfDay(for: cachedDate) == today else { return }
        if prefs.cachedStreak > 1 {
            prefs.cachedStreak -= 1
            prefs.streakCachedDate = day(-1, from: today, calendar)
        } else {
            prefs.cachedStreak = 0
            prefs.streakCachedDate = nil
        }
    }

    private static func day(_ offset: Int, from date: Date, _ calendar: Calendar) -> Date {
        calendar.date(byAdding: .day, value: offset, to: date) ?? date
    }
}
