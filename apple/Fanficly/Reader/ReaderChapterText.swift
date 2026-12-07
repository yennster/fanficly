import Foundation

/// Chapter titles and openings as the reader shows them, the way Apple Books
/// shows a chapter: its title once, readable. Some stories carry markup that
/// was escaped twice, so "&amp;amp;" in the page reads as "&amp;" on screen,
/// and many open the chapter's text with its title again, which the reader's
/// own chapter heading already shows. Pure, so it's unit-tested.
enum ReaderChapterText {
    /// The chapter as the reader shows it: the title decoded and without
    /// AO3's "Chapter N:" prefix, and an opening paragraph that only repeats
    /// the title (or "Chapter N") taken out of the text.
    ///
    /// The reader takes its chapters through this once, so its paragraph
    /// indices (pagination, narration, saved places) all count without the
    /// repeated line.
    static func cleaned(_ chapter: AO3ChapterPayload) -> AO3ChapterPayload {
        // ReaderView's inits run on every redraw of the screen that holds
        // it, so the last result per chapter is kept: the same text comes
        // back as the same string, which keeps the paragraph caches' quick
        // same-storage check, and the markup isn't searched again.
        cacheLock.lock()
        defer { cacheLock.unlock() }
        if let hit = cache[chapter.index], hit.raw.title == chapter.title, hit.raw.bodyHTML == chapter.bodyHTML,
           hit.raw.aoId == chapter.aoId, hit.raw.summaryHTML == chapter.summaryHTML,
           hit.raw.notesHTML == chapter.notesHTML, hit.raw.endNotesHTML == chapter.endNotesHTML {
            return hit.cleaned
        }
        let result = cleaning(chapter)
        if cache.count > 400 { cache.removeAll() }
        cache[chapter.index] = (chapter, result)
        return result
    }

    private static let cacheLock = NSLock()
    nonisolated(unsafe) private static var cache: [Int: (raw: AO3ChapterPayload, cleaned: AO3ChapterPayload)] = [:]

    private static func cleaning(_ chapter: AO3ChapterPayload) -> AO3ChapterPayload {
        let title = self.title(chapter.title, index: chapter.index)
        let body = removingRepeatedTitle(fromHTML: chapter.bodyHTML, rawTitle: chapter.title, title: title,
                                         index: chapter.index)
        guard title != chapter.title || body != chapter.bodyHTML else { return chapter }
        return AO3ChapterPayload(index: chapter.index, title: title, bodyHTML: body, aoId: chapter.aoId,
                                 summaryHTML: chapter.summaryHTML, notesHTML: chapter.notesHTML,
                                 endNotesHTML: chapter.endNotesHTML)
    }

    /// A chapter title as the reader shows it: leftover entities decoded
    /// ("The Decree &amp; Draco's Hunt" → "The Decree & Draco's Hunt") and
    /// this chapter's own "Chapter N:" prefix dropped, as the reader's heading
    /// shows the number itself (an author's "Chapter 2: …" reaches the reader
    /// as AO3's "Chapter 2: Chapter 2: …" with one gone, and an EPUB's section
    /// titles keep theirs). Another number is the author's: chapter 2 titled
    /// "Chapter 1" after a prologue keeps it. Just "Chapter N" is no title.
    static func title(_ raw: String, index: Int) -> String {
        var title = decodingLeftoverEntities(raw).trimmingCharacters(in: .whitespaces)
        // "Chapter 2: …", "Chapter 2 - …", "Chapter 2. …" or just "Chapter 2";
        // never "Chapter 2.5", "Chapter 2, Part 1" or "Chapter 2 and a Half".
        let prefix = "^Chapter\\s+\(index)(?!\\d)(?:\\s*$|\\s*[:\\-\u{2013}\u{2014}]\\s*|\\.(?:\\s+|$))"
        for _ in 0..<2 {
            guard let range = title.range(of: prefix, options: [.regularExpression, .caseInsensitive]) else { break }
            title = String(title[range.upperBound...]).trimmingCharacters(in: .whitespaces)
        }
        return title
    }

    // MARK: - Entities

    private static let entityPattern = try? NSRegularExpression(
        pattern: "&(#[0-9]{1,7}|#[xX][0-9a-fA-F]{1,6}|amp|lt|gt|quot|apos|nbsp);")

    /// Decodes HTML character references left in text whose markup was
    /// escaped twice: "&amp;" reads as "&", "&#39;" as "'". Text without them
    /// comes back as it was.
    static func decodingLeftoverEntities(_ text: String) -> String {
        guard text.contains("&"), let regex = entityPattern else { return text }
        var current = text
        // "&amp;amp;" escaped three times takes a second pass; stop there.
        for _ in 0..<3 {
            let ns = current as NSString
            let matches = regex.matches(in: current, range: NSRange(location: 0, length: ns.length))
            guard !matches.isEmpty else { break }
            var out = ""
            var last = 0
            for match in matches {
                out += ns.substring(with: NSRange(location: last, length: match.range.location - last))
                let name = ns.substring(with: match.range(at: 1))
                out += character(forEntity: name) ?? ns.substring(with: match.range)
                last = match.range.location + match.range.length
            }
            out += ns.substring(from: last)
            if out == current { break }
            current = out
        }
        return current
    }

    private static func character(forEntity name: String) -> String? {
        switch name {
        case "amp": return "&"
        case "lt": return "<"
        case "gt": return ">"
        case "quot": return "\""
        case "apos": return "'"
        case "nbsp": return "\u{00A0}"
        default:
            let digits = name.dropFirst()
            let value = digits.first == "x" || digits.first == "X"
                ? UInt32(digits.dropFirst(), radix: 16) : UInt32(digits)
            // Control characters ("&#0;", "&#27;") stay as they were typed.
            guard let value, value >= 0x20, !(0x7F...0x9F).contains(value),
                  let scalar = Unicode.Scalar(value) else { return nil }
            return String(Character(scalar))
        }
    }

    // MARK: - A repeated title

    /// The first paragraph or heading in the markup, with only wrappers
    /// (`<div>`, `<section>`, …) and blank text before it.
    private static let firstBlockPattern = try? NSRegularExpression(
        pattern: "<(p|h[1-6]|center)\\b[^>]*>(.*?)</\\1\\s*>",
        options: [.caseInsensitive, .dotMatchesLineSeparators])

    private static let tagPattern = try? NSRegularExpression(pattern: "<[^>]*>")

    /// How far into the markup the opening paragraph is looked for: a
    /// title repeated at the top sits in its first few hundred characters.
    private static let searchLimit = 4000

    /// The markup without its opening paragraph when that paragraph only
    /// repeats the chapter's title, "Chapter N", or both ("Chapter 2: The
    /// Decree", "2. The Decree"). Anything else comes back unchanged.
    static func removingRepeatedTitle(fromHTML html: String, rawTitle: String, title: String, index: Int) -> String {
        guard let regex = firstBlockPattern else { return html }
        let ns = html as NSString
        let searchRange = NSRange(location: 0, length: min(ns.length, searchLimit))
        guard let match = regex.firstMatch(in: html, range: searchRange) else { return html }
        // Only wrappers' tags and blank text before it: it opens the chapter.
        let before = plainText(ns.substring(to: match.range.location))
        guard before.isEmpty else { return html }
        let paragraph = plainText(ns.substring(with: match.range(at: 2)))
        // Set out as a heading, or naming the chapter's number: a plain line
        // that equals the title can be the story's first words (chapter "Run"
        // opening on "Run!").
        let tag = ns.substring(with: match.range(at: 1)).lowercased()
        let paragraphHTML = ns.substring(with: match.range)
        let looksLikeHeading = tag != "p"
            || isCentred(paragraphHTML)
            || namesChapterNumber(paragraph, index: index)
            // All in bold or italics, only when it's the title exactly, so
            // "Run!" in italics opening chapter "Run" stays in the story.
            || (isEmphasised(paragraphHTML) && saysExactly(paragraph, oneOf: [title, decodingLeftoverEntities(rawTitle)]))
        guard looksLikeHeading, repeatsTitle(paragraph, rawTitle: rawTitle, title: title, index: index) else { return html }
        return ns.replacingCharacters(in: match.range, with: "")
    }

    /// Whether `paragraph` says only what the reader's chapter heading says.
    static func repeatsTitle(_ paragraph: String, rawTitle: String, title: String, index: Int) -> Bool {
        let said = comparable(paragraph)
        guard !said.isEmpty else { return false }
        var headings = ["chapter \(index)"]
        for name in [title, decodingLeftoverEntities(rawTitle)] where !comparable(name).isEmpty {
            headings += [name, "chapter \(index) \(name)", "\(index) \(name)"]
        }
        return headings.contains { comparable($0) == said }
    }

    private static let centredPattern = try? NSRegularExpression(
        pattern: "^<p\\b[^>]*(align\\s*=\\s*[\"']?center|text-align\\s*:\\s*center)[^>]*>",
        options: [.caseInsensitive])

    private static let emphasisedPattern = try? NSRegularExpression(
        pattern: "^<p\\b[^>]*>\\s*<(b|strong|em|i|u|big)\\b[^>]*>.*</\\1\\s*>\\s*</p\\s*>$",
        options: [.caseInsensitive, .dotMatchesLineSeparators])

    /// A centred paragraph: set out as a heading.
    private static func isCentred(_ paragraphHTML: String) -> Bool {
        matches(centredPattern, paragraphHTML)
    }

    /// A paragraph all in bold, italics or underline.
    private static func isEmphasised(_ paragraphHTML: String) -> Bool {
        matches(emphasisedPattern, paragraphHTML)
    }

    private static func matches(_ regex: NSRegularExpression?, _ text: String) -> Bool {
        guard let regex else { return false }
        return regex.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) != nil
    }

    /// "Chapter 3 …", or "3" set apart from what follows ("3. Landfall",
    /// "3 - Landfall"), but not a title that starts with the number ("3 a.m.").
    private static func namesChapterNumber(_ paragraph: String, index: Int) -> Bool {
        if comparable(paragraph).hasPrefix(comparable("chapter \(index)")) { return true }
        let pattern = "^\\s*\(index)(?!\\d)\\s*(?:$|[:.\\-\u{2013}\u{2014}](?=\\s|$))"
        return paragraph.range(of: pattern, options: .regularExpression) != nil
    }

    /// The text is one of `names` exactly, ignoring case, accents and spacing
    /// but not punctuation.
    private static func saysExactly(_ text: String, oneOf names: [String]) -> Bool {
        let fold = { (s: String) in
            s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
                .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        let said = fold(text)
        return names.contains { !$0.isEmpty && fold($0) == said }
    }

    /// Text with its tags dropped, entities decoded and whitespace trimmed.
    private static func plainText(_ html: String) -> String {
        var text = html
        if let tagPattern {
            text = tagPattern.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length),
                                                       withTemplate: " ")
        }
        return decodingLeftoverEntities(text)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{00A0}")))
    }

    /// Letters and digits only, lowercased and without accents, so "Chapter
    /// 2: The Decree & Draco’s Hunt" and "CHAPTER 2 – The Decree & Draco's
    /// Hunt" compare equal.
    private static func comparable(_ text: String) -> String {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        return String(String.UnicodeScalarView(folded.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }))
    }
}
