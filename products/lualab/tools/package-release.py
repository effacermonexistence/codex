"""Build, test and verify a standalone LuaLab release from this source tree."""
import hashlib
import shutil
import subprocess
import tempfile
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DOCS = [
    "Bench-LICENSE.txt", "DATA-ACCESS-PLAN.md", "EVIDENCE-SOURCES.md", "MODEL-FEASIBILITY.md",
    "MOLECULE-SOURCES.md", "OBJECTIVE-CONTRACT.md", "TRAINING-NUTRITION-SOURCES.md", "REA-검토.md",
    "README.md", "SOURCE-LEDGER.md", "review.md",
]
PRODUCTS = ["LuaLab.html", "LuaLab-example.html"]


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def run(command, cwd):
    result = subprocess.run(command, cwd=cwd, text=True, capture_output=True)
    if result.returncode:
        raise RuntimeError(f"{' '.join(command)} failed:\n{result.stdout}\n{result.stderr}")
    return result.stdout


def tests(folder):
    files = sorted(str(path.relative_to(folder)) for path in (folder / "tests").glob("*.cjs"))
    result = run(["node", "--test", *files], folder)
    assert "fail 0" in result
    return result


build = run(["node", "build.mjs"], ROOT)
(ROOT / "test.log").write_text(tests(ROOT))
for product in PRODUCTS:
    shutil.copyfile(ROOT / "dist" / product, ROOT / product)

paths = DOCS + ["build.mjs"]
for dirname in ("src", "tests", "tools", "data", "research", "dist"):
    for path in (ROOT / dirname).rglob("*"):
        if path.is_file() and not path.is_symlink() and "__pycache__" not in path.parts and path.suffix != ".pyc":
            paths.append(str(path.relative_to(ROOT)))
paths = sorted(set(paths))
assert all((ROOT / path).is_file() and not (ROOT / path).is_symlink() for path in paths)

package = ROOT / "LuaLab-source.zip"
with zipfile.ZipFile(package, "w") as archive:
    for path in paths:
        info = zipfile.ZipInfo(path, date_time=(1980, 1, 1, 0, 0, 0))
        info.compress_type = zipfile.ZIP_DEFLATED
        info.external_attr = 0o644 << 16
        archive.writestr(info, (ROOT / path).read_bytes())

with tempfile.TemporaryDirectory() as temporary, zipfile.ZipFile(package) as archive:
    assert archive.testzip() is None
    assert archive.namelist() == paths
    extracted = Path(temporary)
    archive.extractall(extracted)
    for product in PRODUCTS:
        (extracted / "dist" / product).unlink()
    rebuilt = run(["node", "build.mjs"], extracted)
    for product in PRODUCTS:
        assert (extracted / "dist" / product).read_bytes() == (ROOT / product).read_bytes()
    extracted_tests = tests(extracted)

(ROOT / "zip-check.log").write_text(
    f"zip_members={len(paths)}\nzip_sha256={sha(package)}\nzip_crc=pass\n"
    f"rebuild_byte_equal=true (app and example)\n{build}{rebuilt}"
    + "\n".join(extracted_tests.splitlines()[-8:]) + "\n"
)
release = sorted(PRODUCTS + DOCS + ["LuaLab-source.zip", "test.log", "zip-check.log"])
(ROOT / "SHA256SUMS").write_text("".join(f"{sha(ROOT / name)}  {name}\n" for name in release))
print("LuaLab release", len(paths), "zip members", len(PRODUCTS), "byte-equal rebuilt products")
print("test and zip check: pass")
