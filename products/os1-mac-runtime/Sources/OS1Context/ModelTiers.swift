import Foundation

/// The capability tier of one provider model (build 378). OS-1 does not grade
/// models itself: every tier below is what the provider's own model metadata
/// says about that model, observed on 2026-10-14 without a model turn.
///
/// Codex, `~/.codex/models_cache.json` descriptions:
/// - `gpt-6-astra`: "Frontier intelligence for the most demanding work." (frontier)
/// - `gpt-6.1-sol`: "Latest workhorse model for coding and everyday work." (workhorse)
/// - `gpt-6.1-terra` (owner order 2026-11-16, R7): its models_cache entry
///   says only "GPT-6.1 Terra Codex model.", so its tier would be OpenAI's
///   published wording, read 2026-11-16: the Codex models page, "A fast,
///   efficient model for clear writing, visual understanding, and computer
///   use." (efficient), and its API model page, "A fast, efficient model for
///   visual reasoning, precise computer use, and clear, natural writing."
///   Codex ran it at low, medium, high, xhigh, max and ultra on 2026-11-16
///   (one completed turn each; Codex CLI 0.159.0 or later is required). The
///   route core authorizes its tuples since policy bundle v68 (2026-11-17); it
///   stays KNOWN untiered (offered as an untiered row, run when named) until
///   stage 3b decides its tier (see `knownUntiered`).
/// - `gpt-6.2-astra` and `gpt-6.2-sol` (released 2026-11-17; Codex CLI
///   0.169.0 lists both). OpenAI's wording, read 2026-11-17: 6.2 Astra, the
///   Codex model list "Our most capable model for complex coding and
///   professional work." and its API model page "Our most capable model for
///   your hardest projects, from start to finish." (frontier); 6.2 Sol, the
///   Codex model list "Fast, go-to model for coding and everyday work." and its
///   API model page "Our go-to model for everyday work, from coding to powering
///   agents at scale." (workhorse). Stage 3a ships their execution profiles and
///   prices but holds both KNOWN untiered (named-only) until stage 3b merges
///   their evidence and switches the Codex reference: the automatic law never
///   picks them, and an owner request that names one binds it.
/// - `gpt-6.3-astra` (released 2026-12-11; release 8r). OpenAI's wording,
///   read 2026-12-11: its API model page "Our flagship model for your hardest
///   projects" ("Latest", "State-of-the-art intelligence") (frontier, R7); its
///   Codex models_cache description, read from the owner's Codex list on
///   2026-12-11 (client 0.177.1), "Our most capable and intuitive model."
///   (listed, not hidden; default effort medium). Release 8r ships its price,
///   its long-context rule and 12 execution profiles: Standard and Fast
///   (priority, 2x) at low, medium, high, xhigh, max and ultra, the efforts the
///   list shows; the list advertises no Ultrafast for it. It is held KNOWN
///   untiered (named-only, LEAD-DECISION-3B decisions 6 and 9; 8R-L1), an
///   interim state: the automatic law never picks it, and an owner request that
///   names it binds it. Its persistent reasoning mode is no effort (8R-L6).
/// - `gpt-6-luna`: "Fast and affordable model for easier tasks." (fast)
/// - Every `gpt-5.x` model before 5.6 (older generations), `gpt-5.6-terra`
///   (below) and `gpt-daybreak-blue-latest` (a specialized cyber model, not a
///   general tier) have NO tier.
/// - Stage 6 (STAGE6-PLAN S6-1/S6-2, 2026-11-22): the Codex legacy models'
///   role words, models_cache (client 0.169.0, fetched 2026-11-22T16:16Z):
///   `gpt-6-sol` "Legacy model for coding and everyday work." (OpenAI's
///   2026-11-16 wording "previous-generation workhorse"; workhorse line);
///   `gpt-5.6-sol` "Legacy model for coding and everyday work." (API model
///   page "GPT-5.6 flagship model for complex professional work"; workhorse
///   line); `gpt-5.6-terra` "Legacy balanced model for agentic coding." (API
///   "balances intelligence and cost"; efficient line); `gpt-5.6-luna` "Legacy
///   fast model for simpler tasks." (API "optimized for cost-sensitive
///   workloads"; fast line). A legacy model moves into `table` at its line's
///   tier only when its preview passes gate G6-T (owner gate, tripwire, hand
///   labels, explained route deltas, unchanged first rows); else it stays in
///   `knownUntiered`, priced, profiled, judged and run when named, and is
///   re-evaluated at every evidence refresh. `gpt-daybreak-blue-latest` stays
///   known untiered (special-purpose: "Latest frontier agentic coding model for
///   broad defensive cybersecurity work.").
///   G6-T (2026-11-22, stage6-20261122/impl-6a/a7): `gpt-6-sol` and
///   `gpt-5.6-sol` (workhorse) and `gpt-5.6-luna` (fast) passed, alone and
///   together: the owner gate PASS in all 8 regimes with its output byte-
///   identical to the untiered baseline, no tripwire offender, no hand-label
///   failure through them, 0/270 fixture and 0/3,700 corpus route changes, and
///   TIER_ROUTES/GRADED_LISTS first rows unchanged except while their line's
///   current model cannot dispatch (6.1 Sol, then 6 Sol; 6 Luna), when an empty
///   entry now binds them (Codex priority keeps the current model first: 6.1
///   Sol 5 < 6 Sol 7 < 5.6 Sol 9; 6 Luna 8 < 5.6 Luna 11). `gpt-5.6-terra`
///   stays known untiered: as the only Codex efficient row it would make
///   TIER_ROUTES.trivial's [efficient, low] bind it whenever 6 Luna cannot
///   dispatch, where the descent now takes gpt-6.1-sol@low, which costs no
///   more in any price column (output $10 vs $12 per 1M) and is the current
///   workhorse: re-evaluated once gpt-6.1-terra is tiered (stage 3b;
///   LEAD-DECISIONS-6 S6-L9).
///   REVIEW-6A S1 (LEAD-DECISIONS-6 S6-L12, 2026-11-22): the routing law
///   prices a row by its compiled quota cells, not its list price, and
///   gpt-6-sol's measured answers are shorter than gpt-6.1-sol's (489 against
///   1,217 output tokens at xhigh), so its answer cells cost less at every
///   effort. With the Codex tile selected, or Claude unavailable, a light
///   request the reader marks `tool_automation` (a non-agentic shape) binds
///   gpt-6-sol@xhigh instead of gpt-6.1-sol@medium (516 of 89,100 probe
///   decisions; none while Claude is available). That is the law working as
///   designed: every model is a candidate, and the cheapest admitted one
///   wins. The tier stays; openclaw-rcc-routing-law.test.mjs pins the move,
///   so the next evidence refresh re-evaluates it visibly.
///
/// Stage 6b (STAGE6-PLAN S6-1/S6-2, 2026-11-22): the Claude legacy models
/// gain profiles (cl_fable5_*, cl_opus5_*, cl_opus48_*, cl_opus47_*,
/// cl_opus46_*, cl_sonnet5_*, cl_sonnet46_*), listed by the pinned CLIs as
/// lineup rows (`ClaudeCLI.lineupSettings`). The provider's role words for
/// their lines: Fable ("Most capable for your hardest and longest-running
/// tasks", the CLI's Fable row; frontier, and never the reference: S6-4);
/// Opus ("Best for everyday, complex tasks"; the model pages call Opus 5, 4.8,
/// 4.7 and 4.6 legacy: "Claude Opus 5.5 is the current Opus model";
/// workhorse); Sonnet ("Efficient for routine tasks"; efficient). All seven
/// are Active on the deprecations page (2026-11-22): retiring no sooner than
/// Fable 5 2027-06-09, Opus 5 2027-07-24, Opus 4.8 2027-05-28, Opus 4.7
/// 2027-04-16, Opus 4.6 2027-02-05, Sonnet 5 2027-06-30, Sonnet 4.6
/// 2027-02-17. Each enters `knownUntiered`; it moves into `table` at its
/// line's tier only when its preview passes gate G6-T (release 6b C6).
/// G6-T (release 6b C6, 2026-11-23): `claude-fable-5` passed at frontier
/// (owner gate PASS in all 8 regimes, byte-identical to the untiered
/// baseline; no tripwire offender; no hand-label change; 0/270 fixture and
/// 0/3,700 corpus route changes; no TIER_ROUTES/GRADED_LISTS first-row
/// change). It is priced at or above Fable 5.1 in every column, sorts after
/// it within the tier, and is never the reference (S6-4). The other six stay
/// known untiered: of the 54 Claude legacy admission cells only T1
/// claude-fable-5@max passes, so none of them is a tier candidate; tiered,
/// Opus 4.8/4.7/4.6 and Sonnet 5/4.6 would fill empty workhorse / efficient
/// first rows while the line's current model cools, and Opus 5 would also
/// take fixture question 27 and 24 corpus decisions with a new W2 hand-label
/// failure. Re-evaluated at every evidence refresh.
///
/// Claude, the CLI `initialize` model inventory (value, resolved ID and family
/// alias of one native row share its tier):
/// - `claude-fable-5-1` / `fable`: "Fable 5.1 · Most capable for your hardest
///   and longest-running tasks" (frontier)
/// - `opus` / `claude-opus-5-5`: "Opus 5.5 · Best for everyday, complex tasks"
///   (workhorse; Claude's default)
/// - `sonnet` / `claude-sonnet-5-5`: "Sonnet 5.5 · Efficient for routine tasks"
///   (efficient)
/// - `haiku` / `claude-haiku-4-5-20251001`: "Haiku 4.5 · Fastest for quick
///   answers" (fast). On 2026-10-15 the Claude CLI 2.1.290 `initialize`
///   inventory (no model turn) listed value `haiku` with resolvedModel
///   `claude-haiku-4-5-20251001` and NO effort control: `supportsEffort` and
///   `supportedEffortLevels` absent. Its one fixed level is therefore effort
///   "none" (`claude -p --model haiku` with no `--effort` answered on that
///   model), and it is routable through the signed profile `cl_haiku45_none`.
///
/// A model with no tier is never chosen by tier routing. It stays usable only
/// when the owner explicitly names its model family (`RoutingIntent`). A
/// tier-less model is either KNOWN untiered (`knownUntiered`: an older
/// generation or a specialized model the provider describes without a general
/// tier) or UNCLASSIFIED (in neither table: typically a model the provider
/// released after this table was written). An unclassified model a catalog
/// offers makes the builder emit the informational exclusion
/// `unclassified_model` (K14): routing is unchanged (it stays isolated, the
/// old reference keeps running) and every model-backed delivery carries
/// `reference_review_required`. The owner clears it by adding the model to
/// `table` or `knownUntiered`.
public enum ModelTier: String, CaseIterable, Codable, Sendable {
    case frontier, workhorse, efficient, fast
}

public enum ModelTiers {
    /// Release 3c (LEAD-DECISION-3B decision 14): a Claude family alias names
    /// exactly one pinned resolved id, compared with any `[...]` suffix
    /// stripped (`ClaudeCLI.rows`). A native row resolving elsewhere (a server
    /// push showing Fable 5.2 under 2.1.290, `haiku` = Haiku 5.5 under 2.1.325)
    /// is known only by its own id, never by the family word.
    public static let claudeAliasPins: [String: String] = [
        "fable": "claude-fable-5-1", "haiku": "claude-haiku-4-5-20251001",
        "opus": "claude-opus-5-5", "sonnet": "claude-sonnet-5-5"]
    /// Exact provider model names (every alias and observed resolved ID).
    public static let table: [String: ModelTier] = [
        "gpt-6-astra": .frontier,
        "gpt-6.1-sol": .workhorse,
        "gpt-6-luna": .fast,
        // stage 6 (G6-T, 2026-11-22): legacy models at their line's tier (see the type comment)
        "gpt-6-sol": .workhorse, "gpt-5.6-sol": .workhorse, "gpt-5.6-luna": .fast,
        "claude-fable-5-1": .frontier, "fable": .frontier,
        // stage 6b (G6-T, 2026-11-23): Fable 5 at the Fable line's tier, never the reference (see the type comment)
        "claude-fable-5": .frontier,
        "claude-opus-5-5": .workhorse, "opus": .workhorse,
        "claude-sonnet-5-5": .efficient, "sonnet": .efficient,
        "haiku": .fast, "claude-haiku-4-5-20251001": .fast,
    ]

    /// Signed models the provider describes WITHOUT a general tier (see the
    /// type comment): the previous generations not tiered by G6-T and the
    /// specialized cyber model. Observed in Config/production.json execution
    /// profiles on 2026-10-24. Disjoint from `table`; nothing here is tier-routed.
    /// `gpt-6.1-terra` (efficient by OpenAI's wording): the deployed route core
    /// authorizes its cx_61terra_* tuples (policy bundle v68, authorization
    /// smoke 8/8, 2026-11-17), so stage 3a (2026-11-17) took it out of
    /// `pendingRouteCore`; it stays here, never tier-routed, until stage 3b
    /// decides its tier. `gpt-6.2-astra` and `gpt-6.2-sol` (stage 3a) are held
    /// here likewise until stage 3b (evidence merge and reference switch), and
    /// so are the two new signed Claude models, `claude-fable-5-2` and
    /// `claude-haiku-5-5`: the shipped Claude CLI (2.1.290) does not list them,
    /// so no catalog offers them today, but every signed model must be
    /// classified (no production catalog may emit `unclassified_model`), and
    /// named-only is the classification that cannot move an automatic route.
    /// A known untiered row is offered in a catalog, sorts after every tiered
    /// row, is never a reference, descent or escalation target of the law,
    /// and binds when the owner names its model.
    public static let knownUntiered: Set<String> = [
        // stage 6 (G6-T, 2026-11-22): gpt-6-sol, gpt-5.6-sol and gpt-5.6-luna moved to `table`; gpt-5.6-terra stays
        "gpt-5.6-terra", "gpt-5.5", "gpt-5.4", "gpt-5.4-mini",
        "gpt-5.3-codex-spark", "gpt-daybreak-blue-latest",
        // efficient by OpenAI's wording; the route core authorizes its cx_61terra_* tuples (policy v68,
        // 2026-11-17), so it is offered as an untiered row and runs when named; its tier waits on stage 3b
        "gpt-6.1-terra",
        // pending stage 3b (evidence merge and reference switch): frontier / workhorse by OpenAI's wording
        "gpt-6.2-astra", "gpt-6.2-sol",
        // release 8r (2026-12-11, 8R-L1): frontier by OpenAI's wording, named-only like gpt-6.2-astra (interim)
        "gpt-6.3-astra",
        // stage 3a (2026-11-17): signed (cl_fable52_*, cl_haiku55_*) but not listed by the shipped Claude CLI
        // 2.1.290; held named-only until stage 3b (CLI switch, evidence, reference switch) tiers them
        "claude-fable-5-2", "claude-haiku-5-5",
        // stage 6 (S6-1, 2026-11-22): a guard, no profile. Mythos has no consumer plan (deprecations and models
        // pages, 2026-11-22); should a CLI inventory list it, it is known (never K14 unclassified_model) and,
        // unsigned, never offered
        "claude-mythos-5", "claude-mythos-5-1", "claude-mythos-5-2",
        // stage 6b (S6-1/S6-2, 2026-11-22): the Claude legacy models, profiled and listed as lineup rows; G6-T
        // (2026-11-23, see the type comment) moved claude-fable-5 to `table`; the Opus line (workhorse) and the
        // Sonnet line (efficient) stay: none of their admission cells passes
        "claude-opus-5", "claude-opus-4-8", "claude-opus-4-7", "claude-opus-4-6",
        "claude-sonnet-5", "claude-sonnet-4-6",
    ]

    /// Stage 6 (S6-3, STAGE6-PLAN 2026-11-22): legacy models a family word
    /// alone never binds, tiered or not ("sol", "luna", "terra", "opus",
    /// "sonnet", "fable", "솔", "루나", "테라", "오퍼스", ...): only their exact id
    /// or a version-qualified name ("gpt-5.6-sol", "5.6 sol", "opus 4.6",
    /// "소네트 5로", which the v2 reading rewrites to the exact id) binds one.
    /// Not here: `claude-haiku-4-5-20251001`, the `haiku` alias pin
    /// (`claudeAliasPins`), and `gpt-daybreak-blue-latest`, whose family word
    /// is its own name. The Claude ids gain profiles in release 6b (none
    /// before it, so they are never offered in 6a).
    public static let legacyFromFamilyWords: Set<String> = [
        "gpt-6-sol", "gpt-5.6-sol", "gpt-5.6-terra", "gpt-5.6-luna",
        "claude-fable-5", "claude-opus-5", "claude-opus-4-8", "claude-opus-4-7", "claude-opus-4-6",
        "claude-sonnet-5", "claude-sonnet-4-6",
    ]

    /// S6-3: whether a family word alone must not select `model` (a legacy
    /// model of that family; a native context-window suffix names the same id).
    public static func legacyFromFamilyWord(_ model: String, family: String) -> Bool {
        legacyFromFamilyWords.contains(suffixBase(model) ?? model) && RoutingIntent.model(model, belongsTo: family)
    }

    /// Models whose execution profiles ship in Config/production.json but
    /// whose signed-ticket path (os1-private-route-core's policy bundle and
    /// the route gateway's ACTIONS) does not authorize them yet (lead decision
    /// D-C, 2026-11-17). Until a release removes a model from this set,
    /// `RCCNativeCatalogBuilder` offers no row of it in ANY catalog, Auto or
    /// one the owner's words name: the installed gateway refuses its tuples,
    /// so an offered row could only end as a held task
    /// (`native_pre_dispatch_failed`). An owner request that names such a
    /// model still resolves: its constraint keeps a runnable model of the same
    /// family where one is offered, else it falls back to the Auto catalog,
    /// and the catalog records the named profiles as `model_unavailable`
    /// (the answer's route line names the model that ran). Enabling the model
    /// is removing it here (and tiering it: `table`).
    /// Empty since stage 3a (2026-11-17): the route core authorizes every
    /// signed tuple, gpt-6.1-terra's included (policy bundle v68; stage 3a's
    /// v69 adds the 6.2 and 5.2/5.5 tuples). A model still held from tier
    /// routing stays in `knownUntiered`, where it is offered as an untiered row
    /// and runs only when the owner names it.
    public static let pendingRouteCore: Set<String> = []

    /// Whether a model is pending route-core deployment (`pendingRouteCore`,
    /// or the set a fixture injects; a native context-window suffix names the
    /// same model).
    public static func isPendingRouteCore(_ model: String, in pending: Set<String> = pendingRouteCore) -> Bool {
        pending.contains(model) || suffixBase(model).map(pending.contains) == true
    }

    /// Review fix 1 (D3): the stage-3a models held named-only until stage 3b
    /// tiers them. A family word alone ("astra로", "fable") never selects one
    /// while its family has a tiered model, so stage 3a does not change what
    /// a family word binds (at c83f4896 none of them had a profile); the
    /// exact id or a version-qualified name binds them. Terra has no tiered
    /// model, so "terra" keeps gpt-6.1-terra. Older untiered siblings
    /// (gpt-6-sol, gpt-5.6-*) keep their c83f4896 behaviour. Release 8r
    /// (2026-12-11): gpt-6.3-astra likewise, so "astra" alone keeps binding
    /// gpt-6-astra (or R9's stand-in).
    public static let heldFromFamilyWords: Set<String> = ["gpt-6.2-astra", "gpt-6.2-sol", "claude-fable-5-2", "claude-haiku-5-5",
                                                          "gpt-6.3-astra"]

    /// Release 8r (lead decision 8R-L13, route neutrality by construction): the models whose rows exist only for a
    /// request whose own words name them (`RCCNativeCatalogBuilder.namedOnlyGated`). For every other request the
    /// builder drops them from its input before it reads anything, so it builds what release 8j built on an account
    /// whose Codex list shows the model without a profile (one difference: 8j's host listed the model in its
    /// informational unprofiled inventory, this host does not). Each is known untiered and held from its family word; never
    /// a reference or a reference successor, so never gpt-6.2-astra (R9's stand-in for gpt-6-astra, offered in Auto
    /// since 2026-11-17). A model leaves this set when it is tiered (OS1ContextTests checks every one of these).
    public static let namedOnlyGate: Set<String> = ["gpt-6.3-astra"]

    public static func heldFromFamilyWord(_ model: String, family: String) -> Bool {
        guard heldFromFamilyWords.contains(suffixBase(model) ?? model), tier(of: model) == nil else { return false }
        return table.keys.contains { RoutingIntent.model($0, belongsTo: family) }
    }

    /// K14: whether OS-1 knows this model at all. Same native suffix rule as
    /// `tier(of:)`; nothing else is guessed.
    public enum Classification: Equatable, Sendable {
        case tiered(ModelTier), knownUntiered, unclassified
    }

    /// The tier of an exact model name. A native context-window suffix
    /// ("claude-fable-5-1[1m]") names the same model; nothing else is guessed:
    /// an unknown, older or specialized model has no tier.
    public static func tier(of model: String) -> ModelTier? {
        if let exact = table[model] { return exact }
        guard let base = suffixBase(model) else { return nil }
        return table[base]
    }

    public static func classification(of model: String) -> Classification {
        if let tier = tier(of: model) { return .tiered(tier) }
        if knownUntiered.contains(model) || suffixBase(model).map(knownUntiered.contains) == true { return .knownUntiered }
        return .unclassified
    }

    /// "name[suffix]" -> "name"; nil for any other shape.
    static func suffixBase(_ model: String) -> String? {
        guard model.hasSuffix("]"), let bracket = model.firstIndex(of: "["), bracket > model.startIndex else { return nil }
        return String(model[..<bracket])
    }

    /// Strongest first: frontier 0 ... fast 3; a model with no tier sorts last.
    public static func rank(_ model: String) -> Int {
        tier(of: model).flatMap { ModelTier.allCases.firstIndex(of: $0) } ?? ModelTier.allCases.count
    }
}
