#!/usr/bin/env python3
"""Reproduce aggregate, non-identifying MMAAS body-composition coverage.

The source workbook is downloaded into memory, hash checked, and never copied
into the repository. This audits data coverage; it is not a clinical model.
"""

import hashlib
import io
import json
import re
import sys
import urllib.request
import zipfile
from collections import Counter, defaultdict
from decimal import Decimal
from xml.etree import ElementTree as ET


URL = "https://osf.io/download/hgkbm/"
SHA256 = "6d605966fab2f1727ad98b2f88c5849e14efc0cb4693bc59e4e45d49642c89c2"
NS = "{http://schemas.openxmlformats.org/spreadsheetml/2006/main}"
EXPECTED_COLUMNS = ["ID", "Visit", "Group", "Age (years)", "Height (cm)",
                    "Mass (kg)", "Fat Mass (%)", "FFM (kg)"]


def workbook_rows(raw):
    with zipfile.ZipFile(io.BytesIO(raw)) as book:
        strings_root = ET.fromstring(book.read("xl/sharedStrings.xml"))
        strings = ["".join(t.text or "" for t in si.iter(NS + "t"))
                   for si in strings_root.findall(NS + "si")]
        sheet = ET.fromstring(book.read("xl/worksheets/sheet1.xml"))
    rows = []
    for row in sheet.findall(".//" + NS + "sheetData/" + NS + "row"):
        cells = {}
        for cell in row.findall(NS + "c"):
            ref = cell.get("r", "")
            match = re.fullmatch(r"([A-Z]+)[0-9]+", ref)
            if not match or len(match.group(1)) != 1:
                raise ValueError("unexpected cell reference")
            value = cell.find(NS + "v")
            if value is None or value.text is None:
                continue
            column = ord(match.group(1)) - ord("A")
            cells[column] = (strings[int(value.text)] if cell.get("t") == "s"
                             else value.text)
        rows.append([cells.get(i) for i in range(8)])
    return rows


def audit(raw):
    actual_sha = hashlib.sha256(raw).hexdigest()
    if actual_sha != SHA256:
        raise ValueError("source SHA-256 mismatch")
    rows = workbook_rows(raw)
    if rows[0] != EXPECTED_COLUMNS:
        raise ValueError("source column contract changed")
    by_person = defaultdict(dict)
    groups = Counter()
    missing_ffm = 0
    for row in rows[1:]:
        person, visit, group = row[:3]
        if not person or group not in {"C", "RT", "RT-AS", "PREV"}:
            raise ValueError("unexpected participant or group")
        visit = int(Decimal(visit))
        if visit not in (1, 2) or visit in by_person[person]:
            raise ValueError("unexpected or duplicate visit")
        ffm = Decimal(row[7]) if row[7] not in (None, "-") else None
        missing_ffm += ffm is None
        by_person[person][visit] = ffm
        groups[group] += 1
    changes = [visits[2] - visits[1] for visits in by_person.values()
               if len(visits) == 2 and all(x is not None for x in visits.values())]
    return {
        "source_url": URL,
        "source_sha256": actual_sha,
        "measurement": "bioelectrical impedance FFM, kg",
        "rows": len(rows) - 1,
        "unique_participants": len(by_person),
        "group_rows": dict(sorted(groups.items())),
        "missing_ffm_rows": missing_ffm,
        "paired_participants": sum(len(v) == 2 for v in by_person.values()),
        "complete_ffm_pairs": len(changes),
        "mean_second_minus_first_ffm_kg": float((sum(changes) / len(changes)).quantize(Decimal("0.01"))),
        "min_second_minus_first_ffm_kg": float(min(changes).quantize(Decimal("0.01"))),
        "max_second_minus_first_ffm_kg": float(max(changes).quantize(Decimal("0.01"))),
        "admission_for_personalized_cycle_pct_optimizer": False,
        "reason": "No pre-exposure FFM, verified compound exposure, adverse-event and endocrine recovery outcomes, or independent validation cohort in this file."
    }


def main():
    if len(sys.argv) == 2:
        with open(sys.argv[1], "rb") as source:
            raw = source.read()
    elif len(sys.argv) == 1:
        with urllib.request.urlopen(URL, timeout=30) as source:
            raw = source.read()
    else:
        raise SystemExit("usage: audit_mmaas.py [downloaded-workbook.xlsx]")
    print(json.dumps(audit(raw), indent=2, ensure_ascii=False))


if __name__ == "__main__":
    main()
