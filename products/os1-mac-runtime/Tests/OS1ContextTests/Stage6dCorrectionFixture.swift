import Foundation
import OS1Context

/// Release 6d (lead decisions S6D-L1 to S6D-L13): corrections, the follow-up.
/// - A-OPT (S6D-L8): the latest correction decides the reply language.
/// No provider, model or network call.
func runStage6dCorrectionFixtures() throws {
    var checks = 0, failed = 0, group = ""
    let collect = ProcessInfo.processInfo.environment["OS1_FIXTURE_COLLECT_FAILURES"] == "1"
    func check(_ pass: Bool, _ label: String) throws {
        guard pass else {
            guard collect else { throw NSError(domain: "Stage6dCorrectionFixture", code: 1, userInfo: [NSLocalizedDescriptionKey: label]) }
            failed += 1; FileHandle.standardError.write(Data("FAILED CHECK [\(group)] \(label)\n".utf8)); return
        }
        checks += 1
    }
    let groups: [(String, ((Bool, String) throws -> Void) throws -> Void)] = [
        ("S6D-L8 A-OPT: the latest correction decides the language", runFix6dLanguage),
    ]
    for (name, body) in groups {
        group = name
        let before = checks + failed
        do { try body(check) } catch let error where collect {
            failed += 1; FileHandle.standardError.write(Data("FAILED GROUP [\(name)] stopped: \(error)\n".utf8))
        }
        if collect { FileHandle.standardError.write(Data("GROUP [\(name)] \(checks + failed - before) checks\n".utf8)) }
    }
    if failed > 0 { throw NSError(domain: "Stage6dCorrectionFixture", code: 1, userInfo: [NSLocalizedDescriptionKey: "\(failed) checks failed"]) }
    print("Release 6d (S6D-L1 to S6D-L13, corrections): \(checks) checks OK; model calls 0")
}

private typealias D6BB = RCCNativeCatalogBuilder
private typealias D6S3 = Stage6bFix3Shared

private func fix6dFollow(_ original: String, _ corrections: [String]) -> String {
    corrections.reduce(original) { ExecutionSteering.continuation(original: $0, correction: $1) }
}

// MARK: A-OPT (S6D-L8)

private func runFix6dLanguage(_ check: (Bool, String) throws -> Void) throws {
    let lang = { (text: String) in OS1ReplyLanguage.forRequest(text, outputLanguage: "auto") }
    let longKO = "이 함수의 에러 처리를 전부 다시 리뷰하고 테스트도 같이 돌려줘"
    let longEN = "Please review the whole error handling of this function and run the tests as well"
    // The three examples of stage8a design 2.9, through ExecutionSteering.continuation.
    try check(lang(fix6dFollow(longKO, ["그게 아니라 테스트는 빼줘"])) == "ko", "a Korean correction after a Korean original reads Korean")
    try check(lang(fix6dFollow(longKO, ["Actually, skip the tests"])) == "en", "an English correction after a Korean original reads English")
    try check(lang(fix6dFollow(longEN, ["아니 opus"])) == "ko", "'아니 opus' after a long English original reads Korean")
    try check(lang(fix6dFollow(longEN, ["Actually, skip the tests"])) == "en", "an English correction after an English original reads English")
    // A correction with no Korean or Latin words: the older parts decide, recursively.
    try check(lang(fix6dFollow(longKO, ["123"])) == "ko" && lang(fix6dFollow(longEN, ["123"])) == "en",
              "a correction without words leaves the original's language")
    try check(lang(fix6dFollow(longKO, ["Actually, shorter", "42"])) == "en", "the newest correction with words decides (nested)")
    try check(lang(fix6dFollow(longEN, ["더 짧게 해줘", "Actually, keep the tests"])) == "en", "the newest of two corrections decides")
    // Non-continuation texts are unchanged (the rule of `detect`).
    for text in [longKO, longEN, "OpenClaw gateway 다시 restart 하고 확인해줘", "Fetch it", "123", "Привет мир"] {
        try check(lang(text) == OS1ReplyLanguage.detect(text),
                  "a text that is no continuation keeps detect: \(text.prefix(20))")
    }
    // A pinned response language still wins.
    try check(OS1ReplyLanguage.forRequest(fix6dFollow(longKO, ["Actually, skip the tests"]), outputLanguage: "ko") == "ko",
              "a pinned Korean response language wins over an English correction")
    // explicitConstraintMessage on an out-of-scope correction follows the correction's language.
    let thread = fix6dFollow("claude-opus-4-8로 이 함수 리뷰해줘", ["Actually, use gpt-5.6-sol"])
    var input = try D6S3.legacy(thread, preference: "claude")
    input.replyLanguage = OS1ReplyLanguage.forRequest(thread, outputLanguage: "auto")
    try check(D6BB.v1Reading(input).exact == .outOfScope("gpt-5.6-sol"), "the out-of-scope row holds gpt-5.6-sol on claude")
    let message = D6BB.explicitConstraintMessage(input, model: "gpt-5.6-sol", outputLanguage: "auto")
    try check(message.hasPrefix("gpt-5.6-sol cannot run on this task's provider (Claude)"), "explicitConstraintMessage is English: \(message.prefix(40))")
    try check(input.replyLanguage == "en", "the CLI's reply language for that task is English")
    let back = fix6dFollow("Review this function with claude-opus-4-8", ["그게 아니라 gpt-5.6-sol로 해줘"])
    let koMessage = D6BB.explicitConstraintMessage(try D6S3.legacy(back, preference: "claude"), model: "gpt-5.6-sol", outputLanguage: "auto")
    try check(koMessage.hasPrefix("gpt-5.6-sol은(는) 이 작업의 제공자(Claude)"), "a Korean correction after an English original: Korean message")
}
