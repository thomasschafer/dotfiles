#!/usr/bin/env python3
"""Keeps skills vendored from other GitHub repos up to date.

A vendored skill is a directory in skills/ with an upstream.toml:

    repo = "owner/name"
    path = "path/to/skill/in/repo"
    commit = "<full hash of the vendored commit>"
    description = "<replaces the description in SKILL.md's frontmatter>"

The description is overridden so that the skill triggers in the right situations alongside
the other skills here. Everything else is copied from upstream as is, along with the repo's
licence, so never edit a vendored skill's files by hand: change upstream.toml and re-apply.

Usage:
    vendor.py status [skill...]       list the vendored skills that upstream has changed since
                                      their pinned commit, exiting 1 if there are any
    vendor.py diff <skill> [commit]   show upstream's changes from the pinned commit to the
                                      given one (default: upstream's latest) for review
    vendor.py apply <skill> <commit>  vendor the skill at exactly that commit, which should
                                      be one whose changes you've reviewed with diff

Exits 2 on any error, such as when GitHub can't be reached.
"""

import json
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
import tomllib
from dataclasses import dataclass
from pathlib import Path

SKILLS_DIR = Path(__file__).resolve().parent
UPSTREAM_FILE = "upstream.toml"
LICENCE_NAMES = ("LICENSE", "LICENSE.md", "LICENSE.txt", "COPYING")
FULL_HASH = re.compile(r"[0-9a-f]{40}")
USER_AGENT = "dotfiles-vendor-skills"


class VendorError(Exception):
    pass


@dataclass(frozen=True)
class Upstream:
    skill: str
    repo: str
    path: str
    commit: str
    description: str

    @staticmethod
    def load(skill: str) -> "Upstream":
        file = SKILLS_DIR / skill / UPSTREAM_FILE
        if not file.is_file():
            raise VendorError(f"{skill} isn't a vendored skill: {file} doesn't exist")
        with file.open("rb") as f:
            data = tomllib.load(f)
        expected = {"repo", "path", "commit", "description"}
        if set(data) != expected or not all(isinstance(v, str) for v in data.values()):
            raise VendorError(f"{file} must have exactly the string keys {sorted(expected)}")
        if not FULL_HASH.fullmatch(data["commit"]):
            raise VendorError(f"{file}: commit must be a full 40-character hash")
        if "\n" in data["description"]:
            raise VendorError(f"{file}: description must be a single line")
        return Upstream(skill=skill, **data)

    def tree_url(self, commit: str) -> str:
        return f"https://github.com/{self.repo}/tree/{commit}/{self.path}"


def vendored_skills() -> list[str]:
    return sorted(p.parent.name for p in SKILLS_DIR.glob(f"*/{UPSTREAM_FILE}"))


def fetch(url: str) -> bytes:
    # curl rather than urllib, as Python 3.13+ verifies certificates strictly enough to reject
    # some TLS-intercepting corporate proxies' CAs, which curl accepts from the system store.
    result = subprocess.run(
        ["curl", "-fsSL", "--max-time", "60", "-A", USER_AGENT, url], capture_output=True
    )
    if result.returncode != 0:
        raise VendorError(f"couldn't fetch {url}: {result.stderr.decode().strip()}")
    return result.stdout


def latest_commit(upstream: Upstream) -> str:
    """The latest commit on the default branch that changed the skill's path."""
    url = f"https://api.github.com/repos/{upstream.repo}/commits?path={upstream.path}&per_page=1"
    commits = json.loads(fetch(url))
    if not commits:
        raise VendorError(f"{upstream.repo} has no commits touching {upstream.path}")
    return commits[0]["sha"]


def resolve_commit(upstream: Upstream, ref: str) -> str:
    """Resolves a possibly abbreviated hash, so that the full one is what gets pinned."""
    url = f"https://api.github.com/repos/{upstream.repo}/commits/{ref}"
    sha = json.loads(fetch(url))["sha"]
    if not sha.startswith(ref):
        raise VendorError(f"{ref} must be a commit hash, but resolved to {sha}")
    return sha


def download(upstream: Upstream, commit: str, into: Path) -> tuple[Path, Path | None]:
    """Extracts the repo at the commit into a new directory, returning the skill's directory
    there and the repo's licence, if it has one."""
    if not hasattr(tarfile, "data_filter"):
        raise VendorError("needs a Python whose tarfile has extraction filters (3.12 or later)")
    archive = into / "archive.tar.gz"
    archive.write_bytes(fetch(f"https://codeload.github.com/{upstream.repo}/tar.gz/{commit}"))
    extracted = into / "extracted"
    with tarfile.open(archive) as tar:
        tar.extractall(extracted, filter="data")
    [root] = extracted.iterdir()
    skill_dir = root / upstream.path
    if not (skill_dir / "SKILL.md").is_file():
        raise VendorError(f"{upstream.repo} has no {upstream.path}/SKILL.md at {commit}")
    for p in skill_dir.rglob("*"):
        if p.is_symlink():
            raise VendorError(f"upstream has a symlink at {p.relative_to(root)}, which isn't supported")
    licence = next((root / n for n in LICENCE_NAMES if (root / n).is_file()), None)
    return skill_dir, licence


def override_frontmatter(skill_md: str, upstream: Upstream, commit: str) -> str:
    match = re.match(r"---\n(.*?\n)---\n", skill_md, re.DOTALL)
    if not match:
        raise VendorError("upstream's SKILL.md has no frontmatter")
    lines = match.group(1).splitlines()

    name_lines = [l for l in lines if re.match(r"name:", l)]
    names = [l.split(":", 1)[1].strip().strip("\"'") for l in name_lines]
    if names != [upstream.skill]:
        raise VendorError(
            f"upstream's skill is named {names}, so vendor it as a directory with that name"
        )

    starts = [i for i, l in enumerate(lines) if re.match(r"description:", l)]
    if len(starts) != 1:
        raise VendorError("upstream's SKILL.md must have exactly one description")
    start = end = starts[0]
    # A multi-line description continues on the following indented lines.
    while end + 1 < len(lines) and re.match(r"\s", lines[end + 1]):
        end += 1
    # A JSON string is also a valid YAML double-quoted scalar.
    lines[start : end + 1] = [f"description: {json.dumps(upstream.description)}"]

    notice = (
        f"<!-- Vendored from {upstream.tree_url(commit)}, with the description overridden. "
        "Update it with skills/vendor.py in the dotfiles rather than editing it by hand. -->"
    )
    body = skill_md[match.end() :].lstrip("\n")
    return "---\n" + "\n".join(lines) + "\n---\n\n" + notice + "\n\n" + body


def pin(upstream: Upstream, commit: str) -> None:
    file = SKILLS_DIR / upstream.skill / UPSTREAM_FILE
    text, count = re.subn(
        r'^commit = "[0-9a-f]{40}"$', f'commit = "{commit}"', file.read_text(), flags=re.M
    )
    if count != 1:
        raise VendorError(f"couldn't find exactly one commit line to update in {file}")
    file.write_text(text)


def status(skills: list[str]) -> int:
    behind = False
    for skill in skills or vendored_skills():
        upstream = Upstream.load(skill)
        latest = latest_commit(upstream)
        if latest == upstream.commit:
            print(f"{skill}: up to date")
        else:
            behind = True
            print(
                f"{skill}: upstream has changed since {upstream.commit[:12]}; review with "
                f"`skills/vendor.py diff {skill} {latest}`"
            )
    return 1 if behind else 0


def diff(skill: str, ref: str | None) -> int:
    upstream = Upstream.load(skill)
    target = resolve_commit(upstream, ref) if ref else latest_commit(upstream)
    if target == upstream.commit:
        print(f"{skill} is already vendored at {target}")
        return 0
    with tempfile.TemporaryDirectory() as tmp:
        sides = []
        for label, commit in (("pinned", upstream.commit), ("new", target)):
            (Path(tmp) / label).mkdir()
            skill_dir, licence = download(upstream, commit, Path(tmp) / label)
            side = Path(tmp) / f"{label}-view"
            shutil.copytree(skill_dir, side / upstream.path)
            if licence:
                shutil.copy2(licence, side / licence.name)
            sides.append(side)
        print(f"Upstream changes to {upstream.repo} from {upstream.commit} to {target}:\n")
        sys.stdout.flush()
        result = subprocess.run(["diff", "-ruN", "pinned-view", "new-view"], cwd=tmp)
        if result.returncode > 1:
            raise VendorError("diff failed")
        if result.returncode == 0:
            print("(no changes to the skill or the licence)")
    print(f"\nOnce reviewed, apply with `skills/vendor.py apply {skill} {target}`")
    return 0


def apply(skill: str, ref: str) -> int:
    upstream = Upstream.load(skill)
    commit = resolve_commit(upstream, ref)
    destination = SKILLS_DIR / skill
    with tempfile.TemporaryDirectory() as tmp:
        skill_dir, licence = download(upstream, commit, Path(tmp))
        if (skill_dir / UPSTREAM_FILE).exists():
            raise VendorError(f"upstream has its own {UPSTREAM_FILE}, which would clash")
        skill_md = override_frontmatter((skill_dir / "SKILL.md").read_text(), upstream, commit)
        for p in destination.iterdir():
            if p.name == UPSTREAM_FILE:
                continue
            shutil.rmtree(p) if p.is_dir() else p.unlink()
        shutil.copytree(skill_dir, destination, dirs_exist_ok=True)
        if licence and not any((destination / n).exists() for n in LICENCE_NAMES):
            shutil.copy2(licence, destination / licence.name)
        elif not licence:
            print(f"warning: {upstream.repo} has no licence at its root", file=sys.stderr)
    (destination / "SKILL.md").write_text(skill_md)
    pin(upstream, commit)
    print(f"Vendored {skill} at {commit}")
    return 0


def main(args: list[str]) -> int:
    match args:
        case ["status", *skills]:
            return status(skills)
        case ["diff", skill]:
            return diff(skill, None)
        case ["diff", skill, ref]:
            return diff(skill, ref)
        case ["apply", skill, ref]:
            return apply(skill, ref)
        case _:
            print(__doc__, file=sys.stderr)
            return 2


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except VendorError as e:
        print(f"error: {e}", file=sys.stderr)
        sys.exit(2)
