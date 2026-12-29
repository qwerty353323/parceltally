"""Build a real consumer from the packaged archive and README, outside this repo."""
from pathlib import Path
from tempfile import TemporaryDirectory
from zipfile import ZipFile
import argparse
import re
import subprocess

ROOT = Path(__file__).resolve().parents[2]


def run(*args, cwd=ROOT):
    print("+", *args, flush=True)
    return subprocess.run(args, cwd=cwd, check=True, stdout=subprocess.PIPE,
                          encoding="utf8").stdout


def field(manifest, key):
    value = re.findall(rf'^{key}\s*=\s*"([^"]+)"', manifest, flags=re.M)
    if len(value) != 1:
        raise ValueError(f"Expected one {key!r} field")
    return value[0]


def snippet(readme, label, lang="moonbit"):
    marker = f"**{label}**\n\n```{lang}\n"
    if readme.count(marker) != 1:
        raise ValueError(f"Missing or ambiguous sample {label}")
    body, end, _ = readme.split(marker, 1)[1].partition("\n```")
    if not end:
        raise ValueError(f"Unterminated sample {label}")
    return body + "\n"


def extract(archive, destination):
    # Compare against an explicit inventory before writing. Do not extract
    # dotfiles, local credentials or an accidentally packaged build tree.
    files = {"moon.mod", "README.md", "LICENSE"}
    for pattern in ("*.mbt", "moon.pkg", "*.mbti", "bridge/*.mbt", "bridge/*.mbti",
                    "bridge/moon.pkg", "example/*.mbt", "example/*.mbti", "example/moon.pkg",
                    "example/interview/*.mbt", "example/interview/*.mbti", "example/interview/moon.pkg",
                    "samples/*.json", "tools/*.mjs", "demo/*.mjs", "demo/*.css", "demo/*.html"):
        files.update(p.relative_to(ROOT).as_posix() for p in ROOT.glob(pattern) if p.is_file())
    with ZipFile(archive) as z:
        names = z.namelist()
        if len(names) != len(files) or set(names) != files:
            raise ValueError(f"Unexpected package contents: {set(names) ^ files}")
        for name in sorted(files):
            data = z.read(name)
            if data != (ROOT / name).read_bytes():
                raise ValueError(f"Archive differs from checkout: {name}")
            path = destination / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(data)
    print("Verified package:", len(files), "files, including README and LICENSE")


def main(registry):
    manifest = (ROOT / "moon.mod").read_text(encoding="utf8")
    name = field(manifest, "name")
    version = field(manifest, "version")
    if not re.fullmatch(r"[A-Za-z0-9_-]+/[A-Za-z0-9_-]+", name) or not re.fullmatch(r"\d+\.\d+\.\d+", version):
        raise ValueError("Expected a stable module identifier and version")
    if field(manifest, "license") != "MIT" or field(manifest, "repository") != "https://github.com/qwerty353323/parceltally":
        raise ValueError("Review the license and source URL before release")
    with TemporaryDirectory(prefix="parceltally-consumer-") as tmp:
        workspace = Path(tmp)
        app = workspace / "app"
        trial = app / "trial"
        trial.mkdir(parents=True)
        mod = app / "moon.mod"
        mod.write_text('name = "example/check"\nversion = "0.1.0"\n', encoding="utf8")
        if registry:
            run("moon", "add", f"{name}@{version}", cwd=app)
            readme = (ROOT / "README.md").read_text(encoding="utf8")
        else:
            run("moon", "package", "--frozen")
            archive = ROOT / "_build" / "publish" / f"{name.replace('/', '-')}-{version}.zip"
            extract(archive, workspace / "lib")
            readme = (workspace / "lib" / "README.md").read_text(encoding="utf8")
            (workspace / "moon.work").write_text('members = ["lib", "app"]\n', encoding="utf8")
            with mod.open("a", encoding="utf8") as f:
                f.write(f'import {{ "{name}@{version}" }}\n')
        for target in ["moon.pkg", "main.mbt"]:
            (trial / target).write_text(snippet(readme, f"trial/{target}"), encoding="utf8")
        expected = snippet(readme, "预期输出", "text")
        actual = run("moon", "run", "trial", "--target", "js", "--deny-warn", cwd=app)
        if actual.strip() != expected.strip():
            raise ValueError(f"README example differs: {actual!r}")
        print(f"{'Registry' if registry else 'Archive'} consumer OK: {name}@{version}")
        print(actual, end="")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--registry", action="store_true",
                        help="Instead of a local package, install the public release with moon add")
    main(parser.parse_args().registry)
