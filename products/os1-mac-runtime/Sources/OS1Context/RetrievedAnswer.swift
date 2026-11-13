import Foundation

/// A display projection, not a replacement for source data or a model summary.
/// The caller must bind `output` to a verified local retrieval receipt first.
public struct RetrievedAnswer: Sendable {
    public let overview: String
    public let original: String
    public let technical: String

    /// - language: the reply language, from the request the card answers
    ///   (`OS1ReplyLanguage.forRequest`); nil keeps the interface language.
    ///   Owner order 2026-11-10: a Korean request got this card in English
    ///   because it followed the interface language.
    public static func fromEvidence(output: String, sourcePaths: [String], language: String? = nil) -> RetrievedAnswer? {
        func replyText(_ korean: String, _ english: String) -> String {
            OS1ReplyLanguage.pick(korean, english, language: language)
        }
        if output.hasPrefix("등록 원본에서 Instagram 자동화 수정 준비 자료를 검증해 회수했습니다."),
           sourcePaths.contains("source-inventory.txt"), sourcePaths.contains("Dockerfile"),
           let start = output.range(of: "### Dockerfile"), let provenance = output.range(of: "원본 검증 기준:"),
           let newline = output.firstIndex(of: "\n") {
            return RetrievedAnswer(overview: String(output[output.index(after: newline)..<provenance.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines),
                original: String(output[start.lowerBound...]), technical: String(output[provenance.lowerBound..<start.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines))
        }
        guard output.hasPrefix("R2에서"), output.contains("자료를 검증해 회수했습니다."), !sourcePaths.isEmpty else { return nil }
        if output.hasPrefix("R2에서 Instagram 자동화 수정 준비 자료를 검증해 회수했습니다."),
           sourcePaths.contains("source-inventory.txt"), sourcePaths.contains("Dockerfile"),
           let start = output.range(of: "### Dockerfile"), let provenance = output.range(of: "GitHub 기준:") {
            let overview = String(output[output.index(after: output.firstIndex(of: "\n")!)..<provenance.lowerBound])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return RetrievedAnswer(overview: overview, original: String(output[start.lowerBound...]),
                technical: String(output[provenance.lowerBound..<start.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines))
        }
        if sourcePaths.contains("docs/CONCEPTUAL_ORIGIN.md"), sourcePaths.contains("docs/OPERATOR.md"),
           sourcePaths.contains("docs/EQUATION_INSERTIONS.md"),
           let start = output.range(of: "### README.md") {
            let supplement = separateSupplementRecord(String(output[start.lowerBound...]))
            return RetrievedAnswer(overview: replyText("""
            **Orthogonal Projection Term 원본과 QM·GR 연결 자료를 가져왔습니다.**

            이전의 v1 실험만이 아니라, 원래 연구 구조와 실제 벤치마크를 함께 연결했습니다.

            - **개념과 구조:** 관측되는 장과 제약 구조의 차이, Einstein–Rosen에서 가져온 기하학적 모티프
            - **연산자와 방정식:** 재분배 항과 Poisson·렌즈·Jeans·SPARC·X-COP 방정식에 넣는 위치
            - **실험 결과:** 개선된 잔차, 대조군 결과, 실패·중립 결과와 주장 가능한 범위
            - **별도 QMGR v1:** 고전 연산자 → 양자 채널 → 뉴턴 소스의 호환성 실험

            구조적 유사성이나 거시적 재분배가 물리적 양자 중첩·QM–GR 통합을 입증한 것은 아닙니다. 그 유도와 검증 여부는 원문별로 구분해 설명할 수 있습니다.

            \(sourcePaths.count)개 파일을 검증했습니다. 원문은 아래에 있고, 출처와 검증 기록은 맨 아래 실행 기록에 있습니다.
            """, """
            **Retrieved the Orthogonal Projection Term originals and the QM·GR connection material.**

            Not only the earlier v1 experiment: the original research structure and the actual benchmarks are connected as well.

            - **Concept and structure:** the difference between the observed field and the constraint structure, and the geometric motif taken from Einstein–Rosen
            - **Operators and equations:** the redistribution term and where it goes into the Poisson, lensing, Jeans, SPARC and X-COP equations
            - **Experimental results:** improved residuals, control results, failed and neutral results, and the range of claims they support
            - **Separate QMGR v1:** a compatibility experiment from classical operator → quantum channel → Newtonian source

            Structural similarity or macroscopic redistribution does not prove physical quantum superposition or QM–GR unification. Each derivation and whether it was verified can be explained separately for each original.

            Verified \(sourcePaths.count) file(s). The originals follow below; the sources and verification record are in the execution record at the bottom.
            """), original: supplement.original,
                technical: ([String(output[..<start.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)]
                    + [supplement.provenance].compactMap { $0 }).joined(separator: "\n\n"))
        }
        // This is a versioned document projection, not a classifier for all
        // QMGR research. A changed contract falls back to a source list.
        if sourcePaths.contains("docs/QMGR_OBJECTIVE.md"),
           let start = output.range(of: "# QMGR objective v1"),
           output.contains("PASS_WEAK_FIELD_COMPATIBILITY"),
           output.contains("- full QM–GR claim: `false`"),
           output.contains("- 현재 단계: `FINITE_LATTICE_QM_TO_NEWTONIAN_WEAK_FIELD_COMPATIBILITY`"),
           output.contains("Finite-lattice quantum lift"), output.contains("Newtonian") {
            // Its result ("## 회수 결과") is part of what was brought; the
            // lines above it are the verification record (owner 2026-11-13).
            let body = output.range(of: "\n## 회수 결과\n", range: output.startIndex..<start.lowerBound)
                .map { output.index(after: $0.lowerBound) } ?? start.lowerBound
            return RetrievedAnswer(overview: replyText("""
            **QM·GR 통합 연구 자료(v1)를 가져왔습니다.**

            이 자료는 양자역학과 일반상대성이론의 통합을 목표로 만든 초기 검증안입니다. 원문에 기록된 현재 성과는 **양자 채널의 위치 분포를 뉴턴 중력의 약한 장 계산에 연결하는 단계**까지입니다. 전체 QM·GR 통합이 검증됐다는 뜻은 아닙니다.

            자료에는 다음 내용이 들어 있습니다.

            - **연구 설명과 수식:** 양자 채널을 구성하고 기존 계산과 일치하는지 확인하는 방법
            - **검증 조건과 결과:** 어떤 조건을 통과했고 어디까지 주장할 수 있는지
            - **앞으로 풀어야 할 문제:** 시공간의 곡률·인과성·중력의 반작용 등을 포함한 미해결 조건

            검증에 사용된 파일은 \(sourcePaths.count)개입니다. 연구 설명 원문은 아래에 있고, 출처와 검증 기록은 맨 아래 실행 기록에 있습니다.
            """, """
            **Retrieved the QM·GR unification research material (v1).**

            This material is an early verification plan built toward unifying quantum mechanics and general relativity. The progress recorded in the originals goes as far as **the stage that connects a quantum channel's position distribution to the Newtonian weak-field gravity calculation**. It does not mean the full QM·GR unification has been verified.

            The material contains:

            - **Research description and equations:** how the quantum channel is built and checked against the existing calculation
            - **Verification conditions and results:** which conditions passed and how far the claims can go
            - **Open problems:** unresolved conditions, including spacetime curvature, causality and gravitational back-reaction

            Files used for verification: \(sourcePaths.count). The original research description follows below; the sources and verification record are in the execution record at the bottom.
            """), original: String(output[body...]),
                technical: String(output[..<body]).trimmingCharacters(in: .whitespacesAndNewlines))
        }
        let paths = Array(Set(sourcePaths)).sorted()
        let titles = paths.prefix(8).map { path in
            let filename = URL(fileURLWithPath: path).lastPathComponent
            return "- " + filename.replacingOccurrences(of: "`", with: "").replacingOccurrences(of: "\n", with: " ")
        }.joined(separator: "\n")
        let start = output.range(of: "\n### ")?.lowerBound
        return RetrievedAnswer(overview: replyText("""
        **R2에서 관련 자료 \(paths.count)개를 가져왔습니다.**

        가져온 자료:

        \(titles)

        가져온 내용은 아래에 그대로 있습니다. 요약으로 원문을 대체하지 않았고, 출처와 검증 기록은 맨 아래 실행 기록에 있습니다.
        """, """
        **Retrieved \(paths.count) related item(s) from R2.**

        Retrieved materials:

        \(titles)

        The retrieved content follows below as it is, not replaced by a summary; the sources and verification record are in the execution record at the bottom.
        """), original: start.map { String(output[$0...]).trimmingCharacters(in: .whitespacesAndNewlines) } ?? output,
            technical: start.map { String(output[..<$0]).trimmingCharacters(in: .whitespacesAndNewlines) }
                ?? replyText("원본 전달 기록은 전체 복사에서 확인할 수 있습니다.", "The original delivery record is available in the full copy."))
    }

    /// The research map's separate QMGR v1 supplement opens with its own
    /// verification record (bucket, manifest, transport and base-bundle
    /// digests). Like the card's own record it belongs with `technical`;
    /// the supplement's result and document stay with the source text
    /// (owner order 2026-11-13: the finished answer shows what was brought;
    /// where and how OS-1 verified it is the run's record). A supplement in
    /// any other shape is left as it is.
    private static func separateSupplementRecord(_ original: String) -> (original: String, provenance: String?) {
        guard let heading = original.range(of: "\n### 별도 QMGR v1 호환성 실험\n\n"),
              original[heading.upperBound...].hasPrefix("R2에서 실제 QMGR objective v1 자료를 검증해 회수했습니다."),
              let result = original.range(of: "\n## 회수 결과\n", range: heading.upperBound..<original.endIndex) else {
            return (original, nil)
        }
        let provenance = original[heading.upperBound..<result.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        return (String(original[..<heading.upperBound]) + String(original[original.index(after: result.lowerBound)...]), provenance)
    }
}
