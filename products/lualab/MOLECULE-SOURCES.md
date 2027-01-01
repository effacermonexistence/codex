# 분자 사전의 출처와 계산 범위

`분자 사전`은 PubChem PUG REST의 3D conformer 원자 좌표·결합과 분자식·분자량을 내려받아 HTML 안에 포함한다. 앱 실행 중에는 PubChem에 접속하지 않는다. 항목별 원본 URL, 응답 크기, SHA-256은 `data/pubchem-provenance.json`에 있다. 원본 응답을 다시 받아 앱 데이터를 만들려면 `python3 tools/fetch-pubchem.py`를 실행한다.

| 계열 | 분자 | PubChem CID |
| --- | --- | ---: |
| 테스토스테론 | 테스토스테론 | [6013](https://pubchem.ncbi.nlm.nih.gov/compound/6013) |
| 테스토스테론 | 테스토스테론 에난테이트 | [9416](https://pubchem.ncbi.nlm.nih.gov/compound/9416) |
| 난드롤론 | 난드롤론 | [9904](https://pubchem.ncbi.nlm.nih.gov/compound/9904) |
| 난드롤론 | 난드롤론 페닐프로피오네이트 | [229455](https://pubchem.ncbi.nlm.nih.gov/compound/229455) |
| 난드롤론 | 난드롤론 데카노에이트 | [9677](https://pubchem.ncbi.nlm.nih.gov/compound/9677) |
| 볼데논 | 볼데논 | [13308](https://pubchem.ncbi.nlm.nih.gov/compound/13308) |
| 볼데논 | 볼데논 운데실레네이트 · EQ | [11954310](https://pubchem.ncbi.nlm.nih.gov/compound/11954310) |

3D 화면은 PubChem의 계산된 형태 한 가지를 회전해 보여 준다. 몸속의 고정된 자세나 실제 전자구름을 촬영한 자료가 아니다. 원자의 전자껍질 그림은 중성 원자의 전자 수를 설명하는 기초 모형이다. 공유 전자와 분자 궤도는 그 그림의 점 위치로 표현할 수 없다. [PubChem3D 설명](https://pubchem.ncbi.nlm.nih.gov/release3d.html)을 따른다.

반감기 실험은 사용자가 넣은 **가상의 단일 신호**에 `남은 비율 = (1/2)^(경과일/가정한 반감기)`를 적용한다. 분자 구조만으로 주사 제형의 흡수·분해·개인별 반감기를 추론하지 않는다. 혈중농도, 근성장, 호르몬 억제·회복, 효과량, 안전한 투여 상한을 예측하지 않는다. 체중·제지방만으로 개인의 적정 투여 구간을 인증할 수 없으므로 `골든 박스` 숫자를 생성하지 않는다. 임상 근거의 적용 범위는 [테스토스테론 용량 반응 연구](https://pubmed.ncbi.nlm.nih.gov/11701431/) 및 [비의료적 사용 안내](https://www.nhs.uk/conditions/anabolic-steroid-misuse/)를 참조한다.
