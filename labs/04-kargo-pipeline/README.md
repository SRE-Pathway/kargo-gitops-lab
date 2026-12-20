# Lab 04: Kargo moves releases dev → stage → prod

**Goal:** merging to `dev` ships to dev, merging to `main` ships to stage, and prod takes only a release that soaked in stage for 30 minutes, when a person promotes it.

## Concepts

```
 sample-app@dev ──CI──► dev-12-3f9c2ab ─► Warehouse dev  ─► Freight ─auto─► Stage dev   ─► env/homedepot/dev   ─► Argo CD homedepot-dev
 sample-app@main ─CI──► 1.4.0          ─► Warehouse main ─► Freight ─auto─► Stage stage ─► env/homedepot/stage ─► Argo CD homedepot-stage
                                                                     └─ soak 30m ─ manual ─► Stage prod ─► env/homedepot/prod ─► Argo CD homedepot-prod
```

| Kargo object | What it is here |
|---|---|
| **Warehouse** | Watches GHCR every minute. `dev` takes the newest `dev-*` build; `main` takes the highest semver. |
| **Freight** | One discovered image, by tag *and* digest. It's the thing that moves; it never changes. |
| **Stage** | One environment. It records which Freight it runs and where that Freight may come from. |
| **PromotionTask** `promote` | The steps every Stage runs to deploy a Freight (below). |
| **ProjectConfig** | Turns on auto-promotion for `dev` and `stage`. Prod has no policy, so it's always manual. |
| **Project** `homedepot` | The tenant boundary. In Lab 06, Home Depot's FDE gets rights here and nowhere else. |

### Rendered branches: why Kargo never pushes to `main`

The `promote` task:
1. clones `main` (read only) into `./src` and the branch `env/homedepot/<stage>` into `./out`;
2. sets the image tag **in the working copy** of the overlay;
3. runs `kustomize build` into `./out/manifests.yaml`;
4. commits and pushes to `env/homedepot/<stage>`, then tells Argo CD to sync that exact commit.

So `main` describes *how* the app is configured, and each env branch records *what was released*. Run `git log origin/env/homedepot/prod` to read prod's release history. If nine Stages (three clients × three envs) pushed to `main`, every promotion would move every Application and Kargo's health checks would flap.

**Gotcha: a config change on `main` doesn't deploy by itself.** The env branches are rendered at promotion time.
If you fix the overlay or base on `main` (say, a securityContext), each env picks it up only at its next promotion.
To apply it now, promote the Freight the Stage already runs: in the UI, open the Stage's current Freight and choose **Promote**, or run
`kargo promote --project homedepot --stage dev --freight <current>`. Prod still goes through the soak.

### The soak

Stage `prod` asks for Freight from Warehouse `main` **through** Stage `stage`, with `requiredSoakTime: 30m`.
- A release becomes promotable to prod only after it has run in stage, continuously, for 30 minutes.
- Kargo blocks the promotion button, the CLI and the API alike; there's no "just this once".
- In the UI, the Freight shows in the prod column as not yet available. Once the 30 minutes are up it becomes selectable, and the FDE promotes it.

## Steps

1. Dex and Kargo are installed by Argo CD from `platform/apps/`. Sign in at https://kargo.localtest.me as `platform@lab` / `lab-password`.
2. Apply the Home Depot pipeline (Argo CD takes this over in Lab 05):
   ```bash
   kubectl apply -k clients/homedepot/kargo
   ```
3. Give the Project its git credential (a fine-grained GitHub token, **Contents: read and write** on `kargo-gitops-lab` only):
   ```bash
   read -rs GITHUB_TOKEN && export GITHUB_TOKEN
   scripts/kargo-git-secret.sh homedepot
   ```
4. Create the three env Applications, which track the env branches:
   ```bash
   kubectl apply -f labs/04-kargo-pipeline/env-apps.yaml
   kubectl -n argocd delete application homedepot-dev-manual --ignore-not-found
   ```
5. Watch the dev and stage Stages promote on their own, then open https://app.dev.homedepot.localtest.me and https://app.stage.homedepot.localtest.me.
6. **Practise the soak quickly.** Shorten it on the live object, run the check, then put it back:
   ```bash
   kubectl -n homedepot patch stage prod --type json \
     -p '[{"op":"replace","path":"/spec/requestedFreight/0/sources/requiredSoakTime","value":"3m"}]'
   make verify LAB=04      # pushes to sample-app dev + bumps VERSION on main, then checks every step
   kubectl apply -k clients/homedepot/kargo   # back to 30m, the value in git
   ```
   From Lab 05, Argo CD owns these objects and undoes a patch, so the check waits the full 30 minutes.

## Check

`make verify LAB=04` proves, with real pushes:
- dev runs the new `dev-*` build;
- stage runs the new release;
- prod promotion is **refused** during the soak and prod is unchanged;
- after the soak the same request succeeds and prod runs the release;
- branches `env/homedepot/{dev,stage,prod}` exist and `main` has no Kargo commits.
