import Foundation
import OS1Context

// Release 7a phase 2, T-B1 (slice A on): a tier profile carries its service tier; every un-named case built
// with the 211 profiles equals the golden table dumped from the base builder (Stage7aTB1Golden.swift) and the
// same case built with the 146 Standard profiles. These are release 7a's profile sets: later releases' models
// (gpt-6.3-astra, release 8r) are filtered out of both builds by the fixture. Release 8r (8R-L13): the with-6.3
// columns (`stage7aCheckTB1With63`) build every case with gpt-6.3-astra present and must equal the same golden.
func stage7aProfile(action: String, provider: String, model: String, effort: String,
                    serviceTier: String?) -> RCCNativeCatalogBuilder.Profile {
    .init(action: action, provider: provider, model: model, effort: effort, serviceTier: serviceTier)
}

func stage7aCheckTB1(_ results: [(String, String, String)]) throws {
    var failures: [String] = []
    for (id, standard, full) in results {
        guard let golden = stage7aTB1Golden[id] else { failures.append("\(id): no golden entry"); continue }
        if standard != golden { failures.append("\(id): 146-profile build (7a Standard set, later models filtered out) differs from the base builder") }
        if full != golden { failures.append("\(id): 211-profile build (7a set, later models filtered out) differs from the base builder") }
    }
    if results.count != stage7aTB1Golden.count { failures.append("case count \(results.count) != golden \(stage7aTB1Golden.count)") }
    guard failures.isEmpty else {
        throw NSError(domain: "Stage7aCatalogIdentity", code: 1,
                      userInfo: [NSLocalizedDescriptionKey: "T-B1: \(failures.count) failures: " + failures.prefix(12).joined(separator: "; ")])
    }
    print("Stage 7a T-B1: \(results.count) un-named cases x 2 profile sets equal the base builder's catalogs")
}

/// Release 8r (lead decision 8R-L13): every un-named case built with gpt-6.3-astra PRESENT (in the native Codex list,
/// with its 6 Standard and 6 Fast profiles) equals the golden of the base builder: the named-only gate leaves an
/// un-named request exactly the catalog built without the model.
func stage7aCheckTB1With63(_ results: [(String, String, String)]) throws {
    var failures: [String] = []
    for (id, standard, full) in results {
        guard let golden = stage7aTB1Golden[id] else { failures.append("\(id): no golden entry"); continue }
        if standard != golden { failures.append("\(id): 152-profile build with gpt-6.3-astra present differs from the base builder") }
        if full != golden { failures.append("\(id): 223-profile build with gpt-6.3-astra present differs from the base builder") }
    }
    if results.count != stage7aTB1Golden.count { failures.append("case count \(results.count) != golden \(stage7aTB1Golden.count)") }
    guard failures.isEmpty else {
        throw NSError(domain: "Stage7aCatalogIdentity", code: 5,
                      userInfo: [NSLocalizedDescriptionKey: "T-B1 with gpt-6.3-astra: \(failures.count) failures: " +
                                    failures.prefix(12).joined(separator: "; ")])
    }
    print("Stage 7a T-B1 (release 8r): \(results.count) un-named cases x 2 profile sets with gpt-6.3-astra present equal the base builder's catalogs")
}
