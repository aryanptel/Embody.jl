# Changelog entries

Each pull request that users can notice adds one file to this folder and leaves `CHANGELOG.md` alone. Pull requests
then do not conflict in the changelog.

- Name the file after the topic, for example `auto-arrange.md`.
- Write the entry as it shall appear in `CHANGELOG.md`: one or more list items, no heading.

```markdown
- **Open** in the editor finds the other files that a model uses
```

For a release, `bin/release_changelog 0.2.0` moves all entries into a new section of `CHANGELOG.md` and deletes their
files. The entries are sorted by file name. Edit their order and wording by hand before you commit.
