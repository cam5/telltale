import Testing
import Foundation
@testable import TelltaleRecorder

private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
private func read(_ p: String) throws -> String { try String(contentsOf: root.appendingPathComponent(p), encoding: .utf8) }

@Test func recorderReadmeIsTheSourceDocument() throws {
    let src = try read("docs/bundle-readme.md")
    #expect(bundleReadme + "\n" == src)   // a multi-line literal has no final newline; scripts/gen-bundle-readme.sh makes it
    #expect(bundleReadme.contains("ledger.jsonl") && bundleReadme.contains("transcript.json"))
}
@Test func skillIsTheSourceUnderFrontmatter() throws {
    let skill = try read("skills/telltale/SKILL.md")
    #expect(skill.hasPrefix("---\nname: telltale\ndescription: "))
    #expect(skill.hasSuffix(try read("docs/bundle-readme.md")))
}
@Test func everyFileNamedInTheReadmeIsInTheManifestList() {
    for captures in [true, false] {
        let files = manifestFiles(captures: captures)
        #expect(files.contains("README.md") && files.contains("ledger.jsonl") && files.contains("manifest.json"))
        #expect(files.contains("video.mp4") == captures)
    }
}
