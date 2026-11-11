import Foundation

/// Claude Code and Claude chat are the same app, the same sign-in and the same
/// Anthropic plan; only Claude Code has a programmatic interface, so OS-1 runs
/// every Claude turn through it. What the chat side really is, for a request
/// that needs nothing from this machine, is the same model without the coding
/// agent's baggage: no CLAUDE.md, no skills or MCP servers, no tools, and a
/// workspace it never reads.
///
/// Measured here 2026-09-25, same question, same account, sonnet/medium: a
/// repo-workspace turn spent 359,147 cache-creation tokens (35,937 weighted) in
/// 5.4 s, because ~/.claude/CLAUDE.md is 910 KB; the same call with
/// customizations off spent 641 weighted in 1.2 s. Same answer, same
/// subscription, no API key.
///
/// What may take that lane is deliberately narrow. The owner's requests are
/// mostly work on this machine, and they are often phrased without naming it
/// ("그럼 실제로 해봐", "했냐고"): a request answered by a model with no tools
/// when it actually wanted work done is worse than a request that pays for the
/// full lane. So only a text operation carrying its own payload qualifies —
/// translate, summarize, proofread, rephrase this text — where the whole object
/// of the task arrives inside the request. Everything else keeps the full lane
/// until there is evidence for widening it.
public enum ClaudeChatLane {
    /// Words that put this machine, its files or its history in scope.
    static let workspaceTerms = [
        "저장소", "레포", "리포지", "코드", "파일", "폴더", "디렉터리", "디렉토리", "소스", "로그",
        "커밋", "브랜치", "빌드", "테스트", "스크립트", "설정", "환경변수", "터미널", "명령",
        "프로젝트", "앱", "화면", "버전", "패치", "실행", "설치", "배포", "여기", "이거", "그거",
        "아까", "방금", "확인해", "돌려", "돌아가",
        "repo", "repository", "codebase", "file", "folder", "directory", "source", "log",
        "commit", "branch", "diff", "build", "script", "config", "settings", "terminal",
        "command", "project", "workspace", "session", "account", "quota", "usage", "install",
        "deploy", "run it", "check it",
    ]

    /// OS-1 itself, a backend, or a registered project.
    static let projectTerms = ["os1", "os-1", "clodex", "클로덱스", "코덱스", "codex", "클로드", "claude",
                               "rcc", "instagram", "인스타", "scv", "fleet", "플릿"]

    /// Wording that asks for work, not for an answer. These carry no file name,
    /// which is exactly why the lane cannot be decided by material alone.
    static let actionTerms = ["해봐", "해 봐", "해라", "해줘", "해 줘", "하라", "했냐", "했어", "했지",
                              "됐냐", "됐어", "진행", "계속", "마저", "시작", "고쳐", "고치", "만들어",
                              "수정", "바꿔", "지워", "삭제", "저장", "기록"]

    /// True when the text names something on this machine: a project, its
    /// files or history, a path, a URL or a filename.
    public static func namesMachineMaterial(_ prompt: String) -> Bool {
        let value = prompt.precomposedStringWithCanonicalMapping.lowercased()
        if projectTerms.contains(where: value.contains) { return true }
        if workspaceTerms.contains(where: value.contains) { return true }
        return value.range(of: machinePathPattern, options: .regularExpression) != nil
    }
    /// A path, a URL or a file name in the text.
    static let machinePathPattern = #"(?:^|\s)(?:~|\.{1,2})?/[^\s]|\bhttps?://|[A-Za-z0-9_-]+\.[A-Za-z]{1,6}\b"#

    /// Build 441 (owner order, 2026-10-27): an imperative ending after a
    /// communicative stem asks for an answer, not work: "설명해봐", "설명 좀
    /// 해줘", "비교해줘", "정의해 줘", "말해봐", "증명해봐", "유도해줘". The
    /// ending alone ("그럼 실제로 해봐") and any other stem ("실행해봐",
    /// "정리해줘", "고쳐줘") stay work. Before this, "슈뢰딩거 방정식 설명해봐"
    /// counted as an order, lost the chat lane and ran the top model at its
    /// native ceiling as a lookup.
    static let answerImperative = #"(?:설명|비교|정의|증명|유도|(?<![가-힣])말)(?:을|를)?(?:\s*(?:좀|한번|한 번|쉽게|간단히|자세히|짧게|다시))*\s*(?:해\s*봐|해\s*줘|해라|하라)"#

    /// True when the request asks for work rather than an answer. A text
    /// operation's own instruction ends this way too ("번역해줘"), so this is
    /// asked about the whole request, never about the instruction alone.
    /// The native lane predicates (`conversationalQuestion`,
    /// `readOnlyQuestion`, `readOnlyInformationRequest`) keep this reading
    /// unchanged in build 441; only `RequestProfile` reads the answer-aware
    /// one below.
    public static func asksForWork(_ prompt: String) -> Bool {
        let value = prompt.precomposedStringWithCanonicalMapping.lowercased()
        return actionTerms.contains(where: value.contains)
    }

    /// `asksForWork` with the conflation fixed (build 441, owner order
    /// 2026-10-27): an imperative that only asks for an explanation
    /// (`answerImperative`) is not work; every other part of the request is
    /// still judged. `RequestProfile` reads this; the native lane predicates
    /// do not (a "?"-ended "…설명해줘?" stays off the native chat lane).
    public static func asksForWorkBeyondAnswer(_ prompt: String) -> Bool {
        let value = prompt.precomposedStringWithCanonicalMapping.lowercased()
            .replacingOccurrences(of: answerImperative, with: " ", options: .regularExpression)
        return actionTerms.contains(where: value.contains)
    }

    /// The content guards `conversationalQuestion` applies before it lets a
    /// question take the tool-free chat lane, without its "?" and ending
    /// rules: no lookup or current-facts word, no code, system or OS-1 term,
    /// no English work verb, no digit and no dotted name. Build 441's RCC
    /// chat-lane fact for an answer in any ending (`rccChatLaneEligible`)
    /// requires these too, so an explanation of the workspace's changes, an
    /// error, OS-1's routing or a release never reaches a lane with no tools.
    public static func answerNeedsNoLookup(_ prompt: String) -> Bool {
        // R2 in any spelling reads as the typed name (SpokenR2), whose digit
        // means a lookup, as in the other chat-lane tests.
        let value = SpokenR2.naming(prompt).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, !value.unicodeScalars.contains(where: { CharacterSet.decimalDigits.contains($0) }),
              value.range(of: #"[A-Za-z0-9_\-]\.[A-Za-z]{1,6}(?![A-Za-z])"#, options: .regularExpression) == nil
        else { return false }
        let lower = value.lowercased()
        func mentions(_ terms: [String]) -> Bool {
            terms.contains { term in
                term.unicodeScalars.allSatisfy(\.isASCII)
                    ? lower.range(of: "\\b\(NSRegularExpression.escapedPattern(for: term))\\b", options: .regularExpression) != nil
                    : lower.contains(term)
            }
        }
        return !mentions(lookupTerms) && !mentions(technicalTerms) && !mentions(workVerbs) && !mentions(statusQuestions)
    }

    /// True when the request needs the full Claude Code lane.
    public static func needsWorkspaceMaterial(_ prompt: String) -> Bool {
        namesMachineMaterial(prompt) || asksForWork(prompt)
    }

    /// The request is a text operation whose whole object arrives with it, so
    /// the model needs nothing else to answer. Uses the same instruction/payload
    /// split as routing (build 255), and still refuses anything naming this
    /// machine — "README.md를 번역해서 저장해" is a file task, not a chat one.
    public static func selfContainedTextOperation(_ prompt: String) -> Bool {
        // Only the instruction is judged: the payload is data, so "파일을
        // 삭제하고 배포해" is a sentence to translate, not a file task. A
        // request that does name a file ("README.md를 번역해서 저장해") has no
        // separable instruction in the first place and is refused above.
        guard let instruction = OwnerIntentText.textOperationInstruction(prompt),
              !namesMachineMaterial(instruction) else { return false }
        // The payload is what is left once the instruction is removed; without
        // one there is nothing to operate on and the request means something else.
        let payload = prompt.precomposedStringWithCanonicalMapping
            .replacingOccurrences(of: instruction, with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return payload.count >= 4
    }

    /// Words that make a question depend on the outside world as it is now,
    /// which only a tool can check: prices, dates, availability, news,
    /// releases, anything addressed by a name or a link.
    static let lookupTerms = [
        "조회", "검색", "찾아", "알아봐", "확인", "최신", "최근", "요즘", "오늘", "어제", "내일", "올해", "작년", "이번",
        "지금", "현재", "뉴스", "가격", "얼마", "비싸", "시세", "날씨", "환율", "주가", "구매", "구입", "판매", "등록",
        "출시", "발표", "버전", "업데이트", "사이트", "링크", "주소", "도메인", "닷컴",
        "search", "look up", "lookup", "latest", "recent", "today", "current", "now", "price", "cost", "news",
        "weather", "buy", "purchase", "available", "registered", "release", "version", "update", "link", "website",
        "url", "domain",
    ]
    /// Code, systems and OS-1's own behaviour: questions about them belong to
    /// the agent that can read the code and the logs.
    static let technicalTerms = [
        "함수", "변수", "클래스", "메서드", "에러", "오류", "버그", "서버", "데이터베이스", "라우팅", "쿼터", "토큰", "모델",
        "api", "sdk", "error", "bug", "server", "database", "function", "class", "method", "routing", "quota", "token",
        "model",
    ]
    /// The question is asked in words: a question mark or an interrogative.
    static let interrogatives = [
        "뭐", "무엇", "무슨", "뜻", "의미", "왜", "어떻게", "어때", "어떤", "언제", "누구", "누가", "어디", "어느", "차이",
        "what", "why", "how", "who", "when", "where", "which", "meaning", "mean", "difference",
    ]

    /// A short question the model answers from the conversation and its own
    /// knowledge: what a word means, why, which is better. Owner, 2026-10-02:
    /// "co가 무슨 뜻이야?" ran on the full Codex agent; "이렇게 간단한 채팅이면
    /// 쿼터 안 쓰는 걸로 라우팅해야 정상 아님?". Such a question takes the chat
    /// lane — the same model without the agent's tools and instructions, a
    /// small fraction of the tokens. Anything that may need the machine, the
    /// web or current facts (a name with a dot, a number, a price, a date, a
    /// release, code, OS-1 itself) keeps the agent: missing a lookup costs
    /// correctness, a full lane only costs tokens.
    public static func conversationalQuestion(_ prompt: String) -> Bool {
        // A response/status check has its own bounded grammar, including
        // first-person check openers and punctuation-free dictation. Reuse it
        // before generic work-word filters mistake "체크해 볼게" for an order.
        if StatusCheckIn.answersFromCard(prompt) { return true }
        // R2 in any spelling reads as the typed name (SpokenR2), whose digit
        // keeps "R2에 뭐 있어?" off the chat lane; "R투에 뭐 있어?" too.
        let value = SpokenR2.naming(prompt).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.count <= 200, !value.contains("\n"),
              !needsWorkspaceMaterial(value),
              !value.unicodeScalars.contains(where: { CharacterSet.decimalDigits.contains($0) }),
              // A dotted name right before a Korean particle ("README.md는",
              // "usung.com은") escapes the word-boundary pattern above.
              value.range(of: #"[A-Za-z0-9_\-]\.[A-Za-z]{1,6}(?![A-Za-z])"#, options: .regularExpression) == nil
        else { return false }
        let lower = value.lowercased()
        func mentions(_ terms: [String]) -> Bool {
            terms.contains { term in
                term.unicodeScalars.allSatisfy(\.isASCII)
                    ? lower.range(of: "\\b\(NSRegularExpression.escapedPattern(for: term))\\b", options: .regularExpression) != nil
                    : lower.contains(term)
            }
        }
        guard !mentions(lookupTerms), !mentions(technicalTerms), !mentions(workVerbs), !mentions(statusQuestions) else { return false }
        // A question, not an order that happens to contain "왜" or "where":
        // asked with "?", no "!", and no command ending (…봐, …줘, …해, …라, …자,
        // "빼", "가져와" — "생각해?" asked with "?" is still a question). Replayed over the owner's 369 messages (2026-10-02),
        // the looser test also took "Continue from where you left off." and
        // "…다 빼! …왜 넣어!".
        guard lower.contains("?"), !lower.contains("!"),
              lower.range(of: #"(?:봐|줘|해|라|자|빼|가져와|와봐)(?=[\s.,~]|$)"#, options: .regularExpression) == nil
        else { return false }
        return mentions(interrogatives) || lower.range(of: #"(?:니|나|까|냐|가|지|야|어|요)\?"#, options: .regularExpression) != nil
    }
    /// A question that changes nothing, asked in a conversation: it may need the
    /// web ("대기업 중에 마지막에 CO를 붙이는 그런 회사가 있다고?", a price, a domain),
    /// so it keeps the agent, but the read-only one — the same model with web
    /// lookups and read tools, no write authority, no OS-1 source lock and, in
    /// HOME, no coding-agent customizations. Owner, 2026-10-02, a domain-naming
    /// conversation: every such question ran as a write-authorized agent
    /// carrying website-building instructions, the first two waited 499 s and
    /// 873 s behind an OS-1 repair's source lock, and the turns took 29–117 s.
    /// Anything that orders, edits, names OS-1, a backend, code or this
    /// machine's work, or complains that something does not work keeps the
    /// write lane: a complaint asked as a question is usually a repair request.
    public static func readOnlyQuestion(_ prompt: String) -> Bool {
        let value = SpokenR2.naming(prompt).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.count <= 400 else { return false }
        let lower = value.lowercased()
        // A "?" inside a link ("…/history?benchmark=…") does not ask anything.
        let spoken = lower.replacingOccurrences(of: #"https?://\S+"#, with: " ", options: .regularExpression)
        guard spoken.contains("?") || spoken.contains("？"), !spoken.contains("!"), !asksForWork(value),
              ScopeResolution.resolve(value).scope != .workspaceWrite,
              !projectTerms.contains(where: lower.contains), !localWorkTerms.contains(where: lower.contains),
              !externalSystems.contains(where: lower.contains), !orderTerms.contains(where: lower.contains),
              !failureComplaints.contains(where: lower.contains),
              spoken.range(of: #"(?:봐|줘|해|라|자|빼|가져와|와봐)(?=[\s.,~]|$)"#, options: .regularExpression) == nil
        else { return false }
        return !technicalTerms.contains { term in
            term.unicodeScalars.allSatisfy(\.isASCII)
                ? lower.range(of: "\\b\(NSRegularExpression.escapedPattern(for: term))\\b", options: .regularExpression) != nil
                : lower.contains(term)
        }
    }
    /// A request for information, phrased as an order ("…후보 좀 줘봐",
    /// "예시 좀 줘봐", "다른 거 알려줘"): the answer is the deliverable and nothing
    /// on this machine changes, so it runs where `readOnlyQuestion` runs.
    /// Owner, 2026-10-02, the domain-naming conversation: "아니 일단 가능한 도메인
    /// 주소를 다 줘봐 …", "다른 거 좀 줘봐 …", "그럼 도메인으로 쓸 수 있는 거 예시 좀
    /// 줘봐." each ran as a write-authorized agent in HOME behind the OS-1
    /// source lock. Only a give/tell/show/recommend verb whose object is
    /// information qualifies; the same exclusions as `readOnlyQuestion` keep
    /// "R2에서 QMGR 자료 가져와봐", "스키마 좀 짜봐", purchases and anything on
    /// this machine on the write lane.
    public static func readOnlyInformationRequest(_ prompt: String) -> Bool {
        let value = SpokenR2.naming(prompt).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.count <= 400, !value.contains("!") else { return false }
        let lower = value.lowercased()
        guard lower.range(of: informationVerb, options: .regularExpression) != nil,
              informationObjects.contains(where: lower.contains) else { return false }
        // The verb is the request itself; judge the rest for work.
        let rest = lower.replacingOccurrences(of: informationVerb, with: " ", options: .regularExpression)
        guard !asksForWork(rest), ScopeResolution.resolve(value).scope != .workspaceWrite,
              !projectTerms.contains(where: lower.contains), !localWorkTerms.contains(where: lower.contains),
              !externalSystems.contains(where: lower.contains), !orderTerms.contains(where: rest.contains),
              !failureComplaints.contains(where: lower.contains),
              lower.range(of: #"(?:^|\s)(?:~|\.{1,2})?/[^\s]|\b(?:localhost|127\.0\.0\.1)\b"#, options: .regularExpression) == nil,
              // A file name is this machine's material; a domain is not.
              lower.range(of: #"[a-z0-9_\-]\.(?:md|txt|swift|py|js|ts|tsx|json|ya?ml|sh|png|jpe?g|gif|pdf|csv|html?|css|log|plist|toml|zip|mov|mp4|docx?|xlsx?|pptx?|key)(?![a-z])"#, options: .regularExpression) == nil
        else { return false }
        return !technicalTerms.contains { term in
            term.unicodeScalars.allSatisfy(\.isASCII)
                ? lower.range(of: "\\b\(NSRegularExpression.escapedPattern(for: term))\\b", options: .regularExpression) != nil
                : lower.contains(term)
        }
    }
    /// Give, tell, show or recommend, in the owner's endings.
    static let informationVerb = #"(?:줘|주)\s*봐|알려\s*(?:줘|주세요|줄래)|보여\s*(?:줘|주세요)|추천\s*(?:해\s*)?(?:줘|주세요|해봐)|말해\s*(?:줘|봐)|골라\s*(?:줘|봐)"#
    /// What the owner asks to be given when the answer is information.
    static let informationObjects = [
        "후보", "예시", "예를", "목록", "리스트", "다른 거", "다른거", "다른 걸", "다른것", "이름", "도메인", "주소", "닷컴",
        "뜻", "의미", "차이", "가격", "비용", "회사", "사례", "종류", "아이디어", "추천", "방법", "장단점", "비교",
        "suggestion", "example", "option", "name", "domain", "idea",
    ]
    /// Either kind of read-only answer: a question, or a request for information.
    public static func readOnlyAnswer(_ prompt: String) -> Bool {
        readOnlyQuestion(prompt) || readOnlyInformationRequest(prompt)
    }
    /// This machine's work: files, code, builds, runs, deployments.
    static let localWorkTerms = [
        "저장소", "레포", "리포지", "코드", "파일", "폴더", "디렉터리", "디렉토리", "소스", "로그", "커밋", "브랜치", "빌드",
        "테스트", "스크립트", "설정", "환경변수", "터미널", "명령", "프로젝트", "패치", "실행", "설치", "배포",
        "repo", "codebase", "file", "folder", "directory", "source code", "commit", "branch", "diff", "build",
        "script", "config", "terminal", "command", "workspace", "install", "deploy",
    ]
    /// Services OS-1 operates through a shell or a connector. R2's spoken
    /// spellings are written "r2" first (SpokenR2) by every reader of this list.
    static let externalSystems = [
        "r2", "github", "깃허브", "기터브", "기탑", "cloudflare", "클라우드플레어", "railway", "레일웨이", "wrangler",
        "gmail", "지메일", "slack", "슬랙", "manychat", "매니챗",
    ]
    /// Orders the endings above miss: "이것도 날려", "가져와봐QM…", "보라고",
    /// buying and sending.
    static let orderTerms = [
        "날려", "가져와", "가져 와", "가져가", "보라고", "하라고", "해라고", "라니까", "사자", "사줘", "구매", "결제",
        "주문", "보내", "띄워", "옮겨", "찾아와", "알아와", "뽑아", "정리해", "써줘", "써 줘", "적어", "예약", "취소",
    ]
    /// "…안 돼?", "왜 멈췄어?": a report that something is broken.
    static let failureComplaints = [
        "안 돼", "안돼", "안 되", "안되", "안 나와", "안나와", "안 보여", "안보여", "안 떠", "안떠", "안 고쳐", "안고쳐",
        "멈춰", "멈췄", "멈추", "깨져", "깨졌", "느려", "오래 걸", "실패", "틀렸", "틀려", "잘못",
        "doesn't work", "does not work", "not working", "broken", "failed",
    ]

    /// English work verbs: "Continue from where you left off." is an order.
    static let workVerbs = ["continue", "resume", "proceed", "go on", "keep going", "fix", "make", "build", "create",
                            "write", "add", "remove", "delete", "change", "run", "start", "do it", "finish"]
    /// "Did you do it" is a question about real state, which only the agent
    /// that can look at it should answer.
    static let statusQuestions = ["올린", "올렸", "보낸", "보냈", "만든", "만들었", "끝난", "끝났", "다 한", "다했", "한거야",
                                  "된거야", "했는지", "됐는지", "됐나", "했나", "뭐하는", "어디까지"]

    /// The chat lane's own arguments: every customization off, no tools, and a
    /// workspace the turn never reads. Kept next to the rule that selects it so
    /// the two cannot drift apart.
    public static let claudeArguments = ["--safe-mode", "--strict-mcp-config", "--mcp-config", "{\"mcpServers\":{}}"]

    /// The owner picked this lane on the rail (`--provider claude-chat`), so the
    /// narrow auto-trigger above is not required. Everything else the lane needs
    /// — read-only ticket, no attached source, no shell, no named path, no image
    /// — still has to hold, and a request that fails one of those is refused
    /// before dispatch rather than quietly promoted to the full lane.
    ///
    /// Process-scoped: one `os1 run` serves one owner selection, and the flag is
    /// set from the argument parse before any routing decision.
    nonisolated(unsafe) private static var explicitSelection = false
    public static func selectExplicitly() { explicitSelection = true }
    public static var ownerSelected: Bool { explicitSelection }
    /// A route fan-out (`RouteFanout`) runs its parts one after another in one
    /// process; each part sets the lane its name selected before it starts.
    public static func setExplicitSelection(_ selected: Bool) { explicitSelection = selected }
}

/// OpenAI's side of the chat-shaped lane (`--provider gpt-chat`, or the same
/// narrow auto-trigger on a Codex ticket): GPT through the Codex app-server
/// with every tool and customization off, in a workspace the turn never reads.
/// The lane predicate is `ClaudeChatLane`'s; only the transport differs.
public enum CodexChatLane {
    /// Built-in tools, apps, plugins, hooks and memories off. Each key was
    /// read back through the app-server's `config/read` (2026-10-01).
    public static let featureOverrides = [
        "features.shell_tool=false", "features.unified_exec=false", "features.apps=false",
        "features.plugins=false", "features.hooks=false", "features.web_search_request=false",
        "features.memories=false",
    ]

    /// `mcp_servers={}` does not replace configured servers (config/read still
    /// lists them enabled); each one has to be disabled by name.
    public static func mcpServerNames(configToml: String) -> [String] {
        var names: [String] = []
        for line in configToml.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard let match = trimmed.range(of: #"^\[mcp_servers\.([A-Za-z0-9_-]+)\]$"#, options: .regularExpression) else { continue }
            let name = String(trimmed[match].dropFirst("[mcp_servers.".count).dropLast())
            if !names.contains(name) { names.append(name) }
        }
        return names
    }

    public static func overrides(configToml: String?) -> [String] {
        featureOverrides + mcpServerNames(configToml: configToml ?? "").map { "mcp_servers.\($0).enabled=false" }
    }
}
