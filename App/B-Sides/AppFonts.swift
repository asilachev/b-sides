import CoreText
import Foundation
import os

/// The faces bundled in `Fonts/` (docs/design.md → Look, #51), registered for this process at
/// launch on the iPhone and the Mac alike, so neither needs `UIAppFonts` nor
/// `ATSApplicationFontsPath`. `Fonts/README.md` holds each file's source, version and licence.
enum AppFonts {
    /// A bundled face: its file in the app's resources and the PostScript name `Typeface` asks for.
    struct Face: Sendable {
        let file: String
        let postScriptName: String
    }

    static let display = Face(file: "FiraSansExtraCondensed-ExtraBold", postScriptName: "FiraSansExtraCondensed-ExtraBold")
    static let monoRegular = Face(file: "IBMPlexMono-Regular", postScriptName: "IBMPlexMono")
    static let monoMedium = Face(file: "IBMPlexMono-Medium", postScriptName: "IBMPlexMono-Medm")
    static let all = [display, monoRegular, monoMedium]

    private static let logger = Logger(subsystem: "com.silachev.bsides", category: "fonts")

    /// Registers every face once, before the first view asks for one. Safe to call again.
    static func register() {
        _ = registered
    }

    /// Whether `Typeface` can use a face: registered now, or already known to the system. When a
    /// face is missing `Typeface` falls back to the system's faces rather than to Helvetica.
    static func isAvailable(_ face: Face) -> Bool {
        registered.contains(face.postScriptName)
    }

    /// The PostScript names that resolve after registration. A `static let` runs once, thread-safely.
    private static let registered: Set<String> = {
        var available = Set<String>()
        for face in all {
            if let url = Bundle.main.url(forResource: face.file, withExtension: "ttf") {
                var error: Unmanaged<CFError>?
                if !CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error) {
                    // Already registered is fine; anything else is logged and checked below.
                    let reason = error?.takeRetainedValue().localizedDescription ?? "unknown"
                    logger.debug("Registering \(face.file, privacy: .public) said: \(reason, privacy: .public)")
                }
            } else {
                logger.error("Font file \(face.file, privacy: .public).ttf is missing from the bundle")
            }
            if resolves(face.postScriptName) {
                available.insert(face.postScriptName)
            } else {
                logger.error("Font \(face.postScriptName, privacy: .public) is unavailable; using the system face")
            }
        }
        logger.info("Fonts available: \(available.sorted().joined(separator: ", "), privacy: .public)")
        #if DEBUG
        // A debug build stops here, so a missing or misnamed face shows up at once (#51).
        assert(available.count == all.count, "Bundled fonts missing: \(Set(all.map(\.postScriptName)).subtracting(available))")
        #endif
        return available
    }()

    /// Whether CoreText finds the font itself, not its substitute for an unknown name.
    private static func resolves(_ postScriptName: String) -> Bool {
        let font = CTFontCreateWithName(postScriptName as CFString, 12, nil)
        return CTFontCopyPostScriptName(font) as String == postScriptName
    }
}
