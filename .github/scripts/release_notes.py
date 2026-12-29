#!/usr/bin/env python3
"""Build the release notes for a tag.

The summary is the body of the annotated tag (everything after its first line).
Below it comes every commit since the previous release, without merge commits.

Writes to --out:
  release.md               GitHub release
  apple.txt                TestFlight "What to Test" and App Store "What's New"
  whatsnew/whatsnew-en-US  Google Play "What's new"
"""

import argparse
import re
import subprocess
from pathlib import Path

REPO_URL = "https://github.com/jellyflix-app/jellyflix"
# Last release before the v* tags. It was tagged on the old stable branch, so
# git describe can't find it from main.
LEGACY_RELEASE = "1.4.886"
APPLE_LIMIT = 4000
PLAY_LIMIT = 500
# Apple can reject notes that mention other platforms, so each store only gets
# its own "- **Platform:** ..." lines.
APPLE_LINE = re.compile(r"^- \*\*(iOS|iPadOS|macOS)\b.*:\*\*")
OTHER_LINE = re.compile(r"^- \*\*(Android|Windows|Linux)\b.*:\*\*")
TRANSLATION = re.compile(r"\btranslat(ed|ion) using Weblate\b", re.IGNORECASE)


def git(*args, check=True):
    result = subprocess.run(
        ["git", *args],
        check=check,
        stdout=subprocess.PIPE,
        stderr=None if check else subprocess.DEVNULL,
        encoding="utf-8",
    )
    return result.stdout.strip()


def previous_release(tag, ref):
    """A preview follows the last tag, a stable release the last stable one."""
    args = ["describe", "--tags", "--abbrev=0", "--match", "v*"]
    if "-" not in tag:
        args += ["--exclude", "*-*"]
    # Without any v* tag yet, describe fails and the legacy release is used.
    return git(*args, f"{ref}^", check=False) or LEGACY_RELEASE


def tag_summary(tag):
    # A lightweight tag would return the commit message here.
    if git("cat-file", "-t", f"refs/tags/{tag}") != "tag":
        return ""
    return git("for-each-ref", "--format=%(contents:body)", f"refs/tags/{tag}")


def commits_since(previous, ref):
    log = git("log", "--no-merges", "--format=%h%x1f%an%x1f%s", f"{previous}..{ref}")
    return [line.split("\x1f", 2) for line in log.splitlines()]


def details(title, commits):
    lines = []
    for sha, author, subject in commits:
        text = f"{subject} ({author})".replace("<", "&lt;")
        lines.append(f"- {text} [`{sha}`]({REPO_URL}/commit/{sha})")
    summary = f"<details>\n<summary>{title} ({len(commits)})</summary>"
    return "\n".join([summary, "", *lines, "", "</details>"])


def without_lines(markdown, pattern):
    """Drop matching lines, and any heading that has nothing left below it."""
    text = "\n".join(l for l in markdown.splitlines() if not pattern.match(l))
    return re.sub(r"^## .*\n+(?=^## |^[^#\-\n]|\Z)", "", text, flags=re.MULTILINE)


def plain_text(markdown):
    text = re.sub(r"\[([^\]]+)\]\([^)]+\)", r"\1", markdown)
    text = re.sub(r"^#+\s*", "", text, flags=re.MULTILINE)
    return text.replace("**", "").replace("`", "").strip()


def fit(text, limit):
    """Drop whole lines from the end until the text fits."""
    if len(text) <= limit:
        return text
    lines = text.splitlines()
    while len(lines) > 1 and len("\n".join(lines)) > limit:
        lines.pop()
    return "\n".join(lines)[:limit].strip()


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("tag", help="release tag, e.g. v1.5.0")
    parser.add_argument("--ref", help="commit to release (default: the tag)")
    parser.add_argument("--summary", type=Path, help="read the summary from a file")
    parser.add_argument("--out", type=Path, help="output directory")
    parser.add_argument("--print-previous", action="store_true")
    args = parser.parse_args()

    ref = args.ref or f"refs/tags/{args.tag}"
    previous = previous_release(args.tag, ref)
    if args.print_previous:
        print(previous)
        return
    if not args.out:
        parser.error("--out is required")

    if args.summary:
        summary = args.summary.read_text(encoding="utf-8").strip()
    else:
        summary = tag_summary(args.tag)

    commits = commits_since(previous, ref)
    translations = [c for c in commits if TRANSLATION.search(c[2])]
    changes = [c for c in commits if not TRANSLATION.search(c[2])]

    sections = [summary] if summary else []
    if changes:
        sections.append(details("All changes", changes))
    if translations:
        sections.append(details("Translations", translations))
    sections.append(
        f"**Full diff:** [{previous}...{args.tag}]"
        f"({REPO_URL}/compare/{previous}...{args.tag})"
    )

    apple = plain_text(without_lines(summary, OTHER_LINE))
    play = plain_text(without_lines(summary, APPLE_LINE))
    fallback = "Bug fixes and improvements."

    whatsnew = args.out / "whatsnew"
    whatsnew.mkdir(parents=True, exist_ok=True)
    files = {
        args.out / "release.md": "\n\n".join(sections),
        args.out / "apple.txt": fit(apple or fallback, APPLE_LIMIT),
        whatsnew / "whatsnew-en-US": fit(play or fallback, PLAY_LIMIT),
    }
    for path, content in files.items():
        path.write_text(content + "\n", encoding="utf-8")

    print(f"{previous}..{args.tag}: {len(changes)} changes, {len(translations)} translations")
    print(f"Google Play text: {len(play)} of {PLAY_LIMIT} characters")
    if len(play) > PLAY_LIMIT:
        print("Too long, the last lines are missing on Google Play.")


if __name__ == "__main__":
    main()
