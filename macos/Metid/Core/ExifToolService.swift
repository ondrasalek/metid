import Foundation

/// A failure with a machine-readable kind (as the web build reported) and a message for the user.
struct MetidError: LocalizedError, Equatable, Sendable {
    enum Kind: String, Sendable {
        case fileNotFound = "FileNotFound"
        case notAFile = "NotAFile"
        case invalidPath = "InvalidPath"
        case sidecarNotFound = "SidecarNotFound"
        case executionFailed = "ExecutionFailed"
        case toolError = "ToolError"
        case parseError = "ParseError"
        case invalidTag = "InvalidTag"
        case invalidValue = "InvalidValue"
    }

    let kind: Kind
    let message: String

    init(_ kind: Kind, _ message: String) {
        self.kind = kind
        self.message = message
    }

    var errorDescription: String? { message }
}

struct BatchReadItem: Identifiable, Equatable, Sendable {
    var filePath: String
    var metadata: Metadata?
    var error: MetidError?
    var id: String { filePath }
}

struct FileUpdate: Equatable, Sendable {
    var path: String
    var updates: [String: String]
}

struct BulkSaveResult: Equatable, Sendable {
    var path: String
    var error: MetidError?
    var ok: Bool { error == nil }
}

/// Lets code find the bundle this code was compiled into (the app, also when running under a test host).
final class BundleAnchor {}

/// Where the helper tools live. Production bundles carry them in `Contents/Resources`; development falls back to
/// Homebrew or `PATH`.
struct ToolPaths: Sendable {
    /// ExifTool: either its Perl script (run through `/usr/bin/perl`) or a native executable.
    var exiftool: URL?
    /// `PERL5LIB` for the bundled script.
    var perlLibrary: URL?
    var mkvpropedit: URL?
    var perl = URL(fileURLWithPath: "/usr/bin/perl")

    static func locate(
        bundle: Bundle = Bundle(for: BundleAnchor.self), environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> ToolPaths {
        let fm = FileManager.default
        var paths = ToolPaths()
        let resources = bundle.resourceURL

        func firstExisting(_ candidates: [URL?]) -> URL? {
            candidates.compactMap { $0 }.first { fm.isExecutableFile(atPath: $0.path) }
        }

        let homebrew = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"].map { URL(fileURLWithPath: $0) }
        func onPath(_ name: String) -> [URL] {
            homebrew.map { $0.appendingPathComponent(name) }
                + (environment["PATH"] ?? "").split(separator: ":").map { URL(fileURLWithPath: String($0)).appendingPathComponent(name) }
        }

        let bundledScript = resources?.appendingPathComponent("exiftool/exiftool")
        let bundledLib = resources?.appendingPathComponent("exiftool/lib")
        if let override = environment["METID_EXIFTOOL"], fm.isExecutableFile(atPath: override) {
            paths.exiftool = URL(fileURLWithPath: override)
        } else if let found = firstExisting([bundledScript]), let lib = bundledLib, fm.fileExists(atPath: lib.path) {
            paths.exiftool = found
            paths.perlLibrary = lib
        } else {
            paths.exiftool = firstExisting(onPath("exiftool"))
        }

        paths.mkvpropedit = firstExisting([environment["METID_MKVPROPEDIT"].map { URL(fileURLWithPath: $0) }, resources?.appendingPathComponent("mkvpropedit")] + onPath("mkvpropedit"))
        return paths
    }
}

/// Runs ExifTool and mkvpropedit. All arguments are passed as an array (no shell), and tag values to write go
/// through an argument file so spaces and quotes need no escaping.
struct ExifToolService: Sendable {
    var tools: ToolPaths
    /// How many files are read at the same time in a batch.
    var readConcurrency = 8

    init(tools: ToolPaths = .locate()) { self.tools = tools }

    // MARK: Process

    private struct Output { var stdout: Data; var stderr: String; var status: Int32 }

    private func run(executable: URL, arguments: [String], environment: [String: String] = [:]) async throws -> Output {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = executable
                process.arguments = arguments
                var env = ProcessInfo.processInfo.environment
                for (key, value) in environment { env[key] = value }
                process.environment = env
                let out = Pipe(), err = Pipe()
                process.standardOutput = out
                process.standardError = err
                process.standardInput = FileHandle.nullDevice
                do {
                    try process.run()
                } catch {
                    continuation.resume(throwing: MetidError(.executionFailed, error.localizedDescription))
                    return
                }
                // Read both pipes while the process runs so a chatty tool cannot fill a pipe and block.
                let errBox = DataBox()
                let group = DispatchGroup()
                group.enter()
                DispatchQueue.global().async {
                    errBox.data = err.fileHandleForReading.readDataToEndOfFile()
                    group.leave()
                }
                let stdout = out.fileHandleForReading.readDataToEndOfFile()
                group.wait()
                process.waitUntilExit()
                continuation.resume(returning: Output(
                    stdout: stdout, stderr: String(decoding: errBox.data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines),
                    status: process.terminationStatus))
            }
        }
    }

    private final class DataBox: @unchecked Sendable { var data = Data() }

    /// Runs ExifTool with `arguments` (the script through perl when that is what we have).
    private func runExifTool(_ arguments: [String]) async throws -> Output {
        guard let exiftool = tools.exiftool else {
            throw MetidError(.sidecarNotFound, "exiftool: not found in the app bundle, in PATH, or in common system locations")
        }
        var environment: [String: String] = [:]
        if let lib = tools.perlLibrary { environment["PERL5LIB"] = lib.path }
        if Self.isScript(exiftool) {
            return try await run(executable: tools.perl, arguments: [exiftool.path] + arguments, environment: environment)
        }
        return try await run(executable: exiftool, arguments: arguments, environment: environment)
    }

    private static func isScript(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: 2)) == Data("#!".utf8)
    }

    private static func toolError(_ output: Output) -> MetidError {
        MetidError(.toolError, output.stderr.isEmpty ? "exit \(output.status)" : output.stderr)
    }

    // MARK: Validation

    private static func canonicalFile(_ path: String) throws -> String {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: path, isDirectory: &isDirectory) else { throw MetidError(.fileNotFound, "File not found: \(path)") }
        guard !isDirectory.boolValue else { throw MetidError(.notAFile, "Path is not a regular file: \(path)") }
        return URL(fileURLWithPath: path).resolvingSymlinksInPath().path
    }

    static func validate(_ updates: [String: String]) throws {
        for (tag, value) in updates {
            guard TagNames.isValid(tag) else { throw MetidError(.invalidTag, "Invalid tag name: \(tag)") }
            guard !value.contains("\n"), !value.contains("\r") else {
                throw MetidError(.invalidValue, "Invalid value for tag \(tag): newline characters are not allowed")
            }
        }
    }

    /// Opens the file read-write and closes it again, so a blocked write (TCC, read-only volume, immutable flag)
    /// surfaces as the real OS error before any tool runs, instead of a vague message from the tool.
    static func preflightWrite(_ path: String) throws {
        let descriptor = open(path, O_RDWR)
        if descriptor >= 0 {
            close(descriptor)
            return
        }
        let reason = String(cString: strerror(errno))
        logExtendedAttributes(path)
        throw MetidError(
            .toolError,
            "Cannot open file for writing: \(reason). If the file is on a network or removable volume, grant access via "
                + "System Settings → Privacy & Security → Files and Folders. Extended attributes have been logged for diagnostics.")
    }

    /// Read-only diagnostic (`xattr -l`) logged to stderr; never modifies the file.
    private static func logExtendedAttributes(_ path: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
        process.arguments = ["-l", path]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        guard (try? process.run()) != nil else { return }
        let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        FileHandle.standardError.write(Data("[metid xattr-diag] \(path): \(text.isEmpty ? "no extended attributes" : text)\n".utf8))
    }

    // MARK: Read

    func read(_ path: String) async throws -> Metadata {
        let canonical = try Self.canonicalFile(path)
        let output = try await runExifTool(["-j", "-G", "-n", "--", canonical])
        guard output.status == 0 else { throw Self.toolError(output) }
        return try Self.parse(output.stdout)
    }

    /// ExifTool prints `[{...}]`; the single object is the file's metadata.
    static func parse(_ data: Data) throws -> Metadata {
        let value: JSONValue
        do { value = try JSONParser.parse(data) } catch { throw MetidError(.parseError, error.localizedDescription) }
        guard case .array(let items) = value, let last = items.last else {
            throw MetidError(.parseError, "Empty response from ExifTool")
        }
        guard case .object(let members) = last else { throw MetidError(.parseError, "Unexpected response from ExifTool") }
        return Metadata(entries: members)
    }

    /// Reads many files, a few at a time, keeping the order of `paths`.
    func readBatch(_ paths: [String]) async -> [BatchReadItem] {
        var results = [BatchReadItem?](repeating: nil, count: paths.count)
        await withTaskGroup(of: (Int, BatchReadItem).self) { group in
            var next = 0
            func enqueue() {
                guard next < paths.count else { return }
                let index = next, path = paths[next]
                next += 1
                group.addTask {
                    do {
                        return (index, BatchReadItem(filePath: path, metadata: try await self.read(path), error: nil))
                    } catch {
                        return (index, BatchReadItem(filePath: path, metadata: nil, error: error as? MetidError ?? MetidError(.executionFailed, error.localizedDescription)))
                    }
                }
            }
            for _ in 0..<min(readConcurrency, paths.count) { enqueue() }
            while let (index, item) = await group.next() {
                results[index] = item
                enqueue()
            }
        }
        return results.compactMap { $0 }
    }

    // MARK: Write

    /// Writes `updates` (tag → value) to one or more files. Matroska files go through mkvpropedit, which can only
    /// set the title; everything else is a single ExifTool run reading its arguments from a file.
    func save(paths: [String], updates: [String: String], keepBackups: Bool) async throws {
        guard !paths.isEmpty, !updates.isEmpty else { return }
        try Self.validate(updates)

        let mkvPaths = paths.filter(FileKinds.isMatroska)
        let exifPaths = paths.filter { !FileKinds.isMatroska($0) }
        for path in mkvPaths { try await saveMatroska(path, updates: updates) }
        guard !exifPaths.isEmpty else { return }

        // Pre-flight every file so a permission problem on file 3 of 50 is reported up front rather than as a
        // confusing partial write.
        var canonicals: [String] = []
        for path in exifPaths {
            let canonical = try Self.canonicalFile(path)
            try Self.preflightWrite(canonical)
            canonicals.append(canonical)
        }

        var lines = updates.sorted { $0.key < $1.key }.map { "-\($0.key)=\($0.value)" }
        lines.append("-charset")
        lines.append("filename=utf8")
        lines.append("--")
        lines.append(contentsOf: canonicals)
        let argumentFile = FileManager.default.temporaryDirectory.appendingPathComponent("metid-\(UUID().uuidString).args")
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: argumentFile)
        defer { try? FileManager.default.removeItem(at: argumentFile) }

        // `-charset exiftool=utf8` makes ExifTool read the argument file as UTF-8, so non-ASCII values survive.
        var arguments = ["-charset", "exiftool=utf8"]
        if !keepBackups { arguments.append("-overwrite_original") }
        arguments += ["-@", argumentFile.path]
        let output = try await runExifTool(arguments)
        guard output.status == 0 else { throw Self.toolError(output) }
    }

    /// Only `Title` has an mkvpropedit equivalent; other tags are skipped, and nothing runs if none is left.
    func saveMatroska(_ path: String, updates: [String: String]) async throws {
        let canonical = try Self.canonicalFile(path)
        var edits: [String] = []
        for (tag, value) in updates.sorted(by: { $0.key < $1.key }) where TagNames.shortName(tag).lowercased() == "title" {
            edits += ["--edit", "info", "--set", "title=\(value)"]
        }
        guard !edits.isEmpty else { return }
        try Self.preflightWrite(canonical)
        guard let mkvpropedit = tools.mkvpropedit else {
            throw MetidError(.sidecarNotFound, "mkvpropedit: not found in the app bundle, in PATH, or in common system locations")
        }
        let output = try await run(executable: mkvpropedit, arguments: [canonical] + edits)
        guard output.status == 0 else {
            // mkvpropedit prints its diagnostics to stdout.
            let stdout = String(decoding: output.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw MetidError(.toolError, !output.stderr.isEmpty ? output.stderr : (!stdout.isEmpty ? stdout : "mkvpropedit exit \(output.status)"))
        }
    }

    /// Saves each file with its own values (batch edits resolve templates per file), one file at a time so one
    /// failure does not stop the rest.
    func bulkSave(_ fileUpdates: [FileUpdate], keepBackups: Bool) async -> [BulkSaveResult] {
        var results: [BulkSaveResult] = []
        for update in fileUpdates {
            do {
                try await save(paths: [update.path], updates: update.updates, keepBackups: keepBackups)
                results.append(BulkSaveResult(path: update.path, error: nil))
            } catch {
                results.append(BulkSaveResult(path: update.path, error: error as? MetidError ?? MetidError(.executionFailed, error.localizedDescription)))
            }
        }
        return results
    }
}
