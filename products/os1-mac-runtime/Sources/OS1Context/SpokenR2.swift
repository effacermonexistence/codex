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
    /// words. The contractions (서, 엔, 로, 랑), alone or with a particle
    /// ("알프서도", "알프서만", "알프로는"), count only for 알프 and 알튜, and
    /// only where the word ends there: 알트 is also an altcoin and the Alt key
    /// ("알트엔 뭐가 좋아?"), and 알프로그램, 알프로젝트, 알프랑스, 알프서버
    /// and 알프로이드 are words.
    static let neighborPattern =
        #"(?<![가-힣A-Za-z0-9])(?:알[튜프](?=(?:서(?:도|는|은|만|요|부터|까지)?|엔|로(?:부터)?|랑)(?![가-힣]))|알\s?[튜프트](?=\s?(?:에서|에|의|안에|쪽|버킷|버켓|저장소|자료|문서|원문|파일|폴더|백업|연결|접속)))"#

    /// "R 2": the typed name with any horizontal space on one line ("R 2",
    /// "R\u{2009}2"; also "R 2." ending a sentence), not "R 2.0" or a list's
    /// "R" and "2." on two lines.
    static let spacedPattern = #"(?<![a-z0-9])r[\t\p{Zs}]+2(?![a-z0-9]|\.[0-9])"#

    /// R2-D2 ("R2-D2", "R2 D2", "알투 디투") is the Star Wars robot.
    static let robotPattern = #"(?<![a-z0-9])(?:r\s?2|알\s?투)[\s‐–—-]?(?:d\s?2|디\s?투)(?![a-z0-9])"#

    /// `lowered` is precomposed, lowercased request text. Every spelling of
    /// R2 above becomes "r2"; R2-D2 becomes "r2d2"; nothing else changes.
    public static func canonical(_ lowered: String) -> String {
        lowered
            .replacingOccurrences(of: robotPattern, with: "r2d2", options: .regularExpression)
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

    /// The request as archive search text (review of e542e1d9, 2026-11-11).
    /// RetrievalRelevance requires every term, so only topics may be left:
    /// - R2 in every spelling is "R2", and what is glued to it goes when it
    ///   starts like a particle, an ending or a source noun ("알투던데",
    ///   "R2폴더에서", "R2만"); a topic typed against it stays ("R2계약서").
    /// - Words that only say where to look or not go ("말고", "외에는",
    ///   "건드리지 말고", "다른 데는 뒤지지 마", "볼 필요 없어",
    ///   "노트에서도", "굳이"): "R2는 건드리지 말고 거기 있는 계약서 가져와"
    ///   searches for 계약서, not for 건드리지 and 말고.
    public static func searchText(_ request: String) -> String {
        var text = naming(materialSubjectText(request))
        // A completed archival modifier attached to R2 describes the source
        // location, not a required topic. Strip it before the R2 particle:
        // "R2에 백업해 둔 계약서" -> "R2 계약서". A backup-policy topic
        // ("R2 백업 정책", "R2에 백업 정책") has no such modifier and stays.
        text = text.replacingOccurrences(
            of: #"(?<![A-Za-z0-9])R2\s*에\s*(?:저장|백업|업로드|보관)(?:해\s*)?(?:둔|된|한|놓은|놨던)(?=\s|[.,!?]|$)"#,
            with: "R2", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(
            of: #"(?<![A-Za-z0-9])R2"# + wordEnd + #"[가-힣]+"#, with: "R2", options: [.regularExpression, .caseInsensitive])
        for pattern in scopeWords {
            text = text.replacingOccurrences(of: pattern, with: " ", options: [.regularExpression, .caseInsensitive])
        }
        // Only an exact terminal imperative is request grammar. Keep nouns
        // ("분석 정책"), completed modifiers ("분석한 자료") and titles.
        text = text.replacingOccurrences(
            of: #"(?<![가-힣A-Za-z0-9])(?:요약|정리|분석|번역|검토|비교|설명|검증|평가)(?:해\s*(?:줘|주세요|봐|봐줘|줄래|줄래요|주실래요)|해라|하라)(?=[.!?\s]*$)"#,
            with: " ", options: .regularExpression)
        return text
    }

    /// The requested material, without a positively identified output
    /// destination. A filename such as "qmgr.md" in "노트 qmgr.md에 저장해"
    /// names where the result goes, not what to retrieve. The same filename
    /// in "qmgr.md에 있는 자료" or without a write role stays intact.
    /// Keep the original owner request unchanged; this projection is only
    /// for subject selection and lexical retrieval.
    public static func materialSubjectText(_ request: String) -> String {
        request.precomposedStringWithCanonicalMapping.replacingOccurrences(
            of: placeRolePatterns.destination, with: " ", options: [.regularExpression, .caseInsensitive])
    }

    /// The request refers to the material already in hand: "그 자료로",
    /// "그거로", "아까 가져온 거", "방금 읽은 걸로", "이어서" (not "그 자료
    /// 말고"). `lowered` is precomposed, lowercased text.
    public static func refersToMaterialInHand(_ lowered: String) -> Bool {
        lowered.range(of: materialInHand, options: .regularExpression) != nil
    }

    /// R2 named as where the material is, and not left out: "R2에서 계약서",
    /// "R2에 있는 회의록", "R2에 저장해 둔 계약서", "R2에 계약서 있어?", "R2
    /// 거로", "R2 원본으로". Whatever the request then asks of that material
    /// ("요약해줘", "열어줘", "봐줘", "비교해줘") starts by reading R2.
    /// `lowered` is `canonical` text.
    public static func namesR2AsPlace(_ lowered: String) -> Bool {
        lowered.range(of: placeOfMaterial, options: .regularExpression) != nil && role(lowered) == .source
    }
    static let placeOfMaterial =
        #"(?<![a-z0-9])r2\s*(?:에서|에선|에\s?있는|에\s?있던|안에|안의|버킷\s?(?:에서|에\s?있는|안에|안의)|에\s?(?:저장|백업|업로드|보관)(?:해\s?)?(?:둔|된|한|놓은|놨던)|에\s?(?:넣어|올려)\s?(?:둔|놓은|놨던)|에\s?(?:[^\s.!?]+\s){1,2}?있(?:어|나|니|는지|을까|어요|습니까)|\s?(?:거|것|원본|버전)(?:로|으로|를|을|만|도)?(?=\s|[.,!?]|$))"#

    /// The request without what it refuses or only describes: "R2 검색하지
    /// 말고 그거로 요약해줘" asks for no fresh search, and "아까 가져온 거로
    /// 정리해줘" names material already fetched. `lowered` is precomposed,
    /// lowercased text.
    public static func withoutRefusals(_ lowered: String) -> String {
        lowered
            .replacingOccurrences(of: scopeWords[0], with: " ", options: .regularExpression)
            .replacingOccurrences(
                of: #"(?<![가-힣])(?:아까|방금|이미|앞에서)?\s*(?:가져온|찾은|읽은|불러온|꺼낸|검색한|받은)(?=\s*(?:거|걸|것|자료|문서|내용|파일))"#,
                with: " ", options: .regularExpression)
    }

    static let scopeWords = [
        // A refusal: "건드리지 말고", "찾아보지 마", "뒤지지도 마세요".
        #"[가-힣]+지\s*(?:도|는)?\s*(?:말고|말구|마(?:라|요|세요|시고|시구|십시오)?|말아(?:요|줘|주세요)?|말자)(?![가-힣])"#,
        // "말고", "외에는", "빼고", "제외하고", "대신", "아니라고", "아니면".
        #"(?<![가-힣])(?:말고|말구|외에|외엔|빼고|제외하고|대신)(?:는|도)?(?![가-힣])"#,
        #"(?<![가-힣])아니[가-힣]*"#,
        // No other place or no need: "다른 데는", "아무 데서도", "아무것도",
        // "볼 데가 없어", "찾을 필요 없어", "안 찾아봐도 돼", "어디 있겠어".
        #"(?<![가-힣])(?:(?:다른|딴|아무)\s?(?:데|곳)|아무\s?(?:것|거))(?:에서|에|서)?(?:는|은|도|선)?(?![가-힣])"#,
        #"(?<![가-힣])(?:[가-힣]+\s*)?(?:데|곳)가?\s*없[가-힣]*"#,
        #"(?<![가-힣])[가-힣]+\s*필요\s*(?:가|는|도)?\s*없[가-힣]*"#,
        #"(?<![가-힣])안\s*[가-힣]+도\s*(?:돼|되[가-힣]*|괜찮[가-힣]*)"#,
        #"(?<![가-힣])없(?:어|고|다|음|잖아|어요)(?![가-힣])"#,
        #"(?<![가-힣])어디\s*(?:에\s*)?(?:있\s*)?겠[가-힣]*"#,
        // Another place added or written into: "노트에서도", "로컬 파일에서도",
        // "로컬로", "노트에" (a place with no particle stays a topic:
        // "깃허브 연동 자료").
        #"(?<![가-힣a-z0-9])(?:노트|메모|웹|인터넷|구글|드라이브|로컬|깃허브|깃헙|기탑|github|gdrive|dropbox|드롭박스)(?:\s?(?:파일|폴더|자료|문서))?(?:(?:에서|에선|에|으로|로|에다가?)(?:도|까지)?|도|까지)(?![가-힣])"#,
        // Pronouns, fillers and polite endings standing alone: "그게", "그냥",
        // "혹시", "가져와 주세요", "찾아 봐요".
        #"(?<![가-힣])(?:그게|그건|그걸|이게|이건|이걸|저게|저건|절대|아예|굳이|괜히|그냥|일단|제발|아마|혹시)(?![가-힣])"#,
        #"(?<![가-힣])(?:주세요|줘요|줄래요?|봐요|봐줘|봐주세요|볼래요?)(?![가-힣])"#,
    ]

    // MARK: Naming R2 to leave it out

    /// Verbs that use R2 as the place to look: "R2에서 찾지 말고", "R2는 열지
    /// 말고", "R2 뒤져보지 말고", "R2에 연결하지 말고".
    static let lookVerb =
        #"(?:사용하|이용하|참조하|참고하|찾아보|찾|뒤져보|뒤지|검색해보|검색하|읽어보|보|읽|가져오|불러오|꺼내오|꺼내|열어보|열|확인해보|확인하|연결하)"#
    static let adverb = #"(?:(?:절대|아예|굳이)\s*)?"#
    /// R2 as the place to look, with its particle or noun: "R2에서", "R2서는"
    /// (에서 contracted), "R2는", "R2 거", "R2 자료", "R2 버킷은".
    static let asSource =
        #"(?:에서는|에서|에선|서는|서|선|는|은|를|을|쪽은|쪽|거|꺼|\s*(?:자료|버킷|버켓|폴더|문서|원문|파일)(?:는|은|를|을)?)?"#
    /// "…지 말고", "…지 마", "…지 마세요", "…지 마시고", "…지 말아줘",
    /// "…지 말자", "…지도 말고".
    static let dont =
        #"지\s*(?:도|는)?\s*(?:(?:말고|말구)(?!도)|마(?:라|요|세요|시고|시구|시구요|십시오)?(?![가-힣])|말아(?:요|줘|주세요)?(?![가-힣])|말자(?![가-힣]))"#
    /// No need to look: "볼 필요 없어", "찾아볼 필요 없고", "안 찾아봐도 돼",
    /// "보면 안 돼", "찾지 않아도 돼".
    static let noNeed =
        #"(?:볼|찾아볼|찾을|뒤질|뒤져볼|검색할|검색해볼|읽을|읽어볼|확인할|확인해볼|열|열어볼|참고할|참조할|가져올|불러올|꺼낼|꺼내올|사용할|이용할|연결할)\s*필요\s*(?:가\s*|는\s*)?없|안\s*(?:봐|찾아봐|찾아|뒤져|뒤져봐|검색해|검색해봐|읽어|읽어봐|확인해|확인해봐|열어|열어봐|가져와|불러와|꺼내|참고해|참조해|사용해|이용해|연결해)도\s*(?:돼|된다|되|괜찮)|(?:보|찾아보|찾|뒤지|뒤져보|검색하|검색해보|읽|읽어보|확인하|확인해보|열|열어보|참고하|참조하|가져오|불러오|꺼내|사용하|이용하)(?:면\s*안\s*(?:돼|되|된)|지\s*않아도\s*(?:돼|되|된|괜찮))"#

    /// R2 refused with a verb that looks there: "R2에서 찾지 말고", "R2 쓰지
    /// 마", "R2에 연결하지 말고". 쓰 counts unless R2 takes 에: "R2에 쓰지
    /// 말고" says where to write.
    static let lookingThere =
        #"(?<![a-z0-9])r2\s*(?:"# + asSource + #"\s*"# + adverb + #"(?:(?:쓰|"# + lookVerb + #")"# + dont + "|" + noNeed +
        #")|(?:에는|엔|에다|에)\s*"# + adverb + #"(?:"# + lookVerb + dont + "|" + noNeed + "))"
    /// R2 refused by name: "R2 말고", "R2에서 말고", "R2 자료 말고", "R2에 있는
    /// 거 말고". Not "R2만 말고" ("not only R2") or "R2 말고도".
    static let byName = [
        #"(?<![a-z0-9])r2\s*"# + asSource + #"\s*(?:말고|말구)(?!도)"#,
        #"(?<![a-z0-9])r2\s*(?:에서|에)\s*(?:있는|가져온|받은|찾은|불러온|꺼낸|읽은)\s*(?:그\s*)?(?:거|것|건|걸|자료|파일|문서)(?:는|은)?\s*(?:말고|말구|빼고)(?!도)"#,
    ]
    /// "R2에 말고 노트에 저장해" and "R2에 저장 말고 노트에 저장해" say where to
    /// put something; they refuse R2 as a source only when the sentence then
    /// reads or works from another place ("R2에 말고 노트에 있는 계약서
    /// 찾아봐", "R2에 말고 노트에 있는 걸로 요약해줘").
    static let notInto = #"(?<![a-z0-9])r2\s*(?:에는|엔|에다|에)\s*(?:(?:저장|백업|업로드|보관|커밋|푸시)(?:은|는)?\s*)?(?:말고|말구)(?!도)"#
    /// "R2는 건드리지 말고", "R2 넣지 말고": R2 kept as it is, or kept out of a
    /// search. It refuses R2 as a source only when the sentence then works
    /// from another place ("R2는 건드리지 말고 노트에서 찾아", "R2 건드리지
    /// 말고 로컬 파일만 고쳐", "R2는 건드리지 말고 그거 노트에서 찾아봐"), not
    /// R2 itself ("R2는 건드리지 말고 거기서 QMGR 자료 가져와"), not a place to
    /// put the result ("…노트에 정리해줘", "…로컬로 가져와") and not after R2
    /// was read first in the sentence ("R2에서 가져와서 요약하고, R2는
    /// 건드리지 말고 …").
    static let keptAside =
        #"(?<![a-z0-9])r2\s*(?:는|은|를|을|쪽은|쪽)?\s*"# + adverb + #"(?:건드리|건들|손\s?대|넣|접근하|신경\s?쓰)"# + dont
    /// "R2는 됐고", "R2는 패스하고", "R2는 그대로 두고", "R2 놔두고", "R2는
    /// 그만 보고", "R2 필요 없어", "R2는 안 돼", "R2 없이", "R2에는 없어": R2
    /// set aside. Like keptAside, it leaves R2 out only when the sentence (or
    /// the next one) then works from another place ("R2는 됐고 노트에서
    /// 찾아봐"); "R2는 됐고 그거 요약해줘" keeps the material in hand.
    static let setAside = [
        #"(?<![a-z0-9])r2\s*(?:는|은|를|을)?\s*(?:이제\s*|그냥\s*)?(?:(?:그대로|놔|냅|내버려|제쳐)\s?두(?:고|구|며|면서)|됐(?:고|으니|어|어요|습니다)|패스(?:하고|해|하구)?|넘어가(?:고|구)|넘기고|거르고|제끼고|제치고|무시하고|생략하고|스킵하고|빼(?:\s?주시고|\s?주고)?(?=\s|[.,!?]|$)|그만\s?(?:보|쓰|뒤지|찾)(?:고|구)|필요\s?없(?:어|고|으니|어요|습니다)|안\s?(?:써|봐|보셔|뒤져|찾아)도\s?(?:돼|되고|돼요|됩니다|된다)|(?:볼|찾을)\s?(?:거|것)\s?없(?:어|고)|뒤져\s?봤자\s?없(?:어|고)|안\s?(?:돼|되)(?=\s|[.,!?]|$))"#,
        #"(?<![a-z0-9])r2\s*(?:자료는\s*)?(?:그만\s?(?:보|쓰)(?:고|구))"#,
        #"(?<![a-z0-9])r2\s*없이"#,
        #"(?<![a-z0-9])r2\s*(?:에는|엔|에)\s*없(?:어|고|으니|는데|어요)"#,
    ]
    /// "R2에 올리지 말고", "R2엔 쓰지 말고": R2 named as where not to write. Like
    /// keptAside, it leaves R2 out only when the sentence then works from
    /// another place ("R2에 올리지 말고 노트에서 계약서 찾아봐"), not R2 itself
    /// ("R2에 올리지 말고 거기 있는 QMGR 자료만 가져와", "R2에는 쓰지 말고
    /// QMGR 자료만 가져와").
    static let writeInto =
        #"(?<![a-z0-9])r2\s*(?:에는|엔|에다|에)\s*"# + adverb + #"(?:올리|넣|저장하|쓰|백업하|업로드하)"# + dont
    /// "R2만 말고 깃허브에도 올려줘", "그거 R2 말고도 깃허브에 올려줘": R2 as
    /// well. With a write it names R2 only as one more place the work goes.
    static let notOnly =
        #"(?<![a-z0-9])r2\s*(?:에|에다)?(?:만\s*(?:말고|말구)|\s*(?:말고|말구)도)"#
    /// "R2 외에 다른 데서", "R2 외에는 다 찾아봐", "R2 외엔" (not "R2 외에도").
    static let besides = #"(?<![a-z0-9])r2\s*(?:외에는|외엔|외에)(?!도)"#
    /// "R2 대신 깃허브에서 찾아", "R2 대신할 만한 스토리지".
    static let insteadOf = #"(?<![a-z0-9])r2\s*대신"#
    /// R2 left out: "R2는 빼고", "R2만 빼고", "R2 빼고는", "R2 제외하고", "R2는
    /// 제외", "R2를 제외한 나머지" (not "R2에 제외된 파일").
    static let leftOut = [
        #"(?<![a-z0-9])r2\s*(?:는|은|를|을|만|쪽은|쪽)?\s*빼고(?:는)?(?!도)"#,
        #"(?<![a-z0-9])r2\s*(?:을|를|는|은)?\s*제외(?:하고|하구|한|하면|해|(?![가-힣]))(?:는)?"#,
    ]
    /// "R2가 아니라 노트에서", "R2 아니고 깃허브에 있는 거" (not "R2가
    /// 아니라면", "R2뿐만 아니라", the rhetorical "R2 아니고 어디 있겠어" or
    /// "그건 R2가 아니고 그 안에 있는 QMGR 폴더야").
    static let notR2 =
        #"(?<![a-z0-9])r2\s*(?:가|이|는|은)?\s*아니(?:라|고)(?!면|서|는|도)(?!\s*(?:어디\s*(?:에\s*)?(?:있\s*)?겠|그\s?안))"#

    /// The next phrase adds another place with 도 or 까지, so R2 stays as well:
    /// "R2 말고 노트에서도", "R2 외에 다른 데서도", "깃허브까지". Not 속도 or
    /// 용도, not a time ("이번에도", "예전에도", "다음 주에도"), and not a 도
    /// in a later phrase ("R2 말고 깃허브에서 찾아서 노트에도 정리해").
    static let addsPlace =
        #"^\s*(?!(?:"# + timeWord + "|" + mannerWord + #")(?:에|으로|로)?(?:도|까지)(?=\s|$|[.,!?]))(?:(?:다른|딴)\s*)?"# + addedPlace
    /// A manner, not a place: "실제로도", "따로도", "직접으로도".
    static let mannerWord = #"(?:실제|진짜|정말|따로|혼자|같이|함께|직접|우선|일단|마지막|최종|새|기본|공식|자동|수동|개별|별도)"#
    /// A place with 도 or 까지: 에서/에선/데서 on any word ("전도서에서도"), or a
    /// place word with or without a particle ("노트에도", "로컬까지", "다른
    /// 데도", "레포에도"). Not a time, a manner or an object ("이번에도",
    /// "실제로도", "혼자서도", "계약서도"), and not a place written into
    /// ("깃허브에도 올려줘").
    static let addedPlace =
        #"(?:\S*?(?:에서|에선|데서|한테)|(?:곳|데|노트북?|메모장?|웹|인터넷|구글|드라이브|로컬|깃허브|깃헙|기탑|github|거기|그쪽|저쪽|메일함?|노션|슬랙|드롭박스|dropbox|아이클라우드|icloud|클라우드|맥북|아이맥|컴퓨터|데스크탑|전화기|폰|휴대폰|핸드폰|아이폰|아이패드|회사|사무실|집|파일|폴더|레포|리포|저장소|서버)(?:에서|에선|에|서|으로|로)?)(?:도|까지)(?=\s|$|[.,!?])(?!\s*(?:올려|올리|저장|백업|업로드|넣어|넣고|옮겨|적어|정리해|복사|붙여|커밋|푸시|남겨))(?!\s*\S+지\s*(?:도|는)?\s*(?:마|말|않))(?!\s*\S*(?:있는|있던|둔|된|은|던)\s)"#
    /// A time, not a place: "이번에도", "예전에도", "다음 주에도", "월요일에도",
    /// "3시에도" (but "전도서에서도" and "다음에서도" name places).
    static let timeWord =
        #"(?:(?:이|요|저|지난|다음)번|(?:이번|요번|저번|지난|다음)\s?(?:주|달)|예전|이전|그전|전|다음|나중|평소|처음|요즘|최근|당시|그때|이때|작년|올해|내년|재작년|앞으|오늘|어제|내일|모레|지금|이제|아까|아침|점심|저녁|밤|새벽|오전|오후|주말|평일|과거|향후|미래|매번|그날|[0-9]+(?:시|분|일|월|년|주)|[월화수목금토일]요일)"#
    /// The added place may also follow up to three words with no particle or
    /// verb ending, a time, a modifier or a list ("R2 외에 로컬 파일에서도",
    /// "내 노트에서도", "노트랑 메모에서도", "R2 말고 이번에도 노트에서도",
    /// "인터넷 검색도"). Then the place takes 에서, 에선 or 데서, or is a place
    /// name: not a bare 서 ("노트에서 계약서도" adds an object) and not 에
    /// ("이번 주에도" is a time).
    static let addsPlaceAfterWords =
        #"^\s*(?:"# + timeWord + #"(?:에|로)?(?:도|는)?\s+|[^\s.!?]+에\s?있는\s+|[^\s.!?]*(?:하고|[^\s.!?서에고면며로도선테봐줘와해라요])\s+){1,4}(?:"# +
        addedPlace + #"|검색(?:도|까지)(?=\s|$|[.,!?]))"#
    /// A place other than R2 to read from or work in.
    static let otherPlace =
        #"노트|메모|웹|인터넷|구글|드라이브|로컬|local|깃허브|깃헙|기탑|기타부|github|gdrive|dropbox|드롭박스|s3|다른|딴"#
    /// A place other than R2 the sentence reads from or works in ("노트에서",
    /// "로컬 파일만", "노트 자료로", "깃허브에 있는", "다른 데서", "노션에서"),
    /// not where the result goes ("노트에 정리해", "로컬로", "로컬 파일로",
    /// "깃허브에 올려", "다른 데 저장해") and not "다른 이름으로".
    static let elsewhere = placeRolePatterns.elsewhere

    /// Source exclusion and material selection share the same bounded place
    /// grammar. Match the positive destination role rather than deleting every
    /// occurrence of a place or a research-looking filename.
    static let placeRolePatterns: (elsewhere: String, destination: String) = {
        // "정리해", "저장하고", and a write that comes first ("저장한 다음에",
        // "백업한 뒤에", "정리하고 나서").
        let doIt = #"(?:만|도)?\s?(?:좀\s?)?(?:해|하고\s?나서|하고|하자|할래|한\s?(?:다음|후|뒤)에?)"#
        let ending = #"(?:와|오고|다)?(?:줘|주세요|줄래|서|놔|놓고|둬|두고|봐|라|요)?(?![가-힣])(?!\s?(?:둔|놓은|논|놨던|있))"#
        let put = #"(?:(?:정리|저장|복사|백업|업로드|다운로드|다운|보관|기록|추가|요약|커밋|푸시)"# + doIt +
            #"|(?:올려|옮겨|넣어|적어|써|붙여|가져|받아|다운받아|내려받아|남겨)|(?:올리|옮기|넣|적|가지|남기)고)"# + ending
        // Into a place with 에: writing something there, or working on it or
        // bringing it there ("노트에 정리해", "로컬에 계약서 가져와"); the
        // second kind may also mean what is already there (see toPut).
        let putWork = #"(?:(?:정리|요약|다운로드|다운)"# + doIt + #"|(?:가져|받아|다운받아|내려받아|불러|꺼내|끌어|갖다)|가지고)"# + ending
        let putWrite = #"(?:(?:저장|복사|백업|업로드|보관|기록|추가|커밋|푸시)"# + doIt +
            #"|(?:올려|옮겨|넣어|적어|써|붙여\s?넣어|붙여|남겨|둬|놔|해(?=줘|주세요|줄래|라|요|둬|\s|$))|(?:올리|옮기|넣|적|붙여\s?넣|남기|두|놓)고)"# + ending
        let container = #"(?:폴더|파일|문서|저장소|레포|리포|페이지|시트|탭|버킷)"#
        // "노트 계약 메모에", "노트 qmgr 메모에": a named memo is a place too.
        let titled = #"(?:폴더|파일|문서|저장소|레포|리포|페이지|시트|탭|버킷|메모)"#
        let noun = #"(?:\s?(?:파일|폴더|문서|앱|쪽|저장소|레포|리포))?\s?"#
        // "노트에 있는 폴더에 저장해": a container at the place is still a destination.
        let nounE = #"(?:\s?(?:파일|폴더|문서|앱|쪽|저장소|레포|리포)|에\s?있는\s?(?:[^\s.!?]+\s)?"# + container + #")?\s?"#
        // "노트에 정리해", "깃허브에만 올려줘", "노트에 저장해둔 폴더에 올려줘";
        // not "노트에 있는 거 저장해". A word between may describe the
        // container ("저장해둔 폴더에") or what is written ("깃허브에 정리한
        // 버전 올려줘", "드라이브에 원본 파일 두 개 백업해"), but it is not what
        // is stored there already ("깃허브에 올려놓은 거") and not another
        // place ("노트에 정리한 거 깃허브에 올려줘" puts it in GitHub). Working
        // on or bringing a thing described with the place ("노트에 적힌 거
        // 정리해", "깃허브에 올린 파일 가져와") works where the thing is;
        // "노트에 다른 거 정리해" and "로컬에 계약서 가져와" are still
        // destinations.
        // "밑에", "옆에", "한 번에" say where or how, not another place.
        let stored = #"(?![^\s.!?]*(?:은|던|된|둔|논)(?=\s))(?!(?!(?:밑|옆|위|아래|뒤|앞|끝|번|한번|다음|처음|마지막|중간|사이|안|속)에\s)[^\s.!?]*(?:에|에서|에다|에다가)(?=\s))"#
        let describing = #"(?!(?!다른\s)[^\s.!?]*(?:는|힌|인|긴|린|간|온|진|든|쓴|낸|운|[가-힣]한)\s+[^\s.!?])"#
        let toPut = #"(?:에다가?|에도?|에만)(?!\s*있)(?:(?:\s+[^\s.!?]+){0,2}?\s*"# + container +
            #"(?:에다가?|에|으로|로)\s*(?:"# + putWork + "|" + putWrite + #")|(?:(?:\s+"# + stored + #"[^\s.!?]+){1,4}?\s+|\s*)"# + putWrite +
            #"|(?:(?:\s+"# + stored + describing + #"[^\s.!?]+){1,4}?\s+|\s*)"# + putWork + ")"
        let intoWithE = nounE + toPut
        // "노트 qmgr md에 백업해줘", "깃허브 os1 레포에 올려줘", "노트 회의록에
        // 정리해": a name between the place and 에 is still where it goes.
        // Not "노트 qmgr md에 있는 거", "노트 찾아서 깃허브에 올려" or "노트
        // 내용 깃허브에 올려": one Korean word only, and not a verb or the
        // material itself.
        let ascii = #"\s*[a-z0-9][a-z0-9._\-]*(?:\s+[a-z0-9][a-z0-9._\-]*)?"#
        let korean = #"(?:\s+|(?=[가-힣]{2}))(?![^\s.!?]*(?:자료|내용|원문|거|것|걸)(?![^\s.!?]))[가-힣a-z0-9]+(?<![서고면며해줘봐라요다지게도는은를을가이와과만])"#
        let name = ascii + #"(?:\s?"# + titled + #")?|"# + korean + #"(?:\s?"# + titled + ")?"
        // "로컬 v2로 옮겨", "구글 드라이브 qmgr 폴더로": a named place with 로;
        // not "노트 qmgr로 비교해줘" (what the work uses).
        let intoNamed = "(?:" + name + ")" + toPut + "|" + ascii + #"(?:\s?"# + titled + #")?(?:으로|로)\s*(?:[^\s.!?]+\s+)?"# + put
        // "로컬로 가져와", "노트로", "노트에 있는 파일로 저장해"; not "로컬에 있는
        // 파일로 비교해줘" (what the work uses).
        let intoWithRo = "(?:" + noun + #"(?:으로|로)(?!부터|서|써|\s*(?:가서|가봐|가\s|들어가|이동|찾|검색|뒤져|확인))|에\s?있는\s?(?:[^\s.!?]+\s)?"# +
            container + #"(?:으로|로)\s*(?:[^\s.!?]+\s+)?"# + put + ")"
        let store = #"노트북?+|메모장?+|구글\s?드라이브|드라이브|로컬|local|깃허브|깃헙|기탑|기타부|github|gdrive|dropbox|드롭박스|s3"#
        let search = #"웹|인터넷|구글(?!\s?드라이브)"#
        let spot = #"(?:다른|딴)\s?(?:데|곳|버킷|버켓|저장소|폴더|드라이브|서버|계정)"#
        let namedStore = #"(?:메일함?|지메일|gmail|노션|notion|슬랙|slack|카톡|카카오톡|데스크탑|데스크톱|바탕화면|다운로드\s?폴더|아이클라우드|icloud|파인더|finder|내\s?맥|맥북|맥미니|아이맥|컴퓨터)"#
        let named = namedStore + #"(?:에서|에선|에\s?있는|안에|안의|\s?확인|에\s+[^\s.!?]*(?:은|던|된|둔|논|는|힌|인|긴|린|간|온|진|든|쓴|낸|운|[가-힣]한)\s+[^\s.!?])"#
        let elsewhere = "(?:(?:" + store + ")(?!" + intoWithE + "|" + intoWithRo + "|" + intoNamed + ")|(?:" + search + ")(?!" + intoWithE + ")|" +
            spot + "(?!" + intoWithE + "|" + intoWithRo + #"|\s?"# + put + #"|다가?\s?(?:[^\s.!?]+\s)?"# + put + ")|" +
            named + ")"
        // An explicit filename/path can be the destination without a named
        // store: "qmgr.md에 저장해", "/tmp/qmgr.md로 남겨". Its extension,
        // destination particle and actual write are all required. A source
        // filename, a stored-material modifier and a bare topic do not match.
        let filename = #"(?:[~/.a-z0-9_\-]+/)?[가-힣a-z0-9_\-]+(?:\.[a-z0-9_\-]+)+"#
        let fileName = "(?:" + filename + #"|`"# + filename + #"`|[\"“]"# + filename + #"[\"”]|'"# + filename + "')"
        let particle = #"(?:에다가?|에도?|에만|으로|로)"#
        let fileInto = fileName + "(?=" + toPut + #"|(?:으로|로)\s*(?:"# + putWrite + "|" + putWork + "))" + particle
        let namedFileInto = "(?:" + store + "|" + namedStore + #")\s+"# + fileInto
        let placeInto = "(?:" + store + "|" + namedStore + ")(?:" +
            "(?=" + intoWithE + ")" + nounE + #"(?:에다가?|에도?|에만)|"# +
            "(?=" + intoNamed + ")(?:" + name + ")" + particle + "|" +
            "(?=" + intoWithRo + ")(?:" + noun + #"(?:으로|로)|에\s?있는\s?(?:[^\s.!?]+\s)?"# + container + #"(?:으로|로)))"#
        // Remove only the destination metadata and an immediately adjacent
        // write. A real object between the particle and write must survive:
        // "로컬에 계약서 가져와", "노트에 QMGR 자료 요약해" still name material.
        let destination = #"(?<![가-힣a-z0-9_./\-])(?:"# + namedFileInto + "|" + placeInto + "|" + fileInto +
            #")(?:\s*(?:"# + putWrite + "|" + putWork + "|" + put + "))?"
        return (elsewhere, destination)
    }()
    /// Back at R2 as the place: "거기서", "그 안", "그 버킷에서". Not "그거",
    /// "그 자료" or "계속": they point at the material, which may be anywhere
    /// ("R2는 건드리지 말고 그거 노트에서 찾아봐").
    static let thereInR2 = #"거기|그곳|저기|그\s?안|그\s?버킷|해당\s?버킷|그\s?경로"#
    /// R2 named elsewhere in the request as the place to read.
    static let readsFromR2 = #"(?<![a-z0-9])r2\s*(?:에서|에선|에\s?있는|안에|안의|버킷)"#
    /// R2 named again as the place to read or work from, with a request:
    /// "그럼 R2에서 다시 찾아봐", "그럼 R2 다시 찾아봐", "R2에 있는 거랑
    /// 비교해". Not a report ("R2에 있는 건 이미 봤어").
    static let readsAgain =
        #"(?<![a-z0-9])r2\s*(?:에서|에선|에\s?있는|안에|안의|버킷|를|을)?\s*[^.!?\n]*?(?:가져와|가져다\s?줘|찾아|검색해|읽어|불러와|꺼내와|꺼내|확인해|비교해|합쳐|요약해|정리해|분석해)(?:봐|줘|와|라|요|봐줘|볼래|줄래)?(?![가-힣])(?![^.!?\n]*(?:보니|봤|오는|말고|아니))"#
    /// "거기서 다시 찾아봐": back at R2 as the place to read.
    static let readsThereAgain =
        #"(?:거기|그곳|저기)(?:서|에서)|그\s?(?:안|버킷)(?:에서|서)?"#
    /// R2 read first, earlier in the request: "R2에서 QMGR 자료 가져와서
    /// 요약하고, R2는 건드리지 말고 …", "R2에서 QMGR 자료 가져와. R2는
    /// 건드리지 말고 로컬에서 고쳐". Not a report ("아까 R2에서 가져온 건 됐고").
    static let readsR2First = readsFromR2 +
        #"[^.!?\n]*?(?:가져와|가져오|찾아|읽어|불러와|꺼내와|검색해|확인해)(?:서|되|고|줘|봐|요)?(?![가-힣])"#
    /// A read done first, before the next step: "찾아서", "가져와서",
    /// "확인해서", "찾고". Not a final "찾아봐": "계약서 찾아봐 노트에서" puts
    /// the place after the verb.
    static let readFirst =
        #"(?:찾아|가져와|불러와|꺼내와|검색해|읽어|뒤져|확인해)(?:서|다가)(?![가-힣])|(?:찾|가져오|불러오|꺼내오|검색하|읽|뒤지|확인하)(?:고|되)(?![가-힣])"#
    /// Everything else: "R2 외에는 대충 하지 말고 다 찾아봐".
    static let allElse = #"(?<![가-힣])(?:다|전부|모두|나머지)\s+(?:\S+\s+)?(?:찾|뒤지|뒤져|검색|가져|보|봐|확인|옮겨|정리)"#
    static let reads = #"가져|찾|검색|읽|불러|꺼내|확인"#
    /// The router's read markers too (requestsSourceRead): "…거 보여줘" reads.
    static let readsOrShows = reads + #"|보여|찍어|찍고|와봐"#
    /// A request ending its clause ("찾아봐", "가져와", "검색해줘", "찾고",
    /// "찾되", "정리해줘"). Once the sentence asks for something, a later "…지
    /// 마" is another instruction ("R2 말고는 다 찾아봐 아무것도 수정하지 마"),
    /// not "R2 only". "찾아 보지 마" is one verb; "가져온 거", "확인된 자료"
    /// and "안 찾아봐도 돼" are not requests.
    static let request =
        #"(?<!안)(?<!안\s)(?:찾아|뒤져|가져와|불러와|꺼내와|검색해|읽어|확인해|열어|봐|줘|주세요)(?:봐|줘)?요?(?![가-힣])(?!\s*보지)|(?<!안)(?<!안\s)(?:찾|뒤지|찾아보|뒤져보|검색하|읽|확인하|가져오|불러오|보)(?:고|되)(?![가-힣])"#
    static let filler = #"(?:(?:괜히|굳이|가서|막|일일이|따로|절대|아예|전혀)\s+)*"#
    /// A refusal to look: "보지 말고", "찾아보지 마", "볼 필요 없어".
    static let lookDont = #"(?:쓰|"# + lookVerb + ")" + dont + "|" + noNeed
    /// "…말고 다른 데는 뒤지지 마", "…아무 데서도 찾지 마", "…외에는 노트나
    /// 깃허브 같은 데 괜히 뒤지지 마", "…말고는 아무것도 볼 필요 없어": no
    /// other place. A request between ("다른 데서 찾아봐 추측하지 마") is not.
    static let nowhereElsePattern =
        #"^\s*(?:는|은)?\s*(?:"# + timeWord + #"(?:에|로)?(?:도|는)?\s+)?(?:(?:(?:다른|딴|아무)\s?|(?:\S+\s+){1,3}같은\s?)(?:데|곳)|(?:다른|딴)\s?(?:자료|파일|문서|저장소|보관함|버킷|버켓|폴더|드라이브|서버|계정)|아무\s?(?:것|거))(?:에서|에|서)?(?:는|은|도|선)?\s+"# +
        filler + #"(?:(?:(?!"# + request + #")\S)+\s+){0,2}"# + filler + #"(?:\S*"# + dont + "|" + noNeed + ")"
    /// "R2 외엔 없어", "R2 외엔 볼 데가 없어", "R2 외에는 찾을 필요 없어":
    /// nothing but R2, in the clause right after 외에. Not "R2 외엔 다 찾아봐
    /// 없으면 말고" (a request comes first) or "없애", "없이", "없으면".
    static let actsEnd = #"[봐와줘해아어여져내러고서면며라자]"#
    static let nothingElsePattern =
        #"^\s*(?:[^\s.!?]*(?:(?<!"# + actsEnd + #")|(?:데|곳|에)서)\s+){0,4}?[^\s.!?]*?(?<!"# + actsEnd +
        #")(?:없(?!애|이|으면|다면|는지|나|을\s?(?:때|경우|까)|는\s?(?:건|거|것|게|걸))|안\s?\S+도\s?(?:돼|되|된다|괜찮))"#
    /// Writing somewhere: 저장, 백업, 업로드, 보관, 올려, 올리, 넣, 옮겨 as an
    /// action, not a noun or a modifier ("저장소", "저장해둔", "백업한 파일",
    /// "올려놓은 코드", "넣은 자료").
    static let writes =
        #"(?:저장|백업|업로드|보관)(?!\s*(?:소|본|함|폴더|파일|공간|위치|로그|기록|내역|목록|자료)|\s?(?:해\s?)?(?:둔|놓은|놨던|뒀던)(?!\s?(?:다음|담|후|뒤))|\s?(?:한|했던|하던|하는|된|됐던|되어|돼|되는|되던)(?!\s?(?:다음|담|후|뒤)))|올려(?!\s?(?:둔|놓은|놨던|뒀던|진|져)(?!\s?(?:다음|담|후|뒤)))|올리(?!던|는)|넣(?!(?:은|는|던|었던|어\s?(?:둔|놓은|놨던|뒀던))(?!\s?(?:다음|담|후|뒤)))|옮겨(?!\s?(?:둔|놓은|놨던|뒀던|진|져)(?!\s?(?:다음|담|후|뒤)))"#
    /// Putting it somewhere: a write, or 정리/기록/남겨/복사… at a place
    /// ("노트에 정리해줘", "로컬 파일로 남겨줘"). Not "다른 자료로 정리해줘":
    /// 로 there is what the work uses.
    static let putsHere =
        #"(?:"# + writes + #")|(?:에|에다|에다가)(?:도|만)?\s*(?:\S+\s+){0,2}?(?:정리|적어|써|기록|남겨|커밋|푸시|복사|붙여|보내|둬|두고|놔|놓고|해(?=줘|주세요|줄래|라|요|둬|\s|$))|(?:로|으로)\s*남겨|(?:노트북?|메모장?|드라이브|로컬|local|깃허브|깃헙|github|dropbox|드롭박스|s3|폴더|레포|리포|저장소)\s?(?:으로|로)\s*해(?=줘|주세요|줄래|라|요|둬|\s|$)|(?:로|으로)도\s*(?:\S+\s+)?(?:정리|적어|기록|남겨|복사|옮겨)"#
    /// …that only describes the material: "저장해 둔 거", "백업한 파일".
    static let describes =
        #"^[가-힣]*(?:(?:한|된|둔|던|논|은)|\s+(?:둔|놓은|놔둔|놨던))\s+(?:거|것|게|걸|건|파일|자료|문서|내용|코드|폴더|데이터)"#
    /// Material already in hand: "그 자료로", "그 QMGR 자료 기준으로",
    /// "그거로", "아까 거", "방금 가져온 거". Not "이걸로": that is a file in
    /// the same message.
    static let materialInHand =
        #"(?:(?:^|\s)그\s?(?:\S+\s)?(?:자료|문서|원문|파일|내용)(?:로|으로|를|을|만|\s?(?:기준|그대로|바탕|가지고|갖고|보고|참고))?(?=\s|$)|(?:^|\s)그(?:거|걸|것)(?:로|으로|\s?가지고|\s?갖고)|(?:^|\s)(?:아까|방금)\s?(?:거|걸|것)|(?:^|\s)(?:아까|방금|앞에서)\s?(?:\S+\s)?(?:자료|문서|원문|내용)(?:로|으로|를|을|만|도|는|은)?(?=\s|$|[.,!?])|(?:^|\s)(?:(?:아까|방금|이미|앞에서)\s?)?(?:가져온|읽은|받은|불러온|꺼낸|찾은)\s?(?:거|걸|것|자료|문서|내용)|(?:^|\s)(?:이어서|계속해서)(?![가-힣]))(?!\s*(?:말고|말구|빼고|제외|아니))"#

    /// What naming R2 does in one request: leaves it out as the place to look,
    /// names it only as where the work does not go, or neither.
    enum Role { case refused, notTheDestination, source }

    /// The owner names R2 to leave it out as the place to look: "R2 말고",
    /// "R2에서 찾지 말고", "R2 쓰지 마", "R2만 빼고", "R2 외에 다른 데서",
    /// "R2 대신", "R2 제외하고", "R2가 아니라 노트에서", "R2에 있는 거 말고".
    /// The same words keep R2 (reviews of c8bf6ec0 and e542e1d9, 2026-11-11):
    /// - as well as R2: "R2 말고도", "R2만 말고", "R2 외에 노트에서도",
    ///   "R2 외에 노트랑 메모에서도";
    /// - R2 only: "R2 외에는 보지 말고", "R2 외에는 보지 마시고", "R2에서
    ///   말고는 찾지 마", "R2 말고 다른 데는 뒤지지 마", "R2 외엔 없어",
    ///   "R2 외에는 볼 필요 없어"; but not when the "…지 마" follows a request
    ///   ("R2 외에는 다 찾아봐 수정하지 마" leaves R2 out);
    /// - R2 named as the place to write, not to look: "R2에 올리지/넣지/쓰지
    ///   말고", "R2에 말고 노트에 저장해", "그거 R2 말고 깃허브에 올려",
    ///   "그거 R2 대신 깃허브에 백업해줘", "그거 R2가 아니라 깃허브에 올려줘",
    ///   "그거 R2 쓰지 마 그냥 노트에 저장해";
    /// - R2 kept as it is: "R2는 건드리지 말고 거기서 가져와", "R2는 절대
    ///   건드리지 말고 QMGR 자료 노트에 정리해";
    /// - a new search refused, the material in hand kept: "R2 찾지 말고 그
    ///   자료로 요약해줘";
    /// - a question or a rhetorical one: "R2가 아니라고? 그럼 R2에서 다시
    ///   찾아봐", "R2 아니고 어디 있겠어 거기서 가져와".
    /// `lowered` is `canonical` text.
    public static func excluded(_ lowered: String) -> Bool { role(lowered) == .refused }

    /// R2 named only as the place the work does not go (review of e542e1d9):
    /// "그거 R2 말고 깃허브에 올려줘. 확인해줘.", "R2 대신 깃허브에
    /// 백업해줘", "R2에 말고 노트에 저장해"; or only mentioned in a question
    /// ("R2 빼고 다 봤어?"). It is not a place to look, so no
    /// fresh R2 read starts, a later "확인해줘" or "보여줘" included; it is not
    /// left out either, so the conversation's R2 material stays attached. Not
    /// when R2 is named again ("…그리고 R2에서 QMGR 자료 가져와").
    /// `lowered` is `canonical` text.
    public static func onlyNotTheDestination(_ lowered: String) -> Bool { role(lowered) == .notTheDestination }

    static func role(_ lowered: String) -> Role {
        guard lowered.contains("r2") else { return .source }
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
        func find(_ pattern: String, in text: Substring) -> Range<Substring.Index>? {
            text.range(of: pattern, options: .regularExpression)
        }
        /// Where a sentence ends: ".", "!", "?" or a line break, but not a dot
        /// inside a word ("report.pdf", "v1.2", "QMGR 2.1").
        func sentenceEnd(_ text: Substring) -> Substring.Index? {
            text.indices.first { index in
                let character = text[index]
                guard character == "." else { return character.isNewline || character == "!" || character == "?" }
                let next = text.index(after: index)
                return next == text.endIndex || !(text[next].isASCII && (text[next].isLetter || text[next].isNumber))
            }
        }
        /// The rest of the sentence after a match.
        func sentence(after match: Range<String.Index>) -> Substring {
            let rest = lowered[match.upperBound...]
            return sentenceEnd(rest).map { rest[..<$0] } ?? rest
        }
        /// "…말고 노트에서도": as well as R2.
        func alsoR2(_ match: Range<String.Index>) -> Bool {
            find(addsPlace, in: lowered[match.upperBound...]) != nil ||
                find(addsPlaceAfterWords, in: sentence(after: match)) != nil
        }
        /// "…말고 다른 데는 뒤지지 마": R2 only, unless the sentence then reads
        /// another place ("…노트 같은 데도 보지 말고 깃허브에서 가져와").
        func nowhereElse(_ match: Range<String.Index>) -> Bool {
            let rest = sentence(after: match)
            guard let found = find(nowhereElsePattern, in: rest) else { return false }
            return find(elsewhere, in: rest[found.upperBound...]) == nil
        }
        /// The start of the word that carries a refusal.
        func wordStart(_ text: Substring, _ range: Range<Substring.Index>) -> Substring.Index {
            text[..<range.lowerBound].lastIndex(where: \.isWhitespace).map { text.index(after: $0) } ?? text.startIndex
        }
        /// "…외에는 보지 마", "…에서 말고는 찾지 마", "…외에는 볼 필요 없어":
        /// R2 only, unless a request comes first ("R2 외에는 다 찾아봐 수정하지
        /// 마") or another place does ("R2 외에 다른 데서 찾되 깃허브는 보지
        /// 말고").
        func onlyR2(_ match: Range<String.Index>, refusal: String) -> Bool {
            if nowhereElse(match) { return true }
            let rest = sentence(after: match)
            guard let forbidden = find(refusal, in: rest) else { return false }
            if let asked = find(request, in: rest), asked.lowerBound < wordStart(rest, forbidden) { return false }
            return find(otherPlace, in: rest).map { forbidden.lowerBound < $0.lowerBound } ?? true
        }
        func onlyR2(_ match: Range<String.Index>) -> Bool { onlyR2(match, refusal: dont + "|" + noNeed) }
        /// "R2 외엔 없어": nothing but R2.
        func nothingButR2(_ match: Range<String.Index>) -> Bool {
            find(nothingElsePattern, in: sentence(after: match)) != nil
        }
        /// "이거 R2가 아니라 로컬에 있던 거였어?", "R2가 아니라 어디서
        /// 찾았어?": a question, not a refusal. A request asked politely
        /// ("…말해줄래?", "…찾아볼래?") is not a question.
        func asks(_ match: Range<String.Index>) -> Bool {
            let rest = lowered[match.upperBound...]
            guard let end = sentenceEnd(rest), rest[end] == "?" else { return false }
            // "알투 빼고 다 찾아봐 아니 알투에서 찾아본다고 나오겠어?": the
            // request came first; the question is a later clause.
            return find(#"줄래|주실래|주시겠|볼래|수\s?있|가능"#, in: rest[..<end]) == nil &&
                find(request, in: rest[..<end]) == nil
        }
        /// The sentence after the one that holds a match.
        func nextSentence(after match: Range<String.Index>) -> Substring {
            let rest = lowered[match.upperBound...]
            guard let end = sentenceEnd(rest) else { return rest[rest.endIndex...] }
            let next = rest[end...].drop(while: { ".!?\n".contains($0) || $0.isWhitespace })
            return sentenceEnd(next).map { next[..<$0] } ?? next
        }
        /// The first write in a text that does the work, not one that only
        /// describes the material ("노트에 저장해 둔 거").
        func firstPut(_ text: Substring) -> Range<Substring.Index>? {
            var start = text.startIndex
            while start < text.endIndex,
                  let put = text.range(of: putsHere, options: .regularExpression, range: start..<text.endIndex) {
                if find(describes, in: text[put.upperBound...]) == nil { return put }
                start = put.upperBound
            }
            return nil
        }
        /// A request to read before the first write: "계약서 찾아서 깃허브에
        /// 올려" reads first; "깃허브에 올리고 확인해줘" checks the write.
        func readsBeforePut(_ text: Substring) -> Bool {
            guard let read = find(request + "|" + readFirst, in: text) else { return false }
            return firstPut(text).map { read.lowerBound < $0.lowerBound } ?? true
        }
        /// "…말고 깃허브에 올려": where to put something, not where to look.
        /// Not when it reads first ("…계약서 찾아서 깃허브에 올려") or works
        /// from another place ("노트에 있는 계약서", "로컬 파일 정리해서"). A
        /// check after the write stays a write ("…올리고 확인해줘"), and "그거
        /// R2 쓰지 마. 노트에 저장해" reads on into the next sentence.
        func putsItElsewhere(_ match: Range<String.Index>) -> Bool {
            var rest = sentence(after: match)
            if rest.allSatisfy(\.isWhitespace) { rest = nextSentence(after: match) }
            guard find(elsewhere, in: rest) == nil, firstPut(rest) != nil else { return false }
            return !readsBeforePut(rest)
        }
        /// "깃허브 os1 레포에 커밋하고 R2에는 올리지 마": the write to another
        /// place comes first in the sentence, with nothing read before it.
        func putsElsewhereFirst(_ match: Range<String.Index>) -> Bool {
            let head = lowered[..<match.lowerBound]
            let start = head.indices.last(where: { index in
                let character = head[index]
                guard character == "." else { return character.isNewline || character == "!" || character == "?" }
                let next = head.index(after: index)
                return next == head.endIndex || head[next].isWhitespace
            }).map { head.index(after: $0) } ?? head.startIndex
            let before = head[start...]
            guard find(elsewhere, in: before) == nil, firstPut(before) != nil else { return false }
            return !readsBeforePut(before)
        }
        /// "R2 찾지 말고 그 자료로 요약해줘" refuses a new search, not the
        /// material already read, unless the sentence names another place the
        /// work reads from ("…그걸로 깃허브에서 찾아봐", "…깃허브에 있는 그
        /// 자료로 정리해줘"). "알투 찾지 마. 그 자료로 요약해줘." reads on into
        /// the next sentence, where speech-to-text put the rest.
        func usesMaterialInHand(_ match: Range<String.Index>) -> Bool {
            var rest = sentence(after: match)
            if rest.allSatisfy(\.isWhitespace) { rest = nextSentence(after: match) }
            guard let held = find(materialInHand, in: rest) else { return false }
            guard let place = find(elsewhere, in: rest) else { return true }
            // "깃허브에 있는 그 자료로": the material comes from that place.
            // "그 자료로 노트에 있는 계약서랑 비교해줘": the material in hand,
            // compared with something else, unless that place is then read.
            if place.lowerBound < held.lowerBound { return false }
            return find(reads + "|열어|보여", in: rest[place.upperBound...]) == nil
        }
        func refuses(_ match: Range<String.Index>) -> Bool {
            !alsoR2(match) && !nowhereElse(match) && !(lowered[match.upperBound...].hasPrefix("는") && onlyR2(match))
        }

        // Matches that named R2 only as where the work does not go.
        var destinations: [Range<String.Index>] = []
        for match in matches(lookingThere) where refuses(match) {
            if usesMaterialInHand(match) { continue }
            if putsItElsewhere(match) { destinations.append(match); continue }
            return .refused
        }
        // "그거 R2 말고 노트에 백업했어?" asks; it refuses nothing.
        for match in byName.flatMap(matches) where refuses(match) {
            if putsItElsewhere(match) || asks(match) { destinations.append(match); continue }
            return .refused
        }
        // "R2에 말고 노트에 저장해" names where to put it; "R2에 말고 노트에
        // 있는 걸로 요약해줘" reads another place.
        for match in matches(notInto) where !alsoR2(match) {
            let rest = sentence(after: match)
            if find(elsewhere, in: rest) != nil || readsBeforePut(rest) { return .refused }
            if putsItElsewhere(match) { destinations.append(match) }
        }
        // R2 kept as it is, or not written into: left out only when the
        // sentence works from another place that is not R2 itself, R2 was not
        // read first ("R2에서 가져와서 …, R2는 건드리지 말고 로컬에서 고쳐"),
        // and nothing is fetched before that place names itself ("…QMGR 자료
        // 가져와서 노트에 있는 거랑 합쳐줘" fetches from R2).
        // "R2는 건드리지 말고 노트에서도 찾아봐" keeps R2 as well; "R2는 넣지
        // 말고 노트에서도 찾아봐" still leaves it out of the search. R2 set
        // aside ("R2는 됐고", "R2는 그대로 두고") reads the same way.
        for match in matches(keptAside) + matches(writeInto) + setAside.flatMap(matches)
            where !(alsoR2(match) && (lowered[match].range(of: #"건드리|건들|손\s?대"#, options: .regularExpression) != nil ||
                                      lowered[match].range(of: writeInto, options: .regularExpression) != nil)) {
            // "그거 R2에 올리지 말고 깃허브에 올려", "그 파일 R2에 올리지 말고
            // 깃허브 os1 레포에 올려줘", "깃허브에 커밋하고 R2에는 올리지 마": R2
            // named only as where the material does not go (review of 9eb527c6).
            // Work done on the material first ("그 자료 요약해서 R2에 올리지
            // 말고 노트에 저장해") keeps the material in hand as the source.
            if lowered[match].range(of: writeInto, options: .regularExpression) != nil,
               putsItElsewhere(match) || putsElsewhereFirst(match),
               find(#"요약|정리|분석|번역|비교|설명|검토|작성|만들어|짜서|써서"#, in: lowered[..<match.lowerBound]) == nil {
                destinations.append(match); continue
            }
            // "R2는 건드리지 말고 그 자료 메일에 있는 거랑 비교해" and "그 자료
            // R2에 올리지 말고 노트에 있는 양식으로 정리해" work on the material
            // in hand; the other place only adds to it.
            if usesMaterialInHand(match) { continue }
            if lowered[match].range(of: writeInto, options: .regularExpression) != nil,
               find(materialInHand, in: lowered[..<match.lowerBound]) != nil { continue }
            var rest = sentence(after: match)
            // "R2는 건드리지 말고 그대로 둬\n로컬 파일에서 계약서 찾아": a
            // sentence that only keeps R2 hands the work to the next one.
            if find(request + "|" + readFirst, in: rest) == nil, firstPut(rest) == nil,
               find(elsewhere, in: rest) == nil { rest = nextSentence(after: match) }
            guard let place = find(elsewhere, in: rest) else {
                // "그거 R2에 올리지 말고 깃허브에 올려줘. 확인해줘.": R2 only
                // where the work does not go, and the check is of the upload,
                // not a fresh R2 read. Without a check ("R2는 건드리지 말고
                // 그거 노트에 정리해줘") the material in hand stays the source.
                let after = lowered[match.upperBound...]
                if putsItElsewhere(match), let put = firstPut(after),
                   find(#"확인|보여|찍어"#, in: after[put.upperBound...]) != nil { destinations.append(match) }
                continue
            }
            if let back = find(thereInR2, in: rest), back.lowerBound < place.lowerBound { continue }
            if let again = find(readsFromR2, in: rest), again.lowerBound < place.lowerBound { continue }
            if let fetched = find(readFirst, in: rest), fetched.lowerBound < place.lowerBound { continue }
            if find(readsR2First, in: lowered[..<match.lowerBound]) != nil { continue }
            return .refused
        }
        // "R2 외에는 대충 하지 말고 다 찾아봐": everything else, not R2 only.
        for match in matches(besides) where !alsoR2(match) && !nothingButR2(match) &&
            (!onlyR2(match) || find(allElse, in: sentence(after: match)) != nil) {
            if putsItElsewhere(match) { destinations.append(match); continue }
            return .refused
        }
        for match in matches(insteadOf) {
            if putsItElsewhere(match) { destinations.append(match); continue }
            return .refused
        }
        // "R2 빼고는 다 노트로 옮겨": R2 left out of everything, not named
        // as the place the work does not go. A question ("R2 빼고 다 봤어?",
        // "R2 빼고 나머지는 다 확인했어?") only mentions R2: nothing to read.
        for match in leftOut.flatMap(matches) where !onlyR2(match, refusal: lookDont) {
            if asks(match) { destinations.append(match); continue }
            if find(#"^\s*(?:는|은)?\s*(?:다|전부|모두|나머지)(?![가-힣])"#, in: lowered[match.upperBound...]) == nil,
               putsItElsewhere(match) { destinations.append(match); continue }
            return .refused
        }
        // "R2가 아니라 노트에서 찾아", "R2 아니고 그냥 네 생각 말해봐" leave
        // R2 out. A question leaves it out only when the next sentence asks
        // for something ("R2가 아니라고? 그럼 노트에서 찾아봐"); R2 named
        // again as the place to read keeps it ("그럼 R2에서 다시 찾아봐").
        // Otherwise the question only mentions R2 ("R2가 아니라 어디서
        // 확인했어?").
        for match in matches(notR2) where !alsoR2(match) {
            if putsItElsewhere(match) { destinations.append(match); continue }
            if asks(match) {
                let next = nextSentence(after: match)
                guard find(request, in: next) != nil || find(readsOrShows, in: next) != nil else {
                    destinations.append(match); continue
                }
            }
            let after = lowered[match.upperBound...]
            if find(readsAgain, in: after) != nil { continue }
            // "R투가 아니라고? 그럼 거기서 다시 찾아봐": 거기 is R2 unless another
            // place came first ("R2 아니고 그거 로컬에 있잖아 거기서 찾아").
            if let back = find(readsThereAgain, in: after),
               find(elsewhere, in: after[..<back.lowerBound]) == nil,
               find(request + "|" + readFirst, in: after[back.upperBound...]) != nil { continue }
            return .refused
        }
        for match in matches(notOnly) where putsItElsewhere(match) { destinations.append(match) }
        // Every R2 in the request is a place the work does or does not go
        // ("그거 R2 말고 깃허브에 올려줘. 확인해줘.", "R2만 말고 깃허브에도
        // 올려줘") or one a question only mentions: R2 is not where to look.
        guard !destinations.isEmpty, !lowered.contains("omar-private-archive") else { return .source }
        // A new fetch after the write ("그거 R2 말고 깃허브에 올려. 그리고 QMGR
        // 자료 찾아봐") still reads from R2.
        if let last = destinations.max(by: { $0.lowerBound < $1.lowerBound }),
           let end = sentenceEnd(lowered[last.upperBound...]),
           find(#"(?:찾아|가져와|가져오|검색해|읽어|불러와|꺼내)"#, in: lowered[end...]) != nil { return .source }
        let mentions = matches(#"(?<![a-z0-9])r2(?![a-z0-9])"#)
        return mentions.allSatisfy({ mention in destinations.contains { $0.lowerBound == mention.lowerBound } })
            ? .notTheDestination : .source
    }
}
