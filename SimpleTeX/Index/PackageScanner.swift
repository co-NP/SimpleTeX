import Foundation

/// Commands and environments that the loaded class and packages define.
nonisolated struct PackageDefinitions: Sendable, Equatable {
    var commands: Set<String> = []
    var environments: Set<String> = []
}

/// Finds package sources with `kpsewhich` and collects what they define, following
/// `\RequirePackage` and `\input`. Results are cached for the life of the app.
actor PackageScanner {
    static let shared = PackageScanner()

    private var cache: [String: PackageDefinitions] = [:]   // keyed by file name, e.g. "amsmath.sty"
    private var locations: [String: String?] = [:]

    /// Definitions from the LaTeX kernel, the document class and the given packages (and everything they load).
    func definitions(documentClass: String?, packages: [String]) -> PackageDefinitions {
        var roots = ["latex.ltx"]
        if let documentClass { roots.append(documentClass + ".cls") }
        roots += packages.map { $0.hasSuffix(".sty") ? $0 : $0 + ".sty" }

        resolve(roots)
        var result = PackageDefinitions()
        for root in roots {
            let found = definitions(of: root, depth: 0, stack: [])
            result.commands.formUnion(found.commands)
            result.environments.formUnion(found.environments)
        }
        return result
    }

    /// Everything `name` defines, including the files it loads. `stack` guards against cycles.
    private func definitions(of name: String, depth: Int, stack: Set<String>) -> PackageDefinitions {
        if let cached = cache[name] { return cached }
        guard depth < 8, !stack.contains(name),
              let path = locations[name] ?? nil,
              let data = FileManager.default.contents(atPath: path) else { return PackageDefinitions() }

        let found = SymbolParser.definitions(inPackageSource: String(decoding: data, as: UTF8.self))
        var own = PackageDefinitions(commands: found.commands, environments: found.environments)
        let children = found.packages.map { $0.hasSuffix(".sty") ? $0 : $0 + ".sty" }
            + found.classes.map { $0 + ".cls" }
            + found.inputs
        resolve(children)
        let childStack = stack.union([name])
        for child in children {
            let sub = definitions(of: child, depth: depth + 1, stack: childStack)
            own.commands.formUnion(sub.commands)
            own.environments.formUnion(sub.environments)
        }
        cache[name] = own
        return own
    }

    /// Looks up unresolved file names with a single `kpsewhich` call.
    private func resolve(_ names: [String]) {
        let missing = Array(Set(names.filter { locations[$0] == nil }))
        guard !missing.isEmpty else { return }
        guard let kpsewhich = TeXEnvironment.find("kpsewhich") else {
            for name in missing { locations[name] = .some(nil) }
            return
        }
        let process = Process()
        process.executableURL = kpsewhich
        process.arguments = missing
        process.environment = TeXEnvironment.processEnvironment
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            for name in missing { locations[name] = .some(nil) }
            return
        }
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()

        var found: [String: String] = [:]
        for line in output.split(separator: "\n") {
            let path = String(line)
            found[(path as NSString).lastPathComponent] = path
        }
        for name in missing { locations[name] = .some(found[(name as NSString).lastPathComponent]) }
    }
}
