"""Regenerate the offline LuaLab molecular conformers from PubChem PUG REST.

Run explicitly when source data need refreshing. The application itself is offline.
"""
import hashlib
import json
import time
import urllib.request
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ITEMS = [
    ("testosterone", 6013, "테스토스테론", "기본 분자", "testosterone", ["testosterone"]),
    ("testosterone-enanthate", 9416, "테스토스테론 에난테이트", "에스터", "testosterone", ["testosterone enanthate", "test e"]),
    ("testosterone-propionate", 5995, "테스토스테론 프로피오네이트", "에스터", "testosterone", ["testosterone propionate", "test p"]),
    ("testosterone-cypionate", 441404, "테스토스테론 시피오네이트", "에스터", "testosterone", ["testosterone cypionate", "test c"]),
    ("testosterone-undecanoate", 65157, "테스토스테론 운데카노에이트", "에스터", "testosterone", ["testosterone undecanoate"]),
    ("nandrolone", 9904, "난드롤론", "기본 분자", "nandrolone", ["nandrolone"]),
    ("nandrolone-phenylpropionate", 229455, "난드롤론 페닐프로피오네이트", "에스터", "nandrolone", ["nandrolone phenylpropionate", "NPP"]),
    ("nandrolone-decanoate", 9677, "난드롤론 데카노에이트", "에스터", "nandrolone", ["nandrolone decanoate", "Deca-Durabolin", "데카"]),
    ("boldenone", 13308, "볼데논", "기본 분자", "boldenone", ["boldenone"]),
    ("boldenone-undecylenate", 11954310, "볼데논 운데실레네이트", "에스터", "boldenone", ["boldenone undecylenate", "Equipoise", "EQ", "이퀴포이즈"]),
    ("drostanolone", 6011, "드로스타놀론", "기본 분자", "drostanolone", ["dromostanolone", "drostanolone"]),
    ("drostanolone-propionate", 224004, "드로스타놀론 프로피오네이트", "에스터", "drostanolone", ["dromostanolone propionate", "Masteron", "마스테론"]),
    ("drostanolone-enanthate", 13014314, "드로스타놀론 에난테이트", "에스터", "drostanolone", ["drostanolone enanthate"]),
    ("trenbolone", 25015, "트렌볼론", "기본 분자", "trenbolone", ["trenbolone", "트렌"]),
    ("trenbolone-acetate", 66359, "트렌볼론 아세테이트", "에스터", "trenbolone", ["trenbolone acetate", "tren a"]),
    ("trenbolone-enanthate", 20112041, "트렌볼론 에난테이트", "에스터", "trenbolone", ["trenbolone enanthate", "tren e"]),
    ("methenolone", 3037705, "메테놀론", "기본 분자", "methenolone", ["methenolone", "metenolone"]),
    ("methenolone-enanthate", 248271, "메테놀론 에난테이트", "에스터", "methenolone", ["methenolone enanthate", "Primobolan Depot", "프리모볼란"]),
    ("oxandrolone", 5878, "옥산드롤론", "AAS 성분", "other-aas", ["oxandrolone", "Anavar", "아나바"]),
    ("stanozolol", 25249, "스타노졸롤", "AAS 성분", "other-aas", ["stanozolol", "Winstrol", "윈스트롤"]),
    ("methandienone", 6300, "메탄디에논", "AAS 성분", "other-aas", ["methandienone", "methandrostenolone", "Dianabol", "디아나볼"]),
    ("oxymetholone", 5281034, "옥시메톨론", "AAS 성분", "other-aas", ["oxymetholone", "Anadrol", "아나드롤"]),
    ("fluoxymesterone", 6446, "플루옥시메스테론", "AAS 성분", "other-aas", ["fluoxymesterone", "Halotestin", "할로테스틴"]),
    ("mesterolone", 15020, "메스테롤론", "AAS 성분", "other-aas", ["mesterolone", "Proviron", "프로비론"]),
    ("chlorodehydromethyltestosterone", 98521, "클로로데하이드로메틸테스토스테론", "AAS 성분", "other-aas", ["chlorodehydromethyltestosterone", "Oral Turinabol", "투리나볼"]),
    ("anastrozole", 2187, "아나스트로졸", "아로마타제 억제제", "aromatase-inhibitor", ["anastrozole", "Arimidex", "아리미덱스", "아리미드"]),
    ("letrozole", 3902, "레트로졸", "아로마타제 억제제", "aromatase-inhibitor", ["letrozole", "Femara", "페마라"]),
    ("exemestane", 60198, "엑세메스탄", "아로마타제 억제제", "aromatase-inhibitor", ["exemestane", "Aromasin", "아로마신"]),
    ("tamoxifen", 2733526, "타목시펜", "SERM", "serm", ["tamoxifen", "Nolvadex", "놀바덱스"]),
    ("clomiphene", 2800, "클로미펜", "SERM", "serm", ["clomiphene", "Clomid", "클로미드"]),
    ("raloxifene", 5035, "랄록시펜", "SERM", "serm", ["raloxifene", "Evista", "에비스타"]),
]
ELEMENTS = {1: "H", 6: "C", 7: "N", 8: "O", 9: "F", 16: "S", 17: "Cl"}


def get(url):
    with urllib.request.urlopen(url, timeout=20) as response:
        raw = response.read()
    return json.loads(raw), hashlib.sha256(raw).hexdigest(), len(raw)


rows = []
provenance = []
retrieved_utc = datetime.now(timezone.utc).isoformat()
for key, cid, name, kind, parent, aliases in ITEMS:
    record_url = f"https://pubchem.ncbi.nlm.nih.gov/rest/pug/compound/cid/{cid}/record/JSON?record_type=3d"
    property_url = f"https://pubchem.ncbi.nlm.nih.gov/rest/pug/compound/cid/{cid}/property/MolecularFormula,MolecularWeight,IUPACName/JSON"
    record, record_hash, record_bytes = get(record_url)
    properties, property_hash, property_bytes = get(property_url)
    compound = record["PC_Compounds"][0]
    prop = properties["PropertyTable"]["Properties"][0]
    atom_ids = compound["atoms"]["aid"]
    ids = {aid: index for index, aid in enumerate(atom_ids)}
    coords = compound["coords"][0]
    xyz = coords["conformers"][0]
    coord_ids = {aid: index for index, aid in enumerate(coords["aid"])}
    atoms = []
    for aid, number in zip(atom_ids, compound["atoms"]["element"]):
        assert number in ELEMENTS
        index = coord_ids[aid]
        atoms.append([ELEMENTS[number]] + [round(xyz[axis][index], 3) for axis in ("x", "y", "z")])
    bond_data = compound["bonds"]
    bonds = [[ids[a], ids[b], order] for a, b, order in zip(bond_data["aid1"], bond_data["aid2"], bond_data["order"])]
    assert len(atoms) == len(atom_ids) and all(0 <= a < len(atoms) and 0 <= b < len(atoms) for a, b, _ in bonds)
    rows.append(dict(id=key, cid=cid, name=name, kind=kind, parent=parent, aliases=aliases, formula=prop["MolecularFormula"],
                     mass=prop["MolecularWeight"], iupac=prop["IUPACName"], atoms=atoms, bonds=bonds))
    provenance.append(dict(cid=cid, retrieved_utc=retrieved_utc, record_url=record_url, record_sha256=record_hash, record_bytes=record_bytes,
                           property_url=property_url, property_sha256=property_hash, property_bytes=property_bytes))
    time.sleep(0.22)

output = "globalThis.LuaMoleculeData=" + json.dumps(rows, ensure_ascii=False, separators=(",", ":")) + ";\n"
(ROOT / "src/molecule-data.js").write_text(output)
(ROOT / "data").mkdir(exist_ok=True)
(ROOT / "data/pubchem-provenance.json").write_text(json.dumps(provenance, indent=2) + "\n")
print("compounds", len(rows), "atoms", sum(len(row["atoms"]) for row in rows), "data_bytes", len(output.encode()))
