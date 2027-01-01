# LuaLab 소스 및 REA 분석

## 확인 범위

| 대상 | 소스 고정점 | 정적 확인 결과 |
| --- | --- | --- |
| [Bench](https://github.com/ArunNGun/Bench/tree/8950a3b955492087345c4962e468bb00688a51f2) | `8950a3b955492087345c4962e468bb00688a51f2` | `src` 224개 파일을 목록화했다. 혈액검사 계산·항목 정의·검사표 가져오기를 담당하는 TypeScript 모듈 3개에서 타입을 제거한 뒤 REA가 구문 노드 2,308개를 방문했다. 세 모듈은 모두 파싱됐으며 전체 앱 의존 관계는 부분 분석이다. |
| [TestoSim](https://github.com/flight505/TestoSim/tree/b20f514bbe81a89365c05246d15609ca2c0d40e9) | `b20f514bbe81a89365c05246d15609ca2c0d40e9` | `TestoSim` 폴더 47개 파일을 목록화했다. REA의 참조 소스 분석은 Swift 관계를 추출하지 못했다. Swift 컴파일러로 Swift 파일 39개와 선언 238개를 별도 확인했다. 검사·시계열 모델 2개만 로컬 arm64 라이브러리로 컴파일했다. REA가 이 파일의 Mach-O 구조와 심볼 16개를 판독했다. |
| [SteroidCyclePlotter](https://github.com/Alex2269/SteroidCyclePlotter/tree/f3b24ac2d3c473055ccd9eff6b37bde38100a100) | `f3b24ac2d3c473055ccd9eff6b37bde38100a100` | 로컬 원본에서 `PharmacokineticCalculations.js`, `generateSeries.js`, `estersConfig.js` **3개 파일만** REA 6.7.0으로 정적 구문 분석했다. AST 노드 5,555개, 구문 실패 0개를 보고했다. 나머지 16개 파일과 앱 실행 경로는 검증하지 않았다. |

Bench와 TestoSim은 gh로 main을 얕은 체크아웃했다. REA는 로컬 npm 캐시의 rea-agents 6.7.0을 프로젝트 전용 폴더에 설치해 사용했다. SteroidCyclePlotter의 제한된 분석 원문은 `analysis/SteroidCyclePlotter-REA.json`(SHA-256 `c2015542951f57e2d837684af6d666a469af711388c5b144b6bbbea050de971a`)에 있다. 원본 앱은 실행하거나 설치하지 않았다. 정적 파싱 성공은 앱 동작·약동학 정확도·전체 소스의 검증이 아니다. 상용 바이너리나 iOS 배포판을 분석한 결과로 해석할 수도 없다.

## 분석이 제품에 반영된 부분

- Bench의 검사 결과에는 참조 하한과 상한이 개별로 저장된다. LuaLab은 검사표에 있는 참고 범위를 기록마다 유지하고 결과값, 날짜, 단위가 확인된 것만 비교한다. Bench 백업에서 가져올 때 모호한 항목과 충돌은 저장 전에 중지한다.
- TestoSim의 검사 모델에는 일시·결과·단위가 있고 그래프 모델에는 시간과 수치가 있다. 실측과 곡선을 구분하는 화면 구성을 참고했다. LuaLab은 실제 기록 화면에 검사값과 이전 기록 중앙값을 표시한다. 가상 화면에서만 두 곡선 및 관측점 보정을 구현했다.
- SteroidCyclePlotter에서는 성분별 날짜·양 기록과 JSON 백업이라는 공개 개념만 참고했다. LuaLab의 **사용 이력**은 직접 입력한 과거 사건을 성분별로 별도 정규화한 상대 곡선에 재생하고, 검사 기록과 별도 JSON으로 백업한다. 스택 시뮬레이터의 A/B는 같은 성분·모델 가정의 두 입력을 공통 계산 시점에서만 비교한다. 회복 화면은 저장된 검사 항목의 첫 관측일 또는 선택한 검사일을 기준으로 같은 이름·단위의 값만 산술 비교한다. 이 기능들은 개인 혈중농도, 회복 예정일, PCT 시작일 또는 성분 간 약효를 산출하지 않는다.
- Bench의 [MIT 고지](https://github.com/ArunNGun/Bench/blob/8950a3b955492087345c4962e468bb00688a51f2/LICENSE)는 별도 파일로 보존했다. TestoSim과 SteroidCyclePlotter 저장소에서는 재사용 라이선스를 확인하지 못했다. 두 원본의 코드·화면 자산을 LuaLab 실행 HTML이나 배포용 소스 ZIP에 포함하지 않았다. 원본 프로젝트의 약물 계산 엔진을 이식하지 않았다.

## 검증

로컬 앱에서 서로 다른 두 프로필이 포함된 가상 Bench 파일로 가져오기, 재가져오기 중복 차단, 신규 기록 입력·수정·새로고침 유지, 검사일 비교, JSON 3건 백업, 가상 관측점 보정을 확인했다. 이 검증은 브라우저에서 허용된 로컬 HTTP 환경에서 이루어졌다. 브라우저마다 파일로 직접 실행할 때의 저장소 지원이 다를 수 있다. 실제 개인 검사 데이터와 외부 서비스는 사용하지 않았다.

## 원자료

작업 폴더의 `analysis/`에 정적 분석 결과가 있다. `TestoSim-models.json`은 컴파일한 모델용 라이브러리의 구조, `TestoSim-symbols.json`은 REA 심볼 판독 결과, `TestoSim-declarations.json`은 Swift 선언 목록이다. `Bench-syntax.json`은 세 모듈의 분석 기록이다. `Bench-source.json`과 `TestoSim-source.json`은 해당 폴더의 목록이다. `SteroidCyclePlotter-REA.json`은 위 세 JavaScript 파일만 선택한 정적 분석 결과다. 출처와 재사용 범위는 `SOURCE-LEDGER.md`에, 별도 코드 검토 메모는 `review.md`에 기록했다.
