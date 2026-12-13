import Foundation
import OS1Context

/// Release 8t (the reader release), step 1 (stage8t/reader, 2026-12-12): the reader dump. For every row of a grid of
/// neutral sentences and every request path (Auto, the Codex tile, the Claude tile, the original of an amendment on a
/// chosen tile) it writes one JSON line: what the v2 reader reads, what the legacy reader reads, what the speed reader
/// reads, the builder's outcome, and the model that would run when the catalog alone decides it. It takes no decision;
/// the dump is the evidence for the decisions that follow (stage8s/READER-NEXT.md).
///
/// Run `OS1ContextTests --stage8t-reader-dump` with these environment variables:
/// - OS1_READER_DUMP_GRID: the grid JSON. `rows`, each with `id` (or a number `n`) and `text`, and optionally
///   `model` (the id the row is about), `lang`, `class`, `kind` and the expectation fields, copied to every line.
///   Optional `paths` (default auto, codex, claude, amendment) and `amendment` (`tile`: auto, codex or claude, the tile
///   of the path `amendment`; `corrections`: `ko` and `en`, the one correction of the thread, which must name no model,
///   effort or speed). The paths `amendment-auto`, `amendment-codex` and `amendment-claude` name their tile.
/// - OS1_READER_DUMP_OUT: the JSONL file to write (replaced).
/// - OS1_READER_DUMP_HOME: an empty scratch directory. HOME and CFFIXED_USER_HOME must name it too: the run refuses to
///   start unless the process's home directory is that directory, so the settings file and every home path the library
///   could read resolve inside it.
/// - OS1_INTERFACE_LANGUAGE (ko or en) and OS1_OUTPUT_LANGUAGE=auto.
/// - OS1_READER_DUMP_R9 (optional, default `dormant`): the R9 state of the raw native lists. `codex` = gpt-6-astra is
///   delisted (left out of the Codex raw list and inventory), `claude` = claude-fable-5-1 and the alias pinned to it
///   are delisted, `both` = both. Written to the meta line and to every cell.
/// - OS1_READER_DUMP_PATHS (optional): a comma list that replaces the grid's `paths` (to run one path per process).
/// - OS1_READER_DUMP_ROW_LIMIT (optional): only the first N rows (the step's timing probe).
/// - OS1_READER_DUMP_HASH_ONLY=1 (optional): no request text and no sentence in the output, their sha256 instead.
/// Offline: every input is a fixture value. The profiles come from this tree's Config/production.json (through
/// #filePath); the native inventories are derived from them; no provider, network, model, keychain or owner state is
/// read. The calls are the host's own (main.swift `rccNativeCatalog`): the speed reader with the profiles' ids, the v2
/// marker of a new Auto submission (`RCCRoutingIntentIngress`, behind the App's direct-correction guard),
/// `RCCNativeCatalogBuilder.build` and the host's refusal sentences (`unresolvedIntentMessage`,
/// `explicitConstraintMessage`). A request that is an explicit route test (per-part routes, a fan-out, route-all, a
/// local route) is not modelled: the host builds it from the CLI's explicit routes, which the runner does not have.
func runStage8tReaderDump() throws {
    typealias B = RCCNativeCatalogBuilder
    typealias C = RCCRuntimeContract
    let environment = ProcessInfo.processInfo.environment
    func failure(_ code: Int, _ message: String) -> NSError {
        NSError(domain: "Stage8tReaderDump", code: code, userInfo: [NSLocalizedDescriptionKey: message])
    }
    guard let gridPath = environment["OS1_READER_DUMP_GRID"], !gridPath.isEmpty,
          let outPath = environment["OS1_READER_DUMP_OUT"], !outPath.isEmpty,
          let homePath = environment["OS1_READER_DUMP_HOME"], !homePath.isEmpty else {
        throw failure(2, "set OS1_READER_DUMP_GRID, OS1_READER_DUMP_OUT and OS1_READER_DUMP_HOME")
    }
    let hashOnly = environment["OS1_READER_DUMP_HASH_ONLY"] == "1"
    let r9State = environment["OS1_READER_DUMP_R9"] ?? "dormant"
    guard ["dormant", "codex", "claude", "both"].contains(r9State) else {
        throw failure(2, "OS1_READER_DUMP_R9 must be dormant, codex, claude or both")
    }
    let codexDelisted = r9State == "codex" || r9State == "both"
    let claudeDelisted = r9State == "claude" || r9State == "both"

    // ---- The offline guard: the home directory is the empty scratch directory -------------------------------------
    let home = URL(fileURLWithPath: homePath).resolvingSymlinksInPath()
    let resolvedHome = FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath()
    guard resolvedHome.path == home.path else {
        throw failure(3, "the home directory is \(resolvedHome.path), not the scratch home \(home.path): set HOME and " +
                         "CFFIXED_USER_HOME to it (no owner state may be read)")
    }
    let homeEntries = (try? FileManager.default.contentsOfDirectory(atPath: home.path)) ?? ["unreadable"]
    guard homeEntries.isEmpty else { throw failure(3, "the scratch home \(home.path) is not empty: \(homeEntries.sorted())") }
    guard let interface = environment["OS1_INTERFACE_LANGUAGE"], ["ko", "en"].contains(interface),
          environment["OS1_OUTPUT_LANGUAGE"] == "auto" else {
        throw failure(3, "pin OS1_INTERFACE_LANGUAGE (ko or en) and OS1_OUTPUT_LANGUAGE=auto")
    }

    // ---- The grid ---------------------------------------------------------------------------------------------------
    let gridData = try Data(contentsOf: URL(fileURLWithPath: gridPath))
    guard let grid = try JSONSerialization.jsonObject(with: gridData) as? [String: Any],
          let allRows = grid["rows"] as? [[String: Any]], !allRows.isEmpty else { throw failure(4, "grid: no rows") }
    var rows = allRows
    if let limitText = environment["OS1_READER_DUMP_ROW_LIMIT"] {
        guard let limit = Int(limitText), limit > 0 else { throw failure(4, "OS1_READER_DUMP_ROW_LIMIT must be a positive number") }
        rows = Array(allRows.prefix(limit))
    }
    let pathOverride = environment["OS1_READER_DUMP_PATHS"].map { $0.split(separator: ",").map(String.init) }
    let paths = pathOverride ?? (grid["paths"] as? [String]) ?? ["auto", "codex", "claude", "amendment"]
    let amendment = (grid["amendment"] as? [String: Any]) ?? [:]
    let gridAmendmentTile = (amendment["tile"] as? String) ?? "auto"
    let corrections = (amendment["corrections"] as? [String: String]) ?? [:]
    let knownPaths = ["auto", "codex", "claude", "amendment", "amendment-auto", "amendment-codex", "amendment-claude"]
    /// The tile of an amendment path (nil for the other paths).
    func amendmentTile(_ path: String) -> String? {
        path == "amendment" ? gridAmendmentTile : path.hasPrefix("amendment-") ? String(path.dropFirst("amendment-".count)) : nil
    }
    guard !paths.isEmpty, paths.allSatisfy({ knownPaths.contains($0) }),
          ["auto", "codex", "claude"].contains(gridAmendmentTile),
          !paths.contains(where: { amendmentTile($0) != nil }) || (corrections["ko"] != nil && corrections["en"] != nil) else {
        throw failure(4, "grid: paths must be \(knownPaths.joined(separator: ", ")); an amendment needs a tile and ko/en corrections")
    }

    // ---- The host's inputs, as fixture values -------------------------------------------------------------------------
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let configData = try Data(contentsOf: root.appendingPathComponent("Config/production.json"))
    guard let config = try JSONSerialization.jsonObject(with: configData) as? [String: Any],
          let table = config["execution_profiles"] as? [String: [String: Any]] else {
        throw failure(5, "Config/production.json: no execution_profiles")
    }
    // Every signed profile, as the host passes them (main.swift: `config.executionProfiles`, with the service tier).
    let profiles = table.sorted { $0.key < $1.key }.compactMap { key, value -> B.Profile? in
        guard let provider = value["provider"] as? String, ["codex", "claude", "local"].contains(provider),
              let model = value["model"] as? String, let effort = value["effort"] as? String else { return nil }
        return B.Profile(action: key, provider: provider, model: model, effort: effort, serviceTier: value["service_tier"] as? String)
    }
    let profileIDs = Set(profiles.map(\.model))
    let effortOrder = ["none", "minimal", "low", "medium", "high", "xhigh", "max", "ultra"]
    func ordered(_ efforts: Set<String>) -> [String] {
        efforts.sorted { (effortOrder.firstIndex(of: $0) ?? 99, $0) < (effortOrder.firstIndex(of: $1) ?? 99, $1) }
    }
    func standardEfforts(_ provider: String, _ model: String) -> [String] {
        ordered(Set(profiles.filter { $0.provider == provider && $0.model == model && $0.serviceTier == nil }.map(\.effort)))
    }
    // The native inventories: every profiled model listed at its Standard efforts. Codex in the owner's list order of
    // 2026-12-11 (gpt-6.3-astra first, as Stage7aCatalogIdentityFixture's with-6.3 columns); then every other id.
    // R9 (OS1_READER_DUMP_R9): a delisted pool reference is absent from the raw list AND the inventory, as model/list
    // and the pinned CLI would show it.
    let codexReference = RoutingLaw.references["codex"] ?? "gpt-6-astra"
    let claudeReference = RoutingLaw.references["claude"] ?? "claude-fable-5-1"
    let pins = ModelTiers.claudeAliasPins
    let nativeOrder = ["gpt-6.3-astra", "gpt-6.2-astra", "gpt-6.2-sol", "gpt-6.1-sol", "gpt-6.1-terra", "gpt-6-astra",
                       "gpt-6-sol", "gpt-6-luna", "gpt-5.6-sol", "gpt-5.6-terra", "gpt-5.6-luna", "gpt-daybreak-blue-latest"]
    let codexIDs = Array(Set(profiles.filter { $0.provider == "codex" }.map(\.model)))
        .filter { !(codexDelisted && $0 == codexReference) }
        .sorted { (nativeOrder.firstIndex(of: $0) ?? 99, $0) < (nativeOrder.firstIndex(of: $1) ?? 99, $1) }
    let codexModels = codexIDs.enumerated().map { B.CodexModel(slug: $1, supportedEfforts: standardEfforts("codex", $1), priority: $0) }
    // Claude: one native row per resolved id (sorted), each family alias the host lists (fable, opus, sonnet: the
    // profiled names) right after its pinned id, sharing that row's rank and naming it as resolved model, as the host's
    // `nativeRowRanks` does. The raw list (`claudeNativeIDs`, ClaudeCLI.listedIDs) holds the `claude-` ids only.
    let claudeNames = Set(profiles.filter { $0.provider == "claude" }.map(\.model))
        .filter { !(claudeDelisted && ($0 == claudeReference || pins[$0] == claudeReference)) }
    let claudeIDs = claudeNames.filter { $0.hasPrefix("claude-") }.sorted()
    var claudeModels: [B.ClaudeModel] = []
    for (rank, id) in claudeIDs.enumerated() {
        claudeModels.append(B.ClaudeModel(model: id, supportedEfforts: standardEfforts("claude", id), nativeRank: rank))
        for alias in claudeNames.filter({ !$0.hasPrefix("claude-") && pins[$0] == id }).sorted() {
            claudeModels.append(B.ClaudeModel(model: alias, supportedEfforts: standardEfforts("claude", alias), nativeRank: rank,
                                              resolvedModel: id))
        }
    }
    for (offset, alias) in claudeNames.filter({ !$0.hasPrefix("claude-") && !claudeIDs.contains(pins[$0] ?? "") }).sorted().enumerated() {
        // An alias whose pinned id is not listed: its own row (none in Config/production.json today).
        claudeModels.append(B.ClaudeModel(model: alias, supportedEfforts: standardEfforts("claude", alias),
                                          nativeRank: claudeIDs.count + offset))
    }
    /// One model per native row: an alias row is its resolved id (the catalog treats them as one model).
    func canonical(_ model: String) -> String {
        var base = model
        if model.hasSuffix("]"), let bracket = model.firstIndex(of: "["), bracket > model.startIndex { base = String(model[..<bracket]) }
        return claudeModels.first { $0.model == base }?.resolvedModel ?? base
    }
    let now = Date(timeIntervalSince1970: 1_790_000_000)
    let plan = "codex:promax"
    var codexQuota = BackendHealth.QuotaSnapshot(accountID: "acct-codex", observedAt: now.addingTimeInterval(-5), source: .codexNative,
        windows: [.init(bucket: "primary", usedPercent: 40, resetsAt: now.addingTimeInterval(48 * 3600))])
    codexQuota.plan = ProviderPlan(key: plan, source: "fixture")
    let claudeQuota = BackendHealth.QuotaSnapshot(accountID: "acct-claude", observedAt: now.addingTimeInterval(-5), source: .claudeNative,
        windows: [.init(bucket: "weekly", usedPercent: 20, resetsAt: now.addingTimeInterval(72 * 3600))])

    /// The host's input for one request on one provider preference (main.swift `rccNativeCatalog`, before the probes'
    /// observations, which are the fixture values above).
    func input(_ request: String, preference: String) -> (B.Input, ServiceTierIntent.Reading) {
        var value = B.Input(taskID: "task-8t-reader-dump", requestSHA256: C.digest(Data(request.utf8)), request: request,
            providerPreference: preference, requireReadOnly: false, hasMaterialRefs: false, capacityPlan: nil,
            executorContractSHA256: String(repeating: "c", count: 64), now: now, showCodex: true, chatLaneEligible: false,
            profiles: profiles)
        value.codexModels = codexModels; value.claudeModels = claudeModels
        value.codexNativeIDs = codexIDs; value.claudeNativeIDs = claudeIDs
        value.auth = ["codex": .subscription, "claude": .subscription]
        value.accountIDs = ["codex": "acct-codex", "claude": "acct-claude"]
        value.codexQuota = codexQuota; value.claudeQuota = claudeQuota
        // RCCRoutingIntentIngress.bindCatalog: the host capability is always set; the marker only for a new Auto task.
        value.enableRoutingIntentV2 = RCCRoutingIntentIngress.enableRoutingIntentV2
        // Release 7a (S7-L18): the readers read the request without its speed words; the speed reading, as the host does.
        let speed = ServiceTierIntent.read(request, knownModelIDs: profileIDs)
        value.intentText = speed.intentText == request ? nil : speed.intentText
        value.serviceTierReading = speed.tier
        value.serviceTierRefusal = speed.refusal?.rawValue
        return (value, speed)
    }
    /// `RCCNativeCatalogBuilder.knownModelIDs` (internal there): the ids v2's exact-id resolution reads.
    func knownIDs(_ value: B.Input) -> Set<String> {
        Set(value.profiles.map(\.model) + value.codexModels.map(\.slug) + value.claudeModels.map(\.model) +
            value.claudeAccounts.flatMap(\.models).map(\.model))
    }
    /// An explicit route test the App and the CLI route themselves (OS1App `requestedProvider`/`routesPerPart`,
    /// `RCCRoutingIntentIngress.versionForNewSubmission`'s exclusions): the host's catalog then carries the CLI's explicit
    /// routes, which this runner does not build. Nil when the request is none.
    func explicitRouteTest(_ request: String) -> String? {
        if ProviderRequest.routesPerPart(request) { return "per-part routes (ProviderRequest.routesPerPart)" }
        if RouteFanout.plan(request) != nil { return "a route fan-out (RouteFanout.plan)" }
        if RouteFanout.requestsProviderFanout(request) { return "a provider fan-out (RouteFanout.requestsProviderFanout)" }
        if RouteAllIntent.recognizes(request) { return "route-all (RouteAllIntent.recognizes)" }
        if RouteAllIntent.namesLocalRoute(request) { return "a local route (RouteAllIntent.namesLocalRoute)" }
        return nil
    }
    func opt(_ value: String?) -> Any { value.map { $0 as Any } ?? NSNull() }
    func say(_ text: String) -> Any { hashOnly ? "sha256:" + C.digest(Data(text.utf8)) : text }

    // ---- The dump -----------------------------------------------------------------------------------------------------
    let outURL = URL(fileURLWithPath: outPath)
    guard FileManager.default.createFile(atPath: outURL.path, contents: nil) else { throw failure(6, "cannot create \(outURL.path)") }
    let handle = try FileHandle(forWritingTo: outURL)
    func emit(_ object: [String: Any]) throws {
        var data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
        data.append(UInt8(ascii: "\n"))
        try handle.write(contentsOf: data)
    }
    func progress(_ line: String) { FileHandle.standardOutput.write(Data((line + "\n").utf8)) }
    let codexInventory: [[String]] = codexModels.map { [$0.slug] + $0.supportedEfforts }
    let claudeInventory: [[Any]] = claudeModels.map { row -> [Any] in
        [row.model, row.nativeRank.map { $0 as Any } ?? NSNull(), opt(row.resolvedModel), row.supportedEfforts]
    }
    let notModelled: [String] = [
        "the local reader (routing law reading, correction check: input.correctionCheck nil, so an amendment's " +
            "correctionCheck answer is not applied)",
        "the local row (autoLocalRowEligible): it is added when the request profile answers locally, or when the law " +
            "reads the request as light and tool-free (on Auto; on a tile only when the routing law is present). The " +
            "runner sets neither (requestProfile and routingLaw nil), so no local row appears, and Core never answers locally here",
        "RCCOperationalQuality.constrainCatalogData under a prepared local-effects boundary (rows it could remove after build)",
        "live quotas and cooldowns", "advertised service tiers (codexServiceTiers nil: no T8 check)", "the Core's choice",
        "two Claude accounts", "Claude CLI pins (taken as verified)",
        "the Claude tile's saved surface (dumped as `claude`; a saved `claude-chat` surface refuses unless the chat lane holds)",
        "explicit route tests (per-part routes, fan-out, route-all, local route): outcome not_modelled",
        "Codex native efforts (taken from the Standard profiles, not a model/list capture)"]
    var meta: [String: Any] = ["record": "meta", "grid_sha256": C.digest(gridData), "rows": rows.count, "grid_rows": allRows.count,
                               "paths": paths]
    meta["amendment_tile"] = gridAmendmentTile; meta["hash_only"] = hashOnly; meta["profiles"] = profiles.count
    meta["r9"] = r9State
    meta["r9_codex_delisted"] = RoutingLaw.delisted(provider: "codex", raw: codexIDs).map { $0 as Any } ?? NSNull()
    meta["r9_claude_delisted"] = RoutingLaw.delisted(provider: "claude", raw: claudeIDs).map { $0 as Any } ?? NSNull()
    meta["codex_inventory"] = codexInventory; meta["claude_inventory"] = claudeInventory
    meta["codex_native_ids"] = codexIDs; meta["claude_native_ids"] = claudeIDs
    meta["codex_plan"] = plan; meta["codex_used_percent"] = 40; meta["claude_used_percent"] = 20
    meta["now"] = 1_790_000_000; meta["interface_language"] = interface; meta["output_language"] = "auto"
    meta["held_ids"] = ModelTiers.heldFromFamilyWords.sorted(); meta["named_only_gate"] = ModelTiers.namedOnlyGate.sorted()
    meta["references"] = RoutingLaw.references; meta["not_modelled"] = notModelled
    try emit(meta)
    let started = Date()
    let total = rows.count * paths.count
    var cells = 0, refused = 0, decided = 0, undecided = 0, errors = 0, skipped = 0
    progress("Release 8t reader dump: r9 \(r9State); \(rows.count) rows x \(paths.count) paths = \(total) cells")
    for row in rows {
        guard let text = row["text"] as? String,
              let id = (row["id"] as? String) ?? (row["n"].map { "n\($0)" }) else {
            throw failure(4, "grid: a row without text or id")
        }
        let model = row["model"] as? String
        let lang = (row["lang"] as? String) ?? "ko"
        for path in paths {
            var request = text, preference = "auto", carried = false
            var markerVersion: String? = nil
            var correction: String? = nil
            var unmarkedAuto: String? = nil
            if let tile = amendmentTile(path) {
                // A one-correction thread whose original is the row (ExecutionSteering.continuation, as the host builds it).
                let fix = lang == "en" ? corrections["en"]! : corrections["ko"]!
                correction = fix
                request = ExecutionSteering.continuation(original: text, correction: fix)
                if tile == "auto" {
                    // The App on the Auto tile (OS1App.swift `applyThreadProvider`): the provider its thread directs,
                    // carried (`carriesThreadProvider`: the latest correction names no provider).
                    preference = ProviderRequest.autoProvider(forExecutionRequest: request, latest: fix) ?? "auto"
                    carried = preference != "auto"
                } else {
                    // A tile keeps its own provider (`applyThreadProvider` runs only on the Auto tile).
                    preference = tile
                }
            } else if path == "codex" || path == "claude" {
                preference = path
            } else if ExecutionSteering.isDirectCorrection(text) {
                // OS1App.swift submit: a direct correction gets no marker; `requestedProvider` (routesPerPart is handled
                // below as a route test) then takes the provider the words direct (`explicitlyRequestedProvider` =
                // `ProviderRequest.directed`), else Auto.
                preference = ProviderRequest.directed(text) ?? "auto"
                unmarkedAuto = "a direct correction: no v2 marker (OS1App isDirectCorrection guard); provider \(preference) " +
                    "from ProviderRequest.directed"
            } else {
                markerVersion = RCCRoutingIntentIngress.versionForNewSubmission(provider: "auto", request: text)
            }
            let marker = markerVersion != nil
            let routeTest = explicitRouteTest(request)
            let prepared = input(request, preference: preference)
            var value = prepared.0
            let speed = prepared.1
            value.providerCarried = carried
            value.routingIntentPolicyVersion = markerVersion
            let korean = OS1ReplyLanguage.pick("ko", "en", language: OS1ReplyLanguage.forRequest(value.request, outputLanguage: "auto")) == "ko"
            var record: [String: Any] = ["record": "cell", "row": id, "path": path, "r9": r9State, "preference": preference,
                                         "carried": carried, "v2_marker": marker, "text_sha256": C.digest(Data(text.utf8)),
                                         "request_sha256": value.requestSHA256, "reply_korean": korean]
            if let unmarkedAuto { record["unmarked_auto"] = unmarkedAuto }
            if !hashOnly {
                record["text"] = text
                if let correction { record["correction"] = correction }
            }
            for key in ["class", "kind", "model", "held", "lang", "expect", "expect_effort", "expect_speed", "expect_other",
                        "expect_model_by_r9", "effort", "speed", "ambiguous"] {
                if let field = row[key] { record[key] = field }
            }

            // What v2 reads (net on), on the text the builder's readers read; read by this path only with the marker.
            let known = knownIDs(value)
            let v2Text = value.intentText ?? value.request
            let v2 = RoutingIntent.parseV2Explained(v2Text, knownModelIDs: known)
            var v2Record: [String: Any] = ["read_by_path": marker, "code": stage8bCode(v2), "state": v2.intent.state,
                                           "valid": v2.intent.valid, "exact_model": opt(v2.intent.exactModel),
                                           "family": opt(v2.intent.modelFamily), "effort": opt(v2.intent.effort),
                                           "surfaces": v2.intent.allowedSurfaces, "ceiling": v2.intent.requireNativeCeiling]
            if !(v2.intent.valid && v2.intent.state == "resolved") {
                v2Record["sentence"] = say(RoutingIntent.unresolvedMessage(v2Text, knownModelIDs: known, korean: korean, safetyNet: true))
            }
            // The named-only gate (RCCNativeCatalogBuilder.namedOnlyGated): a request that does not engage a gated model is
            // built without it, so its v2 reading is taken without that id. Recorded only when that reading differs.
            let unengaged = value.namedOnlyGate.filter { !B.engagesNamedOnly($0, value) }
            if !unengaged.isEmpty {
                let gatedKnown = known.filter { id in !unengaged.contains { gate in id == gate || id.hasPrefix(gate + "[") } }
                let gated = stage8bCode(RoutingIntent.parseV2Explained(v2Text, knownModelIDs: gatedKnown))
                if gated != stage8bCode(v2) { v2Record["code_without_unengaged_gate_ids"] = gated }
            }
            record["v2"] = v2Record

            // What the legacy (v1) reader reads on this path's input (the builder skips it on the v2 path).
            let legacy = B.v1Reading(value, outputLanguage: "auto")
            var legacyRecord: [String: Any] = ["consulted": !marker, "family": opt(legacy.intent.modelFamily),
                                               "exact_model": opt(legacy.intent.exactModel), "effort": opt(legacy.intent.effort)]
            switch legacy.exact {
            case .none: legacyRecord["exact"] = "none"
            case .exact(let bound): legacyRecord["exact"] = "exact"; legacyRecord["exact_value"] = bound
            case .outOfScope(let held): legacyRecord["exact"] = "out_of_scope"; legacyRecord["exact_value"] = held
            case .unresolved(let segment): legacyRecord["exact"] = "unresolved"; legacyRecord["decided_by"] = say(segment)
            case .refused(let sentence): legacyRecord["exact"] = "refused"; legacyRecord["sentence"] = say(sentence)
            }
            record["legacy"] = legacyRecord

            // What the speed reader reads (one reading for every path; the builder applies it).
            var speedRecord: [String: Any] = ["tier": opt(speed.tier), "refusal": opt(speed.refusal?.rawValue),
                                              "text_changed": value.intentText != nil]
            if let refusal = speed.refusal { speedRecord["sentence"] = say(ServiceTierIntent.message(refusal, korean: korean)) }
            record["speed"] = speedRecord

            // Whether the text names the row's model in a spelling a reader could bind (textNames, through the public
            // engagement test), and whether it engages the named-only gate.
            var names: [String: Any] = [:]
            for gated in value.namedOnlyGate.sorted() { names["gate_engaged:" + gated] = B.engagesNamedOnly(gated, value) }
            if let model { names["text_names_model"] = B.engagesNamedOnly(model, value) }
            record["names"] = names
            if amendmentTile(path) != nil { record["amendment_law_scope"] = B.amendmentLawScope(value) }

            // The builder's outcome (the gated build, as the host calls it), and the model that would run.
            var outcome: [String: Any]
            if let routeTest {
                let notModelledRuns: [String: Any] = ["decided": false, "model": NSNull(), "why": "not modelled"]
                outcome = ["class": "not_modelled", "reason": "explicit route test: \(routeTest); the host builds it from the " +
                           "CLI's explicit routes", "runs": notModelledRuns]
                skipped += 1
            } else {
                do {
                    let output = try B.build(value)
                    var efforts: [String: Set<String>] = [:], tiers: [String: Set<String>] = [:]
                    var localRow = false
                    for candidate in output.candidates {
                        guard (candidate["surface"] as? String) != "local" else { localRow = true; continue }
                        let candidateModel = (candidate["model"] as? String) ?? "?"
                        efforts[candidateModel, default: []].insert((candidate["effort"] as? String) ?? "?")
                        tiers[candidateModel, default: []].insert((candidate["service_tier"] as? String) ?? "none")
                    }
                    let models = efforts.keys.sorted()
                    // One model per native row (a Claude alias row is its pinned id).
                    var byModel: [String: Set<String>] = [:], tiersByModel: [String: Set<String>] = [:]
                    for name in models {
                        byModel[canonical(name), default: []].formUnion(efforts[name] ?? [])
                        tiersByModel[canonical(name), default: []].formUnion(tiers[name] ?? [])
                    }
                    let modelSet = byModel.keys.sorted()
                    var applied: [String: Any] = ["legacy_family": opt(output.intent.modelFamily),
                                                  "legacy_exact": opt(output.intent.exactModel),
                                                  "legacy_effort": opt(output.intent.effort), "service_tier": opt(output.serviceTier)]
                    if let appliedV2 = output.intentV2 { applied["v2"] = stage8bCode((intent: appliedV2, reason: nil)) }
                    else { applied["v2"] = NSNull() }
                    let localNote = localRow ? "; a local row is offered too, so Core may still answer without a model" : ""
                    let runs: [String: Any]
                    if modelSet.isEmpty {
                        runs = ["decided": true, "model": NSNull(),
                                "why": "no provider row: Core holds the catalog with its exclusion reasons; no model runs" + localNote]
                        decided += 1
                    } else if modelSet.count == 1 {
                        runs = ["decided": true, "model": modelSet[0], "efforts": ordered(byModel[modelSet[0]] ?? []),
                                "service_tiers": (tiersByModel[modelSet[0]] ?? []).sorted(),
                                "why": "every provider row of the catalog is this model; Core chooses only the effort" + localNote]
                        decided += 1
                    } else {
                        runs = ["decided": false, "model": NSNull(),
                                "why": "not decidable offline: Core's routing law picks among \(modelSet.count) models, which " +
                                       "needs the local reader's reading, the live quotas and the Core"]
                        undecided += 1
                    }
                    let offered: [[String]] = models.map { [$0] + ordered(efforts[$0] ?? []) }
                    let exclusions: [String] = output.exclusions.filter { $0.reason != "unprofiled_native_model" }
                        .map { "\($0.provider):\($0.reason):\($0.count)" }
                    outcome = ["class": "catalog", "models": offered, "model_set": modelSet, "local_row": localRow,
                               "exclusions": exclusions, "applied": applied, "runs": runs]
                } catch let refusal as B.Failure {
                    // The host's sentences for these refusals (main.swift, the catch blocks after `build`).
                    var kind = "", sentence = ""
                    switch refusal {
                    case .intentUnresolved:
                        kind = "intent_unresolved"; sentence = B.unresolvedIntentMessage(value, outputLanguage: "auto")
                    case .explicitConstraintUnavailable(let named):
                        kind = "explicit_constraint_unavailable:" + named
                        sentence = B.explicitConstraintMessage(value, model: named, outputLanguage: "auto")
                    case .serviceTierUnresolved(let message): kind = "speed_unresolved"; sentence = message
                    case .serviceTierUnavailable(let message): kind = "speed_unavailable"; sentence = message
                    default: kind = "other_failure"; sentence = "\(refusal)"
                    }
                    let refusedRuns: [String: Any] = ["decided": true, "model": NSNull(), "why": "refused before dispatch: no model runs"]
                    outcome = ["class": "refused", "kind": kind, "sentence": say(sentence), "runs": refusedRuns]
                    if let model { outcome["sentence_names_model"] = sentence.lowercased().contains(model.lowercased()) }
                    refused += 1
                } catch {
                    outcome = ["class": "build_error", "error": "\(error)"]
                    errors += 1
                }
            }
            record["outcome"] = outcome
            try emit(record)
            cells += 1
            if cells % 100 == 0 {
                progress("progress: \(cells)/\(total) cells in \(Int(Date().timeIntervalSince(started))) s")
            }
        }
    }
    let seconds = Date().timeIntervalSince(started)
    try emit(["record": "end", "cells": cells, "refused": refused, "decided_catalog": decided,
              "not_decidable_offline": undecided, "not_modelled": skipped, "build_errors": errors,
              "seconds": Int(seconds.rounded())])
    try handle.close()
    progress("Release 8t reader dump: r9 \(r9State); \(rows.count) rows x \(paths.count) paths = \(cells) cells; refused \(refused), " +
             "catalog decided \(decided), not decidable offline \(undecided), not modelled \(skipped), build errors \(errors); " +
             "\(Int(seconds)) s; provider, network and model calls 0")
}
