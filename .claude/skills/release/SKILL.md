---
name: release
description: Draft the release highlights, then create and push the version tag that starts the release pipeline.
argument-hint: "<version, e.g. 1.5.0 or 1.5.0-preview.1>"
disable-model-invocation: true
---

# Release Jellyflix

Release version: $ARGUMENTS

Pushing a `v*` tag builds the app and publishes it on GitHub, TestFlight and Google Play. A release also prepares the App Store version. The tag message becomes the release summary. CI adds the commit list, so don't write one.

If no version was given, propose one based on the changes and ask.

## 1. Check

- Run `git fetch origin --tags`. The release commit is `origin/main`. Pin its SHA and use it as `<sha>` in every step.
- The tag is `v<version>`: `vX.Y.Z` for a release, `vX.Y.Z-preview.N` for a preview. Stop if it already exists.
- CI only runs on pull requests, so commits pushed directly to `main` are unchecked. Look for a passed run with `gh run list --workflow ci.yml --commit <sha>`. If there is none, check out `<sha>` and run the commands from `.github/workflows/ci.yml` locally. Tell the user about any failure.

## 2. Read the changes

```bash
python3 .github/scripts/release_notes.py <tag> --ref <sha> --print-previous
git log --no-merges --stat <previous>..<sha>
```

Commit subjects are often vague, so read the diff of anything that could be notable. Only claim what the code does. Skip features that are unfinished (`wip`) or were reverted.

## 3. Draft the summary

Write it in English to a temporary file outside the repository:

```markdown
## What's new
- **Short name:** What the user gets, in one sentence.

## Breaking changes
- **iOS/macOS:** What stops working or what is now required.
- **Android:** The same for Android.

Also: bug fixes and updated translations, including 2 new languages.

Thanks to Name, Name and all translators!
```

The same text goes to GitHub, TestFlight, the App Store and Google Play.

- **What's new:** at most three changes, most important first. Fewer is fine. Only include what affects users directly or indirectly: no class names, CI, refactoring or dependency updates.
- **Breaking changes:** things like dropped OS versions, removed features or lost settings. Compare the minimum OS versions with the previous release. Leave the section out if there are none.
- **Platform lines:** start a line that only concerns some platforms with their names, as above. The script leaves `iOS`, `iPadOS` and `macOS` lines out of Google Play, and `Android`, `Windows` and `Linux` lines out of TestFlight and the App Store. Don't name other platforms anywhere else, because Apple can reject that.
- **Also:** sum up the rest in one line. Name only what is really in there, so mention performance only if something got faster.
- **Thanks:** name everyone who contributed code since the previous release, and thank the translators as a group. Take the names from `git log --no-merges --format='%an | %s' <previous>..<sha>`. Leave out the maintainer (Jonathan, jdk-21), bots and AI tools. Weblate commits are translations. List each person once, without `@`. Leave out a group that has nobody in it.
- **Length:** the script reports the length for Google Play, which allows 500 characters. If it is too long, shorten the sentences.

Render it and read the result:

```bash
python3 .github/scripts/release_notes.py <tag> --ref <sha> --summary <file> --out <temporary directory>
```

## 4. Get approval

Show the user the summary, the tag, the commit, the previous release and the number of changes. Ask whether to create and push the tag. Apply any edits and ask again. Do not tag without a clear yes to this text.

## 5. Tag and push

The first line of the tag message is the title, and everything after the blank line is the summary. `--cleanup=verbatim` keeps the `##` headings, which git would otherwise remove as comments.

```bash
{ printf 'Jellyflix <version>\n\n'; cat <file>; } | git tag -a <tag> <sha> --cleanup=verbatim -F -
git push origin refs/tags/<tag>
```

Push only this tag. Tell the user that a release still has to be submitted for review in App Store Connect and published in the Play Console, where CI leaves it as a draft. A preview needs neither. Then give the user the link to the run from `gh run list --workflow deploy.yml --limit 1`.
