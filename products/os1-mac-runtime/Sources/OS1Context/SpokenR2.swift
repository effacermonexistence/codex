import Foundation

/// The owner speaks "R2" (알투), and speech-to-text writes it several ways:
/// "R투" and "R 투" (owner order 2026-11-08), "알츠", and "알프"
/// (2026-11-10: "알프에서 QMGR 통합하던 자료 가져와 봐." missed the local R2
/// read and went to Claude Fable max). Every R2 test reads one spelling, "r2".
public enum SpokenR2 {
    /// What may follow a spelling of R2 that stands as its own word: the end,
    /// a non-letter, or a Korean particle, copula or source noun ("알투에서",
    /// "알투랑", "알투한테", "알투라는", "알투야", "알투인데"). "알츠하이머",
    /// "알투비트" and "R투표" stay ordinary words.
    static let wordEnd =
        #"(?=$|[^가-힣a-z0-9]|에|의|로|는|를|가|와|랑|하고|도|만|까지|부터|처럼|한테|라|야|나|면|이|인|다|든|안|쪽|거|꺼|버킷|저장소|자료|문서|원문|파일)"#

    /// The spellings that always mean R2: "R투", "R 투", "알투", "알 투", "알츠".
    static let namePattern = #"(?:(?<![a-z0-9])r\s*투|(?<![가-힣a-z0-9])알\s?[투츠])"# + wordEnd

    /// 알 followed by another syllable speech-to-text confuses with 투. Such a
    /// spelling means R2 only where the sentence uses it as the place material
    /// sits or comes from ("알프에서", "알트에 있는", "알튜 버킷"), so 알프스,
    /// 알프레드 and "알트 키" stay ordinary words.
    static let neighborPattern =
        #"(?<![가-힣A-Za-z0-9])알\s?[튜프트](?=\s?(?:에서|에|의|안에|쪽|버킷|저장소|자료|문서|원문|파일))"#

    /// `lowered` is precomposed, lowercased request text. Every spelling of
    /// R2 above becomes "r2"; nothing else changes.
    public static func canonical(_ lowered: String) -> String {
        lowered
            .replacingOccurrences(of: namePattern, with: "r2", options: .regularExpression)
            .replacingOccurrences(of: neighborPattern, with: "r2", options: .regularExpression)
    }

    /// The request, case kept, with a neighbouring 알 spelling of R2 written
    /// "R2", so archive search terms never include the source's own name
    /// ("알프" would otherwise be a required topic no document contains).
    /// "R투", "알투" and "알츠" already leave no search term.
    public static func naming(_ request: String) -> String {
        request.precomposedStringWithCanonicalMapping
            .replacingOccurrences(of: neighborPattern, with: "R2", options: .regularExpression)
    }
}
