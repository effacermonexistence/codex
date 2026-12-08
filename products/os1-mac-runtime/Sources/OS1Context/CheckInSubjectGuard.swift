import Foundation

public enum CheckInSubjectGuard {
    /// Whether the host may adopt the check-in call's `check_in` for `request` (8G-L3): false when the request names a
    /// subject other than the assistant before its liveness predicate (a provider, tool, thing, person, the owner, a
    /// demonstrative), or is a plain statement. The assistant's own names, a vocative and a provider addressed with a
    /// vocative particle ("클로드야,") are not subjects.
    public static func adopts(_ request: String) -> Bool { verdict(request).adopts }
    /// G1b: the same subject rule for the 447 call's `self_test` ("클로드 테스트해봐", "올라마 모델 테스트해봐" are tests
    /// of something else; "테스트", "자가 테스트 돌려", "run your self-test" stay).
    // 8G-L11: retained for a later round; unused by the production self-test confirmation path.
    public static func adoptsSelfTest(_ request: String) -> Bool { verdict(request, selfTest: true).adopts }

    public static func verdict(_ request: String, selfTest: Bool = false) -> (adopts: Bool, why: String) {
        var text = request.precomposedStringWithCanonicalMapping.lowercased()
            .replacingOccurrences(of: "’", with: "'")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // Leading vocatives, interjections and an address ("클로드야,", "hey claude,").
        while true {
            let before = text
            text = text.replacingOccurrences(of: "^" + vocative + #"(?=[\s,!.~…]|$)[\s,!.~…]*"#, with: "", options: .regularExpression)
            text = text.replacingOccurrences(of: "^" + address + #"[\s,!.~…]*"#, with: "", options: .regularExpression)
            if text == before { break }
        }
        let korean = text.range(of: #"\p{Hangul}"#, options: .regularExpression) != nil
        let first = selfTest ? selfTestPredicate : (korean ? koreanPredicate : englishPredicate)
        let second = selfTest ? selfTestPredicate : (korean ? englishPredicate : koreanPredicate)
        guard let predicate = text.range(of: first, options: .regularExpression) ?? text.range(of: second, options: .regularExpression)
        else { return (true, "no_predicate") }
        let head = String(text[..<predicate.lowerBound])
        let tail = String(text[predicate.lowerBound...])
        // A plain statement about being alive (no question, no ping): "오늘도 살아 있다", "살아있네 ㅋㅋ".
        if !selfTest, !text.contains("?") && !text.contains("？"),
           tail.range(of: #"^살아\s*(?:있|잇)\s*(?:다|네|구나|었|었다|음|습니다)|^살아\s*돌아|^살아\s*남|^살아났"#, options: .regularExpression) != nil {
            return (false, "statement")
        }
        var rest = head
        while true {
            let before = rest
            rest = rest.replacingOccurrences(of: #"^[\s,!.~…?]+"#, with: "", options: .regularExpression)
            for word in [vocative, selfName, filler, englishAux, ownWords] + (selfTest ? [selfTestWords] : []) {
                rest = rest.replacingOccurrences(of: "^" + word + #"(?=[\s,!.~…?]|$)"#, with: "", options: .regularExpression)
            }
            if rest == before { break }
        }
        rest = rest.trimmingCharacters(in: CharacterSet(charactersIn: " ,!.~…?"))
        return rest.isEmpty ? (true, "assistant_or_none") : (false, "subject")
    }

    static let vocative = #"(?:야|얘야|저기요?|어이|여보세요|자|음|아|어|hey|hi|hello|yo|ok|okay|so|um|uh|oi)"#
    /// "클로드야", "코덱스야", "gpt야", "루아야": a name with a vocative particle is an address (8c), not a subject.
    static let address = #"(?:(?:클로드|코덱스|코덱|제미나이|지피티|챗지피티|오퍼스|소넷|하이쿠|루아|클로덱스|오에스원)(?:야|아)|(?:hey|hi|yo|ok|okay)\s+(?:claude|codex|gpt|chatgpt|gemini|opus|sonnet|lua|clodex|os-?1)|(?:claude|codex|gpt|chatgpt|gemini|opus|sonnet)(?=\s*,))(?=[\s,!.~…]|$)"#
    static let selfName = #"(?:너|넌|니|네가|니가|너가|너는|너도|너두|넌데|당신|당신은|당신이|you|u|ya|os-?1|os ?1|오에스원|오에스 원|clodex|클로덱스|루아|lua)(?:는|은|가|이|도|야)?"#
    static let filler = #"(?:지금|아직|아직도|혹시|잘|좀|그냥|정말|진짜|제대로|일단|이제|우리|한번|한 번|여기|거기|거기서|계속|still|currently|now|really|even|actually|there)"#
    static let englishAux = #"(?:are|r|is|can|do|does|did|will|would|could|are you|anyone|anybody|someone|somebody|let's|lets|let us)"#
    /// Words that ask about the owner's own message reaching the assistant ("내 말 들려?", "can you hear me").
    static let ownWords = #"(?:내\s*말|제\s*말|내\s*목소리|my\s+voice)"#
    static let selfTestPredicate = #"테스트|테스팅|점검|진단|self[\s-]?test|\btest|\bcheck\b|\bdiagnostic"#
    /// Words before a self-test predicate that keep it OS-1's own: 자체, 자가, 셀프, self, your, own, run, do, a, quick.
    static let selfTestWords = #"(?:자체|자가|셀프|self|selfs|your|own|run|do|a|quick|one|라우팅|routing|your routing|the routing|되는지|작동하는지|돌아가는지|os-?1's|os1's|lua's|clodex's)"#
    static let koreanPredicate = #"살아\s*돌아|살아(?:는|도)?\s*(?:있|잇|계)|살아\s*남|살아났|살았|되냐|되나|되니|돼\??(?:\s|$)|됨\??$|돌아가|작동|응답|대답|반응|켜져|켜있|접속|연결|깨어|들려|듣고|있어|있니|있냐|있나|있지|있음|계세요|계신|죽었|뻗었|멈췄|멈춘|가능해|동작"#
    static let englishPredicate = #"\b(?:alive|there|up|running|working|online|awake|responding|listening|hear|on|home|here|dead|down|offline|ok|okay|reply|respond|ping)\b"#
}
