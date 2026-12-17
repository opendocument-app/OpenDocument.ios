# changelog.d

One file per pull request, named after its branch: `say-where-a-copy-is-saved.md`.
It holds the entries as they will read in `CHANGELOG.md`, under their Keep a
Changelog group:

```md
### Fixed

- Saving a file another app sent as a copy says where the copy was saved.
```

A file of its own per pull request means two pull requests never edit the same
lines. `scripts/changelog.py` prints what the next section says, with the groups
of all files merged. Before a release, `scripts/changelog.py cut <version>` writes
the entries into `CHANGELOG.md` and deletes the files. Edit the wording there, in
the same pull request.
