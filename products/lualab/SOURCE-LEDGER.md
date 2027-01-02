# LuaLab 기능 출처와 재사용 범위

확인일: 2026-12-31, 저장소 라이선스·HEAD 재확인 2027-01-02. 이 문서는 공개된 기능 설명과 로컬 정적 분석의 범위를 기록한다. 공개 사이트의 자체 성능·위험 점수·AI 정확도 주장은 독립 검증 결과가 아니다.

| 자료 | 확인한 소스와 권한 | LuaLab에서 다루는 아이디어 |
| --- | --- | --- |
| [Bench](https://github.com/ArunNGun/Bench) | 공개 저장소 `8950a3b955492087345c4962e468bb00688a51f2`, [MIT](https://github.com/ArunNGun/Bench/blob/8950a3b955492087345c4962e468bb00688a51f2/LICENSE). 기존 `Bench-LICENSE.txt`에 고지 보존. | 검사 결과의 날짜·단위·검사표 참고범위, 같은 단위의 추세, 기록 파일 가져오기. 여러 계획의 일정·성분 겹침을 표시한다는 공개 기능 개념도 검토했다. |
| [TestoSim](https://github.com/flight505/TestoSim) | 공개 저장소 `b20f514bbe81a89365c05246d15609ca2c0d40e9`. 저장소에서 재사용 라이선스를 확인하지 못함. | 실측 검사와 모델 곡선의 분리, 여러 성분을 단계에 입력하는 공개 기능 개념. 소스·화면 자산은 LuaLab에 복사하지 않음. |
| [SteroidCyclePlotter](https://github.com/Alex2269/SteroidCyclePlotter) | 공개 저장소 `f3b24ac2d3c473055ccd9eff6b37bde38100a100`. 저장소에서 재사용 라이선스를 확인하지 못함. | 성분별 시작 시점·기간·입력량, 분리된 그래프와 JSON 이전이라는 공개 기능 개념. 코드는 이식하지 않음. |
| [SteroidPlotter FAQ](https://steroidplotter.com/faqs) | 공개 설명만 확인. 공식 소스/재사용 라이선스는 확인되지 않았고 사이트에 저작권 표시가 있음. | 최고점 도달 시간의 중요성, 상대 곡선과 개인 혈중농도의 차이. |
| [Anabolix.io](https://anabolix.io/) | 공개 제품 설명만 확인. 재사용 가능한 코드와 라이선스를 확인하지 못함. | 실제 검사 추세와 개인의 과거 기준선 비교, 입력된 사용 이력과 검사일의 맥락. |
| [SuperTrop](https://www.troponiniq.com/coaching) | 공개 서비스 설명만 확인. 구독형 코칭의 내부 모델·지식베이스 소스는 확인되지 않음. 개발 계획에 놓인 기능은 현재 기능으로 취급하지 않음. | 현재 LuaLab에 AI 코치나 지식베이스를 복제했다고 주장하지 않음. |
| [BuildMyCycle](https://buildmycycle.com/) | 공개 제품 설명만 확인. 자체 성분 점수·위험 등급의 원자료/검증/재사용 권한을 확인하지 못함. | 사용자가 입력한 계획의 산술 점검과 중복·누락 항목 확인. 사이트 고유 점수는 복제하지 않음. |
| [Blood Buddy](https://mybloodbuddy.com/performance/) | 공개 제품 설명만 확인. 내부 코드/위험 규칙의 재사용 권한을 확인하지 못함. | 실제 사용 기록과 혈액검사 날짜를 별도로 표시하는 타임라인. 특정 검사 결과의 약물 원인을 추정하지 않음. |

## v08 공개 소스 기능 대조

- Bench의 [계획 화면](originals/Bench/src/app/plan/page.tsx#L87)은 여러 프로토콜 입력과 향후 일정 표시를 구현하고, [겹침 검사](originals/Bench/src/lib/calc/stack.ts#L363)는 활성 표시가 있는 계획에서 같은 성분·기전·혼합 성분의 일부 규칙을 확인한다. 활성 표시가 실제 달력 기간의 겹침이나 모든 약물 상호작용을 증명하지는 않는다. [PCT 계산](originals/Bench/src/lib/calc/pct.ts#L72)은 기록된 마지막 사용과 반감기 가정으로 모델 잔류 시점을 구한다. 이것은 관측된 내인성 회복이나 검증된 개인별 시작일이 아니다.
- TestoSim의 [단계 모델](originals/TestoSim/TestoSim/Models/CycleModel.swift#L26)은 단계마다 여러 성분·혼합제를 담고 [곡선 시뮬레이션](originals/TestoSim/TestoSim/ViewModels/AppDataStore.swift#L1094)에 연결된다. 하지만 [단계 타임라인 화면](originals/TestoSim/TestoSim/Views/CyclePlannerView.swift#L379)은 placeholder다. 정적 코드상 단계 종료 시점은 생성된 프로토콜의 종료 조건에 반영되지 않는다. [회복 문구](originals/TestoSim/TestoSim/ViewModels/AIInsightsGenerator.swift#L421)는 기간에 따른 일반 문구이며 개인별 PCT 검증이 아니다.
- SteroidCyclePlotter는 [여러 성분 입력](originals/SteroidCyclePlotter/SteroidCyclePlotter-1.0.0/script.js#L1420), [분리·합산 곡선](originals/SteroidCyclePlotter/SteroidCyclePlotter-1.0.0/generateSeries.js#L82), [JSON 가져오기·내보내기](originals/SteroidCyclePlotter/SteroidCyclePlotter-1.0.0/script.js#L1622)를 구현한다. PCT 이름의 항목도 그래프에 배치할 뿐 회복 판단을 하지 않는다. 알려진 성분의 일부 PK 필드는 내보낼 때 빠지고 가져오는 시점의 설정 파일 값으로 다시 채워지므로 그 JSON이 과거 입력 모델의 정확한 보존을 보장하지 않는다. README의 정확도 표현은 임상 검증 결과가 아니다.
- 이 공개 UI들의 단계 입력·그래프 구현은 **개인별 임상 최적화 검증**과 별개다. LuaLab v08의 [검사 맥락](src/plan-evidence.js)은 사용자의 동일인 확인 뒤에만 저장된 로컬 입력값을 기준일·기록 이름·단위별로 표시한다. [단계 계획](src/plan-timeline.js)은 사용자가 입력한 주차와 사건 횟수만 상대 일수 및 별도 곡선으로 펼치며, 같은 성분의 겹친 주차를 거절한다. 허용한 계획 필드는 JSON에서 그대로 왕복한다. 두 모듈 모두 임상 위험·최적성·인과관계나 PCT 결정을 산출하지 않는다.

## 정적 분석의 정확한 범위

- 기존 `REA-검토.md`에는 Bench 3개 TypeScript 모듈과 TestoSim Swift 모델의 부분 정적 분석이 기록돼 있다.
- SteroidCyclePlotter의 로컬 원본은 `originals/SteroidCyclePlotter`에 고정했다. REA 6.7.0으로 `PharmacokineticCalculations.js`, `generateSeries.js`, `estersConfig.js`의 **세 파일만** 구문 분석했다. 증거 `analysis/SteroidCyclePlotter-REA.json` SHA-256 `c2015542951f57e2d837684af6d666a469af711388c5b144b6bbbea050de971a`는 JS 3개, AST 노드 5,555개, 구문 실패 0개를 보고한다. 나머지 16개 파일과 실행 경로는 이 결과로 검증되지 않았다. 원본 앱은 실행하거나 설치하지 않았다.
- 위 소스 사본과 정적 분석 증거는 개발 작업 폴더에만 둔다. LuaLab 실행 HTML이나 배포용 소스 ZIP에 라이선스 미확인 원본 코드·자산을 포함하지 않는다.

## 모델의 경계

Bench가 [약물 잔류량으로 계산한 시점](https://github.com/ArunNGun/Bench/blob/main/src/lib/calc/pct.ts)을 `earliestStart`라고 부르는 것은 내인성 호르몬 회복의 관측 증거가 아니다. LuaLab의 상대 노출 지수는 각 성분의 100 mg 입력을 개별적으로 정규화한 모델값이며 실제 혈중농도, 성분 간 약효, 개인의 안전성 또는 PCT 시작일을 산출하지 않는다.

## 2027-01-02 원본 재확인과 실제 편입

GitHub API의 현재 `main` SHA가 위 세 로컬 고정본과 각각 일치했다. 라이선스 메타데이터는 Bench만 `MIT`였고 TestoSim·SteroidCyclePlotter는 확인된 라이선스가 없었다. 나머지 다섯 서비스는 공개 제품 설명을 읽었으나 내부 생성 코드나 재사용 허가가 확인되지 않았다. 따라서 여덟 서비스가 같은 근거 수준의 공개 알고리즘을 제공하는 것은 아니다.

Bench의 `pct.ts`는 마지막 비건너뛴 사용과 등록 반감기에서 3% 단일 용량 잔류 표식을 계산하고, 미확인 반감기면 날짜를 거부한다. 그 파일은 일부 약물 템플릿이 **다른 적응증에서 가져왔거나 커뮤니티 관행**이며 자체 사용 상황에서 검증된 치료가 아니라고 명시한다. LuaLab `src/model-tail.js`는 이 중 수학적 잔류 관례만 독립 구현해 사용자가 입력한 가상의 계획에 적용한다. 모델 가정의 출처는 `user_entered_unverified`이며 PCT 시작일·회복일·처방은 출력하지 않는다. 이 코드는 Bench 원문의 복사가 아니다. 저작권 고지는 기존 `Bench-LICENSE.txt`에 보존한다.
