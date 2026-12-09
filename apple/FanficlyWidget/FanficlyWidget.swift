import WidgetKit
import SwiftUI

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> SimpleEntry {
        SimpleEntry(date: Date(), storyTitle: "A Coffee Shop Tale", author: "yennster", progress: 0.35)
    }

    func getSnapshot(in context: Context, completion: @escaping (SimpleEntry) -> ()) {
        let entry = loadLastReadEntry()
        completion(entry)
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> ()) {
        let entry = loadLastReadEntry()
        let timeline = Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(15 * 60)))
        completion(timeline)
    }
    
    private func loadLastReadEntry() -> SimpleEntry {
        guard let progress = WidgetProgressStore.load() else {
            return SimpleEntry(date: Date(), storyTitle: "No Recent Story", author: "Open the app to read", progress: 0.0)
        }
        return SimpleEntry(
            date: Date(),
            storyTitle: progress.title,
            author: progress.author,
            progress: progress.clampedProgress,
            chapter: progress.chapter,
            paragraph: progress.paragraph,
            storyId: progress.id
        )
    }
}

struct SimpleEntry: TimelineEntry {
    let date: Date
    let storyTitle: String
    let author: String
    let progress: Double
    var chapter: Int? = nil
    var paragraph: Int? = nil
    var storyId: Int? = nil
}

struct FanficlyWidgetEntryView : View {
    @Environment(\.widgetFamily) private var family
    var entry: Provider.Entry

    var body: some View {
        switch family {
        case .accessoryCircular:
            LastReadCircularView(entry: entry)
                .widgetURL(resumeURL)
        case .accessoryRectangular:
            LastReadRectangularView(entry: entry)
                .widgetURL(resumeURL)
        default:
            homeScreenBody
        }
    }

    private var homeScreenBody: some View {
        ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: isSmall ? 8 : 9) {
                HStack(spacing: 8) {
                    AppBookIcon()
                        .frame(width: isSmall ? 28 : 30, height: isSmall ? 28 : 30)

                    if !isSmall {
                        Text("Fanficly")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white.opacity(0.72))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }

                    Spacer(minLength: 6)

                    if entry.storyId != nil && (!isSmall || entry.progress > 0) {
                        Text("\(Int((entry.progress * 100).rounded()))%")
                            .font(.system(size: isSmall ? 11 : 12, weight: .heavy))
                            .foregroundStyle(.white.opacity(0.86))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .frame(minWidth: isSmall ? 38 : 42)
                            .padding(.horizontal, isSmall ? 6 : 8)
                            .padding(.vertical, isSmall ? 5 : 4)
                            .background(.white.opacity(0.11), in: Capsule())
                    }
                }

                VStack(alignment: .leading, spacing: isSmall ? 3 : 4) {
                    Text(entry.storyTitle)
                        .font((isSmall ? Font.headline : Font.title3).weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(isSmall ? 2 : 1)
                        .minimumScaleFactor(0.82)

                    Text(entry.author)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                }
                // StandBy shows home-screen widgets on a locked iPhone.
                .privacySensitive(entry.storyId != nil)

                Spacer(minLength: 4)

                if entry.storyId != nil {
                    VStack(alignment: .leading, spacing: isSmall ? 5 : 6) {
                        Text("Continue reading")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.72))
                        WidgetProgressBar(value: entry.progress)
                    }
                } else {
                    Text("Open the app to start")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.62))
                }
            }
        }
        .padding(isSmall ? 12 : 14)
        // One VoiceOver sentence — the widget is a single tap target.
        .accessibilityElement(children: .combine)
        .containerBackground(for: .widget) {
            WidgetGlassBackground()
        }
        .widgetURL(resumeURL)
    }

    private var isSmall: Bool {
        family == .systemSmall
    }

    private var resumeURL: URL? {
        guard let storyId = entry.storyId else { return nil }
        var components = URLComponents()
        components.scheme = "fanficly"
        components.host = "resume"
        components.path = "/\(storyId)"

        var queryItems: [URLQueryItem] = []
        if let chapter = entry.chapter {
            queryItems.append(URLQueryItem(name: "chapter", value: "\(chapter)"))
        }
        if let paragraph = entry.paragraph {
            queryItems.append(URLQueryItem(name: "paragraph", value: "\(paragraph)"))
        }
        components.queryItems = queryItems.isEmpty ? nil : queryItems
        return components.url
    }
}

// MARK: - Lock-screen families (iPhone and iPad)

/// Lock-screen ring: progress around the percent read, or a book glyph when
/// there's no story yet. The system tints and blurs lock-screen widgets, so
/// this sticks to template colors. It shows no title, so VoiceOver doesn't
/// speak one either: the ring is on screen while the phone is locked.
private struct LastReadCircularView: View {
    let entry: SimpleEntry

    var body: some View {
        Group {
            if entry.storyId != nil {
                // The capacity style draws only the value label inside the ring.
                Gauge(value: min(max(entry.progress, 0), 1)) {
                    EmptyView()
                } currentValueLabel: {
                    Text("\(lastReadPercent(entry))%")
                        .minimumScaleFactor(0.6)
                }
                .gaugeStyle(.accessoryCircularCapacity)
            } else {
                Image(systemName: "book.closed.fill")
                    .font(.title2)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(lastReadRingAccessibilityLabel(entry))
        .containerBackground(for: .widget) {
            AccessoryWidgetBackground()
        }
    }
}

/// Lock-screen card: title, author and a progress bar with the percent. The
/// title and author are redacted while the device is locked.
private struct LastReadRectangularView: View {
    @Environment(\.redactionReasons) private var redactionReasons
    let entry: SimpleEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(entry.storyTitle, systemImage: "book.fill")
                .font(.headline)
                .widgetAccentable()
                .lineLimit(1)
                .privacySensitive(entry.storyId != nil)
            Text(entry.author)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .privacySensitive(entry.storyId != nil)
            if entry.storyId != nil {
                Gauge(value: min(max(entry.progress, 0), 1)) {
                    EmptyView()
                } currentValueLabel: {
                    Text("\(lastReadPercent(entry))%")
                }
                .gaugeStyle(.accessoryLinearCapacity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(lastReadAccessibilityLabel(entry, hidingStory: redactionReasons.contains(.privacy)))
        .containerBackground(for: .widget) {
            Color.clear
        }
    }
}

/// One VoiceOver sentence for the lock-screen card, like the home-screen
/// widget's combined element. It leaves out the story while the card's text
/// is redacted (a locked device).
private func lastReadAccessibilityLabel(_ entry: SimpleEntry, hidingStory: Bool) -> String {
    guard entry.storyId != nil else { return "\(entry.storyTitle). \(entry.author)" }
    if hidingStory { return lastReadRingAccessibilityLabel(entry) }
    return "Continue reading \(entry.storyTitle) by \(entry.author), \(lastReadPercent(entry)) percent read"
}

/// The ring's VoiceOver sentence: what it shows, never the title.
private func lastReadRingAccessibilityLabel(_ entry: SimpleEntry) -> String {
    guard entry.storyId != nil else { return "\(entry.storyTitle). \(entry.author)" }
    return "Continue reading, \(lastReadPercent(entry)) percent read"
}

private func lastReadPercent(_ entry: SimpleEntry) -> Int {
    Int((min(max(entry.progress, 0), 1) * 100).rounded())
}

private struct WidgetProgressBar: View {
    let value: Double

    var body: some View {
        GeometryReader { geometry in
            let clamped = min(max(value, 0), 1)
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(.white.opacity(0.14))
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.49, green: 0.42, blue: 0.96),
                                Color(red: 0.74, green: 0.60, blue: 1.0)
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: geometry.size.width * clamped)
                    .shadow(color: Color(red: 0.49, green: 0.42, blue: 0.96).opacity(0.30), radius: 6, y: 1)
            }
        }
        .frame(height: 5)
        .accessibilityLabel("Reading progress")
        .accessibilityValue("\(Int(min(max(value, 0), 1) * 100)) percent")
    }
}

/// The app icon itself, not a redrawn approximation: `AppIconMark` holds
/// copies of the AppIcon PNGs that `bin/make-icon.swift` writes (re-run it
/// after any icon change). Dark home screens pick the dark variant through the
/// asset's appearance; tinted/clear ones get the tinted variant, which the
/// system colors the way it colors the tinted app icon.
private struct AppBookIcon: View {
    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        icon
            .clipShape(AppIconShape())
            .accessibilityHidden(true) // decorative logo
    }

    @ViewBuilder
    private var icon: some View {
        if #available(iOS 18.0, *), renderingMode == .accented {
            Image("AppIconMarkTinted")
                .resizable()
                .widgetAccentedRenderingMode(.accentedDesaturated)
                .scaledToFit()
        } else {
            Image("AppIconMark")
                .resizable()
                .scaledToFit()
        }
    }
}

/// The home-screen icon outline: a continuous-corner square at iOS's ~22.4%
/// corner radius.
private struct AppIconShape: Shape {
    func path(in rect: CGRect) -> Path {
        Path(roundedRect: rect, cornerRadius: min(rect.width, rect.height) * 0.2237, style: .continuous)
    }
}

private struct WidgetGlassBackground: View {
    var body: some View {
        ZStack {
            // Deep indigo base gradient (matching the app icon)
            LinearGradient(
                colors: [
                    Color(red: 0.16, green: 0.12, blue: 0.40),
                    Color(red: 0.28, green: 0.22, blue: 0.60)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            // Subtle bright violet glow in the top-leading corner
            RadialGradient(
                colors: [
                    Color(red: 0.62, green: 0.50, blue: 1.0).opacity(0.25),
                    .clear
                ],
                center: .topLeading,
                startRadius: 0,
                endRadius: 120
            )

            // Subtle vertical highlight to give it depth
            LinearGradient(
                colors: [
                    .white.opacity(0.12),
                    .clear,
                    .black.opacity(0.15)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }
}

struct StreakEntry: TimelineEntry {
    let date: Date
    let streak: Int
    let activityDates: [String]
    /// Settings → Reading Stats is off: the streak isn't counting.
    var isPaused = false
}

struct StreakProvider: TimelineProvider {
    func placeholder(in context: Context) -> StreakEntry {
        // Five days running up to today, so the gallery's dots match "5 Days".
        let now = Date()
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.timeZone = TimeZone.current
        let dates = (0..<5).compactMap { Calendar.current.date(byAdding: .day, value: -$0, to: now) }.map(formatter.string(from:))
        return StreakEntry(date: now, streak: 5, activityDates: dates)
    }

    func getSnapshot(in context: Context, completion: @escaping (StreakEntry) -> ()) {
        let info = StreakStore.loadStreakInfo()
        completion(StreakEntry(date: Date(), streak: info.currentStreak, activityDates: info.activityDates,
                               isPaused: StreakStore.isPaused()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<StreakEntry>) -> ()) {
        let now = Date()
        let info = StreakStore.loadStreakInfo(relativeTo: now)
        let paused = StreakStore.isPaused()
        let entry = StreakEntry(date: now, streak: info.currentStreak, activityDates: info.activityDates, isPaused: paused)
        // A second entry at the next local midnight, so "today" moves on and a
        // lapsed streak drops to 0 on time even if WidgetKit's reload budget
        // delays the 15-minute refresh.
        let midnight = StreakStore.nextMidnight(after: now)
        let midnightEntry = StreakEntry(
            date: midnight,
            streak: StreakStore.calculateStreak(from: info.activityDates, relativeTo: midnight),
            activityDates: info.activityDates,
            isPaused: paused
        )
        let timeline = Timeline(entries: [entry, midnightEntry], policy: .after(now.addingTimeInterval(15 * 60)))
        completion(timeline)
    }
}

struct StreakWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    var entry: StreakProvider.Entry

    var body: some View {
        VStack(alignment: .leading, spacing: isSmall ? 8 : 2) {
            // Header Row (Matches Recently Read widget structure)
            HStack(spacing: 8) {
                AppBookIcon()
                    .frame(width: isSmall ? 28 : 30, height: isSmall ? 28 : 30)

                if !isSmall {
                    Text("Fanficly")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white.opacity(0.72))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }

                Spacer(minLength: 6)

                // Capsule Badge (Matches Recently Read percentage badge style)
                Text("Streak")
                    .font(.system(size: isSmall ? 10 : 12, weight: .heavy))
                    .foregroundStyle(.white.opacity(0.86))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(minWidth: isSmall ? 38 : 42)
                    .padding(.horizontal, isSmall ? 6 : 8)
                    .padding(.vertical, isSmall ? 5 : 4)
                    .background(.white.opacity(0.11), in: Capsule())
            }

            // Middle Section: Streak Count & Title (Matches Title & Author structure)
            VStack(alignment: .leading, spacing: isSmall ? 3 : 0) {
                Text(entry.isPaused ? "Paused" : "\(entry.streak) \(entry.streak == 1 ? "Day" : "Days")")
                    .font((isSmall ? Font.headline : Font.title3).weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)

                Text("Reading Streak")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)
            }

            // Reading Stats turned off in the app's Settings: the streak
            // doesn't count, so no week of dots either.
            if entry.isPaused {
                Spacer(minLength: isSmall ? 4 : 2)
                Text("Reading stats are off in Settings")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.72))
                    .lineLimit(2)
            } else {

            Spacer(minLength: isSmall ? 4 : 2)

            // Bottom Section: Weekly Progress Dots (Matches Continue Reading & Progress Bar structure)
            VStack(alignment: .leading, spacing: isSmall ? 5 : 2) {
                let days = StreakStore.getLast7DaysActivity(from: entry.activityDates, relativeTo: entry.date)
                let readCount = days.filter(\.isRead).count
                
                HStack {
                    Text("Last 7 days")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.72))
                    
                    if !isSmall {
                        Spacer()
                        Text("Read \(readCount) of 7 days")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.55))
                    }
                }
                
                HStack(spacing: isSmall ? 4 : 6) {
                    ForEach(days) { day in
                        VStack(spacing: isSmall ? 4 : 2) {
                            Text(day.name)
                                .font(.system(size: isSmall ? 8 : 10, weight: .bold))
                                .foregroundStyle(day.isToday ? .white : .white.opacity(0.5))
                            
                            ZStack {
                                if day.isRead {
                                    Circle()
                                        .fill(
                                            LinearGradient(
                                                colors: [
                                                    Color(red: 0.74, green: 0.60, blue: 1.0),
                                                    Color(red: 0.49, green: 0.42, blue: 0.96)
                                                ],
                                                startPoint: .top,
                                                endPoint: .bottom
                                            )
                                        )
                                        .frame(width: isSmall ? 11 : 14, height: isSmall ? 11 : 14)
                                    
                                    Image(systemName: "checkmark")
                                        .font(.system(size: isSmall ? 5 : 7, weight: .black))
                                        .foregroundStyle(.white)
                                } else {
                                    Circle()
                                        .stroke(.white.opacity(0.25), lineWidth: 1.2)
                                        .frame(width: isSmall ? 11 : 14, height: isSmall ? 11 : 14)
                                }
                                
                                if day.isToday {
                                    Circle()
                                        .stroke(.white, lineWidth: 1.5)
                                        .frame(width: isSmall ? 15 : 18, height: isSmall ? 15 : 18)
                                }
                            }
                            .frame(width: isSmall ? 15 : 18, height: isSmall ? 15 : 18)
                        }
                        .frame(maxWidth: .infinity)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(dayAccessibilityLabel(for: day))
                    }
                }
                .padding(.vertical, isSmall ? 4 : 3)
                .padding(.horizontal, isSmall ? 4 : 8)
                .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: isSmall ? 8 : 10))
            }
            }
        }
        .padding(.horizontal, isSmall ? 12 : 14)
        .padding(.vertical, isSmall ? 12 : 14)
        // One VoiceOver sentence — the widget is a single tap target.
        .accessibilityElement(children: .combine)
        .containerBackground(for: .widget) {
            WidgetGlassBackground()
        }
    }

    private var isSmall: Bool {
        family == .systemSmall
    }

    /// Full weekday name for VoiceOver — the one-letter labels are ambiguous.
    /// The dots are the last seven days, ending today (see `getLast7DaysActivity`).
    private func dayAccessibilityLabel(for day: WeekdayActivity) -> String {
        var label = "\(day.fullName), \(day.isRead ? "read" : "not read")"
        if day.isToday { label += ", today" }
        return label
    }
}

struct StreakWidget: Widget {
    let kind: String = "FanficlyStreakWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: StreakProvider()) { entry in
            StreakWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("Reading Streak")
        .description("Track your daily reading streak and recent history.")
        .supportedFamilies([.systemSmall, .systemMedium])
        .contentMarginsDisabled()
    }
}

struct FanficlyWidget: Widget {
    let kind: String = "FanficlyWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: Provider()) { entry in
            FanficlyWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("Recently Read")
        .description("Track your reading progress on Fanficly.")
        // The accessory families are the iPhone and iPad lock screen. The Mac
        // has no lock screen, so they never show there (roadmap RM-004).
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular])
        .contentMarginsDisabled()
    }
}

#Preview("Lock screen, circular", as: .accessoryCircular) {
    FanficlyWidget()
} timeline: {
    SimpleEntry(date: .now, storyTitle: "A Coffee Shop Tale", author: "yennster", progress: 0.35, chapter: 3, paragraph: 12, storyId: 12345)
    SimpleEntry(date: .now, storyTitle: "No Recent Story", author: "Open the app to read", progress: 0)
}

#Preview("Lock screen, rectangular", as: .accessoryRectangular) {
    FanficlyWidget()
} timeline: {
    SimpleEntry(date: .now, storyTitle: "A Coffee Shop Tale", author: "yennster", progress: 0.35, chapter: 3, paragraph: 12, storyId: 12345)
    SimpleEntry(date: .now, storyTitle: "No Recent Story", author: "Open the app to read", progress: 0)
}

// MARK: - Subscriptions Tracker & Update Alert Widget

struct SubscriptionsEntry: TimelineEntry {
    let date: Date
    let updates: [WidgetSubscriptionUpdate]
}

struct SubscriptionsProvider: TimelineProvider {
    func placeholder(in context: Context) -> SubscriptionsEntry {
        SubscriptionsEntry(date: Date(), updates: [
            WidgetSubscriptionUpdate(workId: 101, title: "A Coffee Shop Story", author: "AuthorA", chapterCount: 15, isFollowed: true, updatedAt: Date()),
            WidgetSubscriptionUpdate(workId: 102, title: "Space Adventures", author: "AuthorB", chapterCount: 8, isFollowed: false, updatedAt: Date().addingTimeInterval(-3600))
        ])
    }

    func getSnapshot(in context: Context, completion: @escaping (SubscriptionsEntry) -> ()) {
        let list = WidgetDataStore.loadLocalSubscriptions()
        completion(SubscriptionsEntry(date: Date(), updates: list))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SubscriptionsEntry>) -> ()) {
        let list = WidgetDataStore.loadLocalSubscriptions()
        let entry = SubscriptionsEntry(date: Date(), updates: list)
        let timeline = Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(15 * 60)))
        completion(timeline)
    }
}

struct SubscriptionsWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    var entry: SubscriptionsProvider.Entry

    var body: some View {
        let isSmall = family == .systemSmall
        let updates = entry.updates
        
        VStack(alignment: .leading, spacing: isSmall ? 8 : 9) {
            // Header Row
            HStack(spacing: 8) {
                AppBookIcon()
                    .frame(width: isSmall ? 28 : 30, height: isSmall ? 28 : 30)

                if !isSmall {
                    Text("Fanficly")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white.opacity(0.72))
                }

                Spacer()

                Text("Updates")
                    .font(.system(size: isSmall ? 9 : 11, weight: .heavy))
                    .foregroundStyle(.white.opacity(0.86))
                    .padding(.horizontal, isSmall ? 6 : 8)
                    .padding(.vertical, isSmall ? 5 : 4)
                    .background(.white.opacity(0.11), in: Capsule())
            }

            // Middle Section
            if updates.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text("No Updates")
                        .font((isSmall ? Font.headline : Font.title3).weight(.semibold))
                        .foregroundStyle(.white)
                    Text("Everything is read")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.55))
                }
                Spacer()
            } else {
                let first = updates[0]
                if isSmall {
                    Link(destination: URL(string: "fanficly://resume/\(first.workId)")!) {
                        VStack(alignment: .leading, spacing: 2) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(first.title)
                                    .font(.headline.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                
                                Text("By \(first.author)")
                                    .font(.caption2)
                                    .foregroundStyle(.white.opacity(0.55))
                                    .lineLimit(1)
                            }
                            .privacySensitive()
                            Spacer(minLength: 4)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(updates.count) \(updates.count == 1 ? "Update" : "Updates")")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.white.opacity(0.72))
                                Text("Last: Ch \(first.chapterCount)")
                                    .font(.system(size: 9))
                                    .foregroundStyle(.white.opacity(0.55))
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityElement(children: .combine)
                    }
                } else {
                    // Medium Family lists top 3 updates
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(updates.prefix(3), id: \.workId) { sub in
                            Link(destination: URL(string: "fanficly://resume/\(sub.workId)")!) {
                                HStack(spacing: 8) {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(sub.title)
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(.white)
                                            .lineLimit(1)
                                        Text(sub.author)
                                            .font(.system(size: 11))
                                            .foregroundStyle(.white.opacity(0.55))
                                            .lineLimit(1)
                                    }
                                    .privacySensitive()
                                    Spacer()
                                    Text("Ch \(sub.chapterCount)")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(.white.opacity(0.72))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 3)
                                        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                                }
                                .accessibilityElement(children: .combine)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                    .padding(.horizontal, 6)
                    .background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
                }
            }
        }
        .padding(isSmall ? 12 : 14)
        // No container-level combine here: each update row is its own Link, and
        // combining would hide those from VoiceOver. The rows combine themselves.
        .containerBackground(for: .widget) {
            WidgetGlassBackground()
        }
    }
}

struct SubscriptionsWidget: Widget {
    let kind: String = WidgetDataStore.subscriptionsWidgetKind

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: SubscriptionsProvider()) { entry in
            SubscriptionsWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("Subscriptions")
        .description("Track updates on your followed fanfics.")
        .supportedFamilies([.systemSmall, .systemMedium])
        .contentMarginsDisabled()
    }
}

// MARK: - Custom Folder Quick-Link Widget

struct FolderShortcutEntry: TimelineEntry {
    let date: Date
    let folders: [WidgetFolderShortcut]
}

struct FolderShortcutProvider: TimelineProvider {
    func placeholder(in context: Context) -> FolderShortcutEntry {
        FolderShortcutEntry(date: Date(), folders: [
            WidgetFolderShortcut(name: "To Read", workCount: 15),
            WidgetFolderShortcut(name: "Favorites", workCount: 8),
            WidgetFolderShortcut(name: "Completed", workCount: 42)
        ])
    }

    func getSnapshot(in context: Context, completion: @escaping (FolderShortcutEntry) -> ()) {
        let list = WidgetDataStore.loadLocalFolders()
        completion(FolderShortcutEntry(date: Date(), folders: list))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<FolderShortcutEntry>) -> ()) {
        let list = WidgetDataStore.loadLocalFolders()
        let entry = FolderShortcutEntry(date: Date(), folders: list)
        let timeline = Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(15 * 60)))
        completion(timeline)
    }
}

struct FolderShortcutWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    var entry: FolderShortcutProvider.Entry

    var body: some View {
        let isSmall = family == .systemSmall
        let folders = entry.folders
        
        VStack(alignment: .leading, spacing: isSmall ? 8 : 9) {
            // Header Row
            HStack(spacing: 8) {
                AppBookIcon()
                    .frame(width: isSmall ? 28 : 30, height: isSmall ? 28 : 30)

                if !isSmall {
                    Text("Fanficly")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white.opacity(0.72))
                }

                Spacer()

                Text("Folders")
                    .font(.system(size: isSmall ? 9 : 11, weight: .heavy))
                    .foregroundStyle(.white.opacity(0.86))
                    .padding(.horizontal, isSmall ? 6 : 8)
                    .padding(.vertical, isSmall ? 5 : 4)
                    .background(.white.opacity(0.11), in: Capsule())
            }

            // Middle Section
            if folders.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text("No Folders")
                        .font((isSmall ? Font.headline : Font.title3).weight(.semibold))
                        .foregroundStyle(.white)
                    Text("Organize works in app")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.55))
                }
                Spacer()
            } else {
                let first = folders[0]
                if isSmall {
                    Link(destination: URL(string: "fanficly://library?folder=\(first.name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")")!) {
                        VStack(alignment: .leading, spacing: 2) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(first.name)
                                    .font(.headline.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                    .privacySensitive()
                                
                                Text("Library Folder")
                                    .font(.caption2)
                                    .foregroundStyle(.white.opacity(0.55))
                                    .lineLimit(1)
                            }
                            
                            Spacer(minLength: 4)
                            
                            HStack(alignment: .firstTextBaseline, spacing: 4) {
                                Text("\(first.workCount)")
                                    .font(.system(size: 32, weight: .bold))
                                    .foregroundStyle(.white)
                                Text(first.workCount == 1 ? "story" : "stories")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.white.opacity(0.55))
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityElement(children: .combine)
                    }
                } else {
                    // Medium Family lists top 3 folders
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(folders.prefix(3), id: \.name) { folder in
                            Link(destination: URL(string: "fanficly://library?folder=\(folder.name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")")!) {
                                HStack {
                                    Image(systemName: "folder")
                                        .font(.system(size: 12))
                                        .foregroundStyle(.white.opacity(0.55))
                                    
                                    Text(folder.name)
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                        .privacySensitive()
                                    Spacer()
                                    Text("\(folder.workCount) \(folder.workCount == 1 ? "story" : "stories")")
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundStyle(.white.opacity(0.55))
                                }
                                .accessibilityElement(children: .combine)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                    .padding(.horizontal, 8)
                    .background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
                }
            }
        }
        .padding(isSmall ? 12 : 14)
        // No container-level combine here: each folder row is its own Link, and
        // combining would hide those from VoiceOver. The rows combine themselves.
        .containerBackground(for: .widget) {
            WidgetGlassBackground()
        }
    }
}

struct FolderShortcutWidget: Widget {
    let kind: String = WidgetDataStore.folderShortcutWidgetKind

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: FolderShortcutProvider()) { entry in
            FolderShortcutWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("Folder Shortcuts")
        .description("View and access your custom library folders.")
        .supportedFamilies([.systemSmall, .systemMedium])
        .contentMarginsDisabled()
    }
}

// MARK: - Saved Searches / Fandom Shortcut Widget

struct SavedSearchesEntry: TimelineEntry {
    let date: Date
    let searches: [WidgetSavedSearch]
}

struct SavedSearchesProvider: TimelineProvider {
    func placeholder(in context: Context) -> SavedSearchesEntry {
        SavedSearchesEntry(date: Date(), searches: [
            WidgetSavedSearch(name: "Hermione/Draco", query: "Hermione/Draco", isFilter: false),
            WidgetSavedSearch(name: "MCU Stars", query: "{\"fandoms\":[\"Marvel\"]}", isFilter: true)
        ])
    }

    func getSnapshot(in context: Context, completion: @escaping (SavedSearchesEntry) -> ()) {
        let list = WidgetDataStore.loadLocalSavedSearches()
        completion(SavedSearchesEntry(date: Date(), searches: list))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SavedSearchesEntry>) -> ()) {
        let list = WidgetDataStore.loadLocalSavedSearches()
        let entry = SavedSearchesEntry(date: Date(), searches: list)
        let timeline = Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(15 * 60)))
        completion(timeline)
    }
}

struct SavedSearchesWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    var entry: SavedSearchesProvider.Entry

    var body: some View {
        let isSmall = family == .systemSmall
        let searches = entry.searches
        
        VStack(alignment: .leading, spacing: isSmall ? 8 : 9) {
            // Header Row
            HStack(spacing: 8) {
                AppBookIcon()
                    .frame(width: isSmall ? 28 : 30, height: isSmall ? 28 : 30)

                if !isSmall {
                    Text("Fanficly")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white.opacity(0.72))
                }

                Spacer()

                Text("Searches")
                    .font(.system(size: isSmall ? 9 : 11, weight: .heavy))
                    .foregroundStyle(.white.opacity(0.86))
                    .padding(.horizontal, isSmall ? 6 : 8)
                    .padding(.vertical, isSmall ? 5 : 4)
                    .background(.white.opacity(0.11), in: Capsule())
            }

            // Middle Section
            if searches.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text("No Searches")
                        .font((isSmall ? Font.headline : Font.title3).weight(.semibold))
                        .foregroundStyle(.white)
                    Text("Save search queries in app")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.55))
                }
                Spacer()
            } else {
                let first = searches[0]
                let destURL = first.searchURL ?? URL(string: "fanficly://search")!
                if isSmall {
                    Link(destination: destURL) {
                        VStack(alignment: .leading, spacing: 2) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(first.name)
                                    .font(.headline.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                    .privacySensitive()
                                
                                Text(first.isFilter ? "Saved Filter" : "Saved Search")
                                    .font(.caption2)
                                    .foregroundStyle(.white.opacity(0.55))
                                    .lineLimit(1)
                            }
                            
                            Spacer(minLength: 4)
                            
                            HStack(spacing: 5) {
                                Image(systemName: "magnifyingglass")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(.white.opacity(0.72))
                                Text("Run Search")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.white.opacity(0.86))
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(.white.opacity(0.12), in: Capsule())
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityElement(children: .combine)
                    }
                } else {
                    // Medium Family lists top 3 searches
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(searches.prefix(3), id: \.name) { item in
                            let itemURL = item.searchURL ?? URL(string: "fanficly://search")!
                            Link(destination: itemURL) {
                                HStack {
                                    Image(systemName: "magnifyingglass")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(.white.opacity(0.55))
                                    
                                    Text(item.name)
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                        .privacySensitive()
                                    Spacer()
                                    
                                    Text(item.isFilter ? "Filter" : "Search")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(.white.opacity(0.55))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(.white.opacity(0.08), in: Capsule())
                                }
                                .accessibilityElement(children: .combine)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                    .padding(.horizontal, 8)
                    .background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
                }
            }
        }
        .padding(isSmall ? 12 : 14)
        // No container-level combine here: each search row is its own Link, and
        // combining would hide those from VoiceOver. The rows combine themselves.
        .containerBackground(for: .widget) {
            WidgetGlassBackground()
        }
    }
}

struct SavedSearchesWidget: Widget {
    let kind: String = WidgetDataStore.savedSearchesWidgetKind

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: SavedSearchesProvider()) { entry in
            SavedSearchesWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("Saved Searches")
        .description("Quickly run your saved search and filter terms.")
        .supportedFamilies([.systemSmall, .systemMedium])
        .contentMarginsDisabled()
    }
}

// MARK: - Random recommendation / "To Read" Pile Widget

struct RecommendationEntry: TimelineEntry {
    let date: Date
    let rec: WidgetRecommendation?
}

struct RecommendationProvider: TimelineProvider {
    func placeholder(in context: Context) -> RecommendationEntry {
        RecommendationEntry(date: Date(), rec: WidgetRecommendation(
            workId: 201,
            title: "A Magnificent Tale of Stars",
            author: "Acura",
            summary: "An epic adventure in a galaxy far away, exploring relationships and new worlds. Highly rated by the community.",
            tags: ["Action", "Sci-Fi", "FandomA"]
        ))
    }

    func getSnapshot(in context: Context, completion: @escaping (RecommendationEntry) -> ()) {
        let list = WidgetDataStore.loadLocalRecommendations()
        completion(RecommendationEntry(date: Date(), rec: list.first))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<RecommendationEntry>) -> ()) {
        let list = WidgetDataStore.loadLocalRecommendations()
        let recommendation = list.randomElement()
        let entry = RecommendationEntry(date: Date(), rec: recommendation)
        let timeline = Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(30 * 60)))
        completion(timeline)
    }
}

struct RecommendationWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    var entry: RecommendationProvider.Entry

    var body: some View {
        let isSmall = family == .systemSmall
        
        VStack(alignment: .leading, spacing: isSmall ? 8 : 4) {
            // Header Row
            HStack(spacing: 8) {
                AppBookIcon()
                    .frame(width: isSmall ? 28 : 30, height: isSmall ? 28 : 30)

                if !isSmall {
                    Text("Fanficly")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white.opacity(0.72))
                }

                Spacer()

                Text("For You")
                    .font(.system(size: isSmall ? 9 : 11, weight: .heavy))
                    .foregroundStyle(.white.opacity(0.86))
                    .padding(.horizontal, isSmall ? 6 : 8)
                    .padding(.vertical, isSmall ? 5 : 4)
                    .background(.white.opacity(0.11), in: Capsule())
            }

            // Middle Section
            if let rec = entry.rec {
                Link(destination: URL(string: "fanficly://resume/\(rec.workId)")!) {
                    VStack(alignment: .leading, spacing: isSmall ? 4 : 4) {
                        VStack(alignment: .leading, spacing: isSmall ? 2 : 2) {
                            Text(rec.title)
                                .font(isSmall ? .system(size: 14, weight: .semibold) : .system(size: 16, weight: .semibold))
                                .foregroundStyle(.white)
                                .lineLimit(isSmall ? 2 : 1)
                                .minimumScaleFactor(0.82)
                            
                            Text(rec.author)
                                .font(isSmall ? .caption : .system(size: 13))
                                .foregroundStyle(.white.opacity(0.55))
                                .lineLimit(1)
                        }
                        .privacySensitive()
                        
                        if isSmall {
                            Spacer(minLength: 0)
                            
                            HStack(spacing: 4) {
                                Image(systemName: "book.fill")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.white.opacity(0.6))
                                Text("Random Rec")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.white.opacity(0.72))
                            }
                        } else {
                            Spacer(minLength: 0)
                            
                            VStack(alignment: .leading, spacing: 4) {
                                Text(rec.summary)
                                    .font(.caption2)
                                    .foregroundStyle(.white.opacity(0.72))
                                    .lineLimit(2)
                                    .layoutPriority(1)
                                
                                if let tag = rec.tags.first {
                                    Text(tag)
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(.white.opacity(0.86))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(.white.opacity(0.11), in: Capsule())
                                }
                            }
                            .privacySensitive()
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                }
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text("No Starred Works")
                        .font((isSmall ? Font.headline : Font.title3).weight(.semibold))
                        .foregroundStyle(.white)
                    Text("Star works to get recs")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.55))
                }
                Spacer()
            }
        }
        .padding(isSmall ? 12 : 14)
        // No container-level combine: the rec is a Link, and combining would
        // hide it from VoiceOver. The Link content combines itself.
        .containerBackground(for: .widget) {
            WidgetGlassBackground()
        }
    }
}

struct RecommendationWidget: Widget {
    let kind: String = WidgetDataStore.recommendationWidgetKind

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: RecommendationProvider()) { entry in
            RecommendationWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("Recommendation")
        .description("Spotlights a starred or unread story from your library.")
        .supportedFamilies([.systemSmall, .systemMedium])
        .contentMarginsDisabled()
    }
}

@main
struct FanficlyWidgetsBundle: WidgetBundle {
    var body: some Widget {
        FanficlyWidget()
        StreakWidget()
        SubscriptionsWidget()
        FolderShortcutWidget()
        SavedSearchesWidget()
        RecommendationWidget()
    }
}

// MARK: - Locked previews

// Story titles, authors, summaries, tags, folder names and saved-search names
// are `.privacySensitive()`: WidgetKit redacts them on the lock screen and in
// StandBy (home-screen widgets on a locked, charging iPhone) while the device
// is locked (#141). Counts, percents, streaks and labels stay readable. These
// previews show that locked state for every widget and family; a privacy
// redaction is how a preview asks for it.

#if DEBUG
private extension View {
    func lockedPreview(_ family: WidgetFamily, _ name: String) -> some View {
        redacted(reason: .privacy)
            .previewContext(WidgetPreviewContext(family: family))
            .previewDisplayName("Locked: \(name)")
    }
}

struct LockedWidgetPreviews: PreviewProvider {
    static let lastRead = SimpleEntry(date: .now, storyTitle: "A Coffee Shop Tale", author: "yennster", progress: 0.35, chapter: 3, paragraph: 12, storyId: 12345)
    static let streak = StreakEntry(date: .now, streak: 5, activityDates: [])
    static let subscriptions = SubscriptionsEntry(date: .now, updates: [
        WidgetSubscriptionUpdate(workId: 101, title: "A Coffee Shop Story", author: "AuthorA", chapterCount: 15, isFollowed: true, updatedAt: .now),
        WidgetSubscriptionUpdate(workId: 102, title: "Space Adventures", author: "AuthorB", chapterCount: 8, isFollowed: false, updatedAt: .now)
    ])
    static let folders = FolderShortcutEntry(date: .now, folders: [
        WidgetFolderShortcut(name: "To Read", workCount: 15),
        WidgetFolderShortcut(name: "Favorites", workCount: 8)
    ])
    static let searches = SavedSearchesEntry(date: .now, searches: [
        WidgetSavedSearch(name: "Hermione/Draco", query: "Hermione/Draco", isFilter: false),
        WidgetSavedSearch(name: "MCU Stars", query: "{\"fandoms\":[\"Marvel\"]}", isFilter: true)
    ])
    static let recommendation = RecommendationEntry(date: .now, rec: WidgetRecommendation(
        workId: 201,
        title: "A Magnificent Tale of Stars",
        author: "Acura",
        summary: "An epic adventure in a galaxy far away, exploring relationships and new worlds.",
        tags: ["Action", "Sci-Fi"]
    ))

    static var previews: some View {
        Group {
            FanficlyWidgetEntryView(entry: lastRead).lockedPreview(.accessoryCircular, "Recently Read, circular")
            FanficlyWidgetEntryView(entry: lastRead).lockedPreview(.accessoryRectangular, "Recently Read, rectangular")
            FanficlyWidgetEntryView(entry: lastRead).lockedPreview(.systemSmall, "Recently Read, small")
            FanficlyWidgetEntryView(entry: lastRead).lockedPreview(.systemMedium, "Recently Read, medium")
            StreakWidgetEntryView(entry: streak).lockedPreview(.systemSmall, "Reading Streak, small")
            StreakWidgetEntryView(entry: streak).lockedPreview(.systemMedium, "Reading Streak, medium")
            SubscriptionsWidgetEntryView(entry: subscriptions).lockedPreview(.systemSmall, "Subscriptions, small")
            SubscriptionsWidgetEntryView(entry: subscriptions).lockedPreview(.systemMedium, "Subscriptions, medium")
            FolderShortcutWidgetEntryView(entry: folders).lockedPreview(.systemSmall, "Folder Shortcuts, small")
            FolderShortcutWidgetEntryView(entry: folders).lockedPreview(.systemMedium, "Folder Shortcuts, medium")
            SavedSearchesWidgetEntryView(entry: searches).lockedPreview(.systemSmall, "Saved Searches, small")
            SavedSearchesWidgetEntryView(entry: searches).lockedPreview(.systemMedium, "Saved Searches, medium")
            RecommendationWidgetEntryView(entry: recommendation).lockedPreview(.systemSmall, "Recommendation, small")
            RecommendationWidgetEntryView(entry: recommendation).lockedPreview(.systemMedium, "Recommendation, medium")
        }
    }
}
#endif
