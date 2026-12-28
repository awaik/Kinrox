import Foundation
import Testing

/// Source guards for popover content (owner report 2026-12-10).
///
/// A `.help` tooltip inside a popover closes the popover as soon as the pointer moves into
/// it, so its buttons cannot be clicked. Verified with the real cursor: the artist preview
/// closed within a second of entering it and stayed open once its title tooltip was gone.
/// An open popover is also the key window, and AppKit rings its first button in blue unless
/// focus effects are off, which `popoverContent()` does.
@Suite("Popover content") struct PopoverContentTests {
    private static let repository = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private static func sources() -> [(path: String, text: String)] {
        let url = repository.appendingPathComponent("PlayerMac/PlayerMac")
        let files = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil)
        return (files?.allObjects as? [URL] ?? []).filter { $0.pathExtension == "swift" }
            .compactMap { file in
                (try? String(contentsOf: file, encoding: .utf8)).map {
                    (String(file.path.dropFirst(repository.path.count + 1)), $0)
                }
            }
    }

    /// Views shown as the content of a popover somewhere in the Mac app.
    private static let contentViews = [
        "ArtistPreviewPopover", "AlbumPreviewPopover", "LikePopover", "LocalAudioQueuePopover",
        "ScreensaverPicker", "MediaListPopover", "MediaListRow",
    ]

    @Test("Every popover's content disables focus rings")
    func everyPopoverUsesPopoverContent() {
        let sources = Self.sources()
        #expect(sources.count > 100)
        var offenders: [String] = []
        for source in sources {
            let lines = source.text.components(separatedBy: "\n")
            for (index, line) in lines.enumerated() where line.contains(".popover(") {
                let following = lines[index..<min(lines.count, index + 16)].joined(separator: "\n")
                if !following.contains(".popoverContent()") {
                    offenders.append("\(source.path):\(index + 1)")
                }
            }
        }
        #expect(offenders.isEmpty, "Apply .popoverContent() to the popover's content: \(offenders)")
    }

    @Test("Popover content has no tooltips")
    func noTooltipsInPopovers() throws {
        var found: Set<String> = []
        var offenders: [String] = []
        for source in Self.sources() {
            for name in Self.contentViews {
                let start = try Regex("\\nstruct \(name)\\b[^\\n]*\\{")
                for match in source.text.matches(of: start) {
                    found.insert(name)
                    let rest = source.text[match.range.upperBound...]
                    let end = rest.range(of: "\n}")?.lowerBound ?? rest.endIndex
                    let body = rest[..<end]
                    if body.contains(".help(") || body.contains("hoverHelp(") {
                        offenders.append("\(source.path): \(name)")
                    }
                }
            }
        }
        #expect(found == Set(Self.contentViews), "Missing popover views: \(found)")
        #expect(offenders.isEmpty, "Remove .help from popover content: \(offenders)")
    }
}
