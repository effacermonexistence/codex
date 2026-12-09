# Native Presence — two surfaces, one OS-1

The normal macOS app constructs one existing SessionStore after the installed app
identity and single-writer lease checks. Window Mode retains the professional
RootView, account UI, browser, task inspector, execution configuration, queue,
governance, and verification surfaces. An AppKit controller orders the **same**
window out/in; a presentation switch is not a store, task, selection or account
transition. A click on a history row is a separate explicit inspection action.

Transparent Mode creates three small borderless windows for the approved O, the
composer, and optional history. The rest of the desktop is not inside an OS-1
window, so no global click interceptor, Accessibility grant, Screen Recording,
or always-on polling was added. Each occupied rectangle remains interactive.
The O can collapse the other two windows. Its badge follows recording and
observed run states only. The overlay uses a contrast backing, opacity controls,
and system contrast/transparency preferences; it does not capture other apps'
pixels to guess a background. Window appearance and hints retain the approved
bundled OmarAGI.png, not new logo artwork.

Mode and compact preferences are local defaults. The shortcut Control-Command-O
uses the native system hotkey path; failure is visible in the Display menu.
App activation is requested only for explicit interaction. Screen changes use
window/display notifications and bounded placement. Full-screen exits and
screen/Space changes must not be interpreted as task end.

Submit and Stop call the same engine-facing SessionStore operations as Window
Mode. OS-1's one existing WKWebView is transferred between owned capture slots
only when the dictation controller is idle; it is never remounted mid-recording.
No new microphone dependency or transcription service. The existing explicit
voice command still uses its existing Codex dictation authorization. A visual
test is not proof of live microphone permission or speech transcription.

History is a bounded, content-free projection of actual transport events and
task lifecycle receipts. It labels requested/returned/failed tools distinctly;
output return is not verification, and a vanished busy badge is not success.
Prompt, tool payload, file paths, raw errors and hidden reasoning stay out of
the overlay. Full receipts and earlier history remain in Window Mode. The
overlay feed is recent per app lifetime, not a second conversation database.

## Development and landing
Baseline: 698feea77ec58967b34ed0b17fbc90e7fafe0106, Claude's then-current 8g
shipping source. Original branch and installation are not changed by this
branch. Review/rebase on the latest accepted native release before installing.
Do not merge any app/core/test version pins from the isolation snapshot.
Windows remains a future frontend over the same contracts, not a deliverable in
the macOS implementation.

Build from products/os1-mac-runtime with the existing Swift package:
`swift build --product OS1App`. The release owner should ship it through the
existing verified signed OS-1 installer, not copy this debug binary over live.
`OS1App --self-test-native-presence` checks content-free bounded event routing.
`--native-presence-acceptance` is DEBUG-only, requires a marked isolated HOME
and dedicated validation bundle, and permits only exact no-model arithmetic
through OS1Runner. Reproducible setup and observed pass/fail statuses are
recorded separately in the private acceptance handoff.
