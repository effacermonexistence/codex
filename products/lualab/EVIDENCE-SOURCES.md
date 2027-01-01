# LuaLab 근거와 해석 범위

LuaLab은 사용자가 입력한 기록의 산술 비교와 **가정에 따른 상대 곡선**을 표시한다. 아래 자료는 각 수치의 출처와 관찰 가능한 범위를 설명한다. 제품별 약동학 수치나 검사표의 참고 범위는 개인의 안전성, 적정 용량, 회복 시점 또는 치료 선택 기준이 아니다.

## 상대 곡선의 출발 가정

| 자료 | 실제 보고 내용 | LuaLab에 적용할 수 있는 범위 |
| --- | --- | --- |
| [Bayer, Testoviron Depot 제품 문서, §5.2 (2020)](https://www.bayer.com/sites/default/files/testoviron-depot-smpc-sep-2020-1.pdf#page=8) | 근육주사한 테스토스테론 에난테이트가 **주사 저장소에서 방출되는 반감기**를 약 4.5일로 기술한다. 문서는 관찰된 혈장 테스토스테론 감소와 개인차도 별도로 설명한다. | `4.5일`은 해당 제제 자료에서 가져온 **편집 가능한 시각화 시작값**이다. 모든 에난테이트 제제나 개인의 혈중농도 감소를 확정하지 않는다. |
| [Irish Medicines Board, Deca-Durabolin 제품 문서, §5.2 (2010)](https://assets.hpra.ie/products/Human/23298/LicenseSPC_PA0261-003-003_02072010220751.pdf#page=5) | 난드롤론 데카노에이트가 **주사 부위에서 혈액으로 방출되는 반감기**를 6일로 기술한다. 혈중 에스터의 가수분해와 이후 분포·제거는 다른 시간 척도다. | `6일`은 해당 데카노에이트 제제의 방출 자료를 참고한 **편집 가능한 시각화 시작값**이다. 혈중 난드롤론의 제거 반감기라고 부르지 않는다. |

두 문서는 서로 다른 성분·제제·관찰 지표를 다룬다. LuaLab의 단일구획 흡수·감소 곡선은 이 제품 문서의 저장소 방출 과정을 그대로 재현하거나 검증한 모델이 아니다. 각 성분의 단회 입력을 별도로 정규화한 **상대 지수**이므로 두 곡선의 높이, 합계, 최고점 또는 종료 시점에서 혈중 농도, 약효, 위해나 개인별 잔류량을 계산할 수 없다. 초기 최고점 시각도 시각화 가정이지 두 제품 문서에서 개인별로 검증된 값이 아니다.

## 입력 기록으로 관찰할 수 있는 것

[NSW Health의 AAS/PIED 일차진료 요약](https://www.health.nsw.gov.au/aod/Pages/pied-harm-min-quick-guide.aspx)은 사용 중과 중단 후의 혈압·심혈관 진찰, 전체혈구검사, 간 기능, 요소·전해질·크레아티닌, 지질, TT·LH·FSH·에스트라디올·SHBG 등을 평가 대상으로 든다. [RACGP의 2026년 위해감소 검토](https://www1.racgp.org.au/getattachment/c50df4e3-76e6-47e5-bf41-6db99f1ac4a8/Management-of-patients-using-anabolic-androgenic-s.aspx#page=5)도 헤모글로빈·헤마토크리트, 지질, 신장·간 수치와 호르몬 검사를 제시한다. 이 자료들은 **진료 중 평가 항목**을 제시하며 앱만으로 하는 진단을 검증하지 않는다.

해당 입력 기능이 있는 경우 앱이 표시할 수 있는 것은 입력된 혈압과 검사 **값·단위·측정일·검사표 참고 범위**, 같은 항목·단위의 관측값 간 산술 변화, 그리고 입력이 충분할 때의 측정값 평균이다. 혈압은 측정 방법과 반복 횟수가 중요하다. [NICE 고혈압 지침](https://www.nice.org.uk/guidance/ng136/chapter/Recommendations)은 가정혈압의 반복 측정 방법과 진단 확인 절차를 별도로 정한다. 임의의 단일 입력을 고혈압 진단으로 바꾸지 않는다. 가져온 검사 기록은 사용자가 선택·입력한 자료이며, 서로 다른 기록이 같은 사람의 것인지 앱이 자동으로 확정하지 않는다.

## 임상 해석의 경계

- 헤마토크리트와 지질의 변화는 관찰할 수 있지만 혈전 발생이나 심혈관 안전성을 이 수치만으로 판정할 수 없다. 간 효소 상승은 강한 운동 등 다른 원인도 가능하다. [RACGP 검토](https://www1.racgp.org.au/getattachment/c50df4e3-76e6-47e5-bf41-6db99f1ac4a8/Management-of-patients-using-anabolic-androgenic-s.aspx#page=5), [영국 일차진료 혈액검사 검토](https://pmc.ncbi.nlm.nih.gov/articles/PMC10962511/).
- 근육량이 많은 사람은 크레아티닌 기반 신장기능 추정치가 실제 기능을 과소평가할 수 있다. 신장 손상 여부에는 맥락과 추가 평가가 필요하다. [NICE 만성콩팥병 지침](https://www.nice.org.uk/guidance/ng203/chapter/Recommendations), [RACGP 검토](https://www1.racgp.org.au/getattachment/c50df4e3-76e6-47e5-bf41-6db99f1ac4a8/Management-of-patients-using-anabolic-androgenic-s.aspx#page=5).
- TT·LH·FSH·에스트라디올·SHBG의 날짜별 변화는 표시할 수 있다. 사용 중 호르몬 검사의 해석은 제한적이며, 단일 수치가 내인성 회복, 증상의 원인 또는 생식능력을 확정하지 않는다. [RACGP 검토](https://www1.racgp.org.au/getattachment/c50df4e3-76e6-47e5-bf41-6db99f1ac4a8/Management-of-patients-using-anabolic-androgenic-s.aspx#page=5), [Society for Endocrinology 입장문 (2026)](https://pubmed.ncbi.nlm.nih.gov/42696286/).
- [Society for Endocrinology 입장문](https://pubmed.ncbi.nlm.nih.gov/42696286/)은 중단 후 약물 개입의 장기 회복·증상 개선 근거가 제한적이고 질이 낮다고 평가한다. [RACGP 검토](https://www1.racgp.org.au/getattachment/c50df4e3-76e6-47e5-bf41-6db99f1ac4a8/Management-of-patients-using-anabolic-androgenic-s.aspx#page=5)도 이른바 PCT의 효과와 안전성에 관한 견고한 임상 근거가 부족하다고 설명한다. 곡선, 마지막 사용일 또는 검사 추세에서 PCT 약물·시작일을 산출하지 않는다.

**표시 문구:** “입력한 검사값과 변화만 보여 줍니다. 참고 범위 밖의 값이나 지속되는 혈압 변화는 의료진과 함께 확인하세요. 범위 안의 결과도 사용의 안전성, 적정 용량, 회복 또는 PCT 선택을 확인해 주지 않습니다.”

## v11 목표 평가서

- [OMA 체성분 정의](https://pmc.ncbi.nlm.nih.gov/articles/PMC10661987/)에 따라 제지방량과 골격근량을 구분한다.
- [남성 79명의 전향적 관찰 연구](https://pubmed.ncbi.nlm.nih.gov/41915785/)에서 사용 중 및 중단 3개월 후의 평균 제지방량 변화량은 각각 기저치 대비 +4.4kg과 +1.2kg이었다. 생체전기저항으로 측정했다. 두 평균의 비율을 개인의 근육 유지율로 적용할 수 없다.
- [HAARLEM](https://academic.oup.com/humrep/article/36/4/880/6129954)과 [Society for Endocrinology 입장문](https://pubmed.ncbi.nlm.nih.gov/42696286/)을 바탕으로 호르몬과 정자 생성의 회복을 구분하고 장기 회복 예측의 한계를 설명했다. [NHS](https://www.nhs.uk/conditions/anabolic-steroid-misuse/)는 사이클링이나 약물 병용으로 위해를 줄일 수 있다는 근거가 부족하다고 설명한다.
- 유방 증상은 [EAA 지침](https://pubmed.ncbi.nlm.nih.gov/31099174/), 카버골린은 [FDA 자료](https://www.accessdata.fda.gov/drugsatfda_docs/label/2025/020664s016lbl.pdf), 혈압과 검사는 [NSW Health](https://www.health.nsw.gov.au/aod/Pages/pied-harm-min-quick-guide.aspx)와 [Endocrine Society](https://www.endocrine.org/patient-engagement/endocrine-library/hypogonadism)를 참조했다.
- [NIDDK의 장염·탈수 안내](https://www.niddk.nih.gov/health-information/digestive-diseases/viral-gastroenteritis/symptoms-causes)와 [미국심장협회의 응급 증상 안내](https://www.heart.org/en/health-topics/heart-attack/warning-signs-of-a-heart-attack)는 증상별 진료 안내에 적용했다. 사례에 적힌 장염의 원인은 특정하지 않았다.

## 스택 자동 추천에 대한 자료 적합성 확인

| 자료와 유형 | 실제 다룬 대상·결과 | LuaLab에 넣을 수 있는 부분 | 자동 스택·PCT 산출에 부족한 부분 |
| --- | --- | --- | --- |
| [Hany Rambod의 FST-7 설명](https://www.hanyrambod.com/fst7/) · 코치의 제품 설명 | 근력운동과 영양 프로그램. 이름의 7은 목표 부위 마지막 운동의 일곱 세트를 가리킨다. | 훈련 방식의 용어와 출처를 분류한다. | 약물 성분·용량·위해·중단 후 회복 자료가 아니다. 코치의 성과 주장은 독립적인 약물 임상시험이 아니다. |
| [Bhasin 등의 테스토스테론 용량 반응 시험](https://pubmed.ncbi.nlm.nih.gov/11701431/) · 통제 시험 | GnRH 작용제로 내인성 생산을 억제한 건강한 젊은 남성에게 한 가지 테스토스테론 제제를 투여하고 집단의 제지방량·근력 및 일부 지표를 관찰했다. | 연구 조건과 집단 결과를 설명한다. | 이 연구만으로 자연 상태의 한 개인, 난드롤론 병용, 다른 훈련법, 장기 위해나 PCT 결과를 예측할 수 없다. |
| [HAARLEM 생식 기능 추적](https://pubmed.ncbi.nlm.nih.gov/33550376/) · 전향적 관찰 | 100명의 비의료적 사용자를 사용 전·후와 추적 시점에 검사해 호르몬과 정자 수를 관찰했다. | 호르몬 수치와 생식 기능의 회복이 같은 결과 변수가 아님을 설명한다. | 무작위 배정된 약물·훈련 조합이 아니며 개인별 반사실적 성과, 최적 용량이나 회복일을 산출하지 않는다. |
| [Society for Endocrinology 입장문](https://pubmed.ncbi.nlm.nih.gov/42696286/) · 근거 검토 | 비의료적 안드로겐 사용의 위해·중단 후 회복·약물 개입 근거를 검토한다. | 회복과 임상적 추적의 불확실성을 안내한다. | hCG·SERM·아로마타제 억제제 등의 장기 회복·증상 이득을 확정한 개인별 PCT 일정 모델을 제공하지 않는다. |

이 네 자료는 연구 대상, 개입, 결과와 검증 수준이 다르다. 이름이나 집단 평균을 같은 사람의 `성과(p,x)`·`위해(p,x)`·`회복(p,x)` 데이터 행으로 합치지 않는다. 현재 `src/outcome-evidence.js`에 앱이 실제 등록해 쓰는 외부 검증 모델은 0개다. 따라서 `OBJECTIVE-CONTRACT.md`의 목적함수는 목표를 정의하지만, 마일드·균형·적극 약물 계획을 최적화했다고 출력하는 근거는 아니다.
