#!/usr/bin/env bash
set -euo pipefail
# The macOS CI runner's Python 3.14 writes import bytecode into source-side
# __pycache__ during the distribution-negative preflight. Keep both the
# negative preflight and the real release input clean instead of hiding those
# files from the source-identity check.
export PYTHONDONTWRITEBYTECODE=1

readonly script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
readonly runtime_root="$(cd "$script_dir/.." && pwd -P)"
readonly repository_root="$(cd "$runtime_root/../.." && pwd -P)"
readonly source_key="$(printf '%s' "$runtime_root" | shasum -a 256 | cut -c1-20)"
readonly source_commit="$(git --no-optional-locks -C "$repository_root" rev-parse HEAD)"
[[ "$source_commit" =~ ^[0-9a-f]{40}$ ]] || { echo 'Release source has no exact Git commit.' >&2; exit 1; }
readonly source_origin="$(git --no-optional-locks -C "$repository_root" remote get-url origin)"
case "$source_origin" in
  https://github.com/effacermonexistence/codex|https://github.com/effacermonexistence/codex.git|git@github.com:effacermonexistence/codex.git|ssh://git@github.com/effacermonexistence/codex.git) ;;
  *) echo 'Release source repository identity does not match effacermonexistence/codex.' >&2; exit 1 ;;
esac
source_tree_is_clean() {
  python3 - "$repository_root" "$HOME/Library/Caches/OS-1/releases/$source_key" <<'PY'
import pathlib, subprocess, sys
root=pathlib.Path(sys.argv[1]); generated="products/os1-mac-runtime/release"
result=subprocess.run(["git","--no-optional-locks","-C",str(root),"status","--porcelain=v1","-z","--untracked-files=all"],capture_output=True,check=True)
parts=result.stdout.split(b"\0"); clean=True; i=0
while i < len(parts):
    entry=parts[i]; i+=1
    if not entry: continue
    code=entry[:2]; path=entry[3:].decode("utf-8","surrogateescape")
    if b"R" in code or b"C" in code:
        i+=1  # A rename/copy is source mutation, never a generated-link exemption.
        clean=False; continue
    link=root/generated
    if path==generated and link.is_symlink() and link.resolve()==pathlib.Path(sys.argv[2]).resolve(): continue
    clean=False
print("1" if clean else "0")
PY
}
# Capture before tests/builds and before release/ is rewritten. Dirty automatic
# self-repairs are stamped only by their later post-commit install outcome.
readonly source_input_clean="$(source_tree_is_clean)"
if [[ "${CI:-}" == "true" && "$source_input_clean" != "1" ]]; then
  # A CI artifact must never omit its source-commit identity. Show only path
  # metadata; no file contents, credentials, or package bytes enter the log.
  python3 - "$repository_root" <<'PY'
import json, subprocess, sys
raw = subprocess.run(
    ["git", "--no-optional-locks", "-C", sys.argv[1], "status", "--porcelain=v1", "-z", "--untracked-files=all"],
    capture_output=True, check=True,
).stdout
parts = raw.split(b"\0")
index = 0
while index < len(parts):
    entry = parts[index]; index += 1
    if not entry: continue
    status = entry[:2].decode("ascii", "replace")
    path = entry[3:].decode("utf-8", "surrogateescape")
    print("CI source mutation path: " + json.dumps({"status": status, "path": path}, ensure_ascii=True), file=sys.stderr)
    if "R" in status or "C" in status: index += 1
PY
  echo 'CI release source is dirty; refusing an unstamped public package.' >&2
  exit 1
fi
# Installer recovery is also used by OS1's private-copy self-update path.
# These tests are isolated: no owner HOME, Core, providers or app processes.
node "$script_dir/test-local-installer-rcc-quiescence.mjs"
node "$script_dir/test-local-installer-owner-capture.mjs"
node "$script_dir/test-local-installer-self-contained.mjs"
node "$script_dir/test-local-installer-process-scope.mjs"
python3 -I "$script_dir/test-retire-dead-rcc-owner.py"
python3 "$script_dir/test-release-version-identity.py" --self-test
python3 "$script_dir/test-release-version-identity.py" --verify-current --expected-version "${OS1_VERSION:-}"
python3 "$script_dir/test-os1-context-helper-dispatch.py" --source-only
python3 "$script_dir/check-startup-isolation.py"
python3 "$script_dir/test-composer-viewport.py"
# The voxel contract (test-voxel-scene.mjs, run by test-simulation-garden.mjs)
# reads the three package SimulationGarden/package.json pins from
# SimulationGarden/node_modules, which git ignores and this script never
# installs: fail with that reason instead of an ENOENT stack, and name where
# it resolves (it may be a link to another workspace).
if ! node -e 'const [pkg, dep] = process.argv.slice(1).map(path => require(path)); process.exit(dep.version === pkg.dependencies.three ? 0 : 1)' \
    "$runtime_root/SimulationGarden/package.json" "$runtime_root/SimulationGarden/node_modules/three/package.json" 2>/dev/null; then
  echo 'SimulationGarden/node_modules/three is missing or is not the version SimulationGarden/package.json pins: install that three into products/os1-mac-runtime/SimulationGarden/node_modules before build-release.' >&2
  exit 1
fi
echo "voxel contract: three from $(cd "$runtime_root/SimulationGarden/node_modules/three" && pwd -P)" >&2
node "$script_dir/test-simulation-garden.mjs"
node "$script_dir/test-terran-motion.mjs"
node "$script_dir/test-classic-theme.mjs"
python3 "$script_dir/test-task-quality-wiring.py"
python3 "$script_dir/test-rcc-native-display-observation-wiring.py"
python3 "$script_dir/test-native-metadata-custody.py"
python3 "$script_dir/test-beta-owner-policy-fixtures.py"
python3 "$script_dir/test-owner-retained-control.py"
python3 "$script_dir/test-owner-retrospective-permit.py"
python3 "$script_dir/test-versioned-readonly-contract.py"
python3 "$script_dir/test-os1-resource-presentation-wiring.py"
python3 "$script_dir/test-memory-paging-wiring.py"
python3 "$script_dir/test-codex-audio-tap-wiring.py"
python3 "$script_dir/test-voice-send-ui-wiring.py"
python3 "$script_dir/test-voice-fixture-diagnostic.py"
python3 "$script_dir/test-browser-dictation-wiring.py"
# Build 445: `os1 dictation transcribe` (the App's Codex dictation lane) and the
# Handy bridge that calls it; the bridge test binds only a loopback test port.
python3 -I "$script_dir/test-dictation-cli-wiring.py"
python3 -I "$script_dir/test-handy-codex-stt-bridge.py"
node "$script_dir/test-memory-paging-recovery.mjs"
python3 "$script_dir/test-backend-window-focus.py"
python3 "$script_dir/test-os1-source-confinement-wiring.py"
python3 "$script_dir/test-harness-profile-wiring.py"
python3 "$script_dir/test-profile-cap.py"
python3 "$script_dir/test-owner-policy-sync.py"
# Build 449 review (2026-11-06): the last-certified cache, the targeted
# production path and the lock wait are gated too (fake osascript only).
python3 "$script_dir/test-owner-policy-cache.py"
python3 "$script_dir/test-local-controller-provisioning.py"
python3 "$script_dir/test-client-scan-policy.py"
python3 "$script_dir/test-os1-openclaw-sidecar-wiring.py"
python3 "$script_dir/test-os1-rcc-runtime-wiring.py"
python3 "$script_dir/test-native-model-coverage.py"
python3 "$script_dir/test-informational-empty-guard.py"
python3 "$script_dir/test-native-local-quality-tmp-boundary.py" --self-test
python3 "$script_dir/test-maintenance-notify-qualification.py"
python3 "$script_dir/test-native-local-qualification-wiring.py"
# Every node --test line carries a per-test timeout: a test that never settles
# fails the release instead of hanging it (Node's default timeout is infinite).
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-admission.test.mjs"
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-routing-intent-v2.test.mjs"
# Release 3c part D: an explained catalog refusal reaches the owner (terminal, no dispatch).
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-catalog-refusal.test.mjs"
node --test --test-timeout=180000 "$script_dir/fixtures/pin-claude-cli.test.mjs"
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-host-plan.test.mjs"
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-reference-floor.test.mjs"
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-read-pool.test.mjs"
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-cross-parent-pool.test.mjs"
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-ready-wave.test.mjs"
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-bind-catalog-reuse.test.mjs"
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-bind-time-quota.test.mjs"
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-two-claude-accounts.test.mjs"
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-write-fallback.test.mjs"
# Stage 6b (S6-10): a Claude model refused before any work re-resolves like a quota refusal (writes attested only).
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-model-unavailable.test.mjs"
# Stage 6b fix round 2 (S6-L20, S6-L26, S6-L27): the pool reference only from the stated reference names; route
# family words never bind legacy or held models; an exact model id is bound or refused, never dropped.
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-fix-round-2.test.mjs"
# Stage 6b fix round 3 (S6-L42): a route of an explicit route test that names an exact model id binds it exactly;
# a route that cannot serve it is unavailable naming the model, never its family's current model.
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-fix-round-3.test.mjs"
# Stage 6b fix round 3 (S6-L47, S6-L52, S6-L56): a pins refusal that carries zero_model facts is answered by Core's
# own zero-model predicate (the exact greeting, exact arithmetic, the law ask-back and check-in) or refused with
# the pin sentence; a pending verification is its own exclusion reason.
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-fix-round-3-pins.test.mjs"
# Release 8a: Core's part of the fixes left over from the stage 6 reviews (items B, D and I of BRIEF-8A), each
# against the real durable runtime.
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-stage8a.test.mjs"
# Release 9a: the routing law chooses inside the owner's routing words (routing_policy law_9a); every other request
# routes as release 8c (the recorded a54e3b22 routes), and law_447 gives 8c's routing for every request.
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-owner-scope.test.mjs"
# Part W (stage 5 fix round 1): a pre-execution write refusal over a discarded stage re-resolves.
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-staged-writer.test.mjs"
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-capacity-receipts.test.mjs"
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-partial-failure.test.mjs"
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-partial-contract.test.mjs"
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-native-budget.test.mjs"
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-zero-generation.test.mjs"
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-exact-arithmetic.test.mjs"
python3 "$script_dir/test-os1-zero-generation-wire.py"
python3 "$script_dir/test-native-budget-cli-wiring.py"
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-operational-quality.test.mjs"
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-resource-quality.test.mjs"
node --test --test-timeout=180000 "$runtime_root/Resources/openclaw-os1-bridge/resource-usage.test.mjs"
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-local-plan-proposal.test.mjs"
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-local-plan-planner.test.mjs"
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-local-plan-metadata.test.mjs"
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-local-plan-input-v4.test.mjs"
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-final-cardinality.test.mjs"
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-owner-parallel-contract.test.mjs"
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-owner-explicit-parallel.test.mjs"
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-bounded-auto.test.mjs"
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-one-law.test.mjs"
# Change 2 (build 441): the host-profile graded admission (uncertified, one
# escalation, bind-time headroom, the empty-v2 label fix, route-replay graded basis).
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-graded-admission.test.mjs"
# Build 441 part 2 (owner order 2026-10-27): local-classifier profile mapping,
# price-aware graded choice, the local chat row and the deep policy.
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-local-classifier.test.mjs"
# Build 441 part 3: an Auto local chat ticket gets the conversational prompt;
# explicit local routes and exact arithmetic keep the exact-result prompt.
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-local-surface.test.mjs"
# Change 3 (build 442, owner order 2026-10-27): the delta-0 capability table
# (script output = resource = Swift bytes) and Core's capability binding of
# deep nodes (uncertified, the reference its fallback and escalation).
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-capability-routes.test.mjs"
# Build 447 (DESIGN-8, owner-approved direction 2026-10-29): the routing law's
# compiled table (inputs -> table -> Resources/Core/Swift pins) and the engine
# (admissibility, tau, E[Q], argmin, headroom, rollback, the owner questions).
node "$script_dir/routing-law-table.mjs" check
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-routing-law.test.mjs"
# Release 7a: Core accepts, prices and tickets a Codex service tier (T-K1, T-K3, T-K4).
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-stage7a-service-tier.test.mjs"
# Audit 2026-12-08: the pool observation side log (never read by routing)
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-pool-observations.test.mjs"
# R9 reference succession (release 3c Part C): Core keys on the builder's explicit
# reference_succession field; dormant, Claude flip and Codex hypothetical routes.
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-routing-law-r9.test.mjs"
# Lead correction 3 (2026-10-29): value of information per (cell, family) and
# the REVAS paired-audit harness (frozen local checklists, local grading, the
# weekly cap, paid runs refused without explicit confirmation); zero quota.
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-routing-law-audit.test.mjs"
# DESIGN-8's release gate (reviews of 447 and 448): zero quota, the committed
# owner fixture at every fixed headroom regime of
# scripts/routing-law-gate-regimes-20261117.json; per regime the law must cost less
# than 446 and than all-reference priced at that regime's DERIVED exchange on
# the draw (what the runtime runs; round 3 of the 448 review: E[Q] prices the
# runtime's escalation event for every row, so the draw is the law's E[Q];
# law_model, which adds a writer's next step the runtime never runs, is a
# report only). The verdict is the objective only
# (owner, 2026-10-30): no proxy gates. Astra starts, per-pool totals,
# per-family draws, the prior-expected (modeled) det price and the check that
# every receipt's E[Q] equals the gate's own price of that route are reported
# beside it, never gating. A route admitted by a deterministic verifier on a
# question whose local draft the fixture records is priced by Core's actual
# verdict on that draft. Fails the build on a gate FAIL. The 370-request
# corpus sweep (catalogs and the
# local model's recorded drafts with the artifacts, plus the real rate-limit
# state from scripts/routing-law-pools.mjs) is applied by the lead:
#   node scripts/routing-law-replay.mjs --catalogs <sw446c.json> --routes446 <r446c.json> \
#     --law-catalogs <current host catalogs> \
#     --intents <intents.json> --extras <owner-extras.json> --regimes scripts/routing-law-gate-regimes-20261117.json \
#     --pools <pools.json> --drafts <drafts.json> --out <sweep.json> --fail-on-gate yes
node "$script_dir/routing-law-replay.mjs" --owner-gate "$script_dir/fixtures/routing-law-owner-questions.json" \
  --regimes "$script_dir/routing-law-gate-regimes-20261117.json"
# K14: an unclassified offered model is isolated (informational exclusion, no
# hold) and every model-backed delivery names reference_review_required.
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-unclassified-model.test.mjs"
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-local-model-one-name.test.mjs"
# Review of 446: the pinned OpenClaw accepts the RCC gateway's plugin config
# (bounded_auto plus the one local model) for every candidate model.
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-plugin-config-validates.test.mjs"
# K4: node verifier registry soundness, and the tier-routing and runtime fixtures that
# hold most verifier/ladder coverage; a per-test timeout turns a hang into a failure.
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-verifier-registry.test.mjs"
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-tier-routing.test.mjs"
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-runtime.test.mjs"
# K9: the routing ledger's delivery basis and the offline delivery_policy_valid audit.
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-route-replay.test.mjs"
# K16: offline M1 usage replay (route-replay usage) and the M4-only per-pool quota verdict.
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-route-replay-usage.test.mjs"
python3 -I "$script_dir/quota-replay.py" --self-test
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-planner-deadline.test.mjs"
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-joint-selector.test.mjs"
# K10: the frozen descent cost policy ranks only inside the admitted F; production registers none.
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-descent-policy.test.mjs"
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-adaptive-policy.test.mjs"
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-adaptive-plan-host.test.mjs"
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-routing-outcome.test.mjs"
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-adaptive-runtime.test.mjs"
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-live-plan-adoption.test.mjs"
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-adaptive-plugin.test.mjs"
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-adaptive-joint-shadow.test.mjs"
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-routing-outcome-capture.test.mjs"
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-owner-collection.test.mjs"
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-retained-control.test.mjs"
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-adaptive-prompt-views.test.mjs"
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-frozen-route-artifacts.test.mjs"
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-frozen-route-evidence.test.mjs"
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-offline-route-calibration.test.mjs"
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-calibrated-plugin.test.mjs"
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-calibrated-route-evidence.test.mjs"
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-calibrated-route-predictor.test.mjs"
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-calibrated-admission.test.mjs"
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-frozen-route-predictor.test.mjs"
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-frozen-runtime.test.mjs"
node --test --test-timeout=180000 "$script_dir/fixtures/openclaw-rcc-resource-observation.test.mjs"
python3 "$script_dir/test-local-openclaw-gateway-runner.py"
# The bundle's own Info.plist is the single source of truth for the release
# version. A hardcoded default silently diverged from it and the identity
# check below then refused to package — every build since 0.9.57 produced no
# pkg, and the CI job failed for the same reason.
readonly version="${OS1_VERSION:-$(plutil -extract CFBundleShortVersionString raw -o - "$runtime_root/Resources/Info.plist")}"
readonly release_mode="${OS1_RELEASE_MODE:-development}"
# File Provider can reattach FinderInfo after xattr -c, invalidating signing.
# Keep generated release payloads outside synchronized Documents; retain the
# checkout's established release/ entry point for self-update consumers.
readonly release_entry="$runtime_root/release"
readonly output_dir="${OS1_RELEASE_OUTPUT_DIR:-$HOME/Library/Caches/OS-1/releases/$source_key}"
readonly stage_dir="$output_dir/stage"
readonly audit_dir="$output_dir/audit"
readonly component_pkg="$output_dir/OS-1-component.pkg"
readonly unsigned_pkg="$output_dir/OS-1-${version}-unsigned.pkg"
readonly final_pkg="$output_dir/OS-1-${version}.pkg"
readonly arm64_build_dir="${OS1_ARM64_BUILD_DIR:-$runtime_root/.build-release-arm64}"
readonly x86_64_build_dir="${OS1_X86_64_BUILD_DIR:-$runtime_root/.build-release-x86_64}"
readonly skip_build="${OS1_SKIP_BUILD:-0}"
local_identity='-'
signing_state_dir="$HOME/Library/Application Support/OS-1/build-signing"
identity_file="$signing_state_dir/identity-sha1"
keychain_path_file="$signing_state_dir/keychain-path"
keychain_password_file="$signing_state_dir/keychain-password"
codesign_keychain_options=()
if [[ "$release_mode" == development && -f "$identity_file" ]]; then
  local_identity=$(tr -d '\n' < "$identity_file")
  [[ "$local_identity" =~ ^[A-Fa-f0-9]{40}$ ]] || { echo 'Invalid saved local signer.' >&2; exit 1; }
  if [[ -f "$keychain_path_file" || -f "$keychain_password_file" ]]; then
    [[ -f "$keychain_path_file" && -f "$keychain_password_file" ]] || {
      echo 'Incomplete saved local signer keychain state.' >&2; exit 1;
    }
    signing_keychain=$(tr -d '\n' < "$keychain_path_file")
    case "$signing_keychain" in
      "$HOME"/Library/Keychains/*.keychain-db) ;;
      *) echo 'Refusing unexpected local signer keychain path.' >&2; exit 1 ;;
    esac
    [[ -f "$signing_keychain" ]] || { echo 'Saved local signer keychain is unavailable.' >&2; exit 1; }
    # Unlocked immediately before signing (below), not here: the build and
    # its gates outlast the keychain's auto-lock, and a relocked keychain
    # leaves codesign waiting on a SecurityAgent prompt indefinitely.
    codesign_keychain_options=(--keychain "$signing_keychain")
  fi
fi
readonly codesign_identity="${OS1_CODESIGN_IDENTITY:-$local_identity}"
readonly installer_identity="${OS1_INSTALLER_IDENTITY:-}"
readonly notary_profile="${OS1_NOTARY_PROFILE:-}"

case "$release_mode" in
  development) ;;
  distribution)
    if [[ "$codesign_identity" == "-" || -z "$codesign_identity" ||
          -z "$installer_identity" || -z "$notary_profile" ]]; then
      echo "Distribution mode requires application signing, installer signing, and notarization identities." >&2
      exit 1
    fi
    ;;
  *) echo "OS1_RELEASE_MODE must be development or distribution." >&2; exit 1 ;;
esac

case "$output_dir" in
  "$runtime_root"/release|"$HOME/Library/Caches/OS-1/releases/$source_key"|/tmp/os1-release.*) ;;
  *) echo "Refusing unexpected release output: $output_dir" >&2; exit 1 ;;
esac

if [[ -z "${OS1_RELEASE_OUTPUT_DIR:-}" ]]; then
  if [[ -e "$release_entry" || -L "$release_entry" ]]; then
    rm -rf "$release_entry"
  fi
  mkdir -p "$(dirname "$output_dir")"
  ln -s "$output_dir" "$release_entry"
fi

rm -rf "$output_dir"
mkdir -p \
  "$stage_dir/Applications/OS-1 CLODEX.app/Contents/MacOS" \
  "$stage_dir/Applications/OS-1 CLODEX.app/Contents/Resources" \
  "$stage_dir/usr/local/bin" \
  "$stage_dir/Library/Application Support/OS-1" \
  "$audit_dir"

if [[ "$skip_build" == "1" ]]; then
  [[ -x "$arm64_build_dir/arm64-apple-macosx/release/os1" ]]
  [[ -x "$arm64_build_dir/arm64-apple-macosx/release/OS1App" ]]
  [[ -x "$x86_64_build_dir/x86_64-apple-macosx/release/os1" ]]
  [[ -x "$x86_64_build_dir/x86_64-apple-macosx/release/OS1App" ]]
  [[ -x "$arm64_build_dir/arm64-apple-macosx/release/OS1Checkout" ]]
  [[ -x "$x86_64_build_dir/x86_64-apple-macosx/release/OS1Checkout" ]]
else
  swift build --package-path "$runtime_root" -c release \
    --triple arm64-apple-macosx13.0 \
    --build-path "$arm64_build_dir"
  swift build --package-path "$runtime_root" -c release \
    --triple x86_64-apple-macosx13.0 \
    --build-path "$x86_64_build_dir"
  node "$script_dir/configure-swiftmath-resources.mjs" \
    "$arm64_build_dir/arm64-apple-macosx" "$x86_64_build_dir/x86_64-apple-macosx"
  swift build --package-path "$runtime_root" -c release --triple arm64-apple-macosx13.0 --build-path "$arm64_build_dir"
  swift build --package-path "$runtime_root" -c release --triple x86_64-apple-macosx13.0 --build-path "$x86_64_build_dir"
fi

for build in "$arm64_build_dir/arm64-apple-macosx" "$x86_64_build_dir/x86_64-apple-macosx"; do
  grep -q 'OS1 portable resources' "$(dirname "$build")/checkouts/SwiftMath/Sources/SwiftMath/MathRender/MTFont.swift" || {
    echo "Math resource accessor is not portable; rebuild without OS1_SKIP_BUILD." >&2; exit 1;
  }
done

lipo -create \
  "$arm64_build_dir/arm64-apple-macosx/release/os1" \
  "$x86_64_build_dir/x86_64-apple-macosx/release/os1" \
  -output "$stage_dir/usr/local/bin/os1"
install -m 0755 "$stage_dir/usr/local/bin/os1" \
  "$stage_dir/Applications/OS-1 CLODEX.app/Contents/Resources/os1"
install -m 0755 "$script_dir/sync-owner-policy.py" \
  "$stage_dir/Applications/OS-1 CLODEX.app/Contents/Resources/sync-owner-policy.py"
lipo -create \
  "$arm64_build_dir/arm64-apple-macosx/release/OS1App" \
  "$x86_64_build_dir/x86_64-apple-macosx/release/OS1App" \
  -output "$stage_dir/Applications/OS-1 CLODEX.app/Contents/MacOS/OS1App"
# OS-1 Checkout: the owner-approved checkout helper, a separate app so the
# browser Automation permission the owner grants it is not inherited by
# backends (they are OS-1's children, not the helper's).
readonly checkout_app="$stage_dir/Applications/OS-1 CLODEX.app/Contents/Helpers/OS-1 Checkout.app"
mkdir -p "$checkout_app/Contents/MacOS"
lipo -create \
  "$arm64_build_dir/arm64-apple-macosx/release/OS1Checkout" \
  "$x86_64_build_dir/x86_64-apple-macosx/release/OS1Checkout" \
  -output "$checkout_app/Contents/MacOS/OS1Checkout"
install -m 0644 "$runtime_root/Resources/OS1Checkout-Info.plist" "$checkout_app/Contents/Info.plist"
plutil -replace CFBundleShortVersionString -string "$version" "$checkout_app/Contents/Info.plist"
plutil -replace CFBundleVersion -string "$(plutil -extract CFBundleVersion raw -o - "$runtime_root/Resources/Info.plist")" \
  "$checkout_app/Contents/Info.plist"

install -m 0644 "$runtime_root/Resources/Info.plist" \
  "$stage_dir/Applications/OS-1 CLODEX.app/Contents/Info.plist"
readonly staged_info="$stage_dir/Applications/OS-1 CLODEX.app/Contents/Info.plist"
for key in OS1SourceCommit OS1SourceRoot OS1SourceRepository OS1SourceTreeClean; do
  plutil -remove "$key" "$staged_info" 2>/dev/null || true
done
if [[ "$source_input_clean" == "1" ]]; then
  [[ "$(git --no-optional-locks -C "$repository_root" rev-parse HEAD)" == "$source_commit" && "$(source_tree_is_clean)" == "1" ]] || {
    echo 'Clean release source changed during the build; refusing a false source identity.' >&2; exit 1;
  }
  plutil -insert OS1SourceCommit -string "$source_commit" "$staged_info"
  plutil -insert OS1SourceRoot -string "$repository_root" "$staged_info"
  plutil -insert OS1SourceRepository -string effacermonexistence/codex "$staged_info"
  plutil -insert OS1SourceTreeClean -bool true "$staged_info"
fi
for resource in OmarAGI.png Codex.png ClaudeCode.png Constellation.png CodexDictationCapture.html consumer-chatgpt-driver.mjs local-router-config.template.json local-controller-sources.json local-controller-package.json local-controller-package-lock.json local-controller-NOTICES.txt provision-local-controller.sh provision-local-controller.mjs; do
  install -m 0644 "$runtime_root/Resources/$resource" \
    "$stage_dir/Applications/OS-1 CLODEX.app/Contents/Resources/$resource"
done
# Self-contained, source-hashed garden. No npm installation or remote UI at startup.
cp -R "$runtime_root/Resources/SimulationGarden" "$stage_dir/Applications/OS-1 CLODEX.app/Contents/Resources/SimulationGarden"
mkdir -p "$stage_dir/Applications/OS-1 CLODEX.app/Contents/Resources/openclaw-os1-bridge"
for resource in index.mjs openclaw.plugin.json package.json rcc-runtime.mjs rcc-plugin.mjs resource-usage.mjs adaptive-plan-host.mjs adaptive-routing-policy.mjs joint-route-selector.mjs local-plan-planner.mjs local-plan-proposal.mjs routing-outcome.mjs routing-outcome-capture.mjs frozen-route-artifacts.mjs frozen-route-predictor.mjs offline-route-calibration.mjs frozen-route-evidence.mjs calibrated-route-evidence.mjs calibrated-route-predictor.mjs; do
  install -m 0644 "$runtime_root/Resources/openclaw-os1-bridge/$resource" \
    "$stage_dir/Applications/OS-1 CLODEX.app/Contents/Resources/openclaw-os1-bridge/$resource"
done
# Source/packaged module identity is separate from the dependency acquisition
# contract. Only the exact nineteen bridge resources are allowed, never a directory
# exemption for all JavaScript or a wildcard recursive copy.
for resource in index.mjs openclaw.plugin.json package.json rcc-runtime.mjs rcc-plugin.mjs resource-usage.mjs adaptive-plan-host.mjs adaptive-routing-policy.mjs joint-route-selector.mjs local-plan-planner.mjs local-plan-proposal.mjs routing-outcome.mjs routing-outcome-capture.mjs frozen-route-artifacts.mjs frozen-route-predictor.mjs offline-route-calibration.mjs frozen-route-evidence.mjs calibrated-route-evidence.mjs calibrated-route-predictor.mjs; do
  cmp "$runtime_root/Resources/openclaw-os1-bridge/$resource" \
      "$stage_dir/Applications/OS-1 CLODEX.app/Contents/Resources/openclaw-os1-bridge/$resource" || {
    echo "Staged controller bridge differs from source: $resource" >&2; exit 1;
  }
done
install -m 0644 "$repository_root/scripts/setup-os1-openclaw-local-router.py" \
  "$stage_dir/Applications/OS-1 CLODEX.app/Contents/Resources/setup-os1-openclaw-local-router.py"
install -m 0644 "$runtime_root/scripts/provision-local-controller.py" \
  "$stage_dir/Applications/OS-1 CLODEX.app/Contents/Resources/provision-local-controller.py"
swift "$script_dir/build-brand-icon.swift" "$runtime_root/Resources/OmarAGI.png" "$audit_dir/OmarAGI.iconset"
iconutil -c icns "$audit_dir/OmarAGI.iconset" -o "$stage_dir/Applications/OS-1 CLODEX.app/Contents/Resources/OmarAGI.icns"
install -m 0644 "$runtime_root/Config/production.json" \
  "$stage_dir/Applications/OS-1 CLODEX.app/Contents/Resources/config.json"
install -m 0644 "$runtime_root/Config/production.json" \
  "$stage_dir/Library/Application Support/OS-1/config.json"

readonly math_bundle="$stage_dir/Applications/OS-1 CLODEX.app/Contents/Resources/SwiftMath_SwiftMath.bundle"
readonly math_source="$arm64_build_dir/arm64-apple-macosx/release/SwiftMath_SwiftMath.bundle"
mkdir -p "$math_bundle/mathFonts.bundle"
install -m 0644 "$math_source/Info.plist" "$math_bundle/Info.plist"
for font_resource in latinmodern-math.otf latinmodern-math.plist LICENSE GUST-FONT-LICENSE.txt; do
  install -m 0644 "$math_source/mathFonts.bundle/$font_resource" "$math_bundle/mathFonts.bundle/$font_resource"
done
install -m 0644 "$arm64_build_dir/checkouts/SwiftMath/LICENSE" "$math_bundle/SwiftMath-LICENSE.txt"

while IFS= read -r payload_file; do
  relative_path="${payload_file#"$stage_dir/"}"
  case "$relative_path" in
    "Applications/OS-1 CLODEX.app/Contents/MacOS/OS1App"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/os1"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/sync-owner-policy.py"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/OmarAGI.png"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/Codex.png"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/ClaudeCode.png"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/Constellation.png"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/SimulationGarden/index.html"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/SimulationGarden/manifest.json"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/SimulationGarden/THREE-LICENSE.txt"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/SimulationGarden/classic-reference.png"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/SimulationGarden/reference.json"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/SimulationGarden/classic-sprites.json"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/SimulationGarden/scv-body.png"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/SimulationGarden/scv-team.png"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/SimulationGarden/scv-spark.png"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/SimulationGarden/probe-body.png"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/SimulationGarden/probe-team.png"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/SimulationGarden/mineral-1.png"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/SimulationGarden/mineral-2.png"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/SimulationGarden/mineral-3.png"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/SimulationGarden/classic-terrain.png"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/SimulationGarden/classic-terrain.json"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/SimulationGarden/assets/"*.js|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/SimulationGarden/assets/"*.css|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/CodexDictationCapture.html"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/consumer-chatgpt-driver.mjs"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/local-router-config.template.json"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/local-controller-sources.json"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/local-controller-package.json"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/local-controller-package-lock.json"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/local-controller-NOTICES.txt"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/setup-os1-openclaw-local-router.py"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/provision-local-controller.py"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/provision-local-controller.sh"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/provision-local-controller.mjs"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/openclaw-os1-bridge/index.mjs"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/openclaw-os1-bridge/rcc-runtime.mjs"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/openclaw-os1-bridge/rcc-plugin.mjs"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/openclaw-os1-bridge/resource-usage.mjs"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/openclaw-os1-bridge/adaptive-plan-host.mjs"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/openclaw-os1-bridge/adaptive-routing-policy.mjs"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/openclaw-os1-bridge/joint-route-selector.mjs"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/openclaw-os1-bridge/local-plan-planner.mjs"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/openclaw-os1-bridge/local-plan-proposal.mjs"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/openclaw-os1-bridge/routing-outcome.mjs"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/openclaw-os1-bridge/routing-outcome-capture.mjs"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/openclaw-os1-bridge/frozen-route-artifacts.mjs"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/openclaw-os1-bridge/frozen-route-predictor.mjs"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/openclaw-os1-bridge/offline-route-calibration.mjs"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/openclaw-os1-bridge/frozen-route-evidence.mjs"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/openclaw-os1-bridge/calibrated-route-evidence.mjs"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/openclaw-os1-bridge/calibrated-route-predictor.mjs"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/openclaw-os1-bridge/openclaw.plugin.json"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/openclaw-os1-bridge/package.json"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/OmarAGI.icns"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/config.json"|\
    "Applications/OS-1 CLODEX.app/Contents/Info.plist"|\
    "Applications/OS-1 CLODEX.app/Contents/Helpers/OS-1 Checkout.app/Contents/MacOS/OS1Checkout"|\
    "Applications/OS-1 CLODEX.app/Contents/Helpers/OS-1 Checkout.app/Contents/Info.plist"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/SwiftMath_SwiftMath.bundle/Info.plist"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/SwiftMath_SwiftMath.bundle/SwiftMath-LICENSE.txt"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/SwiftMath_SwiftMath.bundle/mathFonts.bundle/latinmodern-math.otf"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/SwiftMath_SwiftMath.bundle/mathFonts.bundle/latinmodern-math.plist"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/SwiftMath_SwiftMath.bundle/mathFonts.bundle/LICENSE"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/SwiftMath_SwiftMath.bundle/mathFonts.bundle/GUST-FONT-LICENSE.txt"|\
    "usr/local/bin/os1"|\
    "Library/Application Support/OS-1/config.json") ;;
    *) echo "Refusing unexpected public payload file: $relative_path" >&2; exit 1 ;;
  esac
done < <(find "$stage_dir" \( -type f -o -type l \) -print | sort)

if find "$stage_dir" -type l -print -quit | grep -q .; then
  echo "Refusing symlinks in the public payload." >&2
  exit 1
fi
if find "$stage_dir" -print | grep -Eiq 'private-core|os1_local_core|darwin_routed_rcc|benchmark_priors|prompt_lineage|router_state|hinton_forward'; then
  echo "Refusing private route-core material in the public payload." >&2
  exit 1
fi

xattr -cr "$stage_dir"
# Build 449 (2026-11-06): a release build measured 36 min from its start to
# this step; the keychain unlocked at the start had relocked, and codesign
# sat for 1 h 40 min on a SecurityAgent prompt. Unlock right before signing.
if [[ -n "${signing_keychain:-}" ]]; then
  security unlock-keychain -p "$(cat "$keychain_password_file")" "$signing_keychain"
fi
# Under `set -u` an empty array expands to an unbound-variable error on the
# CI runner (no signing keychain), so guard the expansion.
codesign_options=(--force --sign "$codesign_identity" ${codesign_keychain_options[@]+"${codesign_keychain_options[@]}"} --options runtime)
if [[ "$release_mode" == "distribution" ]]; then
  codesign_options+=(--timestamp)
else
  codesign_options+=(--timestamp=none)
fi
codesign "${codesign_options[@]}" \
  --identifier com.omaragi.os1.runtime "$stage_dir/usr/local/bin/os1"
codesign "${codesign_options[@]}" \
  --identifier com.omaragi.os1.runtime.bundled \
  "$stage_dir/Applications/OS-1 CLODEX.app/Contents/Resources/os1"
# Inside-out: the nested helper is signed before the bundle that seals it.
codesign "${codesign_options[@]}" \
  --entitlements "$runtime_root/Resources/OS1Checkout.entitlements" \
  --identifier com.omaragi.os1.checkout "$checkout_app"
codesign "${codesign_options[@]}" \
  --entitlements "$runtime_root/Resources/OS1.entitlements" \
  --identifier com.omaragi.os1 "$stage_dir/Applications/OS-1 CLODEX.app"
codesign --verify --strict --verbose=2 "$stage_dir/usr/local/bin/os1"
codesign --verify --deep --strict --verbose=2 "$stage_dir/Applications/OS-1 CLODEX.app"
lipo -archs "$stage_dir/usr/local/bin/os1" | grep -Eq '(^| )(x86_64 arm64|arm64 x86_64)($| )'
lipo -archs "$stage_dir/Applications/OS-1 CLODEX.app/Contents/MacOS/OS1App" | grep -Eq '(^| )(x86_64 arm64|arm64 x86_64)($| )'
codesign --verify --strict --verbose=2 "$checkout_app"
lipo -archs "$checkout_app/Contents/MacOS/OS1Checkout" | grep -Eq '(^| )(x86_64 arm64|arm64 x86_64)($| )'
[[ "$(plutil -extract CFBundleShortVersionString raw -o - "$checkout_app/Contents/Info.plist")" == "$version" ]]
[[ "$(plutil -extract CFBundleIdentifier raw -o - "$checkout_app/Contents/Info.plist")" == "com.omaragi.os1.checkout" ]]
codesign -d --entitlements :- "$checkout_app" 2>/dev/null | grep -q 'com.apple.security.automation.apple-events' || {
  echo "OS-1 Checkout lacks the Apple Events entitlement." >&2; exit 1;
}
[[ "$(plutil -extract CFBundleShortVersionString raw -o - "$stage_dir/Applications/OS-1 CLODEX.app/Contents/Info.plist")" == "$version" ]]
runtime_version="$("$stage_dir/usr/local/bin/os1" version)"
bundle_build="$(plutil -extract CFBundleVersion raw -o - "$stage_dir/Applications/OS-1 CLODEX.app/Contents/Info.plist")"
[[ "$runtime_version" == "OS-1 Runtime $version ("*"build$bundle_build)" ]] || {
  echo "Runtime and application release identities differ; refuse packaging." >&2; exit 1;
}
[[ "$("$stage_dir/Applications/OS-1 CLODEX.app/Contents/Resources/os1" version)" == "$runtime_version" ]]
"$stage_dir/usr/local/bin/os1" self-test
# Stage 6b fix round 3 (S6-L65): the task-quality host self-tests are part of the release gate. The S6-L55 catalog
# projection checks run only there (rccLocalEffectsAdmissionSelfTest), and no earlier build ran the command. Its
# exit status and the number of checks that ran are both required (update the count together with the self-test).
task_quality_out="$("$stage_dir/usr/local/bin/os1" self-test-task-quality)"
task_quality_line="$(grep '^RCC hard local-effects admission: ' <<< "$task_quality_out" || true)"
[[ "$task_quality_line" == "RCC hard local-effects admission: 59 checks PASS;"* ]] || {
  echo "Task-quality host self-test ran an unexpected number of local-effects admission checks: ${task_quality_line:-no count line}" >&2; exit 1;
}
# Stage 6b fix round 3 (S6-L54): no check of the Claude pins host self-test can be skipped unseen. Its S6-L39
# silent-server check fails the self-test when the loopback listener cannot be opened, and the number of checks
# that ran is compared here (update it together with claudePinsHostSelfTest's expectedChecks).
pins_host_line="$("$stage_dir/usr/local/bin/os1" self-test-claude-pins | grep '^Claude pins host ' || true)"
[[ "$pins_host_line" == *": 41 checks OK" ]] || {
  echo "Claude pins host self-test ran an unexpected number of checks: ${pins_host_line:-no count line}" >&2; exit 1;
}
"$stage_dir/Applications/OS-1 CLODEX.app/Contents/MacOS/OS1App" --self-test
"$stage_dir/Applications/OS-1 CLODEX.app/Contents/MacOS/OS1App" --self-test-rcc-intent-ingress
"$stage_dir/Applications/OS-1 CLODEX.app/Contents/MacOS/OS1App" --self-test-sidebar-queue
"$stage_dir/Applications/OS-1 CLODEX.app/Contents/MacOS/OS1App" --self-test-queue-fork
"$stage_dir/Applications/OS-1 CLODEX.app/Contents/MacOS/OS1App" --self-test-composer
"$stage_dir/Applications/OS-1 CLODEX.app/Contents/MacOS/OS1App" --self-test-steering
"$checkout_app/Contents/MacOS/OS1Checkout" --self-test
python3 "$script_dir/test-os1-context-helper-dispatch.py" --binary "$arm64_build_dir/arm64-apple-macosx/release/OS1ContextTests"
"$arm64_build_dir/arm64-apple-macosx/release/OS1ContextTests"
OS1_CONTEXT_TEST_BUILD_ROOT="$arm64_build_dir/arm64-apple-macosx/release" python3 "$script_dir/test-os1-configured-input-wire.py"
OS1_CONTEXT_TEST_BUILD_ROOT="$arm64_build_dir/arm64-apple-macosx/release" python3 "$script_dir/test-claude-readonly-enforcement.py"
# Ship review 3 of 449: the standalone Gateway client fixture, the owner's correction end to end offline (the CLI's
# own argument parser -> the client's fixture path -> os1.rcc.correct -> the REAL plugin and Core -> the receipt check
# and owner-corrections.jsonl) and the Core public projection, on this release build's own objects.
OS1_CONTEXT_TEST_BUILD_ROOT="$arm64_build_dir/arm64-apple-macosx/release" python3 "$script_dir/test-rcc-gateway-client-fixture.py"
"$arm64_build_dir/arm64-apple-macosx/release/FrontierMonitorTests"
"$arm64_build_dir/arm64-apple-macosx/release/OS1HookSupportTests"
"$arm64_build_dir/arm64-apple-macosx/release/RetrievalRelevanceTests"
OS1_CONFIG="$stage_dir/Library/Application Support/OS-1/config.json" "$stage_dir/usr/local/bin/os1" fleet-self-test

COPYFILE_DISABLE=1 pkgbuild \
  --root "$stage_dir" \
  --component-plist "$runtime_root/InstallerComponents.plist" \
  --scripts "$runtime_root/InstallerScripts" \
  --identifier com.omaragi.os1 \
  --version "$version" \
  --install-location / \
  "$component_pkg"
productbuild --package "$component_pkg" "$unsigned_pkg"

if [[ "$release_mode" == "distribution" ]]; then
  productsign --sign "$installer_identity" "$unsigned_pkg" "$final_pkg"
  pkgutil --check-signature "$final_pkg"
  xcrun notarytool submit "$final_pkg" --keychain-profile "$notary_profile" --wait
  xcrun stapler staple "$final_pkg"
  xcrun stapler validate "$final_pkg"
  spctl --assess --type install --verbose=2 "$final_pkg"
else
  cp "$unsigned_pkg" "$final_pkg"
fi

payload_listing="$audit_dir/payload-files.txt"
pkgutil --payload-files "$final_pkg" > "$payload_listing"
grep -q 'usr/local/bin/os1' "$payload_listing"
grep -q 'Applications/OS-1 CLODEX.app' "$payload_listing"
if grep -Eiq 'private-core|os1_local_core|darwin_routed_rcc|benchmark_priors|prompt_lineage|router_state|hinton_forward' "$payload_listing"; then
  echo "Private route-core path found after packaging." >&2
  exit 1
fi

pkgutil --expand-full "$final_pkg" "$audit_dir/expanded"
expanded_payload="$audit_dir/expanded/OS-1-component.pkg/Payload"
for resource in index.mjs openclaw.plugin.json package.json rcc-runtime.mjs rcc-plugin.mjs resource-usage.mjs adaptive-plan-host.mjs adaptive-routing-policy.mjs joint-route-selector.mjs local-plan-planner.mjs local-plan-proposal.mjs routing-outcome.mjs routing-outcome-capture.mjs frozen-route-artifacts.mjs frozen-route-predictor.mjs offline-route-calibration.mjs frozen-route-evidence.mjs calibrated-route-evidence.mjs calibrated-route-predictor.mjs; do
  cmp "$runtime_root/Resources/openclaw-os1-bridge/$resource" \
      "$expanded_payload/Applications/OS-1 CLODEX.app/Contents/Resources/openclaw-os1-bridge/$resource" || {
    echo "Packaged controller bridge differs from source: $resource" >&2; exit 1;
  }
done
[[ "$(/usr/bin/xmllint --xpath 'count(/pkg-info/relocate/bundle)' "$audit_dir/expanded/OS-1-component.pkg/PackageInfo")" == "0" ]] || {
  echo "Refusing a relocatable application package." >&2; exit 1;
}
while IFS= read -r payload_file; do
  relative_path="${payload_file#"$expanded_payload/"}"
  case "$relative_path" in
    "Applications/OS-1 CLODEX.app/Contents/MacOS/OS1App"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/os1"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/sync-owner-policy.py"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/OmarAGI.png"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/Codex.png"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/ClaudeCode.png"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/Constellation.png"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/SimulationGarden/index.html"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/SimulationGarden/manifest.json"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/SimulationGarden/THREE-LICENSE.txt"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/SimulationGarden/classic-reference.png"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/SimulationGarden/reference.json"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/SimulationGarden/classic-sprites.json"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/SimulationGarden/scv-body.png"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/SimulationGarden/scv-team.png"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/SimulationGarden/scv-spark.png"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/SimulationGarden/probe-body.png"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/SimulationGarden/probe-team.png"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/SimulationGarden/mineral-1.png"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/SimulationGarden/mineral-2.png"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/SimulationGarden/mineral-3.png"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/SimulationGarden/classic-terrain.png"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/SimulationGarden/classic-terrain.json"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/SimulationGarden/assets/"*.js|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/SimulationGarden/assets/"*.css|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/CodexDictationCapture.html"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/consumer-chatgpt-driver.mjs"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/local-router-config.template.json"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/local-controller-sources.json"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/local-controller-package.json"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/local-controller-package-lock.json"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/local-controller-NOTICES.txt"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/setup-os1-openclaw-local-router.py"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/provision-local-controller.py"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/provision-local-controller.sh"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/provision-local-controller.mjs"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/openclaw-os1-bridge/index.mjs"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/openclaw-os1-bridge/rcc-runtime.mjs"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/openclaw-os1-bridge/rcc-plugin.mjs"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/openclaw-os1-bridge/resource-usage.mjs"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/openclaw-os1-bridge/adaptive-plan-host.mjs"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/openclaw-os1-bridge/adaptive-routing-policy.mjs"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/openclaw-os1-bridge/joint-route-selector.mjs"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/openclaw-os1-bridge/local-plan-planner.mjs"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/openclaw-os1-bridge/local-plan-proposal.mjs"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/openclaw-os1-bridge/routing-outcome.mjs"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/openclaw-os1-bridge/routing-outcome-capture.mjs"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/openclaw-os1-bridge/frozen-route-artifacts.mjs"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/openclaw-os1-bridge/frozen-route-predictor.mjs"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/openclaw-os1-bridge/offline-route-calibration.mjs"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/openclaw-os1-bridge/frozen-route-evidence.mjs"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/openclaw-os1-bridge/calibrated-route-evidence.mjs"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/openclaw-os1-bridge/calibrated-route-predictor.mjs"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/openclaw-os1-bridge/openclaw.plugin.json"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/openclaw-os1-bridge/package.json"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/OmarAGI.icns"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/config.json"|\
    "Applications/OS-1 CLODEX.app/Contents/Info.plist"|\
    "Applications/OS-1 CLODEX.app/Contents/Helpers/OS-1 Checkout.app/Contents/MacOS/OS1Checkout"|\
    "Applications/OS-1 CLODEX.app/Contents/Helpers/OS-1 Checkout.app/Contents/Info.plist"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/SwiftMath_SwiftMath.bundle/Info.plist"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/SwiftMath_SwiftMath.bundle/SwiftMath-LICENSE.txt"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/SwiftMath_SwiftMath.bundle/mathFonts.bundle/latinmodern-math.otf"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/SwiftMath_SwiftMath.bundle/mathFonts.bundle/latinmodern-math.plist"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/SwiftMath_SwiftMath.bundle/mathFonts.bundle/LICENSE"|\
    "Applications/OS-1 CLODEX.app/Contents/Resources/SwiftMath_SwiftMath.bundle/mathFonts.bundle/GUST-FONT-LICENSE.txt"|\
    "Applications/OS-1 CLODEX.app/Contents/_CodeSignature/CodeResources"|\
    "Applications/OS-1 CLODEX.app/Contents/Helpers/OS-1 Checkout.app/Contents/_CodeSignature/CodeResources"|\
    "usr/local/bin/os1"|\
    "Library/Application Support/OS-1/config.json") ;;
    *) echo "Refusing unexpected expanded payload file: $relative_path" >&2; exit 1 ;;
  esac
done < <(find "$expanded_payload" -type f -print | sort)
expanded_scripts="$audit_dir/expanded/OS-1-component.pkg/Scripts"
[[ "$(find "$expanded_scripts" -type f -print | wc -l | tr -d ' ')" == "1" ]]
[[ -f "$expanded_scripts/postinstall" ]]
# The exact public producing Git identity is release metadata, not a secret.
# Keep the canonical scanner intact; only this clean build's verified commit
# token receives a fingerprint exception. Other high-entropy values still fail.
readonly scan_policy="$audit_dir/source-bound-scan-policy.json"
python3 "$script_dir/generate-client-scan-policy.py" \
  "$repository_root/products/os1-route-core/security/client-artifact-scan-policy.json" \
  "$scan_policy" "$source_commit" "$source_input_clean" "$repository_root" "$expanded_payload"
OS1_CLIENT_SCAN_POLICY_PATH="$scan_policy" node "$repository_root/products/os1-route-core/scripts/client-artifact-scan.mjs" \
  "$audit_dir/expanded"

readonly package_sha256="$(shasum -a 256 "$final_pkg" | awk '{print $1}')"
readonly package_size="$(stat -f '%z' "$final_pkg")"
printf '{"version":"%s","object_key":"os1/releases/%s/OS-1-%s.pkg","sha256":"%s","size":%s,"minimum_macos":"13.0"}\n' \
  "$version" "$version" "$version" "$package_sha256" "$package_size" \
  > "$output_dir/latest.json"

# Exercise the exact beta installer before publishing a development artifact.
if [[ "$release_mode" == "development" ]]; then
  python3 "$runtime_root/scripts/test-beta-owner-policy.py" "$final_pkg" "$output_dir/latest.json"
fi

echo "Release package: $final_pkg"
echo "Release manifest: $output_dir/latest.json"
echo "Release mode: $release_mode"
echo "SHA-256: $package_sha256"
