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
    /// "알투같은", "알투폴더", "알투던데", "알투더라", "알투네", "알투죠",
    /// "R투연결해"), or the verb of a check-in glued on ("R투들어갔어?",
    /// "알투올라갔어?", "알투반영됐어?"). "알츠하이머", "알투비트", "R투표",
    /// "R투자" and "알 투약" stay ordinary words. 고, 데, 입 and 여 stay out:
    /// "투고", "투데이", "투입", "알 투여량".
    static let wordEnd =
        #"(?=$|[^가-힣a-z0-9]|에|의|로|는|를|가|와|랑|하고|하구|도|만|까지|부터|처럼|한테|라|야|나|면|이|인|다|든|엔|서|요|예|임|잖|지|냐|니|래|일|였|같|밖|뿐|께|상|속|마다|보다|조차|건|껀|걸|안|쪽|거|꺼|네|던|더|겠|죠|용|측|내|것|구나|마저|쯤|대로|버킷|버켓|저장|자료|문서|원문|파일|폴더|계정|링크|백업|경로|주소|연결|접속|최신|세팅|들어|올라|올려|반영|적용|업로드|업데이트)"#

    /// The spellings that always mean R2: "R투", "R 투", "알투", "알 투", "알츠"
    /// ("알츠 하이머", "알츠–하이머" and "알츠이머" are Alzheimer's).
    static let namePattern =
        #"(?:(?<![a-z0-9])r\s*투|(?<![가-힣a-z0-9])알\s?(?:투|츠(?![\s‐–—-]{0,2}하이머|이머)))"# + wordEnd

    /// 알 followed by another syllable speech-to-text confuses with 투. Such a
    /// spelling means R2 only where the sentence uses it as the place material
    /// sits or comes from, or as the service being connected ("알프에서",
    /// "알프서", "알프엔", "알프로", "알트에 있는", "알튜 버킷", "알트
    /// 연결시키고"), so 알프스, 알프레드, "알 프로그램", "알트 키" stay ordinary
    /// words. The contractions (서, 엔, 로, 랑) count only for 알프 and 알튜,
    /// and only where the word ends with them: 알트 is also an altcoin and the
    /// Alt key ("알트엔 뭐가 좋아?"), and 알프로그램, 알프로젝트 and 알프랑스
    /// are words.
    static let neighborPattern =
        #"(?<![가-힣A-Za-z0-9])(?:알[튜프](?=(?:서|엔|로(?:부터)?|랑)(?![가-힣]))|알\s?[튜프트](?=\s?(?:에서|에|의|안에|쪽|버킷|버켓|저장소|자료|문서|원문|파일|폴더|백업|연결|접속)))"#

    /// "R 2": the typed name with a space on one line (also "R 2." ending a
    /// sentence), not "R 2.0" or a list's "R" and "2." on two lines.
    static let spacedPattern = #"(?<![a-z0-9])r[ \t\x{00A0}\x{3000}]+2(?![a-z0-9]|\.[0-9])"#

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

    // MARK: Naming R2 to leave it out

    /// Verbs that use R2 as the place to look: "R2에서 찾지 말고", "R2는 열지
    /// 말고", "R2 뒤져보지 말고", "R2에 연결하지 말고".
    static let lookVerb =
        #"(?:사용하|이용하|참조하|참고하|찾아보|찾|뒤져보|뒤지|검색해보|검색하|읽어보|보|읽|가져오|불러오|꺼내오|꺼내|열어보|열|확인해보|확인하|연결하)"#
    static let adverb = #"(?:(?:절대|아예|굳이)\s*)?"#
    /// R2 as the place to look, with its particle or noun: "R2에서", "R2는",
    /// "R2 거", "R2 자료", "R2 버킷은".
    static let asSource = #"(?:에서는|에서|에선|는|은|를|을|쪽은|쪽|거|꺼|\s*(?:자료|버킷|버켓|폴더|문서|원문|파일)(?:는|은|를|을)?)?"#
    /// "…지 말고", "…지 마", "…지 마세요".
    static let dont = #"지\s*(?:(?:말고|말구)(?!도)|마(?:라|요|세요)?(?![가-힣]))"#

    /// R2 refused with a verb that looks there: "R2에서 찾지 말고", "R2 쓰지
    /// 마", "R2에 연결하지 말고". 쓰 counts unless R2 takes 에: "R2에 쓰지
    /// 말고" says where to write.
    static let lookingThere =
        #"(?<![a-z0-9])r2\s*(?:"# + asSource + #"\s*"# + adverb + #"(?:쓰|"# + lookVerb + #")|(?:에는|엔|에다|에)\s*"# +
        adverb + lookVerb + #")"# + dont
    /// R2 refused by name: "R2 말고", "R2에서 말고", "R2 자료 말고", "R2에 있는
    /// 거 말고". Not "R2만 말고" ("not only R2") or "R2 말고도".
    static let byName = [
        #"(?<![a-z0-9])r2\s*"# + asSource + #"\s*(?:말고|말구)(?!도)"#,
        #"(?<![a-z0-9])r2\s*(?:에서|에)\s*있는\s*(?:거|것|자료|파일)\s*(?:말고|말구|빼고)(?!도)"#,
    ]
    /// "R2에 말고 노트에 저장해" says where to put something; it refuses R2 as a
    /// source only when the sentence then reads ("R2에 말고 노트에 있는 계약서
    /// 찾아봐").
    static let notInto = #"(?<![a-z0-9])r2\s*(?:에는|엔|에다|에)\s*(?:말고|말구)(?!도)"#
    /// "R2는 건드리지 말고", "R2 넣지 말고": R2 kept as it is, or kept out of a
    /// search. It refuses R2 as a source only when the sentence then reads or
    /// changes another place ("R2는 건드리지 말고 노트에서 찾아", "R2 건드리지
    /// 말고 로컬 파일만 고쳐"), not R2 itself ("R2는 건드리지 말고 거기서 QMGR
    /// 자료 가져와") and not a place to put the result ("…노트에 정리해줘").
    static let keptAside =
        #"(?<![a-z0-9])r2\s*(?:는|은|를|을|쪽은|쪽)?\s*"# + adverb + #"(?:건드리|넣)지\s*(?:말고|말구)(?!도)"#
    /// "R2 외에 다른 데서", "R2 외에는 다 찾아봐", "R2 외엔" (not "R2 외에도").
    static let besides = #"(?<![a-z0-9])r2\s*(?:외에는|외엔|외에)(?!도)"#
    /// "R2 대신 깃허브에서 찾아", "R2 대신할 만한 스토리지".
    static let insteadOf = #"(?<![a-z0-9])r2\s*대신"#
    /// Always R2 left out: "R2는 빼고", "R2만 빼고", "R2 제외하고", "R2가
    /// 아니라 노트에서" (not "R2가 아니라면" or "R2뿐만 아니라").
    static let leftOut = [
        #"(?<![a-z0-9])r2\s*(?:는|은|를|을|만|쪽은|쪽)?\s*빼고(?!도)"#,
        #"(?<![a-z0-9])r2\s*(?:을|를)?\s*제외하고"#,
        #"(?<![a-z0-9])r2\s*(?:가|이|는|은)?\s*아니(?:라|고)(?!면|서|는|도)"#,
    ]

    /// The next phrase adds another place with 도 or 까지, so R2 stays as well:
    /// "R2 말고 노트에서도", "R2 외에 다른 데서도", "깃허브까지". Not 속도 or
    /// 용도, and not a 도 in a later phrase ("R2 말고 깃허브에서 찾아서 노트에도
    /// 정리해").
    static let addsPlace =
        #"^\s*(?:(?:다른|딴)\s*)?(?:\S*?(?:에서|에선|에|데서|데|서|한테|로)|곳|노트|메모|웹|인터넷|구글|드라이브|로컬|깃허브|깃헙|기탑|github|거기)(?:도|까지)(?=\s|$|[.,!?])"#
    /// A place other than R2 to read from or work in.
    static let otherPlace =
        #"노트|메모|웹|인터넷|구글|드라이브|로컬|local|깃허브|깃헙|기탑|기타부|github|gdrive|dropbox|드롭박스|s3|다른|딴"#
    /// Back at R2: "거기서", "그 버킷에서", "그 QMGR 자료", "이어서".
    static let pointsAtR2 =
        #"거기|그곳|그\s?안|그\s?버킷|해당\s?버킷|그\s?경로|그\s?자료|그\s?문서|그\s?원문|그\s?파일|그\s\S+\s(?:자료|문서|원문|파일)|그거|그걸|이어서|계속"#
    /// R2 named elsewhere in the request as the place to read.
    static let readsFromR2 = #"(?<![a-z0-9])r2\s*(?:에서|에선|에\s?있는|안에|안의|버킷)"#
    static let reads = #"가져|찾|검색|읽|불러|꺼내|확인"#
    static let changes = #"고치|고쳐|수정|바꾸|바꿔|편집"#
    /// "…말고 다른 데는 뒤지지 마", "…아무 데서도 찾지 마": no other place.
    static let nowhereElsePattern =
        #"^\s*(?:다른|딴|아무)\s?(?:데|곳)(?:에서|에|서)?(?:는|은|도|선)?\s+(?:\S+\s+)?\S*"# + dont
    static let writes = #"저장|올려|올리|넣|백업|업로드|보관|옮겨"#

    /// The owner names R2 to leave it out as the place to look: "R2 말고",
    /// "R2에서 찾지 말고", "R2 쓰지 마", "R2만 빼고", "R2 외에 다른 데서",
    /// "R2 대신", "R2 제외하고", "R2가 아니라", "R2에 있는 거 말고". The same
    /// words keep R2 (review of c8bf6ec0, 2026-11-11):
    /// - as well as R2: "R2 말고도", "R2만 말고", "R2 외에 노트에서도";
    /// - R2 only: "R2 외에는 보지 말고", "R2에서 말고는 찾지 마", "R2 말고
    ///   다른 데는 뒤지지 마";
    /// - R2 named as the place to write, not to look: "R2에 올리지/넣지/쓰지
    ///   말고", "R2에 말고 노트에 저장해", "그거 R2 말고 깃허브에 올려",
    ///   "그거 R2 대신 깃허브에 백업해줘";
    /// - R2 kept as it is: "R2는 건드리지 말고 거기서 가져와".
    /// `lowered` is `canonical` text.
    public static func excluded(_ lowered: String) -> Bool {
        func matches(_ pattern: String) -> [Range<String.Index>] {
            var found: [Range<String.Index>] = []
            var start = lowered.startIndex
            while start < lowered.endIndex,
                  let range = lowered.range(of: pattern, options: .regularExpression, range: start..<lowered.endIndex) {
                found.append(range)
                start = range.upperBound
            }
            return found
        }
        /// The rest of the sentence after a match.
        func sentence(after match: Range<String.Index>) -> Substring {
            let rest = lowered[match.upperBound...]
            return rest.firstIndex(where: { ".!?\n".contains($0) }).map { rest[..<$0] } ?? rest
        }
        func find(_ pattern: String, in text: Substring) -> Range<Substring.Index>? {
            text.range(of: pattern, options: .regularExpression)
        }
        /// "…말고 노트에서도": as well as R2.
        func alsoR2(_ match: Range<String.Index>) -> Bool {
            find(addsPlace, in: lowered[match.upperBound...]) != nil
        }
        /// "…말고 다른 데는 뒤지지 마": R2 only.
        func nowhereElse(_ match: Range<String.Index>) -> Bool {
            find(nowhereElsePattern, in: sentence(after: match)) != nil
        }
        /// "…외에는 보지 마", "…에서 말고는 찾지 마": R2 only, unless another
        /// place comes first ("R2 외에 다른 데서 찾되 깃허브는 보지 말고").
        func onlyR2(_ match: Range<String.Index>) -> Bool {
            if nowhereElse(match) { return true }
            let rest = sentence(after: match)
            guard let forbidden = find(dont, in: rest) else { return false }
            return find(otherPlace, in: rest).map { forbidden.lowerBound < $0.lowerBound } ?? true
        }
        /// "…말고 깃허브에 올려": where to put something, not where to look.
        func putsItElsewhere(_ match: Range<String.Index>) -> Bool {
            let rest = sentence(after: match)
            return find(writes, in: rest) != nil && find(reads, in: rest) == nil
        }
        func refuses(_ match: Range<String.Index>) -> Bool {
            !alsoR2(match) && !nowhereElse(match) && !(lowered[match.upperBound...].hasPrefix("는") && onlyR2(match))
        }
        if matches(lookingThere).contains(where: refuses) { return true }
        if byName.flatMap(matches).contains(where: { refuses($0) && !putsItElsewhere($0) }) { return true }
        if matches(notInto).contains(where: { !alsoR2($0) && find(reads, in: sentence(after: $0)) != nil }) { return true }
        let readsR2 = matches(readsFromR2)
        for match in matches(keptAside) {
            let rest = sentence(after: match)
            guard find(reads, in: rest) != nil || find(changes, in: rest) != nil,
                  let elsewhere = find(otherPlace, in: rest) else { continue }
            if let back = find(pointsAtR2, in: rest), back.lowerBound < elsewhere.lowerBound { continue }
            if readsR2.contains(where: { !$0.overlaps(match) }) { continue }
            return true
        }
        if matches(besides).contains(where: { !onlyR2($0) && !alsoR2($0) }) { return true }
        if matches(insteadOf).contains(where: { !putsItElsewhere($0) }) { return true }
        return leftOut.contains { lowered.range(of: $0, options: .regularExpression) != nil }
    }
}
