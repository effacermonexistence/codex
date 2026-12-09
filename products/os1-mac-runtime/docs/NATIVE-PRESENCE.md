# Native Presence — two surfaces, one OS-1

The normal macOS app constructs one existing SessionStore after the installed app
identity and single-writer lease checks. Window Mode retains the professional
RootView, account UI, browser, task inspector, execution configuration, queue,
governance, and verification surfaces. An AppKit controller orders the **same**
window out/in; a presentation switch is not a store, task, selection or account
transition. A click on a history row is a separate explicit inspection action.

Transparent Mode keeps one small translucent command dock on top of ordinary
app windows without taking their focus. The approved O, text input, and mic
are together. Bottom right is the default; all four corners are selectable
from the dock or OS-1 Display menu and survive relaunch. The optional
left-side execution feed has its own bounded frame and yields to the dock
on small screens. The rest of the desktop is not inside an OS-1 window,
so no global click interceptor, Accessibility grant, Screen Recording,
or always-on polling was added. Each occupied rectangle remains interactive.
Click O to explicitly collapse to a corner O; Escape does not hide the dock.
The badge follows recording and
observed run states only. The overlay uses a contrast backing, opacity controls,
and system contrast/transparency preferences; it does not capture other apps'
pixels to guess a background. Window appearance and hints retain the approved
bundled OmarAGI.png, not new logo artwork.

Mode and compact preferences are local defaults. The shortcut Control-Command-O
uses the native system hotkey path; failure is visible in the Display menu.
In Window Mode, the left rail's Transparent button (above Simulation) switches
to the existing dock with its input visible. The dock's Window Mode button
returns to the same conversation and window.
App activation is requested only for explicit interaction. Screen changes use
window/display notifications and bounded placement. Full-screen exits and
screen/Space changes must not be interpreted as task end.

The dock mic starts dictation without a mode switch, even without a selected
conversation. Finish inserts the transcript into the current draft; Send can
finalize and submit once via the shared composer, and Cancel does neither.
The dock shows the actual authorizing/listening/transcribing state and cannot
collapse while recording or transcribing. Submit and Stop call the same
engine-facing SessionStore operations as Window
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
`OS1App --self-test-native-presence` checks content-free bounded event routing
and first-input conversation creation without dispatch or draft loss.
`--native-presence-acceptance` is DEBUG-only, requires a marked isolated HOME
and dedicated validation bundle, and permits only exact no-model arithmetic
through OS1Runner. Reproducible setup and observed pass/fail statuses are
recorded separately in the private acceptance handoff.
