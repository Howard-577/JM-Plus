# JM+ portions only, where authorized: AGPL-3.0-only with the UnRAR
# exception in LICENSE-EXCEPTION.md. See COPYRIGHT.md for scope.
"""Export the committed build inputs without CI logs, credentials or Git history."""
import hashlib
from pathlib import Path
import subprocess
import sys
import zipfile


def git(*args):
    return subprocess.check_output(["git", *args])


def export_source(commit, output):
    if git("rev-parse", "HEAD").decode().strip() != commit:
        raise ValueError("Unexpected source revision")
    roots = (
        "JMReader", "JMReader.xcodeproj", "Tests", "ThirdPartyNotices",
        "LICENSE", "LICENSE-EXCEPTION.md", "COPYRIGHT.md", "Docs",
        "Docs/Privacy.md", "Docs/SecurityReporting.md", "README.md", "CONTRIBUTING.md",
        "CHANGELOG.md", ".github/workflows/build.yml", ".gitattributes", ".gitignore",
    )
    if git("status", "--porcelain", "--untracked-files=all", "--", *roots):
        raise ValueError("Uncommitted changes in source inputs")
    entries = {}
    for record in git("ls-tree", "-r", "-z", commit, "--", *roots).split(b"\0"):
        if not record:
            continue
        meta, raw_name = record.split(b"\t", 1)
        mode, kind, oid = meta.decode().split()
        name = raw_name.decode()
        if kind != "blob" or mode not in {"100644", "100755"}:
            raise ValueError(f"Unsupported source entry: {name}")
        entries[name] = oid
    for root in roots:
        if not any(n == root or n.startswith(root + "/") for n in entries):
            raise ValueError(f"Missing source input: {root}")
    ignored = subprocess.run(
        ["git", "check-ignore", "--no-index", "--stdin", "-z"],
        input=b"\0".join(n.encode() for n in entries) + b"\0", stdout=subprocess.PIPE,
    )
    if ignored.returncode != 1:
        raise ValueError("Check ignore rules and tracked private files before packaging")
    git("archive", "--format=zip", "--output=" + str(output), commit, "--", *roots)
    with zipfile.ZipFile(output) as archive:
        names = [n for n in archive.namelist() if not n.endswith("/")]
        if sorted(names) != sorted(entries):
            raise ValueError("Source archive file list differs from commit")
        for name in names:
            data = archive.read(name)
            # Compare with Git blob identifiers for this repository.
            header = f"blob {len(data)}\0".encode()
            if hashlib.sha1(header + data).hexdigest() != entries[name]:
                raise ValueError(f"Source archive content differs: {name}")


if __name__ == "__main__":
    export_source(sys.argv[1], Path("artifacts/JM-Plus-source.zip"))
