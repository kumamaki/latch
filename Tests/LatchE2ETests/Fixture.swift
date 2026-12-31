import Foundation

@testable import LatchE2E

/// Packages SwiftPM executables into real `.app` bundles so E2E journeys
/// launch processes with proper macOS app identity (`Info.plist`,
/// `CFBundleIdentifier`, WindowServer ownership, and clean ad-hoc signing).
enum Fixture {
    static func galleryApp(scenario: String? = nil) throws -> LatchApp {
        let journey = try scenario.map { try Journey(scenario: $0) }
        return try galleryApp(journey: journey)
    }

    static func galleryApp(journey: Journey?) throws -> LatchApp {
        let executable = try appExecutable(
            "Gallery", bundleIdentifier: "dev.latch.gallery")
        return LatchApp(
            config: LatchApp.Config(executableURL: executable, slug: "gallery"),
            journey: journey
        )
    }

    static func appExecutable(
        _ name: String,
        bundleIdentifier: String
    ) throws -> URL {
        let source = try binary(name)
        let repo = repositoryRoot
        let appsRoot = repo.appendingPathComponent(".build/latch-e2e-apps", isDirectory: true)
        let bundleURL = appsRoot.appendingPathComponent("\(name).app", isDirectory: true)
        let contentsURL = bundleURL.appendingPathComponent("Contents", isDirectory: true)
        let macOSURL = contentsURL.appendingPathComponent("MacOS", isDirectory: true)
        let executableURL = macOSURL.appendingPathComponent(name)
        let plistURL = contentsURL.appendingPathComponent("Info.plist")
        let stampURL = contentsURL.appendingPathComponent(".latch-source-stamp")

        let fileManager = FileManager.default
        let currentStamp = sourceStamp(for: source)
        let cachedStamp = try? String(contentsOf: stampURL, encoding: .utf8)
        let needsRefresh =
            !fileManager.isExecutableFile(atPath: executableURL.path)
            || !fileManager.fileExists(atPath: plistURL.path)
            || cachedStamp != currentStamp

        if needsRefresh {
            if fileManager.fileExists(atPath: bundleURL.path) {
                try fileManager.removeItem(at: bundleURL)
            }
            try fileManager.createDirectory(at: macOSURL, withIntermediateDirectories: true)
            try fileManager.copyItem(at: source, to: executableURL)
            try fileManager.setAttributes(
                [.posixPermissions: 0o755], ofItemAtPath: executableURL.path)

            let plist: [String: Any] = [
                "CFBundleDevelopmentRegion": "en",
                "CFBundleDisplayName": name,
                "CFBundleExecutable": name,
                "CFBundleIdentifier": bundleIdentifier,
                "CFBundleInfoDictionaryVersion": "6.0",
                "CFBundleName": name,
                "CFBundlePackageType": "APPL",
                "CFBundleShortVersionString": "1.0",
                "CFBundleVersion": "1",
                "LSMinimumSystemVersion": "15.0",
                "NSHighResolutionCapable": true,
                "NSPrincipalClass": "NSApplication",
            ]
            let plistData = try PropertyListSerialization.data(
                fromPropertyList: plist, format: .xml, options: 0)
            try plistData.write(to: plistURL, options: .atomic)
            try adHocSign(bundleURL)
            if let currentStamp {
                try currentStamp.write(to: stampURL, atomically: true, encoding: .utf8)
            }
        }

        return executableURL
    }

    static func binary(_ name: String) throws -> URL {
        let repo = repositoryRoot
        let candidates = [
            repo.appendingPathComponent(".build/out/Products/Debug/\(name)"),
            repo.appendingPathComponent(".build/debug/\(name)"),
            Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent(name),
        ]
        guard
            let candidate = candidates.first(where: {
                FileManager.default.isExecutableFile(atPath: $0.path)
            })
        else {
            throw LatchE2EError.invalidConfig(
                reason:
                    "\(name) binary not built (\(candidates.map(\.path).joined(separator: ", ")))."
            )
        }
        return candidate
    }

    private static var repositoryRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    /// Stamp the bare SwiftPM executable's mtime and size before ad-hoc signing
    /// alters the bundled binary's size.
    private static func sourceStamp(for source: URL) -> String? {
        guard
            let values = try? source.resourceValues(
                forKeys: [.contentModificationDateKey, .fileSizeKey]),
            let date = values.contentModificationDate,
            let size = values.fileSize
        else {
            return nil
        }
        return "\(date.timeIntervalSinceReferenceDate):\(size)"
    }

    private static func adHocSign(_ bundleURL: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        process.arguments = ["--force", "--sign", "-", bundleURL.path]
        let stderr = Pipe()
        process.standardOutput = Pipe()
        process.standardError = stderr
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let output =
                String(data: stderr.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)
                ?? ""
            throw LatchE2EError.appLaunch(
                reason: "codesign failed for \(bundleURL.lastPathComponent): \(output)")
        }
    }
}
