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
    ("testosterone", 6013, "테스토스테론", "기본 분자", "testosterone"),
    ("testosterone-enanthate", 9416, "테스토스테론 에난테이트", "에스터", "testosterone"),
    ("nandrolone", 9904, "난드롤론", "기본 분자", "nandrolone"),
    ("nandrolone-phenylpropionate", 229455, "난드롤론 페닐프로피오네이트", "에스터", "nandrolone"),
    ("nandrolone-decanoate", 9677, "난드롤론 데카노에이트", "에스터", "nandrolone"),
    ("boldenone", 13308, "볼데논", "기본 분자", "boldenone"),
    ("boldenone-undecylenate", 11954310, "볼데논 운데실레네이트 · EQ", "에스터", "boldenone"),
]
ELEMENTS = {1: "H", 6: "C", 8: "O"}


def get(url):
    with urllib.request.urlopen(url, timeout=20) as response:
        raw = response.read()
    return json.loads(raw), hashlib.sha256(raw).hexdigest(), len(raw)


rows = []
provenance = []
retrieved_utc = datetime.now(timezone.utc).isoformat()
for key, cid, name, kind, parent in ITEMS:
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
    rows.append(dict(id=key, cid=cid, name=name, kind=kind, parent=parent, formula=prop["MolecularFormula"],
                     mass=prop["MolecularWeight"], iupac=prop["IUPACName"], atoms=atoms, bonds=bonds))
    provenance.append(dict(cid=cid, retrieved_utc=retrieved_utc, record_url=record_url, record_sha256=record_hash, record_bytes=record_bytes,
                           property_url=property_url, property_sha256=property_hash, property_bytes=property_bytes))
    time.sleep(0.22)

output = "globalThis.LuaMoleculeData=" + json.dumps(rows, ensure_ascii=False, separators=(",", ":")) + ";\n"
(ROOT / "src/molecule-data.js").write_text(output)
(ROOT / "data").mkdir(exist_ok=True)
(ROOT / "data/pubchem-provenance.json").write_text(json.dumps(provenance, indent=2) + "\n")
print("compounds", len(rows), "atoms", sum(len(row["atoms"]) for row in rows), "data_bytes", len(output.encode()))
