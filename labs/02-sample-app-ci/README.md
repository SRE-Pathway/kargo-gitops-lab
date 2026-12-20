# Lab 02: The app and its two build streams

**Goal:** every merge to `sample-app` produces an image in GHCR that Kargo can pick up.
Dev builds and release builds are tagged differently, so Kargo can tell them apart.

Repo: https://github.com/SRE-Pathway/sample-app. The workflow is `.github/workflows/build.yml`.

## Concepts

| Push to | Tag | Picked up by (Lab 04) | Why this shape |
|---|---|---|---|
| `dev` | `dev-<run>-<sha>`, e.g. `dev-7-3f9c2ab` | Warehouse `dev`, strategy `NewestBuild`, tags matching `^dev-` | Each tag is unique; Kargo orders them by build time |
| `main` | the contents of `VERSION`, e.g. `1.4.0` | Warehouse `main`, strategy `SemVer` | FDEs promote *release numbers*, not hashes |

- **Release tags are immutable.**
  - If `VERSION` was already published, the `main` build fails with `VERSION x.y.z already published — bump VERSION`.
  - Overwriting `1.4.0` would silently change what stage and prod run, even though Kargo shows "1.4.0" in both.
- **Multi-arch.** Your Mac runs kind on arm64, and GKE nodes (Phase 2) are amd64.
  - One build produces both: Buildx cross-compiles Go natively with `--platform=$BUILDPLATFORM`, so no slow emulation.
  - A single-arch image fails on the other machine with `exec format error`.
- **Build timestamp label.** `docker/metadata-action` adds `org.opencontainers.image.created`. Kargo's `NewestBuild` reads it to decide which dev build is newest.
- **Two streams, on purpose.** Dev runs what's on the `dev` branch. Stage, and after the soak prod, run what's on `main`.
  - Prod only ever receives a build that ran in stage. Kargo enforces that in Lab 04.

## Steps

1. Read `main.go`, `Dockerfile` and `.github/workflows/build.yml` in `sample-app`.
2. **Make the package public, once:** open https://github.com/orgs/SRE-Pathway/packages/container/package/sample-app, go to **Package settings → Change visibility → Public**.
   - The cluster pulls it without credentials, which keeps the lab focused on releases, not registry secrets.
3. Trigger a dev build: `git commit --allow-empty -m "try dev build" && git push` on branch `dev`.
4. Trigger a release: bump `VERSION` (e.g. `0.1.0` → `0.1.1`) on `main` and push.
5. Try the guard rail: push to `main` again *without* bumping `VERSION`. The run fails with the message above.

## You should see

- `gh run list -R SRE-Pathway/sample-app` shows a green run per push, and a red one for the un-bumped push.
- `make verify LAB=02` checks `0.1.0` and the newest `dev-*` tag. Both pass as multi-arch with a build timestamp.
- To check one specific tag: `TAG=0.1.1 make verify LAB=02`.

## Troubleshooting

| Symptom | Cause / fix |
|---|---|
| `is not published (or not public)` | The package is still private (step 2), or the run hasn't finished yet. |
| `VERSION 'x' is not x.y.z` | `VERSION` must be strict semver with three parts, such as `1.4.0`. Kargo's `SemVer` strategy ignores anything else. |
| A dev build isn't picked up later | Its tag must start with `dev-`. |
