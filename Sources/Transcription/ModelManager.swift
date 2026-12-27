import CryptoKit
import Foundation

/// Optional downloader interface for future user-initiated model downloads.
/// MeetingEngine remains 100% functional offline when no downloader is configured or offline mode is enabled.
protocol ModelDownloader: Sendable {
    func download(model: TranscriptionModel,
                  destinationDirectory: URL,
                  progress: @Sendable (Double) -> Void) async throws
}

struct ModelValidationReport: Equatable, Sendable {
    let modelID: String
    let status: ModelInstallStatus
    let verifiedFiles: Int
    let missingFiles: [String]
    let corruptedFiles: [String]

    var isValid: Bool { status == .installed }
}

/// Manages local model installation, offline directory import, SHA-256 integrity validation,
/// model switching, missing/corrupted detection, and safe deletion outside the Git repository.
actor ModelManager {
    static var defaultModelsRoot: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MeetingEngine/Models", isDirectory: true)
    }

    let modelsRoot: URL
    let registry: ModelRegistry
    private var activeModelID: String?
    private let downloader: (any ModelDownloader)?

    private static let forbiddenExecutableExtensions: Set<String> = [
        "sh", "zsh", "bash", "command", "py", "rb", "pl", "js", "applescript", "scpt",
        "dylib", "so", "bundle", "app", "pkg", "dmg", "exe", "dll"
    ]

    init(modelsRoot: URL = ModelManager.defaultModelsRoot,
         registry: ModelRegistry? = nil,
         downloader: (any ModelDownloader)? = nil) {
        self.modelsRoot = modelsRoot.standardizedFileURL
        self.registry = registry ?? ModelRegistry(
            registryURL: modelsRoot.appendingPathComponent("registry.json")
        )
        self.downloader = downloader
    }

    func selectedModelID() -> String? {
        activeModelID
    }

    /// Imports model assets from a user-supplied local directory without requiring internet access.
    /// Rejects symlinks escaping the source tree and executable binaries/scripts, verifies required files
    /// and expected SHA-256 checksums, and records a verified manifest in `ModelRegistry`.
    @discardableResult
    func importLocalModel(from sourceDirectory: URL,
                          descriptor: TranscriptionModel) async throws -> TranscriptionModel {
        let fm = FileManager.default
        let resolvedSource = sourceDirectory.resolvingSymlinksInPath().standardizedFileURL
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: resolvedSource.path, isDirectory: &isDir), isDir.boolValue else {
            throw TranscriptionError.unsafeModelImport("Source path is not an accessible directory.")
        }

        // Validate safety and compute SHA-256 checksums of every regular file in the source directory.
        let computedChecksums = try inspectAndHashDirectory(resolvedSource)

        // Verify all required files/subdirectories exist.
        let missingRequired = findMissingRequiredEntries(descriptor.requiredFiles, in: resolvedSource)
        if !missingRequired.isEmpty {
            throw TranscriptionError.modelCorrupted(
                modelID: descriptor.id,
                reason: "Missing required model asset(s): \(missingRequired.joined(separator: ", "))"
            )
        }

        // If descriptor specifies expected checksums, verify every single one before copying.
        if let expected = descriptor.integrity {
            for (relPath, expectedHex) in expected.fileChecksums {
                guard let actualHex = computedChecksums[relPath] else {
                    throw TranscriptionError.modelIntegrityFailed(
                        modelID: descriptor.id,
                        reason: "Expected file \"\(relPath)\" is missing."
                    )
                }
                guard actualHex.lowercased() == expectedHex.lowercased() else {
                    throw TranscriptionError.modelIntegrityFailed(
                        modelID: descriptor.id,
                        reason: "Checksum mismatch for \"\(relPath)\"."
                    )
                }
            }
        }

        let destination = try safeDestinationURL(providerID: descriptor.providerID, modelID: descriptor.id)
        try fm.createDirectory(at: modelsRoot, withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])
        let providerDir = destination.deletingLastPathComponent()
        try fm.createDirectory(at: providerDir, withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])
        if fm.fileExists(atPath: destination.path) {
            try fm.removeItem(at: destination)
        }
        try fm.copyItem(at: resolvedSource, to: destination)

        var installed = descriptor
        installed.location = destination
        installed.installStatus = .installed
        installed.integrity = ModelIntegrityManifest(algorithm: "SHA-256", fileChecksums: computedChecksums)
        try await registry.register(installed)
        return installed
    }

    /// Optional explicit download hook. Never called automatically; fails closed when offlineOnly is true.
    @discardableResult
    func downloadModel(id: String,
                       offlineOnly: Bool = true,
                       progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> TranscriptionModel {
        guard !offlineOnly else {
            throw TranscriptionError.offlineRequired("Downloads are disabled in offline mode. Import local model files instead.")
        }
        guard let downloader else {
            throw TranscriptionError.offlineRequired("No optional model downloader is configured in this build.")
        }
        guard let descriptor = await registry.model(id: id) else {
            throw TranscriptionError.modelNotFound(id)
        }
        let staging = FileManager.default.temporaryDirectory
            .appendingPathComponent("MeetingEngine-ModelStaging-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: staging) }
        try await downloader.download(model: descriptor, destinationDirectory: staging, progress: progress)
        return try await importLocalModel(from: staging, descriptor: descriptor)
    }

    /// Validates that an installed model exists on disk, has all required files, and passes SHA-256 checks.
    @discardableResult
    func validateModel(id: String) async throws -> ModelValidationReport {
        guard var model = await registry.model(id: id) else {
            throw TranscriptionError.modelNotFound(id)
        }
        guard let location = model.location else {
            model.installStatus = .notInstalled
            try await registry.update(model)
            return ModelValidationReport(modelID: id, status: .notInstalled, verifiedFiles: 0,
                                         missingFiles: model.requiredFiles, corruptedFiles: [])
        }

        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: location.path, isDirectory: &isDir), isDir.boolValue else {
            model.installStatus = .missingFiles
            try await registry.update(model)
            if activeModelID == id { activeModelID = nil }
            return ModelValidationReport(modelID: id, status: .missingFiles, verifiedFiles: 0,
                                         missingFiles: model.requiredFiles, corruptedFiles: [])
        }

        let missingRequired = findMissingRequiredEntries(model.requiredFiles, in: location)
        if !missingRequired.isEmpty {
            model.installStatus = .missingFiles
            try await registry.update(model)
            if activeModelID == id { activeModelID = nil }
            return ModelValidationReport(modelID: id, status: .missingFiles, verifiedFiles: 0,
                                         missingFiles: missingRequired, corruptedFiles: [])
        }

        var missingFromManifest: [String] = []
        var corrupted: [String] = []
        var verified = 0

        if let manifest = model.integrity {
            for (relPath, expectedHex) in manifest.fileChecksums.sorted(by: { $0.key < $1.key }) {
                let fileURL = location.appendingPathComponent(relPath)
                guard fm.fileExists(atPath: fileURL.path) else {
                    missingFromManifest.append(relPath)
                    continue
                }
                let actualHex = try Self.sha256Hex(of: fileURL)
                if actualHex.lowercased() == expectedHex.lowercased() {
                    verified += 1
                } else {
                    corrupted.append(relPath)
                }
            }
        }

        let status: ModelInstallStatus
        if !corrupted.isEmpty {
            status = .corrupted
        } else if !missingFromManifest.isEmpty {
            status = .missingFiles
        } else {
            status = .installed
        }

        if model.installStatus != status {
            model.installStatus = status
            try await registry.update(model)
        }
        if status != .installed && activeModelID == id {
            activeModelID = nil
        }
        return ModelValidationReport(modelID: id, status: status, verifiedFiles: verified,
                                     missingFiles: missingFromManifest, corruptedFiles: corrupted)
    }

    /// Selects a validated locally installed model for subsequent transcription sessions.
    func selectActiveModel(id: String) async throws -> TranscriptionModel {
        let report = try await validateModel(id: id)
        guard report.isValid, let model = await registry.model(id: id) else {
            switch report.status {
            case .corrupted:
                throw TranscriptionError.modelCorrupted(
                    modelID: id,
                    reason: "Corrupted file(s): \(report.corruptedFiles.joined(separator: ", "))"
                )
            case .missingFiles:
                throw TranscriptionError.modelNotInstalled(id)
            default:
                throw TranscriptionError.modelNotInstalled(id)
            }
        }
        activeModelID = id
        return model
    }

    /// Deletes a locally installed model directory strictly confined under `modelsRoot`.
    func deleteModel(id: String) async throws {
        guard var model = await registry.model(id: id) else {
            throw TranscriptionError.modelNotFound(id)
        }
        if let location = model.location {
            let resolvedRoot = modelsRoot.resolvingSymlinksInPath().standardizedFileURL.path
            let resolvedTarget = location.resolvingSymlinksInPath().standardizedFileURL.path
            guard resolvedTarget.hasPrefix(resolvedRoot + "/") else {
                throw TranscriptionError.storageError("Refused to delete model path outside local model storage.")
            }
            if FileManager.default.fileExists(atPath: resolvedTarget) {
                try FileManager.default.removeItem(atPath: resolvedTarget)
            }
        }
        if activeModelID == id { activeModelID = nil }
        model.location = nil
        model.installStatus = .notInstalled
        model.integrity = nil
        try await registry.update(model)
    }

    private func safeDestinationURL(providerID: String, modelID: String) throws -> URL {
        let safeProvider = sanitizePathComponent(providerID)
        let safeModel = sanitizePathComponent(modelID)
        guard !safeProvider.isEmpty, !safeModel.isEmpty else {
            throw TranscriptionError.unsafeModelImport("Invalid provider or model identifier.")
        }
        return modelsRoot
            .appendingPathComponent(safeProvider, isDirectory: true)
            .appendingPathComponent(safeModel, isDirectory: true)
    }

    private func sanitizePathComponent(_ value: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._-"))
        let filtered = value.unicodeScalars.filter { allowed.contains($0) }
        let result = String(String.UnicodeScalarView(filtered))
        if result == "." || result == ".." { return "" }
        return result
    }

    private func findMissingRequiredEntries(_ required: [String], in root: URL) -> [String] {
        let fm = FileManager.default
        return required.filter { entry in
            !fm.fileExists(atPath: root.appendingPathComponent(entry).path)
        }
    }

    private func inspectAndHashDirectory(_ root: URL) throws -> [String: String] {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .isExecutableKey],
            options: [.skipsHiddenFiles]
        ) else {
            throw TranscriptionError.storageError("Could not enumerate model directory.")
        }

        let rootPrefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
        var checksums: [String: String] = [:]

        for case let fileURL as URL in enumerator {
            let values = try fileURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .isExecutableKey])
            if values.isSymbolicLink == true {
                let target = fileURL.resolvingSymlinksInPath().standardizedFileURL.path
                guard target.hasPrefix(rootPrefix) else {
                    throw TranscriptionError.unsafeModelImport("Symlink escapes model directory: \(fileURL.lastPathComponent)")
                }
                continue
            }
            guard values.isRegularFile == true else { continue }
            let ext = fileURL.pathExtension.lowercased()
            if Self.forbiddenExecutableExtensions.contains(ext) {
                throw TranscriptionError.unsafeModelImport("Executable or script file is not permitted in a model bundle: \(fileURL.lastPathComponent)")
            }
            if try Self.looksLikeMachOOrScript(fileURL) {
                throw TranscriptionError.unsafeModelImport("File contains executable code header: \(fileURL.lastPathComponent)")
            }

            let fullPath = fileURL.resolvingSymlinksInPath().standardizedFileURL.path
            guard fullPath.hasPrefix(rootPrefix) else {
                throw TranscriptionError.unsafeModelImport("File resolves outside model directory.")
            }
            let relative = String(fullPath.dropFirst(rootPrefix.count))
            checksums[relative] = try Self.sha256Hex(of: fileURL)
        }
        return checksums
    }

    private static func looksLikeMachOOrScript(_ url: URL) throws -> Bool {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        guard let header = try handle.read(upToCount: 4), header.count >= 2 else { return false }
        let bytes = [UInt8](header)
        // Shebang script (#!)
        if bytes[0] == 0x23 && bytes[1] == 0x21 { return true }
        guard bytes.count == 4 else { return false }
        let magic = (UInt32(bytes[0]) << 24) | (UInt32(bytes[1]) << 16) | (UInt32(bytes[2]) << 8) | UInt32(bytes[3])
        // Mach-O 32/64/universal magic values (both byte orders)
        let machOMagics: Set<UInt32> = [
            0xFEEDFACE, 0xCEFAEDFE, 0xFEEDFACF, 0xCFFAEDFE, 0xCAFEBABE, 0xBEBAFECA
        ]
        return machOMagics.contains(magic)
    }

    static func sha256Hex(of fileURL: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 65_536), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}
