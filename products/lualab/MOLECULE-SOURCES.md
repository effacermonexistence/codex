# 분자 사전의 출처와 계산 범위

`분자 사전`은 PubChem PUG REST의 3D conformer 원자 좌표·결합과 분자식·분자량을 내려받아 HTML 안에 포함한다. 앱 실행 중에는 PubChem에 접속하지 않는다. 항목별 원본 URL, 응답 크기, SHA-256은 `data/pubchem-provenance.json`에 있다. 원본 응답을 다시 받아 앱 데이터를 만들려면 `python3 tools/fetch-pubchem.py`를 실행한다. 아래 31개는 흔히 검색되는 성분과 에스터를 묶은 **현재 수록 범위**이며, 존재하는 모든 AAS·제품명을 망라한다는 뜻은 아니다.

| 계열 | 분자 | PubChem CID |
| --- | --- | ---: |
| 테스토스테론 | 테스토스테론 | [6013](https://pubchem.ncbi.nlm.nih.gov/compound/6013) |
| 테스토스테론 | 테스토스테론 에난테이트 | [9416](https://pubchem.ncbi.nlm.nih.gov/compound/9416) |
| 테스토스테론 | 테스토스테론 프로피오네이트 | [5995](https://pubchem.ncbi.nlm.nih.gov/compound/5995) |
| 테스토스테론 | 테스토스테론 시피오네이트 | [441404](https://pubchem.ncbi.nlm.nih.gov/compound/441404) |
| 테스토스테론 | 테스토스테론 운데카노에이트 | [65157](https://pubchem.ncbi.nlm.nih.gov/compound/65157) |
| 난드롤론 | 난드롤론 | [9904](https://pubchem.ncbi.nlm.nih.gov/compound/9904) |
| 난드롤론 | 난드롤론 페닐프로피오네이트 | [229455](https://pubchem.ncbi.nlm.nih.gov/compound/229455) |
| 난드롤론 | 난드롤론 데카노에이트 | [9677](https://pubchem.ncbi.nlm.nih.gov/compound/9677) |
| 볼데논 | 볼데논 | [13308](https://pubchem.ncbi.nlm.nih.gov/compound/13308) |
| 볼데논 | 볼데논 운데실레네이트 · Equipoise/EQ | [11954310](https://pubchem.ncbi.nlm.nih.gov/compound/11954310) |
| 드로스타놀론 | 드로스타놀론 | [6011](https://pubchem.ncbi.nlm.nih.gov/compound/6011) |
| 드로스타놀론 | 드로스타놀론 프로피오네이트 · Masteron | [224004](https://pubchem.ncbi.nlm.nih.gov/compound/224004) |
| 드로스타놀론 | 드로스타놀론 에난테이트 | [13014314](https://pubchem.ncbi.nlm.nih.gov/compound/13014314) |
| 트렌볼론 | 트렌볼론 | [25015](https://pubchem.ncbi.nlm.nih.gov/compound/25015) |
| 트렌볼론 | 트렌볼론 아세테이트 | [66359](https://pubchem.ncbi.nlm.nih.gov/compound/66359) |
| 트렌볼론 | 트렌볼론 에난테이트 | [20112041](https://pubchem.ncbi.nlm.nih.gov/compound/20112041) |
| 메테놀론 | 메테놀론 | [3037705](https://pubchem.ncbi.nlm.nih.gov/compound/3037705) |
| 메테놀론 | 메테놀론 에난테이트 | [248271](https://pubchem.ncbi.nlm.nih.gov/compound/248271) |
| 그 밖의 AAS | 옥산드롤론 | [5878](https://pubchem.ncbi.nlm.nih.gov/compound/5878) |
| 그 밖의 AAS | 스타노졸롤 | [25249](https://pubchem.ncbi.nlm.nih.gov/compound/25249) |
| 그 밖의 AAS | 메탄디에논 | [6300](https://pubchem.ncbi.nlm.nih.gov/compound/6300) |
| 그 밖의 AAS | 옥시메톨론 | [5281034](https://pubchem.ncbi.nlm.nih.gov/compound/5281034) |
| 그 밖의 AAS | 플루옥시메스테론 | [6446](https://pubchem.ncbi.nlm.nih.gov/compound/6446) |
| 그 밖의 AAS | 메스테롤론 | [15020](https://pubchem.ncbi.nlm.nih.gov/compound/15020) |
| 그 밖의 AAS | 클로로데하이드로메틸테스토스테론 | [98521](https://pubchem.ncbi.nlm.nih.gov/compound/98521) |
| 아로마타제 억제제 (AI) | 아나스트로졸 · Arimidex | [2187](https://pubchem.ncbi.nlm.nih.gov/compound/2187) |
| 아로마타제 억제제 (AI) | 레트로졸 · Femara | [3902](https://pubchem.ncbi.nlm.nih.gov/compound/3902) |
| 아로마타제 억제제 (AI) | 엑세메스탄 · Aromasin | [60198](https://pubchem.ncbi.nlm.nih.gov/compound/60198) |
| SERM | 타목시펜 | [2733526](https://pubchem.ncbi.nlm.nih.gov/compound/2733526) |
| SERM | 클로미펜 | [2800](https://pubchem.ncbi.nlm.nih.gov/compound/2800) |
| SERM | 랄록시펜 | [5035](https://pubchem.ncbi.nlm.nih.gov/compound/5035) |

브랜드명은 성분을 찾기 위한 검색 별칭이다. 원료 분자·에스터·염·완제품은 서로 다른 항목일 수 있다. 예를 들어 Equipoise는 볼데논 운데실레네이트의 이름이고, Arimidex는 아나스트로졸의 제품명이다. AI와 SERM도 다른 약물군이다. 아나스트로졸·레트로졸·엑세메스탄의 분류는 각각 [Arimidex](https://dailymed.nlm.nih.gov/dailymed/drugInfo.cfm?setid=acbfaaa9-503c-4691-9828-76a7146ed6de), [Femara](https://dailymed.nlm.nih.gov/dailymed/drugInfo.cfm?setid=82b77d74-085f-45ac-a7dd-1f5c038bf406), [Aromasin](https://dailymed.nlm.nih.gov/dailymed/drugInfo.cfm?setid=cf066b7a-032a-416c-8d40-15ba581423e3)의 제품 표시로 확인했다. hCG는 작은 단일 분자가 아니라 단백질성 호르몬이므로 이 작은 분자 3D 목록에 억지로 포함하지 않는다.

3D 화면은 PubChem의 계산된 형태 한 가지를 회전해 보여 준다. 몸속의 고정된 자세나 실제 전자구름을 촬영한 자료가 아니다. 원자의 전자껍질 그림은 중성 원자의 전자 수를 설명하는 기초 모형이다. 공유 전자와 분자 궤도는 그 그림의 점 위치로 표현할 수 없다. [PubChem3D 설명](https://pubchem.ncbi.nlm.nih.gov/release3d.html)을 따른다.

반감기 실험은 사용자가 넣은 **가상의 단일 신호**에 `남은 비율 = (1/2)^(경과일/가정한 반감기)`를 적용한다. 분자 구조만으로 주사 제형의 흡수·분해·개인별 반감기를 추론하지 않는다. 혈중농도, 근성장, 호르몬 억제·회복, 효과량, 안전한 투여 상한을 예측하지 않는다. 체중·제지방만으로 개인의 적정 투여 구간을 인증할 수 없으므로 `골든 박스` 숫자를 생성하지 않는다. 임상 근거의 적용 범위는 [테스토스테론 용량 반응 연구](https://pubmed.ncbi.nlm.nih.gov/11701431/) 및 [비의료적 사용 안내](https://www.nhs.uk/conditions/anabolic-steroid-misuse/)를 참조한다.
