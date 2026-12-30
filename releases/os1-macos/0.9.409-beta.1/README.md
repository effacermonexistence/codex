## OS-1 for Mac · Build 475

**macOS 13+ · Apple Silicon + Intel · Terminal beta · Not notarized**

**한국어** · 대화 도중 위로 스크롤하면 읽던 위치를 유지합니다. 진행 카드 위에는 실제로 보고된 작업과 최근 도구 응답을 요약해 표시합니다. 이 설명을 위해 모델을 추가 호출하지 않습니다. 선택 기능인 시뮬레이션은 공개 빌드에서 제외했습니다.

**English** · Read earlier messages without snapping back to the bottom. The conversation now summarizes reported tool activity and quiet intervals without extra model calls. The optional simulation view is not included in this public build.

### 설치 / Install

Download **[OS-1-0.9.409-macOS-beta.zip](https://github.com/effacermonexistence/codex/releases/download/os1-v0.9.409-beta.1/OS-1-0.9.409-macOS-beta.zip)** under Assets. Don't use the automatically generated source archives.
아래 ZIP을 다운로드하고, ZIP이 있는 폴더에서 아래 명령을 실행하세요. 자동 생성된 소스 압축 파일은 설치본이 아닙니다.

Requires a fresh macOS user profile and Apple Command Line Tools (Python 3.9+, lipo). No admin privileges. No existing OS-1 installation or account data will be replaced. macOS may block this beta. If blocked, stop and wait for a notarized build.
새 설치 전용입니다. Apple 명령줄 도구가 필요합니다. Apple 미공증 베타이므로 macOS에서 차단하면 보안 설정을 변경하지 마세요.

```sh
(
  set -e
  zip='OS-1-0.9.409-macOS-beta.zip'
  echo 'b1c08fc2eccae67d92b44d10ddaac601cd9efe8d69eace29f6528ce3b6b3c70f  OS-1-0.9.409-macOS-beta.zip' | /usr/bin/shasum -a 256 -c -
  dest="$(/usr/bin/mktemp -d)"
  /usr/bin/ditto -x -k "$zip" "$dest"
  cd "$dest/OS-1-0.9.409-macOS-beta"
  /usr/bin/python3 -IB install.py --accept-local-beta
)
```

Open **OS-1 CLODEX** in **Home → Applications**. The first launch can download several GB for the local controller. For verification only, use `--verify-only` instead of `--accept-local-beta`.
설치 후 홈 → 응용 프로그램에서 OS-1 CLODEX를 여세요. 첫 실행 시 로컬 구성 요소를 수 GB 내려받을 수 있습니다.

**Hosted work is off by default.** It requires your provider sign-in, device registration and a separate, informed opt-in. Hosted requests send the active GitHub CLI bearer credential to the OS-1 service, not just to GitHub. That credential may grant private repository access. Task text, device ID and execution data can also be transmitted. Use a dedicated least-privilege account only. Read the included README before enabling hosted work.
외부 모델 작업은 기본적으로 꺼져 있습니다. 활성화하면 GitHub CLI 인증 토큰이 GitHub 외에 OS-1 게이트웨이에도 전송되고, 요청문·기기 ID·실행 정보가 전달될 수 있습니다. 별도 최소 권한 계정을 사용하고 동봉된 README의 내용을 먼저 확인하세요.

### Integrity

SHA-256: `b1c08fc2eccae67d92b44d10ddaac601cd9efe8d69eace29f6528ce3b6b3c70f`  
The release tag records distribution files. The public ZIP is the installable client, not a full build-source release. The default update channel is unchanged.
