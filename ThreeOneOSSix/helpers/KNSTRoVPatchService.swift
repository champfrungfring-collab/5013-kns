import Foundation

struct KNSTRoVPathHit: Identifiable, Hashable {
    let filename: String
    let relativePath: String

    var id: String { filename + "\0" + relativePath }
}

struct KNSTRoVInspection: Equatable {
    let isInstalled: Bool
    let isApplied: Bool
    let hits: [KNSTRoVPathHit]
}

enum KNSTRoVPatchError: LocalizedError {
    case gameNotInstalled
    case exportMissing(String)
    case payloadTargetNotFound(String)
    case noBackupFound
    case patchEngine(PatchPackageError)
    case unexpected(String)

    var errorDescription: String? {
        switch self {
        case .gameNotInstalled:
            return "ไม่พบ RoV TH (com.garena.game.kgth) ในเครื่อง"
        case .exportMissing(let names):
            return "ไม่มีไฟล์แพตช์ใน KNS-Patch: \(names) — ติดตั้ง IPA ที่มี CoreAssets หรือเปิดออนไลน์ให้ดึงสำเร็จก่อน"
        case .payloadTargetNotFound(let names):
            return "หา \(names) ในเกมไม่เจอตอนใส่แพตช์ — กดดึง path ใหม่ หรือเปิดเกมแล้วลองอีกครั้ง"
        case .noBackupFound:
            return "ไม่มี backup สำหรับคืนค่า"
        case .patchEngine(let error):
            return error.localizedDescription
        case .unexpected(let msg):
            return msg
        }
    }
}

/// RoV TH patch apply — single target `com.garena.game.kgth`, same path scan as 3105 AOVPatchService.
enum KNSTRoVPatchService {
    static let projectID = UUID(uuidString: "A0F1F1C5-5013-4A07-9C2E-000000000501")!
    private static let maximumSearchDepth = 10

    static func inspect() -> KNSTRoVInspection {
        let applied = DevicePatchService.latestReceipt(projectID: projectID) != nil
        guard let granted = withGrantedRoVContainer({ containerURL, _ in
            scanPayloadPaths(containerPath: containerURL.path)
        }) else {
            return KNSTRoVInspection(isInstalled: false, isApplied: applied, hits: [])
        }
        return KNSTRoVInspection(isInstalled: true, isApplied: applied, hits: granted)
    }

    static func scanPayloadPaths(containerPath: String? = nil) -> [KNSTRoVPathHit] {
        if let containerPath,
           ContainerStore.isApplicationContainerPath(containerPath) {
            let containerURL = PatchPathValidator.canonicalFileURL(
                URL(fileURLWithPath: containerPath, isDirectory: true)
            )
            return payloadHits(in: containerURL)
        }
        guard let hits = withGrantedRoVContainer({ containerURL, _ in
            payloadHits(in: containerURL)
        }) else {
            return []
        }
        return hits
    }

    static func apply() throws -> [String] {
        try KNSOnlineSourceService.ensureExportPayloadsAvailable()
        guard let granted = withGrantedRoVContainer({ containerURL, _ in
            containerURL
        }) else {
            throw KNSTRoVPatchError.gameNotInstalled
        }
        let containerURL = granted
        let exportDir = KNSOnlineSourceService.exportDirectory()

        var activeGrants: [Int64] = []
        defer { activeGrants.forEach { SandboxAccess.release($0) } }
        func retainGrant(to path: String) {
            let handle = ContainerStore.grantContainerAccess(path)
            if handle >= 0 { activeGrants.append(handle) }
        }
        retainGrant(to: containerURL.path)

        if let existingReceipt = DevicePatchService.latestReceipt(projectID: projectID) {
            do {
                try DevicePatchService.restore(receipt: existingReceipt, allowChangedTargets: true)
                log("kns-rov: restored previous backup before re-apply")
            } catch let error as PatchPackageError {
                throw KNSTRoVPatchError.patchEngine(error)
            } catch {
                throw KNSTRoVPatchError.unexpected(error.localizedDescription)
            }
        }

        var rules: [PatchRule] = []
        for filename in KNSConfig.rovPayloadFilenames {
            let sourceURL = exportDir.appendingPathComponent(filename)
            guard FileManager.default.fileExists(atPath: sourceURL.path) else {
                log("kns-rov: skip missing export \(filename)")
                continue
            }
            let payloadData: Data
            do {
                payloadData = try Data(contentsOf: sourceURL, options: [.mappedIfSafe])
            } catch {
                throw KNSTRoVPatchError.unexpected(error.localizedDescription)
            }
            guard !payloadData.isEmpty else {
                throw KNSTRoVPatchError.exportMissing(filename)
            }
            let matchedPaths = findPayloadRelativePaths(in: containerURL, filename: filename)
            guard !matchedPaths.isEmpty else {
                log("kns-rov: no \(filename) inside \(KNSConfig.rovBundleID)")
                continue
            }
            for relativePath in matchedPaths {
                rules.append(
                    PatchRule(
                        bundleID: KNSConfig.rovBundleID,
                        relativePath: relativePath,
                        replacementFilename: filename,
                        replacementData: payloadData
                    )
                )
            }
        }

        guard !rules.isEmpty else {
            let exportDir = KNSOnlineSourceService.exportDirectory()
            let missingExports = KNSConfig.rovPayloadFilenames.filter {
                !FileManager.default.fileExists(atPath: exportDir.appendingPathComponent($0).path)
            }
            if !missingExports.isEmpty {
                throw KNSTRoVPatchError.exportMissing(missingExports.joined(separator: ", "))
            }
            throw KNSTRoVPatchError.payloadTargetNotFound(KNSConfig.rovPayloadFilenames.joined(separator: ", "))
        }

        let project = PatchProject(
            id: projectID,
            name: "KNS — RoV TH",
            author: "5013",
            isPrivate: false,
            bundleIdentifiers: [KNSConfig.rovBundleID],
            directories: [],
            rules: rules
        )

        do {
            _ = try DevicePatchService.apply(project: project)
            try writeBoundUDID(into: containerURL)
            let paths = rules.map(\.relativePath)
            log("kns-rov: applied \(rules.count) rule(s) -> \(paths.joined(separator: ", "))")
            return paths
        } catch let error as PatchPackageError {
            throw KNSTRoVPatchError.patchEngine(error)
        } catch {
            throw KNSTRoVPatchError.unexpected(error.localizedDescription)
        }
    }

    static func restore() throws {
        guard let receipt = DevicePatchService.latestReceipt(projectID: projectID) else {
            throw KNSTRoVPatchError.noBackupFound
        }
        do {
            try DevicePatchService.restore(receipt: receipt, allowChangedTargets: true)
            if let containerPath = ContainerStore.resolveAppContainerPath(bundleID: KNSConfig.rovBundleID) {
                let udidURL = URL(fileURLWithPath: containerPath, isDirectory: true)
                    .appendingPathComponent("Documents/kns_udid.txt")
                try? FileManager.default.removeItem(at: udidURL)
            }
            log("kns-rov: restored RoV payloads from backup")
        } catch let error as PatchPackageError {
            throw KNSTRoVPatchError.patchEngine(error)
        } catch {
            throw KNSTRoVPatchError.unexpected(error.localizedDescription)
        }
    }

    static func absolutePath(containerPath: String, relativePath: String) -> String {
        containerPath
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            .appending("/")
            .appending(relativePath)
    }

    private static func writeBoundUDID(into containerURL: URL) throws {
        let udid = KeyAuthManager.boundUDID()
        guard udid.count >= 8 else {
            throw KNSTRoVPatchError.unexpected("ไม่พบ UDID ที่ผูกคีย์")
        }
        let dir = containerURL.appendingPathComponent("Documents", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try udid.write(to: dir.appendingPathComponent("kns_udid.txt"), atomically: true, encoding: .utf8)
    }

    private static func payloadHits(in containerURL: URL) -> [KNSTRoVPathHit] {
        var hits: [KNSTRoVPathHit] = []
        for filename in KNSConfig.rovPayloadFilenames {
            for relative in findPayloadRelativePaths(in: containerURL, filename: filename) {
                hits.append(KNSTRoVPathHit(filename: filename, relativePath: relative))
            }
        }
        return hits.sorted {
            $0.filename == $1.filename
                ? $0.relativePath < $1.relativePath
                : $0.filename < $1.filename
        }
    }

    /// iOS 26+ needs a retained sandbox grant before enumerating another app's container.
    private static func withGrantedRoVContainer<T>(
        _ body: (URL, String) throws -> T
    ) rethrows -> T? {
        var grants: [Int64] = []
        defer { grants.forEach { SandboxAccess.release($0) } }
        func retainGrant(to path: String) {
            let handle = ContainerStore.grantContainerAccess(path)
            if handle >= 0 { grants.append(handle) }
        }
        guard let containerPath = ContainerStore.resolveAppContainerPath(
            bundleID: KNSConfig.rovBundleID,
            prepareAccess: { retainGrant(to: $0) }
        ),
              ContainerStore.isApplicationContainerPath(containerPath) else {
            return nil
        }
        retainGrant(to: containerPath)
        let containerURL = PatchPathValidator.canonicalFileURL(
            URL(fileURLWithPath: containerPath, isDirectory: true)
        )
        return try body(containerURL, containerPath)
    }

    static func findPayloadRelativePaths(
        in containerRoot: URL,
        filename: String,
        fileManager: FileManager = .default
    ) -> [String] {
        let documentsURL = containerRoot.appendingPathComponent("Documents", isDirectory: true)
        let inDocuments = scanDirectory(
            documentsURL,
            relativeTo: containerRoot,
            filename: filename,
            fileManager: fileManager
        )
        let scanned: [String]
        if !inDocuments.isEmpty {
            scanned = inDocuments
        } else {
            scanned = scanDirectory(
                containerRoot,
                relativeTo: containerRoot,
                filename: filename,
                skipTopLevelNames: ["tmp", ".Trash", "SystemData"],
                fileManager: fileManager
            )
        }
        if !scanned.isEmpty {
            return scanned
        }
        return installFallbackRelativePaths(in: containerRoot, filename: filename, fileManager: fileManager)
    }

    private static func installFallbackRelativePaths(
        in containerRoot: URL,
        filename: String,
        fileManager: FileManager
    ) -> [String] {
        let installRelative = KNSConfig.rovInstallRelativePath(for: filename)
        guard let canonical = try? PatchPathValidator.canonicalRelativePath(installRelative) else {
            return []
        }
        let targetURL = containerRoot.appendingPathComponent(installRelative)
        var isDirectory: ObjCBool = false
        if fileManager.fileExists(atPath: targetURL.path, isDirectory: &isDirectory), !isDirectory.boolValue {
            return [canonical]
        }
        let docs = containerRoot.appendingPathComponent("Documents", isDirectory: true)
        var docsIsDir: ObjCBool = false
        if fileManager.fileExists(atPath: docs.path, isDirectory: &docsIsDir), docsIsDir.boolValue {
            log("kns-rov: IFix install target for \(filename) -> \(canonical)")
            return [canonical]
        }
        return []
    }

    private static func scanDirectory(
        _ directoryURL: URL,
        relativeTo containerRoot: URL,
        filename: String,
        skipTopLevelNames: Set<String> = [],
        fileManager: FileManager
    ) -> [String] {
        let rootPath = PatchPathValidator.canonicalFileURL(containerRoot).path
        let rootPrefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        var results: [String] = []
        var seen = Set<String>()

        guard let enumerator = fileManager.enumerator(
            at: directoryURL,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .isDirectoryKey],
            options: [.skipsPackageDescendants]
        ) else {
            return []
        }

        for case let candidateURL as URL in enumerator {
            if enumerator.level > maximumSearchDepth {
                enumerator.skipDescendants()
                continue
            }
            if !skipTopLevelNames.isEmpty,
               enumerator.level == 1,
               skipTopLevelNames.contains(candidateURL.lastPathComponent) {
                enumerator.skipDescendants()
                continue
            }

            guard let values = try? candidateURL.resourceValues(
                forKeys: [.isRegularFileKey, .isSymbolicLinkKey]
            ) else {
                continue
            }
            if values.isSymbolicLink == true {
                enumerator.skipDescendants()
                continue
            }
            guard values.isRegularFile == true,
                  candidateURL.lastPathComponent.caseInsensitiveCompare(filename) == .orderedSame else {
                continue
            }

            let canonicalPath = PatchPathValidator.canonicalFileURL(candidateURL).path
            guard canonicalPath.hasPrefix(rootPrefix) else { continue }
            let rawRelative = String(canonicalPath.dropFirst(rootPrefix.count))
            guard let canonicalRelative = try? PatchPathValidator.canonicalRelativePath(rawRelative),
                  seen.insert(canonicalRelative).inserted else {
                continue
            }
            results.append(canonicalRelative)
        }

        return results.sorted()
    }
}