# GitHub source release procedure

GitHub is the source and community channel. The paid, sandboxed app is released
through the Mac App Store. Never attach the App Store archive, exported package,
or any signed application binary to a GitHub release.

## First public snapshot

1. Finish changes and commit them in the private working repository. Confirm the
   macOS release-check workflow passes for that commit.
2. Run `scripts/prepare-public-source-repo.sh` and review the generated
   `.build/public-source-preview/larkdraw-<commit>/` candidate. It must be clean,
   have one root commit and no remote. Git archive export rules omit private
   store planning and machine-specific acceptance records. Check the included
   license, third-party notices, README, and absence of private history and
   build products.
3. Push the source from the clean candidate using Git. When `gh auth status`
   confirms repository-creation access, run `gh repo create larkdraw --public
   --source=. --remote=origin --push` from inside the candidate. Otherwise,
   create an empty public repository with no README, license, or `.gitignore`
   initialization, then run `git remote add origin <repository-url>` and
   `git push -u origin main` from inside the candidate. The website is only a
   fallback for creating the empty repository. Do not upload source files
   through the browser, push the private repository, or add the public remote
   to it. Git transport authentication is separate from GitHub CLI
   authentication, so a working `git push` does not imply that
   `gh release create` is available.
4. Confirm the public repository shows only the sanitized snapshot and hosted
   checks pass. Then create a version tag on that public snapshot, push the tag,
   and publish bilingual notes using
   `design/github-source-release-template.md`. Use `gh release create` to
   attach the source archive and checksum. Do not create the release tag before
   source CI passes.

## Subsequent source releases

1. Commit and validate the next source revision in the private repository.
2. Run `scripts/prepare-source-release.sh`; this creates a source-only archive
   and a SHA-256 file for the committed tree. Review both outputs.
3. In a clean clone of the public repository, replace the tracked snapshot with
   the contents of the reviewed archive while keeping the public clone's `.git`
   directory. Review the complete diff, especially deletions, generated files,
   notices, and the source commit identifier. Commit the snapshot update to the
   public repository. Never merge or cherry-pick private history.
4. Create and push a version tag on that public commit only after CI passes and
   the archive checksum has been verified. Publish notes with the source commit,
   test counts and skips, known limits, and the matching archive and
   `SHA256SUMS` files. Verify the uploaded checksum.

For example, after the archive has been prepared from the clean public checkout:

```sh
git tag -a v0.1.0 -m "larkdraw 0.1.0"
git push origin v0.1.0
```

Create the GitHub Release with `gh release create` when GitHub CLI is already
authorized. GitHub CLI credentials are independent of Git push credentials.
The source tree is always pushed by Git from the clean candidate. If release
asset publishing needs a different authorized client, use it only for the
archive and `SHA256SUMS`, never to upload or replace the source tree. Confirm the
release page shows the intended tag, notes, both assets, and a matching
checksum.

Use monotonically increasing semantic version tags such as `v0.1.0` and do not
reuse a published tag. Keep each release's validation claims tied to the CI run
for the exact public source commit. A source archive checksum establishes file
integrity; it does not establish an Apple signature or notarization.
