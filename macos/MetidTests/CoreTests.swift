import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import Metid

// MARK: - JSON

@Test func parserKeepsObjectKeyOrder() throws {
    let json = #"[{"b":1,"a":"x","c":[1,2],"ä":null}]"#
    guard case .array(let items) = try JSONParser.parse(Data(json.utf8)), case .object(let members) = items[0] else {
        Issue.record("not an object"); return
    }
    #expect(members.map(\.key) == ["b", "a", "c", "ä"])
}

@Test func parserHandlesEscapesAndSurrogatePairs() throws {
    let json = #"{"s":"line\nbreak \"q\" \\ A é 😀 /"}"#
    guard case .object(let members) = try JSONParser.parse(Data(json.utf8)), case .string(let text) = members[0].value else {
        Issue.record("not a string"); return
    }
    #expect(text == "line\nbreak \"q\" \\ A é 😀 /")
}

@Test func parserRejectsBrokenInput() {
    for broken in ["", "{", #"{"a":}"#, "[1,]", #"{"a" 1}"#, "tru", #""unterminated"#, "[1] x", #"{"a":"\ud83d\ud83d"}"#] {
        #expect(throws: JSONParseError.self) { try JSONParser.parse(Data(broken.utf8)) }
    }
    let deep = String(repeating: "[", count: 400) + String(repeating: "]", count: 400)
    #expect(throws: JSONParseError.self) { try JSONParser.parse(Data(deep.utf8)) }
}

@Test func valuesDisplayLikeTheWebBuild() throws {
    func display(_ json: String) throws -> String { try JSONParser.parse(Data(json.utf8)).displayText }
    #expect(try display("null") == "")
    #expect(try display(#""text""#) == "text")
    #expect(try display("true") == "true")
    #expect(try display("5") == "5")
    #expect(try display("5.0") == "5")
    #expect(try display("1.5") == "1.5")
    #expect(try display("-0.25") == "-0.25")
    #expect(try display(#"["a",2,{"k":"v"}]"#) == #"["a",2,{"k":"v"}]"#)
    #expect(try display(#"{"q":"a\"b\nc"}"#) == #"{"q":"a\"b\nc"}"#)
}

// MARK: - Logic

@Test func fileCategories() {
    #expect(FileKinds.category(of: "/x/photo.JPG") == .image)
    #expect(FileKinds.category(of: "clip.MKV") == .video)
    #expect(FileKinds.category(of: "song.flac") == .audio)
    #expect(FileKinds.category(of: "a.docx") == .document)
    #expect(FileKinds.category(of: "archive.zip") == nil)
    #expect(FileKinds.category(of: "noextension") == nil)
    #expect(!FileKinds.hasWritableMetadata("notes.TXT"))
    #expect(!FileKinds.hasWritableMetadata("a.md"))
    #expect(FileKinds.hasWritableMetadata("a.pdf") && FileKinds.hasWritableMetadata("weird.xyz") && FileKinds.hasWritableMetadata("noext"))
    #expect(FileKinds.isMatroska("a.webm") && FileKinds.isMatroska("A.MKV") && !FileKinds.isMatroska("a.mp4"))
}

@Test func tagSuggestionsFollowTheFileCategory() {
    let audio = CommonTags.available(for: .audio).map(\.name)
    #expect(audio.contains("Album") && audio.contains("Genre") && !audio.contains("Director"))
    let video = CommonTags.available(for: .video).map(\.name)
    #expect(video.contains("Director") && !video.contains("Album"))
    // Unknown category: only the universal tags.
    let unknown = CommonTags.available(for: nil).map(\.name)
    #expect(unknown == ["Title", "Description", "Comment", "Copyright", "Author", "Creator", "Subject"])
    #expect(!CommonTags.available(for: .audio, excluding: ["title", "ALBUM"]).map(\.name).contains("Title"))
}

@Test func tagNameHelpers() {
    #expect(TagNames.group("XMP-dc:Title") == "XMP-dc" && TagNames.shortName("XMP-dc:Title") == "Title")
    #expect(TagNames.group("Title") == "Title" && TagNames.shortName("Title") == "Title")
    #expect(TagNames.isWritable("EXIF:Artist") && !TagNames.isWritable("File:FileSize") && !TagNames.isWritable("Composite:ImageSize"))
    #expect(TagNames.isReadOnlyGroup("System") && !TagNames.isReadOnlyGroup("IPTC"))
    #expect(TagNames.isValid("XMP-dc:Title") && TagNames.isValid("My_Tag-1"))
    for bad in ["", "a b", "a=b", "a\nb", "tag;rm", "é", String(repeating: "a", count: 129)] { #expect(!TagNames.isValid(bad)) }
}

@Test func templatesExpandPerFile() {
    let path = "/shows/Show.S05E01.1080p.mkv"
    #expect(Templates.resolve("{filename}", filePath: path) == "Show.S05E01.1080p")
    #expect(Templates.resolve("{ext}", filePath: path) == "mkv")
    #expect(Templates.resolve("{FILENAME} ({Ext})", filePath: path) == "Show.S05E01.1080p (mkv)")
    // Group 1 when the pattern has one, the whole match otherwise.
    #expect(Templates.resolve(#"S{filename|match:S(\d+)E}"#, filePath: path) == "S05")
    #expect(Templates.resolve(#"{filename|match:S\d+E\d+}"#, filePath: path) == "S05E01")
    #expect(Templates.resolve(#"Ep {filename|match:E(\d+)}"#, filePath: path) == "Ep 01")
    // No match or a broken pattern yields an empty string, never the literal template.
    #expect(Templates.resolve("[{filename|match:ZZZ}]", filePath: path) == "[]")
    #expect(Templates.resolve("[{filename|match:(}]", filePath: path) == "[]")
    #expect(Templates.resolve("plain", filePath: path) == "plain")
    #expect(Templates.resolve("{filename}", filePath: "/x/noext") == "noext")
    #expect(Templates.containsTemplate("a {filename} b") && !Templates.containsTemplate("no braces") && !Templates.containsTemplate("{}"))
}

@Test func naturalSortingUsesTheFileNameOnly() {
    let names = ["/z/E11.mkv", "/a/E02.mkv", "/m/e03.mkv", "/b/E1.mkv"]
    #expect(names.sorted(by: Paths.naturalLess).map(Paths.basename) == ["E1.mkv", "E02.mkv", "e03.mkv", "E11.mkv"])
    #expect(Paths.dirname("/a/b/c.txt") == "/a/b" && Paths.basename("/a/b/c.txt") == "c.txt")
}

@Test func metadataLookupFindsQualifiedKeys() {
    let metadata = Metadata(entries: [
        .init(key: "File:FileName", value: .string("a.jpg")),
        .init(key: "XMP-dc:Title", value: .string("T")),
        .init(key: "EXIF:Artist", value: .string("A")),
    ])
    #expect(metadata.value(forTag: "Title")?.displayText == "T")
    #expect(metadata.value(forTag: "EXIF:Artist")?.displayText == "A")
    #expect(metadata.value(forTag: "Missing") == nil)
    #expect(metadata["XMP-dc:Title"] != nil && metadata["Title"] == nil)
}

// MARK: - Settings

@Test func settingsRoundTripKeepsForeignKeysAndFillsDefaults() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("metid-settings-\(UUID().uuidString)/settings.json")
    let store = SettingsStore(url: url)
    #expect(store.load() == MetidSettings())

    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(#"{"window":{"keep":1}}"#.utf8).write(to: url)
    var settings = MetidSettings()
    settings.keepBackups = true
    settings.theme = .dark
    settings.defaultBatchColumns = ["Title"]
    try store.save(settings)
    #expect(store.load() == settings)
    let root = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    #expect(root["window"] != nil)

    // An older file with only some fields, or a bad theme, still loads.
    try Data(#"{"settings":{"keepBackups":true,"theme":"neon"}}"#.utf8).write(to: url)
    let partial = store.load()
    #expect(partial.keepBackups && partial.theme == .system && partial.defaultBatchColumns == ["Title", "Artist", "Description"])
}

// MARK: - ExifTool (the bundled one, against real files)

private func makeJPEG(named name: String = "photo.jpg") throws -> String {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("metid-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let url = directory.appendingPathComponent(name)
    let context = try #require(CGContext(
        data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    context.setFillColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
    let image = try #require(context.makeImage())
    let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(destination, image, nil)
    #expect(CGImageDestinationFinalize(destination))
    return url.path
}

private let service = ExifToolService(tools: .locate())
private let exiftoolAvailable = service.tools.exiftool != nil

@Test(.enabled(if: exiftoolAvailable))
func readingReportsFileFacts() async throws {
    let path = try makeJPEG()
    let metadata = try await service.read(path)
    #expect(metadata["File:FileType"]?.displayText == "JPEG")
    #expect(metadata["File:ImageWidth"]?.displayText == "8")
    #expect(metadata.keys.contains { $0.hasPrefix("File:") })
}

@Test(.enabled(if: exiftoolAvailable))
func writingAndReadingBackSurvivesUnicode() async throws {
    let path = try makeJPEG()
    let title = "Příliš žluťoučký kůň — “quotes” & 日本語 ’ 😀"
    try await service.save(paths: [path], updates: ["Title": title, "Artist": "Ondřej Šálek"], keepBackups: false)

    let metadata = try await service.read(path)
    #expect(metadata.value(forTag: "Title")?.displayText == title)
    #expect(metadata.value(forTag: "Artist")?.displayText == "Ondřej Šálek")
    let backup = path + "_original"
    #expect(!FileManager.default.fileExists(atPath: backup))
}

@Test(.enabled(if: exiftoolAvailable))
func keepingBackupsLeavesTheOriginalBeside() async throws {
    let path = try makeJPEG()
    try await service.save(paths: [path], updates: ["Comment": "first"], keepBackups: true)
    #expect(FileManager.default.fileExists(atPath: path + "_original"))
    #expect(try await service.read(path).value(forTag: "Comment")?.displayText == "first")
}

@Test(.enabled(if: exiftoolAvailable))
func valuesWithSpacesQuotesAndEqualsAreWrittenVerbatim() async throws {
    let path = try makeJPEG()
    let value = #"a = b  "c" 'd' $HOME `x` -e -overwrite_original"#
    try await service.save(paths: [path], updates: ["Description": value], keepBackups: false)
    #expect(try await service.read(path).value(forTag: "Description")?.displayText == value)
}

@Test(.enabled(if: exiftoolAvailable))
func savingSeveralFilesInOneRun() async throws {
    let first = try makeJPEG(named: "a.jpg"), second = try makeJPEG(named: "b.jpg")
    try await service.save(paths: [first, second], updates: ["Title": "Shared"], keepBackups: false)
    for path in [first, second] { #expect(try await service.read(path).value(forTag: "Title")?.displayText == "Shared") }
}

@Test(.enabled(if: exiftoolAvailable))
func batchReadKeepsOrderAndReportsPerFileErrors() async throws {
    let good = try makeJPEG(named: "good.jpg")
    let missing = "/definitely/not/here.jpg"
    let paths = [missing, good, good, missing]
    let items = await service.readBatch(paths)
    #expect(items.map(\.filePath) == paths)
    #expect(items[0].error?.kind == .fileNotFound && items[0].metadata == nil)
    #expect(items[1].error == nil && items[1].metadata?["File:FileType"]?.displayText == "JPEG")
    #expect(items[3].error?.kind == .fileNotFound)
}

@Test(.enabled(if: exiftoolAvailable))
func bulkSaveWritesPerFileValuesAndIsolatesFailures() async throws {
    let first = try makeJPEG(named: "one.jpg"), second = try makeJPEG(named: "two.jpg")
    let results = await service.bulkSave([
        FileUpdate(path: first, updates: ["Title": "One"]),
        FileUpdate(path: "/nope.jpg", updates: ["Title": "X"]),
        FileUpdate(path: second, updates: ["Title": "Two"]),
    ], keepBackups: false)
    #expect(results.map(\.ok) == [true, false, true])
    #expect(results[1].error?.kind == .fileNotFound)
    #expect(try await service.read(first).value(forTag: "Title")?.displayText == "One")
    #expect(try await service.read(second).value(forTag: "Title")?.displayText == "Two")
}

@Test func invalidTagsAndValuesAreRejectedBeforeAnythingRuns() async throws {
    let path = try makeJPEG()
    await #expect(throws: MetidError.self) { try await service.save(paths: [path], updates: ["bad tag": "v"], keepBackups: false) }
    await #expect(throws: MetidError.self) { try await service.save(paths: [path], updates: ["Title": "two\nlines"], keepBackups: false) }
    // Nothing to do is not an error.
    try await service.save(paths: [], updates: ["Title": "x"], keepBackups: false)
    try await service.save(paths: [path], updates: [:], keepBackups: false)
}

@Test(.enabled(if: exiftoolAvailable))
func anUnwritableFileFailsThePreflightWithTheRealReason() async throws {
    let path = try makeJPEG()
    try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: path)
    defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: path) }
    do {
        try await service.save(paths: [path], updates: ["Title": "x"], keepBackups: false)
        Issue.record("expected a failure")
    } catch let error as MetidError {
        #expect(error.kind == .toolError && error.message.contains("Cannot open file for writing"))
    }
}

@Test func aMissingExifToolIsReportedClearly() async {
    let missing = ExifToolService(tools: ToolPaths(exiftool: nil, perlLibrary: nil, mkvpropedit: nil))
    await #expect(throws: MetidError.self) { _ = try await missing.read("/etc/hosts") }
}

// MARK: - mkvpropedit (with a stand-in that records its arguments)

private func makeStubTool(exitCode: Int32 = 0, output: String = "") throws -> (tool: URL, log: URL) {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("metid-stub-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let log = directory.appendingPathComponent("args.log")
    let tool = directory.appendingPathComponent("mkvpropedit")
    try "#!/bin/sh\nfor a in \"$@\"; do printf '%s\\n' \"$a\" >> '\(log.path)'; done\necho '\(output)'\nexit \(exitCode)\n".write(to: tool, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
    return (tool, log)
}

private func makeFile(named name: String) throws -> String {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("metid-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let url = directory.appendingPathComponent(name)
    try Data("x".utf8).write(to: url)
    return url.path
}

@Test func matroskaFilesAreEditedThroughMkvpropeditOnlyForTheTitle() async throws {
    let (tool, log) = try makeStubTool()
    let service = ExifToolService(tools: ToolPaths(exiftool: nil, perlLibrary: nil, mkvpropedit: tool))
    let path = try makeFile(named: "movie.mkv")
    try await service.save(paths: [path], updates: ["XMP-dc:Title": "My Movie", "Artist": "ignored", "Comment": "ignored"], keepBackups: true)
    let args = try String(contentsOf: log, encoding: .utf8).split(separator: "\n").map(String.init)
    #expect(args == [URL(fileURLWithPath: path).resolvingSymlinksInPath().path, "--edit", "info", "--set", "title=My Movie"])
}

@Test func matroskaWithNothingEditableNeverRunsTheTool() async throws {
    let (tool, log) = try makeStubTool()
    let service = ExifToolService(tools: ToolPaths(exiftool: nil, perlLibrary: nil, mkvpropedit: tool))
    try await service.save(paths: [try makeFile(named: "a.webm")], updates: ["Artist": "x"], keepBackups: false)
    #expect(!FileManager.default.fileExists(atPath: log.path))
}

@Test func mkvpropeditFailuresSurfaceItsStdout() async throws {
    let (tool, _) = try makeStubTool(exitCode: 2, output: "Error: not a Matroska file")
    let service = ExifToolService(tools: ToolPaths(exiftool: nil, perlLibrary: nil, mkvpropedit: tool))
    do {
        try await service.save(paths: [try makeFile(named: "bad.mkv")], updates: ["Title": "x"], keepBackups: false)
        Issue.record("expected a failure")
    } catch let error as MetidError {
        #expect(error.kind == .toolError && error.message.contains("not a Matroska file"))
    }
}

@Test func missingMkvpropeditIsReportedClearly() async throws {
    let service = ExifToolService(tools: ToolPaths(exiftool: nil, perlLibrary: nil, mkvpropedit: nil))
    do {
        try await service.save(paths: [try makeFile(named: "a.mkv")], updates: ["Title": "x"], keepBackups: false)
        Issue.record("expected a failure")
    } catch let error as MetidError {
        #expect(error.kind == .sidecarNotFound)
    }
}
