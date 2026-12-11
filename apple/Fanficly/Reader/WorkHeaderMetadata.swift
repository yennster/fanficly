import SwiftUI

struct WorkHeaderMetadata: View {
    @Environment(\.appAccent) private var accent
    let summary: AO3WorkSummary
    let foreground: Color
    @State private var showDetails = false

    /// An imported non-AO3 book's chips are its EPUB subjects, not AO3 tags,
    /// so they don't search AO3.
    private var tagsOpenWorks: Bool { !EPUBImport.isLocalWork(summary.id) }

    private var hasDetails: Bool {
        !summary.fandoms.isEmpty || !summary.relationships.isEmpty
            || !summary.characters.isEmpty || !summary.freeforms.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Always visible: rating, warnings, categories, stats.
            FlowLayout(spacing: 6, lineSpacing: 6) {
                RatingBadge(rating: summary.rating)
                ForEach(summary.warnings, id: \.self) { warning in
                    TagChip(text: warning, kind: .warning, opensWorks: tagsOpenWorks)
                        .blockTermMenu(.tag, warning)
                }
                ForEach(summary.categories, id: \.self) { category in
                    TagChip(text: category, kind: .category, opensWorks: tagsOpenWorks)
                        .blockTermMenu(.tag, category)
                }
            }

            StatsRow(summary: summary, foreground: foreground)

            ForEach(summary.series, id: \.seriesId) { part in
                SeriesPartRow(part: part)
            }

            // Collapsible: fandoms, relationships, characters, tags.
            if hasDetails {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { showDetails.toggle() }
                } label: {
                    HStack(spacing: 4) {
                        Text(showDetails ? "Hide tags & relationships" : "Tags & relationships")
                        Image(systemName: showDetails ? "chevron.up" : "chevron.down")
                            .font(.caption2)
                            .accessibilityHidden(true)
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(accent)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Shows the work's fandoms, relationships, characters, and tags.")

                if showDetails {
                    VStack(alignment: .leading, spacing: 10) {
                        if !summary.fandoms.isEmpty {
                            MetadataRow(label: "Fandom", values: summary.fandoms, kind: .fandom, opensWorks: tagsOpenWorks, foreground: foreground)
                        }
                        if !summary.relationships.isEmpty {
                            MetadataRow(label: "Relationship", values: summary.relationships, kind: .relationship, opensWorks: tagsOpenWorks, foreground: foreground)
                        }
                        if !summary.characters.isEmpty {
                            MetadataRow(label: "Characters", values: summary.characters, kind: .character, opensWorks: tagsOpenWorks, foreground: foreground)
                        }
                        if !summary.freeforms.isEmpty {
                            MetadataRow(label: "Tags", values: summary.freeforms, kind: .tag, opensWorks: tagsOpenWorks, foreground: foreground)
                        }
                    }
                    // A plain fade — no `.move`, which would slide the chips up
                    // over the chapter text mid-animation. `.clipped()` keeps the
                    // FlowLayout from drawing outside its bounds if it's briefly
                    // mis-sized (it gets proposed an unbounded width on insertion).
                    .transition(.opacity)
                    .clipped()
                }
            }
        }
    }
}

/// "Part 2 of <series> ›" (opens the series page) and, when there is one,
/// "Next in series" (opens the following work).
private struct SeriesPartRow: View {
    @Environment(\.appAccent) private var accent
    let part: AO3SeriesPart

    var body: some View {
        FlowLayout(spacing: 12, lineSpacing: 6) {
            NavigationLink(value: SeriesRef(id: part.seriesId, title: part.title)) {
                HStack(spacing: 4) {
                    Image(systemName: "books.vertical").font(.caption2)
                        .accessibilityHidden(true)
                    Text("Part \(part.position) of \(part.title)")
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Image(systemName: "chevron.right").font(.caption2)
                        .accessibilityHidden(true)
                }
            }
            .accessibilityHint("Shows every work in this series.")
            if let next = part.nextWorkId {
                NavigationLink(value: SeriesWorkRef(workId: next)) {
                    HStack(spacing: 4) {
                        Text("Next in series")
                        Image(systemName: "arrow.right").font(.caption2)
                            .accessibilityHidden(true)
                    }
                }
                .accessibilityLabel("Next in \(part.title)")
                .accessibilityHint("Opens part \(part.position + 1) of this series.")
            }
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(accent)
        .buttonStyle(.plain)
    }
}

private struct MetadataRow: View {
    let label: String
    let values: [String]
    let kind: ChipKind
    let opensWorks: Bool
    let foreground: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.caption.smallCaps())
                .foregroundStyle(foreground.opacity(0.55))
            FlowLayout(spacing: 6, lineSpacing: 6) {
                ForEach(values, id: \.self) { value in
                    TagChip(text: value, kind: kind, opensWorks: opensWorks)
                        .blockTermMenu(.tag, value)
                }
            }
        }
    }
}

enum ChipKind {
    case rating, warning, category, fandom, relationship, character, tag

    /// Spoken category prefix, so a chip out of visual context still says what
    /// it is ("Warning: Major Character Death", not just the tag text).
    var accessibilityName: String {
        switch self {
        case .rating:       "Rating"
        case .warning:      "Warning"
        case .category:     "Category"
        case .fandom:       "Fandom"
        case .relationship: "Relationship"
        case .character:    "Character"
        case .tag:          "Tag"
        }
    }

    func foreground(accent: Color) -> Color {
        switch self {
        case .rating:       .white
        case .warning:      .red
        case .category:     .indigo
        case .fandom:       .blue
        case .relationship: .pink
        case .character:    .teal
        case .tag:          accent
        }
    }

    func background(accent: Color) -> Color {
        switch self {
        case .rating: Color.red
        default:      foreground(accent: accent).opacity(0.15)
        }
    }
}

/// A tag chip: tapping it opens the works with that tag (`TagRef`), the way
/// a chip does on Windows (#190); long-pressing it blocks the tag.
private struct TagChip: View {
    let text: String
    let kind: ChipKind
    /// False for an imported non-AO3 book, whose chips stay plain text.
    let opensWorks: Bool

    var body: some View {
        if opensWorks {
            NavigationLink(value: TagRef(name: text, kind: kind)) {
                SmallChip(text: text, kind: kind)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(kind.accessibilityName): \(text)")
            .accessibilityHint("Shows works with this tag.")
        } else {
            SmallChip(text: text, kind: kind)
                .accessibilityLabel("\(kind.accessibilityName): \(text)")
        }
    }
}

private struct SmallChip: View {
    @Environment(\.appAccent) private var accent
    let text: String
    let kind: ChipKind

    var body: some View {
        Text(text)
            .font(.caption)
            .lineLimit(2)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(kind.background(accent: accent))
            .foregroundStyle(kind.foreground(accent: accent))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

private struct RatingBadge: View {
    let rating: String

    var body: some View {
        let (color, abbrev) = badge(for: rating)
        Text(abbrev)
            .font(.caption.weight(.bold))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(color)
            .foregroundStyle(.white)
            .clipShape(Capsule())
            .accessibilityLabel(rating.isEmpty ? "Rating not specified" : "Rating: \(rating)")
    }

    private func badge(for rating: String) -> (Color, String) {
        switch rating {
        case "Explicit":               return (.red,      "E")
        case "Mature":                 return (.orange,   "M")
        case "Teen And Up Audiences":  return (.yellow,   "T")
        case "General Audiences":      return (.green,    "G")
        default:                       return (.gray,     "?")
        }
    }
}

private struct StatsRow: View {
    let summary: AO3WorkSummary
    let foreground: Color
    @Environment(\.readingWordsPerMinute) private var wordsPerMinute

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            // Wraps rather than truncating now that the reading-time estimate
            // makes five stats, too many for a narrow phone on one line.
            FlowLayout(spacing: 14, lineSpacing: 4) {
                stat("text.alignleft", "\(summary.wordCount.formatted()) words")
                if let estimate = ReadingSpeed.estimate(words: summary.wordCount, wordsPerMinute: wordsPerMinute) {
                    stat("clock", estimate)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(ReadingSpeed.spokenEstimate(words: summary.wordCount, wordsPerMinute: wordsPerMinute) ?? estimate)
                }
                stat("book.closed", chapterText)
                if summary.kudos > 0 { stat("heart", summary.kudos.formatted()) }
                if summary.hits > 0  { stat("eye",   summary.hits.formatted()) }
            }
            if let date = summary.updatedAt {
                Text("Updated \(date, style: .date) · \(summary.language)")
                    .font(.caption2)
                    .foregroundStyle(foreground.opacity(0.55))
            } else if !summary.language.isEmpty {
                Text(summary.language)
                    .font(.caption2)
                    .foregroundStyle(foreground.opacity(0.55))
            }
        }
    }

    private var chapterText: String {
        if let total = summary.totalChapters {
            return summary.chapterCount == total
                ? "\(total) ch\(total == 1 ? "" : "s") · complete"
                : "\(summary.chapterCount) / \(total) · WIP"
        }
        return "\(summary.chapterCount) / ? · WIP"
    }

    private func stat(_ symbol: String, _ value: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).font(.caption2)
            Text(value).font(.caption)
        }
        .foregroundStyle(foreground.opacity(0.75))
    }
}
