# OS-1 CLODEX for Mac · 0.9.409 (475) · Public beta

**Apple 미공증 베타 / Not Apple-notarized.** 이 빌드는 세로 스크롤 동작을 조정한 공개 클라이언트입니다. / This client build includes vertical scrolling changes.
작업 중에는 대화창에서 도구 요청과 반환 상태를 확인할 수 있습니다. 실행 도구가 공개 설명을 제공하면 민감한 정보를 가린 뒤 함께 표시합니다. 이 진행 표시를 위해 모델을 추가로 호출하지 않습니다. 도구가 응답했다고 해서 작업이 끝난 것은 아닙니다.  
During a run, the conversation shows tool requests and returns, including redacted public descriptions when available. This display uses existing activity signals and makes no extra inference calls. A tool returning does not mean the task has finished.

- **한국어** · 새 macOS 사용자 계정에서만 설치하세요. macOS 13 이상, Apple Silicon 또는 Intel, Apple Command Line Tools(`/usr/bin/python3` 3.9 이상 및 `lipo`)가 필요합니다. macOS가 차단하면 멈추고 공증된 빌드를 요청하세요. Gatekeeper, 격리 속성, 권한, 신뢰 설정을 변경하지 마세요.
- **English** · Use a fresh macOS user account. Requires macOS 13+, Apple Silicon or Intel, and Apple Command Line Tools with `/usr/bin/python3` 3.9+ and `lipo`. If macOS blocks this beta, stop and request a notarized build. Do not change Gatekeeper, quarantine, permissions or trust settings.

## 1. 다운로드 검증 / Verify the download

ZIP을 받은 폴더에서 SHA-256을 확인하고 신뢰하는 별도 경로로 확인한 릴리스 해시와 대조하세요. 불일치하면 중단하세요.  
In Terminal, change to the download folder. Compare the printed SHA-256 with the independently trusted release digest. Stop on any mismatch.

```sh
shasum -a 256 OS-1-0.9.409-macOS-beta.zip
```

일치할 때만 새 폴더에 압축을 풀고 `install.py`가 있는 폴더에서 검증합니다. 시스템 설치기로 내부 패키지를 열지 마세요.  
Only after a match, extract into a new folder. From the folder containing `install.py`, verify without installing. Do not run the inner package through the system installer.

```sh
/usr/bin/python3 -IB install.py --verify-only
```

## 2. 이 사용자에게만 설치 / Install for this user

검증 성공 후 로컬 베타 설치에 동의하는 경우에만 아래 명령을 실행하세요. **sudo 금지.**  
Only after verification succeeds, run this if you accept the local beta. **Do not use sudo.**

```sh
/usr/bin/python3 -IB install.py --accept-local-beta
"$HOME/.local/bin/os1" --version
"$HOME/.local/bin/os1" gateway-state
```

설치 대상 / Installed files:

- `~/Applications/OS-1 CLODEX.app`
- `~/.local/bin/os1`
- `~/.local/bin/config.json`

설치기는 기존 대상, 심볼릭 링크 또는 기존 OS-1 사용자 상태를 발견하면 중단합니다. 파일을 지우지 말고 새 계정이나 별도 업데이트 절차를 사용하세요. 설치 시 로그인, 셸 설정 변경, 패키지 스크립트 실행, Fleet 설정, 브라우저 조작, 앱 실행은 하지 않습니다.  
The installer refuses existing targets, symlinks and known OS-1 user state. Do not delete existing files to force installation. Use a fresh account or obtain upgrade instructions. Installation does not sign you in, edit shell profiles, execute package scripts, configure Fleet, automate a browser or launch the app.

## 3. 첫 실행 / First launch

Finder의 **홈 → 응용 프로그램**에서 OS-1 CLODEX를 여세요. 설치 성공은 앱 실행 승인이나 라우터 준비를 뜻하지 않습니다. 첫 실행은 **오프라인이 아닙니다**. Node.js, OpenClaw, Ollama와 Qwen 3.5 4B 모델(모델만 약 3.3 GB)을 준비합니다. 로컬 11434 포트에 호환되지 않는 서비스가 있으면 중단될 수 있습니다.  
Open **Home → Applications → OS-1 CLODEX** in Finder, subject to macOS approval. First launch is **not offline**: allow several GB for the managed Node.js runtime, OpenClaw, Ollama and Qwen 3.5 4B (~3.3 GB for the model alone). An incompatible service on local port 11434 can block setup. The optional Simulation view is not included in this public build.

다운로드 후 모델 호출 없이 로컬 라우터를 확인합니다. / After setup, check the local controller without submitting a model request:

```sh
"$HOME/.local/bin/os1" rcc-warmup
```

`"ready":true`는 로컬 라우터 준비 상태입니다. 외부 모델 실행과 로그인은 별도입니다.  
`"ready":true` confirms local controller readiness only, not provider login or hosted execution.

## 4. 외부 모델 사용 · 선택 사항 / Optional hosted mode

**기본값은 `disabled`입니다. 로컬 설치 동의와 게이트웨이 이용 동의는 별개입니다.**  
**Default: `disabled`. Installing the beta does not opt you into the gateway.**

게이트웨이 / Gateway: `https://os1-route-gateway.omar-git-r2-backup.workers.dev`

**주의:** 등록 및 외부 작업 시 활성 GitHub CLI의 인증 토큰이 GitHub뿐 아니라 위 OS-1 서비스에도 전달됩니다. 이 토큰은 본인 확인을 넘어 비공개 저장소 접근·쓰기 등 광범위한 권한을 가질 수 있습니다. **최소 권한 전용 계정만 사용하세요.** 작업 텍스트·기기 ID·실행 데이터도 전송될 수 있습니다. 동의는 이후 작업과 활성 계정 변경에도 적용됩니다. 이 정보 제공에 동의하지 않으면 아래 단계를 건너뛰세요.

**Warning:** Registration and hosted tasks send the active GitHub CLI bearer token to the OS-1 service above, **not just GitHub**. That token may carry broad privileges beyond identification, including private repository access or write permissions. **Use only a dedicated least-privilege account.** Task text, device ID and execution data may also be transmitted. Consent covers future tasks and changes of active account. If you do not accept these transfers, skip this section.

1. GitHub CLI와 이용할 제공자 CLI(Codex 또는 Claude Code)를 공식 배포처에서 별도로 설치하고 이 Mac에서 각 계정에 로그인하세요. 토큰을 복사하거나 공유하지 마세요. / Separately install GitHub CLI and your chosen provider CLI (Codex or Claude Code) from their official sources. Sign in on this Mac. Do not copy or share credentials.

   ```sh
   gh auth login --hostname github.com --web
   gh auth status --hostname github.com
   ```

   제공자 하나 선택 / Choose one: `codex login` or `claude auth login`.

2. 대화형 Terminal에서 안내를 읽고 동의할 때만 `ENABLE`을 입력하세요. Return만 누르면 기존 설정이 유지됩니다. / In an interactive Terminal, read the prompt. Type `ENABLE` only to opt in. Return alone leaves the current setting unchanged.

   ```sh
   "$HOME/.local/bin/os1" enable-gateway
   "$HOME/.local/bin/os1" gateway-state
   ```

3. `enabled`를 확인하고 전용 계정이 활성 상태인 경우에만 등록하세요. / Only if the state is `enabled` and the dedicated account is active, register the device:

   ```sh
   "$HOME/.local/bin/os1" register
   ```

   전체 진단 `"$HOME/.local/bin/os1" doctor`에는 GitHub CLI와 **두 제공자 CLI 모두** 필요합니다. / The full `"$HOME/.local/bin/os1" doctor` check expects GitHub CLI and **both provider CLIs**, even if you use only one.

4. 새 요청의 게이트웨이 이용을 끄려면 아래 명령을 실행하고 진행 중인 세션은 앱을 종료해 닫으세요. 이 동작은 이미 전송된 데이터를 회수하거나 GitHub 토큰을 폐기하지 않습니다. / To disable the gateway for new requests, run the commands below and quit OS-1 to close active sessions. This does not recall previously sent data or revoke your GitHub token.

   ```sh
   "$HOME/.local/bin/os1" disable-gateway
   "$HOME/.local/bin/os1" gateway-state
   ```
