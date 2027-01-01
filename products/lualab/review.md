# 혈액검사 기록과 파일 호환성 검토

**Bench 백업에서 한 사람의 검사 기록만 골라 가져오는 방식을 권한다.** 저장 전에 원본 검사일과 단위를 확인할 수 있어야 한다. TestoSim의 기본 프로필에는 예시 검사값이 포함될 수 있다.

검토한 로컬 리비전은 Bench `8950a3b955492087345c4962e468bb00688a51f2`, TestoSim `b20f514bbe81a89365c05246d15609ca2c0d40e9`이다. 아래 경로는 LuaLab 기준이다. 소스만 읽었으며 두 앱의 실행 결과나 실제 사용자 백업은 확인하지 않았다.

## Bench

- **저장과 표시** — 검사마다 ID와 활성 프로필 ID를 부여한다. IndexedDB에 저장하고 화면에서는 선택한 사람의 기록을 거른다. 항목별로 유한한 값을 시간순으로 정렬해 점과 직선으로 표시한다. 변화량은 기록이 둘 이상일 때 최초값과 최신값을 비교한다. `originals/Bench/src/lib/store.ts:127-136,553-564,907-917,979-987`, `originals/Bench/src/lib/calc/labs.ts:95-130`, `originals/Bench/src/app/labs/page.tsx:252-309`
- **파일** — 설정의 `bench-export-YYYY-MM-DD.json`에는 여러 프로필과 검사 외 기록도 들어간다. `bench-doses-*.csv`는 투약 이력 전용이다. Bench 자체 복원은 여러 종류의 기존 기록을 한꺼번에 교체한다. `originals/Bench/src/app/settings/page.tsx:80-99`, `originals/Bench/src/lib/backup/download.ts:12-14,31-34`, `originals/Bench/src/lib/store.ts:807-834,859-866`
- **날짜와 단위의 한계** — PDF에서 항목별 첫 후보를 고르고 단위 불일치를 경고한다. 채혈일을 찾지 못하면 저장 시각을 쓴다. 저장 행에는 원문 단위와 경고가 남지 않으므로 백업만 보고 원본과 일치한다고 판단할 수 없다. `originals/Bench/src/lib/import/labreport.ts:255-272,292-309`, `originals/Bench/src/components/ImportPanel.tsx:90-102,455-490`

### 가져올 수 있는 범위

현재 형식은 최상위 `version: 9`, `profiles[]`, `activeProfileId`, `labs[]`를 포함한다. 각 검사 행에는 `id`, `profileId`, `at`(유닉스 밀리초), `markerId`, `value`가 있으며 `refLow`, `refHigh`, `lab`, `notes`는 선택 사항이다. `originals/Bench/src/lib/types.ts:1016-1031,1167-1177,1241`, `originals/Bench/src/app/labs/page.tsx:319-349`

단위는 `originals/Bench/src/lib/data/labs.ts:18-211`의 항목 정의에서 유추한다. 이 목록에 테스토스테론 항목은 없다.

| Bench 항목 ID | 예상 단위 |
|---|---|
| `igf1` | ng/mL |
| `hba1c`, `haematocrit` | % |
| `glucose-fasting`, `triglycerides`, `hdl`, `ldl`, `creatinine` | mg/dL |
| `insulin-fasting` | µIU/mL |
| `alt`, `ast`, `lipase` | U/L |
| `tsh` | mIU/L |

`bp-systolic`, `bp-diastolic`, `resting-hr`은 혈압과 맥박이므로 혈액검사 집계에서 분리한다.

## TestoSim

- **기록과 이전** — 검사 모델은 UUID, 일시, 값, 단위를 보관한다. 입력창의 메모는 이 모델에 전달되지 않는다. 프로토콜을 삭제하면 연결된 검사도 삭제되는 Core Data 관계가 설정돼 있다. 기존 UserDefaults JSON을 이전하는 코드는 확인했으나 검토한 Swift 소스에서는 검사 파일을 사용자가 직접 가져오거나 내보내는 경로를 찾지 못했다. `originals/TestoSim/TestoSim/Models/BloodworkModel.swift:3-14`, `originals/TestoSim/TestoSim/Views/AddBloodworkView.swift:19-29,73-85`, `originals/TestoSim/TestoSim/TestoSim.xcdatamodeld/TestoSim.xcdatamodel/contents:3-8,49`, `originals/TestoSim/TestoSim/ViewModels/AppDataStore.swift:58-77`
- **실측과 추정** — 보정 결과 화면은 검사값을 점으로, 두 종류의 추정을 점선과 실선으로 그린다. 일반 차트의 점은 선택 위치나 사건도 뜻한다. 보정 목록은 검체별 단위 대신 프로필 단위를 표시한다. 기본 프로필 생성 코드에는 조건부로 예시 검사가 추가된다. `originals/TestoSim/TestoSim/Views/CalibrationResultView.swift:63-106,181-191`, `originals/TestoSim/TestoSim/Views/TestosteroneChart.swift:52-87`, `originals/TestoSim/TestoSim/ViewModels/AppDataStore.swift:217-222,241-249`

## 한국어 오프라인 앱 구현 권고

1. **가져오기 전 확인** — 사용자가 선택한 프로필의 `labs`만 읽고 값·시각·참고범위를 검증한다. 알 수 없는 항목과 단위 불일치는 보류하고 사유별 건수를 보여 준다. 같은 출처·프로필·행 ID를 다시 읽을 때 값이 다르면 변경 내용을 먼저 제시한다.
2. **기록과 차트** — 검사일, 원래 단위, 검사기관, 해당 결과지의 참고범위, 메모와 출처를 행마다 보존한다. 같은 항목·단위끼리 날짜순으로 점을 찍는다. 예시·추정값은 실측 통계에서 제외한다. 측정하지 않은 날의 값이나 처방을 생성하지 않는다.
3. **백업과 복원** — 검사 기록을 독립적으로 저장한다. 기기 안에서 버전이 있는 JSON으로 백업하고, 다시 읽었을 때 건수·날짜·단위·값·메모가 유지되는지 확인한다. 표 공유용 CSV에는 단위와 출처를 열로 둔다.

**라이선스** — Bench의 MIT 문구에는 사본이나 상당 부분에 저작권 및 허가 고지를 포함하는 조건이 있다(`originals/Bench/LICENSE:1-13`). TestoSim의 추적 파일명과 `originals/TestoSim/README.md:1-158`에서는 별도 라이선스를 확인하지 못했다. 위 기능은 독립적으로 구현하고 원본 코드와 화면 자산은 복사하지 않는 편을 권한다.
