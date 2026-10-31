import Foundation

// MARK: - File categories

/// Broad kind of file, used to offer only tags that make sense (an MP3 gets Album/Genre, not Director).
enum TagFormat: String, Sendable, CaseIterable {
    case image, video, audio, document
}

enum FileKinds {
    static let image = [
        "jpg", "jpeg", "png", "tif", "tiff", "gif", "bmp", "webp", "heic", "heif", "svg", "ico", "psd",
        "cr2", "cr3", "nef", "nrw", "arw", "srw", "dng", "raf", "orf", "pef", "rw2", "rwl", "x3f",
    ]
    static let video = ["mp4", "mov", "avi", "mkv", "m4v", "webm", "wmv", "mpg", "mpeg", "flv", "3gp", "ts", "mts"]
    static let audio = ["mp3", "flac", "wav", "m4a", "aac", "ogg", "opus", "wma", "aiff", "ape", "alac"]
    static let document = ["pdf", "txt", "md", "rtf", "docx", "xlsx", "pptx", "epub"]
    static let all = image + video + audio + document

    /// Plain-text formats have no internal metadata container: ExifTool fails when asked to write a tag.
    static let plainText = ["txt", "md", "rtf"]

    static func ext(of path: String) -> String? {
        let ext = (path as NSString).pathExtension.lowercased()
        return ext.isEmpty ? nil : ext
    }

    static func category(of path: String) -> TagFormat? {
        guard let ext = ext(of: path) else { return nil }
        if image.contains(ext) { return .image }
        if video.contains(ext) { return .video }
        if audio.contains(ext) { return .audio }
        if document.contains(ext) { return .document }
        return nil
    }

    /// True unless the format is known to have no writable metadata; unknown extensions are tried anyway.
    static func hasWritableMetadata(_ path: String) -> Bool {
        guard let ext = ext(of: path) else { return true }
        return !plainText.contains(ext)
    }

    static func isMatroska(_ path: String) -> Bool {
        ["mkv", "webm"].contains(ext(of: path) ?? "")
    }
}

// MARK: - Tags

struct CommonTag: Identifiable, Equatable, Sendable {
    let name: String
    let hint: String
    /// nil = universal.
    let formats: [TagFormat]?
    var id: String { name }
}

enum CommonTags {
    static let all: [CommonTag] = [
        .init(name: "Title", hint: "Title or name", formats: nil),
        .init(name: "Description", hint: "Caption / description", formats: nil),
        .init(name: "Comment", hint: "Free-form comment", formats: nil),
        .init(name: "Copyright", hint: "Copyright notice", formats: nil),
        .init(name: "Author", hint: "Author", formats: nil),
        .init(name: "Creator", hint: "Creator", formats: nil),
        .init(name: "Subject", hint: "Subject", formats: nil),
        .init(name: "Artist", hint: "Photographer or creator", formats: [.image, .audio, .video]),
        .init(name: "Keywords", hint: "Comma-separated keywords", formats: [.image, .video, .audio, .document]),
        .init(name: "Rating", hint: "Star rating (0–5)", formats: [.image, .video, .audio]),
        .init(name: "Album", hint: "Album", formats: [.audio]),
        .init(name: "Genre", hint: "Genre", formats: [.audio, .video]),
        .init(name: "Year", hint: "Year", formats: [.audio, .video]),
        .init(name: "Director", hint: "Director", formats: [.video]),
    ]

    /// Tags offered for a file of `category`; with no known category only universal tags apply.
    static func available(for category: TagFormat?, excluding taken: Set<String> = []) -> [CommonTag] {
        let takenLowercased = Set(taken.map { $0.lowercased() })
        return all.filter { tag in
            if takenLowercased.contains(tag.name.lowercased()) { return false }
            guard let formats = tag.formats else { return true }
            guard let category else { return false }
            return formats.contains(category)
        }
    }
}

// MARK: - Metadata

/// What ExifTool reported for one file: `Group:Tag` keys in output order.
struct Metadata: Equatable, Sendable {
    var entries: [JSONValue.Member]

    init(entries: [JSONValue.Member] = []) { self.entries = entries }

    var keys: [String] { entries.map(\.key) }
    var count: Int { entries.count }

    subscript(key: String) -> JSONValue? { entries.first { $0.key == key }?.value }

    /// Exact key first, then any key ending in `:tag` — column names are short (`Title`), ExifTool's are
    /// qualified (`XMP:Title`).
    func value(forTag tag: String) -> JSONValue? {
        if let exact = self[tag] { return exact }
        let suffix = ":" + tag
        return entries.first { $0.key.hasSuffix(suffix) }?.value
    }
}

enum TagNames {
    /// Groups ExifTool computes or reads from the file system; they cannot be written.
    static let readOnlyGroups: Set<String> = ["File", "Composite", "ExifTool", "SourceFile", "System"]

    static func group(_ tag: String) -> String { tag.firstIndex(of: ":").map { String(tag[..<$0]) } ?? tag }
    static func shortName(_ tag: String) -> String { tag.firstIndex(of: ":").map { String(tag[tag.index(after: $0)...]) } ?? tag }
    static func isWritable(_ tag: String) -> Bool { !readOnlyGroups.contains(group(tag)) }
    static func isReadOnlyGroup(_ group: String) -> Bool { readOnlyGroups.contains(group) }

    /// ExifTool tag names are letters, digits, `:`, `_` and `-`, at most 128 characters.
    static func isValid(_ tag: String) -> Bool {
        !tag.isEmpty && tag.count <= 128
            && tag.unicodeScalars.allSatisfy { ($0.isASCII && ($0.properties.isAlphabetic || ("0"..."9").contains($0))) || ":_-".unicodeScalars.contains($0) }
    }
}

// MARK: - Batch templates & paths

enum Templates {
    static func containsTemplate(_ value: String) -> Bool {
        value.range(of: #"\{[^}]+\}"#, options: .regularExpression) != nil
    }

    /// Expands `{filename|match:<regex>}` (group 1 if the pattern has one, else the whole match; empty when it
    /// does not match or the pattern is invalid), `{filename}` (name without extension) and `{ext}`.
    static func resolve(_ template: String, filePath: String) -> String {
        let full = (filePath as NSString).lastPathComponent
        let ext = (full as NSString).pathExtension
        let filename = ext.isEmpty && !full.hasSuffix(".") ? full : (full as NSString).deletingPathExtension

        var result = template
        if let finder = try? NSRegularExpression(pattern: #"\{filename\|match:([^}]+)\}"#, options: .caseInsensitive) {
            let range = NSRange(result.startIndex..., in: result)
            let matches = finder.matches(in: result, range: range)
            for match in matches.reversed() {
                guard let whole = Range(match.range, in: result), let patternRange = Range(match.range(at: 1), in: result) else { continue }
                let pattern = String(result[patternRange])
                var replacement = ""
                if let regex = try? NSRegularExpression(pattern: pattern),
                   let found = regex.firstMatch(in: filename, range: NSRange(filename.startIndex..., in: filename)) {
                    // `range(at:)` raises for a group the pattern does not have, so check the count first.
                    let group = found.numberOfRanges > 1 ? found.range(at: 1) : NSRange(location: NSNotFound, length: 0)
                    let chosen = group.location != NSNotFound ? group : found.range
                    replacement = Range(chosen, in: filename).map { String(filename[$0]) } ?? ""
                }
                result.replaceSubrange(whole, with: replacement)
            }
        }
        result = result.replacingOccurrences(of: "{filename}", with: filename, options: .caseInsensitive)
        result = result.replacingOccurrences(of: "{ext}", with: ext, options: .caseInsensitive)
        return result
    }
}

enum Paths {
    /// Natural order of file names (`E02` < `E11`), ignoring case and accents and the directory part.
    static func naturalLess(_ a: String, _ b: String) -> Bool {
        let nameA = (a as NSString).lastPathComponent, nameB = (b as NSString).lastPathComponent
        return nameA.compare(nameB, options: [.numeric, .caseInsensitive, .diacriticInsensitive]) == .orderedAscending
    }

    static func basename(_ path: String) -> String { (path as NSString).lastPathComponent }
    static func dirname(_ path: String) -> String { (path as NSString).deletingLastPathComponent }
}
