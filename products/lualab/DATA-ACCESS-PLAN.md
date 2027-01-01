# LuaLab 개인별 결과 모델: 자료 확보와 검증

상태: **외부 원자료 0건, 독립 외부 검증 모델 0개, 개인별 약물 스택·PCT 최적화 미구현** (2027-01-01 확인). 이 문서는 연구자료 접근을 준비하는 작업 계획이다. 자료가 제공되거나 사용권을 얻었다는 뜻이 아니다.

## 우선 확인할 자료

| 연구 | 확인된 접근 경로 | 현재 확인된 결과 범위 |
| --- | --- | --- |
| [HAARLEM 생식기능 추적](https://doi.org/10.1093/humrep/deaa366) | 논문은 원자료를 교신저자에게 요청하도록 안내한다. | 중단 후 호르몬·정자 수. 사용자가 택한 PCT의 인과 효과나 개인별 시작일은 검증하지 못한다. |
| [HAARLEM 심장 초음파](https://doi.org/10.3389/frph.2021.732318) | 논문은 원자료를 저자에게 요청할 수 있다고 적는다. | 사용 전후 심장 구조·기능, 일부 노출 연관성. 근성장 결과는 함께 제공하지 않는다. |
| [2026 실제 사용 체성분 코호트](https://pubmed.ncbi.nlm.nih.gov/41915785/) | 공개 초록에는 집단 결과만 있다. 개별자료 제공 여부와 조건은 저자 확인 대상이다. | 사용 전·중·중단 3개월 뒤 체성분. 한 사람의 모든 대안 계획 결과는 없다. |
| [HARNAS 역사적 대조 연구](https://doi.org/10.1093/ejendo/lvag002) | 논문은 자료가 [교신저자 T. Verdegaal](https://academic.oup.com/ejendo/article/194/2/69/8424294)에게 합리적 요청 시 제공된다고 명시한다. | 상담 개입 전후 사용량 변화가 주 결과다. 최적 약물 조합의 성과·위해·회복 함수가 아니다. |

논문 출판과 **개인별 행 자료 제공, 연구 분석, 제품 학습, 상업적 이용, 결과 재배포**는 서로 다른 권한이다. 제공·동의·면허 범위가 확인되기 전에는 원자료를 받거나 제품에 편입한 것으로 표시하지 않는다.

## 연구자에게 보낼 요청 초안 — 미발송

**Recipient:** Corresponding author Tijs J. Verdegaal, `tverdegaal@spaarnegasthuis.nl` (위 HARNAS 논문에 공개된 주소)

**Subject:** Data availability and permitted use for longitudinal androgen exposure/outcome research

> Dear Dr. Verdegaal,
>
> I am assessing whether published HAARLEM/HARNAS and related body-composition cohorts can support a research model of longitudinal outcomes in people who self-initiate androgen use. Could you tell me whether de-identified participant-level longitudinal data and a data dictionary can be requested, and under what ethics, privacy, data-use and licensing conditions?
>
> The variables of interest are baseline characteristics and prior exposure; dated compound and adjunct use, reported doses and any assay confirmation; training and nutrition; dated body composition and strength; blood pressure, hematology, lipids and adverse events; and post-cessation endocrine and fertility follow-up. Please indicate which variables and visits actually exist, missingness, and whether participants overlap across publications.
>
> We would first audit data quality and examine whether out-of-cohort validation is feasible. We would not treat observational associations as proof that a particular regimen is optimal. Please also clarify whether model development, a commercial software product, derived model parameters, and publication of aggregate results are permitted. If a data-use agreement or institutional review is required, please point us to the appropriate process.
>
> Sincerely,
> [sender name and affiliation]

보내기 전 발신자 이름·소속과 실제 연구·제품 주체를 채워야 한다. 사용자의 별도 지시 없이 이 초안을 외부로 발송하지 않는다.

## 자료를 받아도 통과해야 하는 순서

1. **접근·권리:** 제공자가 공개 범위, 개인정보 보호, 분석 목적, 상업적 제품 이용과 보관·삭제 조건을 서면으로 확인한다.
2. **동일인 연결:** 개인별 시작값, 실제 노출, 보조약, 훈련·식이, 목표 결과와 중단 후 관측을 날짜·단위·누락 상태와 함께 연결한다. 다른 논문의 중복 참가자를 독립 표본으로 세지 않는다.
3. **측정 신뢰도:** 표기량과 분석된 성분을 구분하고, 자기 보고·제품 불일치·탈락·PCT 선택 편향을 평가한다. 제공되지 않은 약물·방문·결과는 `unknown`으로 둔다.
4. **예측 검증:** 성과, 혈압·혈구·지질 등 위해, 회복을 각각 고정된 시점에 정의한다. 개발 코호트 밖에서 보정·오차·불확실성과 하위집단 실패를 검사한다. 한 코호트 내부 재표본 검증만으로 외부 검증이라 부르지 않는다.
5. **의사결정 검증:** 여러 계획의 결과를 비교하려면 관찰연구의 처방 선택·훈련·기존 사용 등 교란과 실제 대안 계획의 결과가 미관측이라는 문제를 별도로 다뤄야 한다. 예측 정확도만으로 조합의 인과적 우열이나 PCT 효과를 인증하지 않는다.

이 조건을 충족하는 자료와 검증 결과가 확보되기 전에는 앱의 `no_admitted_model`과 `clinicalOptimum:'unknown'`을 유지한다. 합성 테스트, 반감기 곡선, 집단 평균, 논문 건수는 개인별 최적 용량이나 PCT 시점을 만들 근거가 아니다.
