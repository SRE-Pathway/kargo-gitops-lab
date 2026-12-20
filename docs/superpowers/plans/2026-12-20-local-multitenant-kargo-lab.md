# Local Multi-tenant Kargo Lab (Phase 1: Labs 01–06 on kind) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A set of numbered labs, runnable on a Mac with kind, that build a multi-tenant GitOps release platform.
- Each client gets a dev → stage → (30 m soak) → prod release flow in Kargo.
- Each FDE can see and operate only their own client, and a test proves it.

**Architecture:**
- Two public repos in the `SRE-Pathway` GitHub organization:
  - `sample-app`: a Go app plus GitHub Actions that push images to GHCR;
  - `kargo-gitops-lab`: the labs, the platform as Argo CD apps, and the clients.
- Argo CD (app of apps) installs the platform components and generates the tenants from `clients/*`.
- Kargo builds each client's rendered manifests into branches `env/<client>/<env>`, which the Argo CD Applications track.
- Dex is the single sign-in provider for Argo CD and Kargo.
- Envoy Gateway serves `*.localtest.me` over HTTPS from a local CA.

**Tech Stack:** kind, Argo CD, Kargo, Kustomize, Envoy Gateway (Gateway API), cert-manager, Dex, Go 1.2x, GitHub Actions, GHCR, bash test scripts with `yq`, `kubeconform`, `curl` and `jq`.

**Spec:** `docs/superpowers/specs/2026-12-20-multitenant-kargo-gitops-lab-design.md`. Read it before any task.

**Scope:** this plan covers spec Labs 01–06 plus local cleanup. Lab 07 (GKE) and the GCP part of Lab 08 get their own plan once Phase 1 runs. That plan reuses the versions pinned here and what Phase 1 teaches.

**Deviations from the spec, decided while planning:**
- **Lab 02 and Lab 03 are swapped.** Lab 02 is now the sample app and CI; Lab 03 is Kustomize plus a manual Argo CD deploy. The overlays need a real image to deploy.
- **Dex moves into Lab 04,** with only the `platform@lab` user. Kargo runs with its admin account disabled, so it needs OIDC from the start. Lab 06 adds the FDE users and all tenant access rules.
- **Rendered branches** (spec §5.4, already updated): Kargo pushes to `env/<client>/<env>`, never to `main`.

## Global Constraints

- **Repos:** `github.com/SRE-Pathway/kargo-gitops-lab` and `github.com/SRE-Pathway/sample-app`, both **public**.
  - Image: `ghcr.io/sre-pathway/sample-app`. The GHCR package is made public once, by hand.
- **Local paths:**
  - `/Users/volodymyrrozdolsky/PlatformEngineering/kargo-gitops-lab` (this repo);
  - `/Users/volodymyrrozdolsky/PlatformEngineering/sample-app`.
- **Clients:** `homedepot`, `verizon`, `cvs`. Environments: `dev`, `stage`, `prod`.
  - App namespaces: `<client>-<env>`.
  - The Kargo Project and its namespace: `<client>`.
- **URLs:**
  - `https://argocd.localtest.me`, `https://kargo.localtest.me`, `https://dex.localtest.me`;
  - apps at `https://app.<env>.<client>.localtest.me`.
- **Branches:**
  - `sample-app`: `dev` and `main`;
  - GitOps repo: `main` plus Kargo-owned branches `env/<client>/<env>`.
- **Image tags:** dev builds `dev-<run_number>-<shortsha>`; main builds read `VERSION` as strict `x.y.z`.
  - Images are multi-arch, `linux/amd64` and `linux/arm64`, and carry the `org.opencontainers.image.created` label.
- **Soak:** prod `requiredSoakTime: 30m`. Prod is never auto-promoted. dev and stage auto-promote through `ProjectConfig`.
- **Warehouses:**
  - `dev`: `NewestBuild` with `allowTagsRegexes: ["^dev-"]`;
  - `main`: `SemVer`;
  - both: `interval: 1m`.
- **Local identities** (Dex built-in users, password `lab-password`, local-only dummies):
  - `platform@lab`: Kargo admin and Argo CD admin;
  - `alice@homedepot.lab`, `vic@verizon.lab`, `carl@cvs.lab`: one FDE per client.
- **FDE rights:**
  - Kargo: built-in `kargo-viewer` plus custom Role `fde-promoter` (`promotions` create/patch/update; the `promote` verb on stages `dev`, `stage`, `prod`). Never `kargo-admin`.
  - Argo CD: AppProject role `fde` with `get` and `sync` on `<client>/*`.
  - Kubernetes: Role `fde-readonly` (get/list/watch on pods, pods/log, events) in the three app namespaces.
- **Secrets:** no real secret is ever committed.
  - The GitHub token for Kargo lives only in Secret `gitops-repo` in each Kargo Project namespace, created by `scripts/kargo-git-secret.sh`.
  - The local CA key stays in `~/.kargo-lab/`.
- **Versions:** pin the latest stable releases on the day Task 0 runs, record them in `versions.env`, and check manifests against those versions' docs.
  - Floors: kind ≥ 0.24 (NetworkPolicy support in kindnet), Kargo ≥ 1.2 (`requiredSoakTime`).
- **Quotas, per app namespace:** `requests.cpu: 1`, `requests.memory: 1Gi`, `limits.cpu: 2`, `limits.memory: 2Gi`, `pods: 10`.
  - LimitRange defaults: request `50m`/`64Mi`, limit `200m`/`128Mi`.
- **Outward actions:** creating GitHub repos, the first push to each repo, and making the GHCR package public all need the user's confirmation at execution time.

## Review Focus

1. **Arm64 laptop vs amd64 images.** kind on Apple Silicon must pull arm64, and GKE later pulls amd64. A single-arch image fails with `exec format error`. → Task 2 test: the manifest list has both platforms.
2. **Forgot to bump `VERSION` on `main`.** CI must fail clearly rather than overwrite an existing tag. Overwriting would silently change what stage and prod run. → Task 2 test.
3. **Another client's FDE, or a guessed URL.** Alice calling Kargo or Argo CD for `cvs` resources must get a permission error, not empty-but-200 and not data.
   - If Kargo lists all project *names* to every signed-in user, the test fails, and that must be raised with the user, not relaxed. → Task 6 tests.
4. **A tenant claiming another tenant's hostname.** An HTTPRoute in `cvs-dev` with host `app.dev.homedepot.localtest.me` must be rejected by the Gateway (`Accepted=False`). → Task 5 test.
5. **Promoting to prod during the soak,** by API or by an impatient FDE in the UI. It must be refused with a soak message, and the prod app must stay on its old version. → Task 4 test.
   - Also: `clients/_template` must never generate Argo CD Applications (Task 5 test).

---

## File structure

```
kargo-gitops-lab/
  Makefile                      # up, down, static, verify LAB=NN
  versions.env                  # pinned versions (Task 0)
  README.md                     # lab index + prerequisites
  scripts/
    preflight.sh                # tools, versions, Docker memory ≥ 6 GiB, port 443 free
    up.sh / down.sh             # kind + CA + CoreDNS + Argo CD + root app / delete everything local
    lab-ca.sh                   # makes ~/.kargo-lab/ca.{crt,key}; Secret + ConfigMaps from it
    kargo-git-secret.sh <client> # Secret gitops-repo from $GITHUB_TOKEN
    new-client.sh <client>      # copy clients/_template, add Gateway listener
  kind/cluster.yaml             # hostPort 443 → nodePort 30443
  platform/
    bootstrap/root.yaml         # Application: recurse platform/apps/
    apps/*.yaml                 # one Argo CD Application per component, sync-wave annotated
    argocd/values.yaml          # Helm values used by up.sh (Argo CD is bootstrapped by Helm CLI)
    cert-manager/               # ClusterIssuer lab-ca, Certificate tls-platform
    gateway/                    # GatewayClass, Gateway platform, NodePort Service gateway-nodeport, platform HTTPRoutes
    coredns/coredns.yaml        # Corefile with *.localtest.me rewrite
    dex/                        # (values inline in apps/dex.yaml)
    tenants/                    # ApplicationSets tenants + tenant-envs
  clients/
    _template/                  # __CLIENT__ placeholders
    homedepot/ verizon/ cvs/
      kustomization.yaml        # resources: tenant/, kargo/
      tenant/                   # namespaces, quota, limitrange, netpols, AppProject, Certificate, k8s RBAC
      kargo/                    # project, projectconfig, warehouses, promotiontask, stages, fde roles
      app/base/  app/overlays/{dev,stage,prod}/
  labs/NN-name/README.md + verify.sh
  tests/
    lib.sh                      # assert_eq, assert_contains, eventually, get_token, kargo_rpc, argocd_api
    static.sh                   # render every kustomization + kubeconform + tests/static.d/*.sh
    static.d/*.sh               # yq assertions on rendered output
sample-app/
  main.go main_test.go go.mod Dockerfile VERSION
  .github/workflows/build.yml
```

---

### Task 0: Repo scaffold, preflight and test harness

**Files:**
- Create: `Makefile`, `versions.env`, `README.md`, `.gitignore`, `scripts/preflight.sh`, `tests/lib.sh`, `tests/static.sh`, `tests/static.d/00-sanity.sh`.

**Interfaces:**
- Produces, in `tests/lib.sh` (sourced by every `verify.sh` and static check):
  - `assert_eq <expected> <actual> <msg>`;
  - `assert_contains <haystack> <needle> <msg>`;
  - `assert_fails <msg> -- <cmd...>`;
  - `eventually <timeout_s> <interval_s> -- <cmd...>`: retries until exit 0;
  - `lab_curl <url>`: curl with `--cacert ~/.kargo-lab/ca.crt -fsS`;
  - `get_token <email> <client_id>`: Dex password grant, echoes the `id_token`;
  - `kargo_rpc <token> <Method> <json>`: POST to `https://kargo.localtest.me/akuity.io.kargo.service.v1alpha1.KargoService/<Method>`, echoes the body and exits non-zero on non-2xx;
  - `argocd_api <token> <path>`: GET `https://argocd.localtest.me/api/v1/<path>`.
  Each helper prints `PASS`/`FAIL <msg>`. A failure exits 1.
- Produces: `make static` runs `tests/static.sh`; `make verify LAB=NN` runs `labs/NN-*/verify.sh`.

- [ ] **Step 1:** Run `git init` in `kargo-gitops-lab`. Commit the spec and this plan as the first commit.
- [ ] **Step 2:** Write `tests/static.d/00-sanity.sh`.
  - It asserts `versions.env` defines `KIND_NODE_IMAGE ARGOCD_CHART KARGO_CHART KARGO_CLI CERT_MANAGER_CHART ENVOY_GATEWAY_CHART DEX_CHART`.
  - It asserts `kind version` is ≥ 0.24.
- [ ] **Step 3:** Run `make static`. Expect FAIL, because `versions.env` doesn't exist yet.
- [ ] **Step 4:** Write `versions.env` with the latest stable releases. Write `scripts/preflight.sh`:
  - checks `kind kubectl helm yq jq kubeconform gh go docker kargo argocd`;
  - checks Docker memory ≥ 6 GiB;
  - checks that nothing listens on :443;
  - prints install hints (`brew install …`; the Kargo CLI comes from GitHub releases at version `KARGO_CLI`).
  Write `tests/lib.sh`, `tests/static.sh` and the `Makefile`.
- [ ] **Step 5:** Run `make static` and `scripts/preflight.sh`. Expect PASS. Install the Kargo CLI if preflight says it's missing.
- [ ] **Step 6:** With the user's confirmation, run `gh repo create SRE-Pathway/kargo-gitops-lab --public --source . --push`, then commit `chore: scaffold, preflight, test harness`.

### Task 1: Lab 01 — kind, local CA, Envoy Gateway, CoreDNS rewrite, Argo CD

**Files:**
- Create: `kind/cluster.yaml`, `scripts/up.sh`, `scripts/down.sh`, `scripts/lab-ca.sh`, `platform/argocd/values.yaml`, `platform/bootstrap/root.yaml`.
- Create: `platform/apps/{cert-manager,envoy-gateway,gateway-config}.yaml`, `platform/cert-manager/*`, `platform/gateway/*`, `platform/coredns/coredns.yaml`.
- Create: `labs/01-cluster-and-argocd/{README.md,verify.sh}`, `tests/static.d/10-gateway.sh`.

**Interfaces:**
- Produces:
  - kind cluster `kargo-lab`;
  - Gateway `platform` in namespace `gateway`, with HTTPS listener `platform` (hostname `*.localtest.me`, cert `tls-platform`);
  - listeners `client-<name>`: hostname `*.<name>.localtest.me`, cert `tls-<name>`, `allowedRoutes` namespaces selector `tenant=<name>`;
  - Service `gateway-nodeport` in `envoy-gateway-system` (nodePort 30443 → envoy 10443);
  - ConfigMap `lab-ca` (key `ca.crt`) in namespaces `argocd`, `kargo` and `dex`;
  - ClusterIssuer `lab-ca`;
  - namespace label `platform=true` on `argocd`, `kargo` and `dex`, which the platform listener's `allowedRoutes` requires.
- Root app: `platform/bootstrap/root.yaml` recurses `platform/apps/`. **Every later task adds components only as files there.**
- Sync waves: cert-manager and envoy-gateway `0`, gateway-config `1`, dex `2`, kargo `3`, tenants `4`.
- `platform/argocd/values.yaml`:
  - turns on the Argo CD health check for `argoproj.io/Application`, so sync waves across apps work;
  - sets `server.insecure: true`, because TLS ends at the Gateway.

- [ ] **Step 1:** Write `tests/static.d/10-gateway.sh`. Render `platform/gateway` and assert:
  - listener `platform` hostname is `*.localtest.me`;
  - the `gateway-nodeport` nodePort is `30443`;
  - the Corefile contains a `rewrite name regex (.*)\.localtest\.me gateway-nodeport.envoy-gateway-system.svc.cluster.local` rule.
- [ ] **Step 2:** Write `labs/01-cluster-and-argocd/verify.sh`. It asserts:
  - `lab_curl https://argocd.localtest.me/healthz` returns 200;
  - a throwaway `curlimages/curl` pod run with the `lab-ca` ConfigMap mounted gets 200 from `https://argocd.localtest.me/healthz`, which proves the in-cluster rewrite and CA trust;
  - the root Application and every app in `platform/apps` are `Synced`/`Healthy`.
- [ ] **Step 3:** Run `make static` and `make verify LAB=01`. Expect FAIL.
- [ ] **Step 4:** Implement the files.
  - `up.sh` runs, in order: preflight; `kind create cluster` with the pinned node image; `lab-ca.sh`; apply the CoreDNS ConfigMap and restart CoreDNS; `helm install argocd` with the pinned chart; apply the root app.
  - `lab-ca.sh` uses `openssl` to create the CA only if it's missing, creates Secret `lab-root-ca` in `cert-manager`, and prints the `security add-trusted-cert` command for the user to run.
  - Platform UIs use HTTPRoutes in their own namespaces, attached to listener `platform`.
- [ ] **Step 5:** Run `make static`, `make up` and `make verify LAB=01`. Expect PASS. Run `make down && make up && make verify LAB=01` and expect PASS again; this is the idempotency check.
- [ ] **Step 6:** Write the Lab 01 README:
  - concepts: app of apps, Gateway API vs Ingress, and why pods need the CoreDNS rewrite;
  - steps, "you should see…", and a traffic diagram.
  Commit `feat(lab01): kind, gateway, CA, argocd`.

### Task 2: Lab 02 — `sample-app` and CI to GHCR

**Files:**
- Create: `sample-app/{main.go,main_test.go,go.mod,Dockerfile,VERSION,.github/workflows/build.yml}`.
- Create: `kargo-gitops-lab/labs/02-sample-app-ci/{README.md,verify.sh}`.

**Interfaces:**
- Produces: the app listens on `:8080`.
  - `GET /` returns HTML containing `version=<APP_VERSION> client=<CLIENT> env=<ENVIRONMENT>`.
  - `GET /healthz` returns 200 `ok`.
  - `APP_VERSION` is baked in at build time (build arg); `CLIENT` and `ENVIRONMENT` come from the runtime environment.
- Produces: tags `dev-<run_number>-<shortsha>` on a push to `dev`; `$(cat VERSION)` on a push to `main`.

- [ ] **Step 1:** Write `main_test.go`. With `httptest` and env `CLIENT=homedepot ENVIRONMENT=dev`, it asserts:
  - `/` contains `client=homedepot env=dev`;
  - `/` contains `version=` followed by the injected version;
  - `/healthz` returns 200 with body `ok`.
- [ ] **Step 2:** Run `go test ./...`. Expect FAIL.
- [ ] **Step 3:** Implement `main.go`, using only the standard library, with `var version = "unknown"` set through `-ldflags`. Write a multi-stage `Dockerfile` with a distroless runtime that passes `APP_VERSION` to ldflags. Set `VERSION` to `0.1.0`.
- [ ] **Step 4:** Run `go test ./...`. Expect PASS.
- [ ] **Step 5:** Write `build.yml`:
  - triggers on push to `dev` or `main`;
  - runs `go test`;
  - logs in to GHCR with `GITHUB_TOKEN` (`packages: write`);
  - sets up QEMU and Buildx;
  - uses `docker/metadata-action` to compute the tag by branch;
  - on `main`, **fails if `ghcr.io/sre-pathway/sample-app:<VERSION>` already exists** (`docker manifest inspect` succeeds), with the message `VERSION <x> already published — bump VERSION`;
  - builds and pushes `--platform linux/amd64,linux/arm64`.
- [ ] **Step 6:** Write `labs/02-sample-app-ci/verify.sh`. Given `$TAG`, it asserts:
  - `docker manifest inspect ghcr.io/sre-pathway/sample-app:$TAG` lists both `amd64` and `arm64`;
  - the image config has the `org.opencontainers.image.created` label.
- [ ] **Step 7:** With the user's confirmation:
  - create `SRE-Pathway/sample-app` (public);
  - push `main`, then create and push `dev`;
  - have the user make the GHCR package public in the org's package settings;
  - run verify with `TAG=0.1.0` and with the dev tag. Expect PASS.
  - Push `main` again without bumping `VERSION`. Expect the workflow to fail with the message above (Review Focus 2).
- [ ] **Step 8:** Write the Lab 02 README: two build streams and why they're tagged differently, and why multi-arch. Commit in each repo.

### Task 3: Lab 03 — Kustomize base and overlays for Home Depot, deployed by hand

**Files:**
- Create: `clients/homedepot/app/base/{kustomization,deployment,service,httproute}.yaml`.
- Create: `clients/homedepot/app/overlays/{dev,stage,prod}/kustomization.yaml`.
- Create: `clients/homedepot/tenant/{namespaces.yaml,certificate.yaml}`.
- Modify: `platform/gateway/gateway.yaml` (add listener `client-homedepot`).
- Create: `labs/03-kustomize-manual-deploy/{README.md,verify.sh,manual-app.yaml}`, `tests/static.d/20-overlays.sh`.

**Interfaces:**
- Produces: overlay `<env>` sets:
  - namespace `<client>-<env>`;
  - env vars `CLIENT=<client>` and `ENVIRONMENT=<env>`;
  - HTTPRoute hostname `app.<env>.<client>.localtest.me`, with `parentRefs` Gateway `platform`, sectionName `client-<client>`;
  - image `ghcr.io/sre-pathway/sample-app`. **The overlays on `main` carry no tag.** Base uses tag `0.1.0` as a placeholder that Kargo overrides.
  - `prod` also sets `nodeSelector`/`tolerations` placeholders through a Kustomize Component `components/prod-pool`. It's empty locally, and Phase 2 fills it in.
- Certificate `tls-homedepot` in namespace `gateway` has SANs `*.dev.homedepot.localtest.me`, `*.stage.homedepot.localtest.me` and `*.prod.homedepot.localtest.me`, from issuer `lab-ca`.
- Namespaces carry the label `tenant=homedepot`.

- [ ] **Step 1:** Write `tests/static.d/20-overlays.sh`. For each env, render the overlay and assert:
  - every namespaced object has `metadata.namespace == homedepot-<env>`;
  - the HTTPRoute hostname is `app.<env>.homedepot.localtest.me`;
  - the container env has `ENVIRONMENT=<env>`;
  - the image repo is `ghcr.io/sre-pathway/sample-app`.
- [ ] **Step 2:** Write `verify.sh`: `eventually 180 5 -- lab_curl https://app.dev.homedepot.localtest.me/`, then assert the body contains `client=homedepot env=dev`.
- [ ] **Step 3:** Run `make static` and `make verify LAB=03`. Expect FAIL.
- [ ] **Step 4:** Implement the files.
  - `manual-app.yaml` is a hand-written Application on `main`, path `clients/homedepot/app/overlays/dev`, applied with `kubectl apply` in the lab.
  - The namespaces and certificate are applied by hand too. Task 5 moves them under the ApplicationSet.
- [ ] **Step 5:** Run `make static`, push, and run `make verify LAB=03`. Expect PASS.
- [ ] **Step 6:** Write the Lab 03 README.
  - It ends by deleting the manual app.
  - It explains the problem Kargo solves: who changes the tag, and how a change moves from env to env.
  Commit.

### Task 4: Lab 04 — Dex (platform user), Kargo, the Home Depot pipeline, soak

**Files:**
- Create: `platform/apps/{dex,kargo}.yaml`, `platform/gateway/routes-dex-kargo.yaml`, `scripts/kargo-git-secret.sh`.
- Create: `clients/homedepot/kargo/{project,projectconfig,warehouses,promotiontask,stages}.yaml`.
- Create: `labs/04-kargo-pipeline/{README.md,verify.sh,env-apps.yaml}`, `tests/static.d/30-kargo.sh`.

**Interfaces:**
- Consumes: `get_token`, `kargo_rpc` and `eventually` from Task 0; the overlays from Task 3.
- Produces, in Dex: issuer `https://dex.localtest.me`, `enablePasswordDB`, password grant allowed. Static clients:
  - `kargo`: public, PKCE; redirects `https://kargo.localtest.me/login` and `http://localhost/auth/callback`;
  - `argo-cd`: secret `argo-cd-lab-secret`; redirects `https://argocd.localtest.me/auth/callback` and `http://localhost:8085/auth/callback`; used in Task 6.
  - Built-in user: `platform@lab`.
- Produces, in Kargo values:
  - `api.adminAccount.enabled: false`;
  - `api.oidc.enabled: true` with issuer and clientID `kargo`;
  - admins mapped from email `platform@lab`;
  - API TLS off, because the Gateway terminates TLS;
  - the CA bundle from ConfigMap `lab-ca` (use `api.cabundle`/`controller.cabundle` if the pinned chart has them; otherwise mount it and set `SSL_CERT_DIR`).
- Produces, Kargo objects in namespace `homedepot`:
  - Warehouses `dev` and `main`;
  - PromotionTask `promote`, with steps exactly as spec §5.4: vars `client`, `gitopsRepo` and `imageRepo`; push to branch `env/${{ vars.client }}/${{ ctx.stage }}`;
  - Stages `dev` (origin Warehouse `dev`, direct), `stage` (origin Warehouse `main`, direct) and `prod` (origin Warehouse `main`, sources stages `[stage]`, `requiredSoakTime: 30m`);
  - ProjectConfig with auto-promotion for `dev` and `stage`.
- Produces: Applications `homedepot-{dev,stage,prod}` in `env-apps.yaml`, applied by hand in this lab and generated by the ApplicationSet from Task 5 on.
  - Each targets branch `env/homedepot/<env>` and has the annotation `kargo.akuity.io/authorized-stage: homedepot:<env>`.

- [ ] **Step 1:** Write `tests/static.d/30-kargo.sh`. Render `clients/homedepot/kargo` and assert:
  - Stage `prod` has `requiredSoakTime: 30m` and `sources.stages: [stage]`;
  - ProjectConfig auto-promotes exactly `dev` and `stage`;
  - Warehouse `dev` has `allowTagsRegexes ["^dev-"]` and `NewestBuild`;
  - Warehouse `main` has `SemVer`;
  - no step pushes to `main`.
- [ ] **Step 2:** Write `verify.sh`, which takes `SOAK` from Stage `prod`'s live spec. With `T=$(get_token platform@lab kargo)`:
  1. Make an empty commit on `sample-app@dev` and push it. Within 600 s, the dev app body contains the new `dev-` tag.
  2. Bump the `VERSION` patch on `sample-app@main` and push. Within 600 s, the stage app shows the new `x.y.z`.
  3. Right away, `kargo_rpc $T PromoteToStage {project:homedepot, stage:prod, freight:<new>}` fails with a message mentioning soak, and the prod app body still shows the old version (Review Focus 5).
  4. After `SOAK` plus 60 s, the same call succeeds, and within 300 s prod shows `x.y.z`.
  5. `git ls-remote` shows branches `env/homedepot/{dev,stage,prod}`, and `main` has no Kargo commits.
- [ ] **Step 3:** Run `make static` and `make verify LAB=04`. Expect FAIL.
- [ ] **Step 4:** Implement the files.
  - Check the RPC method name and request shape against the pinned Kargo's proto before you rely on them.
  - Check `git-push` for an option to rebase on conflict and enable it if present: nine Stages now push to one repo.
  - Run `scripts/kargo-git-secret.sh homedepot`. It needs `GITHUB_TOKEN`, a fine-grained token with `contents: write` on `kargo-gitops-lab` only.
- [ ] **Step 5:** In this lab, `clients/homedepot/kargo` is applied by hand with `kubectl apply -k`, because Argo CD doesn't manage it until Task 5.
  - For practice, `kubectl patch` Stage `prod` to `requiredSoakTime: 3m`, run `make verify LAB=04` and expect PASS, then re-apply the file to restore `30m`.
  - `main` always says `30m`. From Task 5 on, Argo CD self-heal would undo a patch, so every later run of LAB 04 waits the full 30 m.
- [ ] **Step 6:** Write the Lab 04 README:
  - Warehouse → Freight → Stage;
  - why rendered branches;
  - how the soak works, and what an FDE sees in the UI while freight is soaking.
  Commit.

### Task 5: Lab 05 — client template, ApplicationSets, Verizon and CVS, quotas and network policies

**Files:**
- Create: `clients/_template/**` (with `__CLIENT__` placeholders), `clients/<client>/kustomization.yaml`.
- Create: `clients/<client>/tenant/{quota,limitrange,netpol,appproject}.yaml`.
- Create: `platform/tenants/{tenants,tenant-envs}.yaml`, `platform/apps/tenants.yaml`, `scripts/new-client.sh`.
- Create: `labs/05-multi-tenant/{README.md,verify.sh}`, `tests/static.d/40-tenants.sh`.
- Modify: move the Home Depot files into the template shape. Delete the hand-applied `env-apps.yaml` usage from the Lab 04 README; Lab 04 points ahead to Lab 05.

**Interfaces:**
- Produces: `scripts/new-client.sh <client>`:
  - copies `_template` to `clients/<client>` and replaces `__CLIENT__`;
  - adds listener `client-<client>` to `platform/gateway/gateway.yaml` with `yq`;
  - refuses names that already exist or aren't DNS labels.
- Produces: ApplicationSet `tenants`, a git directory generator on `clients/*` that excludes `clients/_template`.
  - Generates `<client>-tenant` in project `platform`, path `clients/<client>`.
  - The Kargo `Project` has sync-wave `-1`.
- Produces: ApplicationSet `tenant-envs`, a matrix of the same directories × list `[dev, stage, prod]`.
  - Generates `<client>-<env>` in project `<client>`, branch `env/<client>/<env>`, with the Kargo annotation.
- Network policies, per app namespace:
  - `default-deny-ingress`;
  - `allow-same-namespace`;
  - `allow-from-gateway` (namespaceSelector `kubernetes.io/metadata.name: envoy-gateway-system`).
- AppProject `<client>`: destinations `<client>-dev`, `<client>-stage` and `<client>-prod`; `clusterResourceWhitelist: []`.

- [ ] **Step 1:** Write `tests/static.d/40-tenants.sh`. For each client, render it and assert:
  - the namespaces and labels;
  - quota values equal Global Constraints;
  - three NetworkPolicies per app namespace;
  - AppProject destinations are only `<client>-*`.
  Also assert:
  - `new-client.sh test-x` into a temporary copy produces a tree identical to `cvs` after the name is substituted;
  - the ApplicationSet generator excludes `_template` (Review Focus).
- [ ] **Step 2:** Write `verify.sh`. It asserts:
  - 12 Applications (`<client>-tenant` and `-dev/-stage/-prod`) are `Synced`/`Healthy`, and no Application name contains `template`;
  - Kargo shows three projects;
  - a curl pod in `cvs-dev` cannot reach `sample-app.homedepot-dev.svc:8080` (it times out), but can reach `sample-app.cvs-dev.svc:8080`;
  - a test HTTPRoute in `cvs-dev` for `app.dev.homedepot.localtest.me` has parent status `Accepted=False` (Review Focus 4), and is then deleted;
  - `https://app.dev.{verizon,cvs}.localtest.me` serve their own client names after their first auto-promotion.
- [ ] **Step 3:** Run `make static` and `make verify LAB=05`. Expect FAIL.
- [ ] **Step 4:** Implement the files.
  - Run `new-client.sh verizon` and `new-client.sh cvs`, then `kargo-git-secret.sh` for each.
  - Remove the hand-applied Lab 03/04 apps, and let the ApplicationSet adopt the Home Depot ones.
- [ ] **Step 5:** Push, then run `make static` and `make verify LAB=05`. Expect PASS. Re-run `make verify LAB=04` and expect PASS, as a regression check.
- [ ] **Step 6:** Write the Lab 05 README, covering tenancy layers, and add the isolation table from spec §5.5. Commit.

### Task 6: Lab 06 — FDE access and the isolation proof

**Files:**
- Modify: `platform/apps/dex.yaml` (FDE users), `platform/argocd/values.yaml` (OIDC to Dex, `policy.default: ''`, scopes `[groups, email]`, platform admin by email, `oidc.tls.insecure.skip.verify: "true"` locally only, commented as Phase 2 removes it).
- Modify: `clients/_template` and each client's `kargo/fde.yaml` (ServiceAccount `fde` with claims, Role `fde-promoter`, RoleBindings to `fde-promoter` and `kargo-viewer`), `tenant/fde-k8s.yaml` (Role/RoleBinding `fde-readonly`), and `tenant/appproject.yaml` (role `fde`).
- Modify: `scripts/new-client.sh`, which now takes `--fde <email>`.
- Create: `labs/06-fde-access/{README.md,verify.sh}`, `tests/static.d/50-rbac.sh`.

**Interfaces:**
- Consumes: `get_token`, `kargo_rpc` and `argocd_api`.
- FDE claims: `rbac.kargo.akuity.io/claims: '{"email":["<fde-email>"]}'`. Phase 2 switches the key to `groups` with `SRE-Pathway:fde-<client>`.

- [ ] **Step 1:** Write `tests/static.d/50-rbac.sh`. For each client, assert:
  - no RoleBinding references `kargo-admin`;
  - `fde-promoter` lists exactly stages `dev`, `stage` and `prod`;
  - the AppProject role `fde` has only `get` and `sync` on `<client>/*`;
  - the claims email matches the client's FDE.
- [ ] **Step 2:** Write `verify.sh` as a matrix. For each FDE `F` of client `C`, and each other client `O`:
  - Kargo:
    - `ListProjects` with F's token returns exactly `[C]`;
    - `GetStage {project:O}` fails with permission denied;
    - `PromoteToStage {project:O, stage:dev}` fails;
    - `PromoteToStage {project:C, stage:dev, freight:<current>}` succeeds.
  - Argo CD:
    - `argocd_api` `applications` lists only `C-dev`, `C-stage` and `C-prod`;
    - `applications/O-dev` returns 403 or 404;
    - sync on `C-dev` succeeds;
    - `DELETE applications/C-dev` is refused.
  - Kubernetes:
    - `kubectl auth can-i get pods --as=F -n C-prod` is yes;
    - for `-n O-dev` it's no;
    - `create deployments -n C-dev` is no.
  - `platform@lab` sees all three projects.
- [ ] **Step 3:** Run `make static` and `make verify LAB=06`. Expect FAIL.
- [ ] **Step 4:** Implement the files. If `ListProjects` returns other clients' names despite correct RBAC, stop and report to the user with the evidence (Review Focus 3). Don't weaken the test.
- [ ] **Step 5:** Push, then run `make static`, `make verify LAB=06`, and re-run `make verify LAB=05`. Expect PASS.
- [ ] **Step 6:** Write the Lab 06 README:
  - the identity flow diagram (browser → Dex → token claims → Kargo SA claims / Argo CD project role);
  - a walkthrough: sign in as Alice in a private window, see only Home Depot, and watch a promotion to CVS fail.
  Commit.

### Task 7: Local cleanup, lab index and end-to-end rebuild

**Files:**
- Create: `labs/08-cleanup/README.md` (local section; the GCP section is a placeholder pointing to the Phase 2 plan).
- Modify: `README.md` (lab index, prerequisites, versions table from `versions.env`, cost note: Phase 1 is free apart from GitHub).

- [ ] **Step 1:** Run `make down`. Assert `kind get clusters` doesn't list `kargo-lab`, and print what remains: the GitHub repos, the GHCR images, `~/.kargo-lab`, and the CA trusted in the macOS keychain, with the commands to remove each.
- [ ] **Step 2:** Rebuild from scratch: `make up`, run each `kargo-git-secret.sh`, then `make verify` for LAB 01, 03, 04, 05 and 06. Expect all PASS. LAB 04 waits the full 30 m soak here.
- [ ] **Step 3:** Commit `docs: lab index and cleanup`.
