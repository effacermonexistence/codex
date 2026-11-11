import Foundation

/// The owner speaks "R2" (알투), and speech-to-text writes it several ways:
/// "R투" and "R 투" (owner order 2026-11-08), "알츠", "알트", "알프", and
/// "R 2" (2026-11-10: "알프에서 QMGR 통합하던 자료 가져와 봐." missed the
/// local R2 read and went to Claude Fable max). Every test of the request text
/// for R2 reads one spelling, "r2": the R2 source tests in os1, the status
/// check-in, source detachment, the chat-lane questions and the request
/// profile's external-system signal.
public enum SpokenR2 {
    /// What may follow a spelling of R2 that stands as its own word: the end,
    /// a non-letter, or a Korean particle, ending, contraction or source noun
    /// ("알투에서", "알투엔", "R투서", "알투한테", "알투라는", "알투요",
    /// "알투같은", "알투폴더", "알투던데", "알투네", "알투죠", "R투연결해").
    /// "알츠하이머", "알투비트", "R투표", "R투자" and "알 투약" stay ordinary
    /// words. 고, 데 and 입 stay out: "투고", "투데이", "투입".
    static let wordEnd =
        #"(?=$|[^가-힣a-z0-9]|에|의|로|는|를|가|와|랑|하고|하구|도|만|까지|부터|처럼|한테|라|야|나|면|이|인|다|든|엔|서|요|예|임|잖|지|냐|니|래|일|였|같|밖|뿐|께|상|속|마다|보다|조차|건|껀|걸|안|쪽|거|꺼|네|던|겠|죠|용|측|내|것|버킷|버켓|저장소|자료|문서|원문|파일|폴더|계정|링크|백업|경로|주소|연결|접속|최신|세팅)"#

    /// The spellings that always mean R2: "R투", "R 투", "알투", "알 투", "알츠"
    /// ("알츠 하이머" and "알츠이머" are Alzheimer's).
    static let namePattern =
        #"(?:(?<![a-z0-9])r\s*투|(?<![가-힣a-z0-9])알\s?(?:투|츠(?![\s‐-]?하이머|이머)))"# + wordEnd

    /// 알 followed by another syllable speech-to-text confuses with 투. Such a
    /// spelling means R2 only where the sentence uses it as the place material
    /// sits or comes from, or as the service being connected ("알프에서",
    /// "알프서", "알프엔", "알트에 있는", "알튜 버킷", "알트 연결시키고"), so
    /// 알프스, 알프레드, "알트 키", "알트서버" and "알트엔터" stay ordinary words.
    static let neighborPattern =
        #"(?<![가-힣A-Za-z0-9])(?:알[튜프트](?=서(?!버|비스)|엔(?!터))|알\s?[튜프트](?=\s?(?:에서|에|의|안에|쪽|버킷|버켓|저장소|자료|문서|원문|파일|폴더|백업|연결|접속)))"#

    /// "R 2": the typed name with a space.
    static let spacedPattern = #"(?<![a-z0-9])r\s+2(?![a-z0-9])"#

    /// `lowered` is precomposed, lowercased request text. Every spelling of
    /// R2 above becomes "r2"; nothing else changes.
    public static func canonical(_ lowered: String) -> String {
        lowered
            .replacingOccurrences(of: namePattern, with: "r2", options: .regularExpression)
            .replacingOccurrences(of: neighborPattern, with: "r2", options: .regularExpression)
            .replacingOccurrences(of: spacedPattern, with: "r2", options: .regularExpression)
    }

    /// The request, case kept, with every spelling of R2 above written "R2",
    /// so archive search terms never include the source's own name, and every
    /// R2 test that reads the request as written sees the typed name.
    /// RetrievalRelevance requires every term, and "투에서" (from "R투에서")
    /// or "알프" would be a required topic no document contains.
    public static func naming(_ request: String) -> String {
        request.precomposedStringWithCanonicalMapping
            .replacingOccurrences(of: namePattern, with: "R2", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: neighborPattern, with: "R2", options: .regularExpression)
            .replacingOccurrences(of: spacedPattern, with: "R2", options: [.regularExpression, .caseInsensitive])
    }

    /// "R2 말고", "R2에서 말고", "R2는 빼고": the owner names R2 to leave it
    /// out. `lowered` is `canonical` text. "R2에 제외된 파일" is not one.
    public static func excluded(_ lowered: String) -> Bool {
        lowered.range(of: #"(?<![a-z0-9])r2\s*(?:에서는|에서|에선|에는|엔|는|은|를|을)?\s*(?:말고|말구|빼고)"#,
                      options: .regularExpression) != nil
    }
}
