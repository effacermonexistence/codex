#!/usr/bin/env python3
"""Structural gate: only an explicit owner action may bring a backend window forward.

Automatic routing, reconnection and progress/health polling run while the owner
is using another application. Measured 2026-09-20 with Codex Desktop already
running, `/usr/bin/open -g -b com.openai.codex` exited 0 and still moved the
foreground onto Codex: `open -b` delivers a reopen Apple Event and Desktop
answers it by showing and focusing its window, while `-g` only suppresses
`open`'s own activation. Automatic paths therefore must not call it at all.

This is source-level; it runs no model, opens no application and changes no
foreground. `scripts/observe-execution-focus.swift` and
`scripts/verify-focus-ownership.swift` cover the observable side separately.
"""
import re
import sys
from pathlib import Path

root = Path(__file__).resolve().parents[1]
app = (root / 'Sources/OS1App/OS1App.swift').read_text()
browser = (root / 'Sources/OS1App/BrowserPanel.swift').read_text()
main = (root / 'Sources/OS1/main.swift').read_text()
transport = (root / 'Sources/OS1/CodexDesktopTransport.swift').read_text()
policy = (root / 'Sources/OS1Context/BackendWindowFocus.swift').read_text()
swift_sources = {
    path.relative_to(root).as_posix(): path.read_text()
    for path in sorted((root / 'Sources').rglob('*.swift'))
}
checks = 0


def check(value, message):
    global checks
    assert value, message
    checks += 1


# 1. The policy itself: exactly one foreground-eligible intent.
check('case explicitUserReveal = "explicit_user_reveal"' in policy, 'explicit reveal intent')
check('case automaticBackendWork = "automatic_backend_work"' in policy, 'automatic work intent')
check('intent == .explicitUserReveal' in policy, 'only an explicit reveal may activate a backend window')
check('public static let backgroundLaunchOptions = ["-g", "-b"]' in policy, 'background launch options are pinned')

# 2. The transport never reopens a running owner.
check('launch: BackendWindowFocus.DesktopLaunch,' in transport,
      'ensureRunning takes the typed launch decision from the caller')
check('guard launch == .useRunningOwner else {' in transport,
      'missing Desktop owner is refused before dispatch')
check('try launcher(' not in transport and 'try process.run()' not in transport,
      'automatic transport has no GUI launch side effects')
check('/usr/bin/open' not in transport,
      'automatic transport cannot invoke LaunchServices')
check('codex://threads/' not in transport, 'the transport never sends an activating thread URL')

# 3. The single automatic caller passes the policy decision.
check('launch: BackendWindowFocus.desktopLaunch(isRunning: codexDesktopIsRunning())' in main,
      'automatic Codex routing asks the focus policy before launching')
# Every call site must state a launch decision; none may default to launching.
ensure_calls = re.findall(r'CodexDesktopTransport\.ensureRunning\([^)]*\)', main, re.S)
check(len(ensure_calls) >= 1, 'the Desktop routing path still ensures an owner')
for call in ensure_calls:
    check('launch:' in call, f'ensureRunning call without an explicit launch decision: {call}')
check(sum('BackendWindowFocus.desktopLaunch' in call for call in ensure_calls) == 1,
      'exactly one routing call derives its launch decision from the focus policy')

# 4. Both native reveals are gated on the same policy, not on an ad-hoc mode test.
check(main.count('guard BackendWindowFocus.mayActivateBackendWindow(mode.focusIntent) else {') == 2,
      'Codex and Claude reveal both gate on the focus policy')
check('self == .always ? .explicitUserReveal : .automaticBackendWork' in main,
      'only --desktop-reveal always counts as an explicit reveal')
check('"--desktop-reveal", "background",' in app, 'the app routes with record-only desktop visibility')

# 5. Ordinary app/backends may never pin themselves. The owner's explicit
# Transparent Mode is a separate projection onto bounded, nonactivating
# AppKit panels; constrain each of its reviewed calls to the exact role.
presence_path = 'Sources/OS1App/NativePresencePanels.swift'
presence = swift_sources[presence_path]
focus_exceptions = {}
for start, end, lines in (
    ('private func showStandardWindow()', 'private func reconcileAfterWindowEvent()', (
        'if #available(macOS 14.0, *) { NSApp.activate() }',
        'else { NSApp.activate(ignoringOtherApps: true) }',
    )),
    ('private final class NativePresenceIsland: NSPanel', 'private final class NativePresenceHostingView', (
        'hidesOnDeactivate = false',
        'level = .floating',
    )),
    ('func place(_ panel: NSPanel', 'func orderOut()', (
        'if !panel.isVisible { panel.orderFrontRegardless() }',
    )),
):
    lo = presence.index(start)
    hi = presence.index(end, lo)
    for line in lines:
        matches = [i for i, text in enumerate(presence.splitlines())
                   if text.strip() == line]
        check(len(matches) == 1 and any(text.strip() == line for text in presence[lo:hi].splitlines()),
              f'Native Presence focus exception escaped its reviewed scope: {line}')
        focus_exceptions[matches[0]] = line
check('styleMask: [.borderless, .nonactivatingPanel]' in presence
      and 'override var canBecomeMain: Bool { false }' in presence
      and 'guard let frame else {' in presence and 'orderOut(nil)' in presence,
      'transparent presence is a bounded nonactivating panel, not ordinary window pinning')
check(all(token not in presence for token in ('NSWorkspace', 'Process(', 'CodexDesktopTransport', '/usr/bin/open')),
      'presentation-only focus exceptions cannot be used to open backends')
for forbidden in ['activateIgnoringOtherApps', 'orderFrontRegardless', 'NSApp.activate',
                  'NSApplication.shared.activate', 'NSWindow.Level', '.floatingPanel',
                  'level = .floating', 'hidesOnDeactivate']:
    for name, source in swift_sources.items():
        if name == presence_path:
            source = '\n'.join(line for i, line in enumerate(source.splitlines()) if i not in focus_exceptions)
        check(forbidden not in source, f'{name} must not pin a window above other apps ({forbidden})')

# 6. Every call that can bring an application forward is a known, explicit site.
# A new one changes this list and has to be reviewed against the policy above.
allowed = {
    'Sources/OS1App/BackendAccountsPanel.swift': {
        # Explicit owner-pressed installation guide, never discovery/login
        # polling or backend routing. Opens documentation, not a backend app.
        'if let text = connection?.installURL, let url = URL(string: text) { NSWorkspace.shared.open(url) }',
    },
    'Sources/OS1App/BrowserPanel.swift': {
        'Button { if let url = BrowserNavigation.url(page.address) { NSWorkspace.shared.open(url) } }',
    },
    'Sources/OS1App/OS1App.swift': {
        # Self-test of the explicit rails; the opener is a recording stub.
        'store.openInCodexDesktop()',
        'store.openInClaudeDesktop()',
        # Default opener, reached only from openLinkedNativeSession.
        'nativeSessionOpener: @escaping NativeSessionOpener = { NSWorkspace.shared.open($0) }',
        'func openInCodexDesktop() {',
        'func openInClaudeDesktop() {',
        # Owner-pressed controls.
        'if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders") { NSWorkspace.shared.open(url) }',
        'if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") { NSWorkspace.shared.open(url) }',
        'Button(os1Tr("설치된 OS-1 앱 표시", "Reveal installed OS-1 app")) { NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL]) }',
        'if provider == .claude { store.openInClaudeDesktop() }',
        'else { store.openInCodexDesktop() }',
        'NSWorkspace.shared.open(latest.sourceURL)',
        'Button("Open in Codex Desktop") { store.openInCodexDesktop() }',
        'Button("Open in Claude Desktop") { store.openInClaudeDesktop() }',
    },
    'Sources/OS1/CodexDesktopTransport.swift': {
        'URL(fileURLWithPath: "/usr/bin/open"),',
    },
    # OS-1 Checkout helper on a purchase turn, one LaunchServices call: the
    # launch is `open -g -j` (hidden, its own responsible process, build 303);
    # bringHelperForward opens it in front only for a macOS panel the owner
    # must answer (Automation alert, Touch ID), pinned in section 9 (build 306).
    'Sources/OS1Context/BrowserCheckoutClient.swift': {
        'process.executableURL = URL(fileURLWithPath: "/usr/bin/open")',
    },
    'Sources/OS1/main.swift': {
        # revealInCodexDesktop / revealInClaudeDesktop: explicit reveal only.
        'let result = try commandOutput("/usr/bin/open", [url], timeout: 15)',
        '"/usr/bin/open",',
        # Self-test assertion for the injected cold-start launcher.
        'automaticLaunches[0].0.path == "/usr/bin/open",',
        # ChatGPT handoff: only `--provider chatgpt`, i.e. the owner picked the
        # ChatGPT tile; automatic routing has no ChatGPT route (build 275).
        'let opened = try? commandOutput("/usr/bin/open", ["-b", ChatGPTHandoff.bundleIdentifier], timeout: 20)',
    },
}
pattern = re.compile(r'NSWorkspace\.shared\.open\(|NSWorkspace\.shared\.activateFileViewerSelecting|'
                     r'/usr/bin/open|openInCodexDesktop\(\)|openInClaudeDesktop\(\)')
for relative, text in swift_sources.items():
    permitted = allowed.get(relative, set())
    for number, line in enumerate(text.splitlines(), start=1):
        stripped = line.strip()
        if not pattern.search(stripped) or stripped.startswith('//') or stripped.startswith('///'):
            continue
        assert stripped in permitted, f'unreviewed foreground call {relative}:{number}: {stripped}'
        checks += 1

# 7. The one intentional foreground change that is not a backend window: the
# official Claude sign-in dialog. It is an owner-blocking credential prompt
# reached only after a real authentication failure, and only that launcher may
# activate. Keeping it pinned here stops the pattern from spreading.
check(main.count('tell me to activate') == 1,
      'exactly one activating dialog is allowed, the official Claude sign-in')
check('claude auth login' in main[:main.index('tell me to activate')],
      'the activating dialog belongs to the official sign-in flow')

# 8. The explicit reveals stay reachable, so the owner can still open a backend.
check('func revealInCodexDesktop(threadID: String) throws {' in main, 'explicit Codex reveal preserved')
check('func revealInClaudeDesktop(' in main, 'explicit Claude reveal preserved')
check('Button("Open in Codex Desktop") { store.openInCodexDesktop() }' in app, 'owner control preserved')
check('Button("Open in Claude Desktop") { store.openInClaudeDesktop() }' in app, 'owner control preserved')

# 9. The checkout helper comes forward only while the owner must answer a
# macOS panel: macOS shows the Automation alert and the Touch ID panel only for
# the app in front. One call site, behind needsOwnerAttention (request_approval,
# or a browser's open before its Automation answer); the helper hides again.
mcp = swift_sources['Sources/OS1/BrowserMCP.swift']
helper = swift_sources['Sources/OS1Checkout/main.swift']
client = swift_sources['Sources/OS1Context/BrowserCheckoutClient.swift']
check(sum(source.count('bringHelperForward()') for name, source in swift_sources.items()
          if name != 'Sources/OS1Context/BrowserCheckoutClient.swift') == 1,
      'the checkout helper is brought forward from exactly one call site')
check('if needsOwnerAttention(op: request.op' in mcp and 'CheckoutBrokerClient.bringHelperForward()' in mcp,
      'the one call site is gated on the owner having to answer a panel')
check(client.count('/usr/bin/open') == 1, 'the checkout client has one LaunchServices call')
check('NSApp.hide(nil)' in helper and helper.count('stepBack()') >= 3,
      'the helper gives the front back after each panel')

print(f'Backend window focus: {checks} structural checks PASS '
      '(running owner never reopened, reveal gated on explicit intent, no ordinary or backend window pinning; bounded nonactivating dock, '
      'no unreviewed foreground call)')
sys.exit(0)
