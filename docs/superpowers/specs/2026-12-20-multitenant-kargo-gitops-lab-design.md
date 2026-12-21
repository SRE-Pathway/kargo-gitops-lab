# Multi-tenant Kargo GitOps Lab — Design

Date: 2026-12-20 · Status: draft for approval

## 1. Intent and why

A hands-on learning project for running releases the GitOps way with **Kargo + Argo CD + Kustomize**.
It starts on a laptop (kind) and finishes with a walkthrough on **GKE**. The scenario is a platform team
serving several clients (Home Depot, Verizon, CVS) on one cluster. Each client has an assigned
**FDE (forward-deployed engineer)** who runs releases for that client only, through Kargo, on a
per-client subdomain. The aim is to learn the moving parts by building them layer by layer, not to ship a
production platform.

## 2. Goals, non-goals, anti-goals

**Goals**
- Release flow per client:
  - Merge to the app's `dev` branch → CI builds an image → deployed to **dev** automatically.
  - Merge to `main` → CI builds a versioned image → deployed to **stage** automatically.
  - After the build has spent **30 minutes in stage**, the FDE promotes it to **prod** by hand.
- Multi-tenancy on one cluster. Each client gets:
  - its own Kargo Project;
  - its own Argo CD AppProject;
  - three namespaces (`<client>-dev`, `<client>-stage`, `<client>-prod`), each with a quota and default-deny network policies.
- FDE isolation: an FDE signs in to the shared Kargo and Argo CD UIs and sees and operates only their own client.
  Isolation is **proven by a test**, not only claimed.
- A subdomain strategy that works the same locally and on GKE: `app.<env>.<client>.<base-domain>`.
- Adding a client takes one folder copied from a template plus one list entry.
- A set of numbered labs, each with a guide, the YAML to inspect and a "you should see…" check.
  This follows the style of the user's existing `Crossplane-GCP-Labs` repo.

**Non-goals**
- Production hardening: HA control planes, backups, disaster recovery, SSO through a real corporate IdP.
- A separate prod cluster, or a cluster per client. The user explicitly chose a single cluster.
- Kargo Enterprise features: promotion windows, auto-rollback.
- Per-client Kargo instances.

**Anti-goals** (the lab fails even if it "works" when any of these is true)
- A bootstrap script that hides the pieces. Every lab must leave the learner able to explain what each new resource does.
- An FDE who can see or promote another client's freight. Freight is Kargo's name for a release bundle.
- Prod receiving a build that did not go through stage and its soak.

## 3. Constraints and decisions already made (by the user)

| Decision | Choice |
|---|---|
| Release tool chain | Kargo + Argo CD + Kustomize |
| Branch model | `dev` branch → dev; `main` → stage → (30 m soak) → prod. Two build streams, not one promoted artifact. |
| Cluster layout | **One cluster**; three namespaces per client per environment |
| Source / CI / registry | **GitHub repos + GitHub Actions + GHCR** (real CI, both locally and on GKE) |
| Learning format | **Numbered labs**, one layer per lab |

Environment: macOS. `kind`, `kubectl`, `argocd`, `docker` and `gcloud` are installed. The `kargo` CLI is not.
GKE provisioning should reuse the user's Crossplane work in `../Crossplane-GCP-Labs` (`gke-xrd.yaml`, `gke-composition.yaml`).

## 4. Approaches considered

**Release model**
- **A. One trunk, promote one artifact through dev → stage → prod.** This is Kargo's native model.
- **B. Two branches, two Warehouses (chosen).** `dev` builds feed dev, and `main` builds feed stage and then prod.
  - Matches how the user's client teams work.
  - Trade-off: dev tests a different build than ships, which is accepted.

**Cluster layout**
- **A. One cluster with namespaces (chosen).** Cheapest, and identical on kind and GKE.
- **B. A shared non-prod cluster plus a prod cluster.** Rejected for this demo because of cost.
- **C. A cluster per client.** Rejected: too costly, and it doesn't fit the "namespace per client" model.

**Source and CI**
- **A. GitHub + Actions + GHCR (chosen).** Real merge triggers, and the setup is portable to GKE.
- **B. Fully offline (Gitea + an in-cluster registry + a `make` script).** Rejected: the CI would have to be rebuilt for GKE.

**Lab structure**
- **A. Numbered incremental labs (chosen).** Learning by building.
- **B. A one-shot bootstrap plus a tour.** Rejected: it hides the pieces, which is an anti-goal.

**Kargo UI tenancy**
- **One shared Kargo instance with per-project access control (chosen).**
- **A Kargo instance per client.** Rejected: heavy, and it adds little isolation on one cluster.

## 5. Design

### 5.1 Repositories

Two public GitHub repos in the `SRE-Pathway` organization (github.com/SRE-Pathway):

1. **`sample-app`** — the source code plus CI.
   - A tiny Go HTTP server that renders its version, client and environment, all from environment variables.
   - Branches: `dev` and `main`.
   - Image: `ghcr.io/sre-pathway/sample-app`.
2. **`kargo-gitops-lab`** — this project: the labs, platform manifests and client config. It is also the GitOps repo
   that Argo CD reads and Kargo writes to.

*Visibility (Claude's call):* both repos are **public**, so Argo CD needs no repo credentials and the tenant template stays focused on isolation. They hold no secrets: tokens live only in cluster Secrets.

*Simplification (Claude's call):* all three clients deploy the same `sample-app` image. The client template
takes the image repository as a parameter, so a per-client product is a one-line change.

### 5.2 CI and image tags (in `sample-app/.github/workflows/`)

| Trigger | Tag | Why |
|---|---|---|
| push to `dev` | `dev-<run_number>-<shortsha>` | A unique tag for each dev build. Kargo picks the newest by build time. |
| push to `main` | `<major>.<minor>.<patch>` (e.g. `1.4.0`) | The FDE sees release numbers. Kargo picks the highest semantic version. |

Tagging rules:
- Images carry the `org.opencontainers.image.created` label, which `docker/metadata-action` adds. Kargo's `NewestBuild` strategy needs it to order builds reliably.
- The version scheme on `main` is left to the builder, for example a `VERSION` file or `release-please`. The only requirement is a strict three-part `x.y.z` tag.
- GHCR packages are **public**, so neither kind nor GKE needs pull secrets. This is Claude's call, to keep the lab focused.

### 5.3 GitOps repo layout (`kargo-gitops-lab`)

```
README.md                         # lab index
labs/01-…/README.md … labs/08-…   # guides, each ending with a verify step
platform/                         # cluster-scoped, owned by the platform team
  bootstrap/                      # root Argo CD Application (app of apps)
  argocd/  kargo/  dex/  cert-manager/  gateway/  external-dns/
  tenants/                        # ApplicationSet: one tenant per folder in clients/
clients/
  _template/                      # copied to create a client
  homedepot/
    tenant/                       # namespaces, quotas, network policies, AppProject, Argo CD RBAC, Kargo Project + roles
    kargo/                        # Warehouses, Stages, ProjectConfig, git credential reference
    app/base/                     # Deployment, Service, HTTPRoute
    app/overlays/{dev,stage,prod}/
  verizon/  cvs/
docs/superpowers/specs/           # this document
```

An Argo CD **ApplicationSet** with a git directory generator over `clients/*` creates three things per client:
- one Application for `tenant/` and `kargo/`, in the platform-owned project;
- three Applications `<client>-{dev,stage,prod}`, each tracking rendered branch `env/<client>/<env>` (section 5.4), in the client's own AppProject. `clients/_template` is excluded.

An Argo CD AppProject can limit which repos a project uses but not which paths. Isolation is therefore enforced by each AppProject's **destinations**, `<client>-*` namespaces only, plus the fact that each client's Kargo writes only its own `env/<client>/*` branches.

### 5.4 Kargo model, per client

The Kargo Project is named `<client>`, which is also its namespace. On a single cluster, namespace names must not
collide with the `<client>-<env>` app namespaces; Project `homedepot` and namespace `homedepot-dev` don't.

- **Warehouse `dev`:** subscribes to `ghcr.io/sre-pathway/sample-app` with `imageSelectionStrategy: NewestBuild` and `allowTagsRegexes: ["^dev-"]`.
- **Warehouse `main`:** the same repository with `imageSelectionStrategy: SemVer`, which ignores non-semver `dev-*` tags.
- **Stage `dev`:** requests freight from Warehouse `dev` directly.
- **Stage `stage`:** requests freight from Warehouse `main` directly.
- **Stage `prod`:**
  - requests freight with origin Warehouse `main` and `sources.stages: [stage]`, plus `requiredSoakTime: 30m`;
  - Kargo blocks both manual and automatic promotion until the soak is met (confirmed in the Kargo docs);
  - the freight must also be verified in `stage`.
- **ProjectConfig:** `promotionPolicies` with `autoPromotionEnabled: true` for `dev` and `stage` only. Prod is never automatic.

Promotion steps, defined once per client in a `PromotionTask` and used by all three Stages. This is the **rendered-branch** pattern:
1. `git-clone` the GitOps repo. Check out `main` to `./src`, and branch `env/<client>/<env>` to `./out` (`create: true`).
2. `git-clear` `./out`.
3. `kustomize-set-image` in `./src/clients/<client>/app/overlays/<env>`, using the tag from the Stage's freight. This changes only the working copy and is never committed to `main`.
4. `kustomize-build` that overlay into `./out/manifests.yaml`.
5. `git-commit` and `git-push` to `env/<client>/<env>`.
6. `argocd-update` Application `<client>-<env>`, with `desiredRevision` set to the new commit. The Application tracks branch `env/<client>/<env>` and carries the `kargo.akuity.io/authorized-stage: <client>:<env>` annotation.

*Changed after approval (2026-12-20, Claude):*
- The approved draft pushed the overlay change straight to `main`. With nine Stages sharing one `main`, every promotion moves `main` under every other Application. Kargo would then see each Application as synced to a revision other than the one it promoted, and Stage health, and with it soak eligibility, would flap.
- One branch per client per env gives each Stage its own history. The release record stays in git (`git log env/homedepot/prod`).
- Side effect: `main` overlays hold no image tag. The tag lives only in the rendered branch.

*Stretch goal (optional, in Lab 4):* prod promotions open a PR (`git-open-pr`) rather than pushing directly.

*Lab knob (Claude's call):*
- The soak is 30 m as specified.
- Lab 4 shows how to drop it to `3m` while practising, and Lab 5 sets it back.

**Git credentials:** each Kargo Project holds its own git credential Secret, labelled `kargo.akuity.io/cred-type: git`.
For the lab this is one fine-grained GitHub token with write access to `kargo-gitops-lab`. It is a known
isolation gap, since every client's token can write the whole repo. Section 7 names the fix (a GitOps repo per client) for later.

### 5.5 Tenant isolation

| Layer | Per client |
|---|---|
| Namespaces | `<client>-dev`, `<client>-stage`, `<client>-prod` (plus Kargo Project namespace `<client>`). Label `tenant=<client>` on all. |
| Quotas | A `ResourceQuota` and `LimitRange` in each app namespace |
| Network | Default-deny ingress. Allow from the gateway namespace and from the same namespace. No traffic across tenants. |
| Argo CD | An `AppProject <client>`: source repo `kargo-gitops-lab`, destinations `<client>-*` only, no cluster-scoped resources |
| Argo CD RBAC | AppProject role `fde` (defined inside the AppProject, so the tenant stays self-contained): `get` and `sync` on `<client>/*`, bound to the FDE identities. The global `policy.default` is empty, so a signed-in user sees nothing by default. |
| Kargo RBAC | ServiceAccount `fde` in namespace `<client>`, annotated `rbac.kargo.akuity.io/claims` with the FDE identities. Bound to the built-in `kargo-viewer` role and to a custom `fde-promoter` Role (`create/patch/update` on `promotions`, the `promote` verb on stages `dev`, `stage`, `prod`). FDEs do **not** get `kargo-admin`, so they can't edit Warehouses or Stages; those changes go through git. |
| Kubernetes | Role `fde-readonly` (view pods, logs, events) in the three app namespaces. On kind it is tested with `kubectl --as/--as-group`; on GKE it binds to Google identities (section 5.8). |
| Workloads (GKE) | A Kubernetes ServiceAccount per client, tied through Workload Identity to a Google service account `<client>-app@` that has no permissions by default |

Platform team: `kargo-admin` and Argo CD `role:admin`, mapped from a `platform-admins` identity.

### 5.6 Identity

- **Locally:** one standalone **Dex**, shared by Argo CD and Kargo as their OIDC provider.
  - Built-in users: `platform@lab`, `alice@homedepot.lab`, `vic@verizon.lab`, `carl@cvs.lab`.
  - Dex's built-in users may not carry group claims, so local RBAC maps by **email**. Kargo supports `email` claims; Argo CD's policy uses `scopes: '[groups, email]'`.
- **On GKE (Lab 7):** Dex switches to the **GitHub connector**.
  - The FDE mapping moves from emails to GitHub teams (`SRE-Pathway:fde-homedepot`, …) by changing only the claim values in `clients/<client>/tenant/`.
  - This lets learners see that the access model is identity-provider agnostic.

### 5.7 DNS and URLs

| Thing | Local (`localtest.me` resolves to 127.0.0.1) | GKE |
|---|---|---|
| Argo CD | `argocd.localtest.me` | `argocd.platform.arwest.dev` |
| Kargo UI/API | `kargo.localtest.me` | `kargo.platform.arwest.dev` |
| Dex | `dex.localtest.me` | `dex.platform.arwest.dev` |
| Client app | `app.<env>.<client>.localtest.me` | `app.<env>.<client>.platform.arwest.dev` |

- **Gateway API, not Ingress.** The ingress-nginx project is retired, so the lab uses Gateway API in both places.
  - Locally: **Envoy Gateway**, reached through a kind port mapping on 80/443.
  - On GKE: the **GKE Gateway** (`gke-l7-global-external-managed`).
  - Each client's `HTTPRoute` lives in its app overlay.
- **TLS locally:** cert-manager with a local CA, so the OIDC issuer URLs are HTTPS. The learner trusts the CA in the browser. Pods get the CA bundle.
- **Pods reaching `*.localtest.me` inside kind:** the name resolves to 127.0.0.1 inside a pod, which breaks OIDC calls from Argo CD and Kargo to Dex.
  The fix is a **CoreDNS rewrite** sending `*.localtest.me` to the Envoy Gateway Service. It is explained in Lab 1 as a learning point.
- **On GKE:**
  - One Cloud DNS public zone, `platform.arwest.dev`. The user owns `arwest.dev` and adds NS records at its registrar to delegate this subdomain; the apex stays where it is.
  - The GCP project is the user's own, with billing enabled.
  - **ExternalDNS** (source `gateway-httproute`) creates the records, using Workload Identity for `roles/dns.admin` on that zone only.
  - Certificates come from **Certificate Manager**, validated through DNS authorizations and attached to the Gateway via one certificate map:
    - three wildcards per client: `*.dev.<client>.platform.arwest.dev`, `*.stage.<client>…` and `*.prod.<client>…` (a wildcard covers only one label);
    - one wildcard for the platform UIs: `*.platform.arwest.dev`.

### 5.8 GKE walkthrough (Lab 7)

1. Provision through Crossplane. *Claude's call:* copy `gke-xrd.yaml` and `gke-composition.yaml` from `../Crossplane-GCP-Labs` into `platform/crossplane-gke/` here as a **v2** API, and leave the user's other repo untouched.
   - Why a copy is needed: the existing API pins `e2-standard-2`, 1–2 nodes and one untainted pool, and has no Workload Identity, Gateway API or Dataplane V2. Dataplane V2 can only be chosen when the cluster is created.
   - What v2 adds: a `prod` pool with a taint, those three features, and machine type `e2-standard-4` with 2–3 shared nodes, because two small nodes can't fit the platform plus nine apps.
   - Where Crossplane runs: on the lab's local kind cluster, which acts as the management cluster for GKE.
   - The cluster is GKE Standard and **zonal**, to keep cost down.
   - Node pools: `shared`, plus `prod`, tainted `env=prod:NoSchedule`, which the prod overlays tolerate and select.
   - Workload Identity, Gateway API and Dataplane V2 (network policy) enabled.
2. Point the same `kargo-gitops-lab` repo at the new cluster, with the base domain switched by a Kustomize component (`platform/overlays/{local,gke}`).
3. Set up Cloud DNS, ExternalDNS, Certificate Manager and the Dex GitHub connector.
4. FDE `kubectl` access (optional):
   - Google Groups for RBAC needs a Cloud Identity or Workspace domain. Without one, bind individual Google accounts.
   - The lab documents both and makes neither required, because the FDE's main tool is the Kargo UI.
5. Cost and cleanup notes, following the style of `Crossplane-GCP-Labs`.

### 5.9 Labs

| # | Lab | Verify step proves |
|---|---|---|
| 01 | kind + Envoy Gateway + cert-manager CA + CoreDNS rewrite + Argo CD | `argocd.localtest.me` loads over HTTPS |
| 02 | Kustomize base and overlays for one client; deploy by hand through Argo CD | `app.dev.homedepot.localtest.me` shows `env=dev` |
| 03 | `sample-app` repo + GitHub Actions → GHCR | a push to `dev` produces `dev-…`; a push to `main` produces `x.y.z` |
| 04 | Install Kargo and the CLI; Home Depot warehouses, stages, ProjectConfig, soak | merge to `dev` reaches dev automatically; merge to `main` reaches stage automatically; prod promotion is blocked before the soak and allowed after it |
| 05 | Client template + ApplicationSet; add Verizon and CVS; quotas and network policies | three tenants are Healthy; a curl from `cvs-dev` to `homedepot-dev` is refused |
| 06 | Dex + Kargo/Argo CD RBAC per FDE | `verify.sh` signs in as each FDE (CLI) and asserts they see only their own project and can promote only within it; Alice's attempt to promote in CVS fails |
| 07 | GKE walkthrough (section 5.8) | the same verify steps against `*.platform.arwest.dev` |
| 08 | Cleanup, local and GCP | no billable resources left |

Each lab's README covers: goal, concepts (short), steps, "you should see…", what just happened (diagram), and troubleshooting.

## 6. Left to the builder

- Pin the current stable versions of Kargo, Argo CD, Envoy Gateway, cert-manager and Dex at build time, and check each manifest against those versions' docs.
- The version-bump mechanism on `main`; the certificate layout per client (see section 5.7); exact quota numbers.
- Whether platform components are installed by Helm through Argo CD Applications or by plain manifests.
  Prefer Argo CD-managed Helm, so the platform is itself GitOps.

## 7. Known gaps and possible follow-ups (out of scope)

- One GitOps repo means every client's Kargo token can write every client's folder. The fix is a GitOps repo per client, or a GitHub App with path rules.
- A separate prod cluster (layout B), PR-based prod promotions as the default, verification with Argo Rollouts AnalysisTemplates, and promotion windows.

## 8. Phase 2 amendments (decided 2026-12-20, after Phase 1 shipped)

User decisions:
- **Local and GKE run side by side**, from the same repo. Each is a *site*: `local` (domain `localtest.me`) and `gke`
  (domain `platform.arwest.dev`). Release branches become `env/<site>/<client>/<env>`, so the two Kargo instances
  never write the same branch. The local site migrates from `env/<client>/<env>` to `env/local/<client>/<env>`.
- **A new, dedicated GCP project** holds GKE, Cloud DNS and Certificate Manager. Lab 08 deletes the whole project.
- **FDE identities on GKE are GitHub teams** `SRE-Pathway/fde-homedepot`, `fde-verizon` and `fde-cvs`. For the lab the
  user is the only member and rotates between teams to act as each client's FDE. Platform admin on GKE is the user's
  GitHub login.

Claude's calls (follow from the above):
- **Site layout.** What differs per site lives in `sites/<site>` folders:
  - `platform/sites/<site>/` is each cluster's app-of-apps root;
  - `clients/<client>/sites/<site>/` composes the shared `tenant/` and `kargo/` with that site's patches
    (domain, gateway, FDE claim type, NetworkPolicy gateway source, local-only certificate);
  - `clients/<client>/app/overlays/<site>/<env>/` sets hostnames; the GKE `prod` overlay fills the `prod-pool` component.
  - The PromotionTask gets var `site`; each site's `tenants` ApplicationSet sets it.
- **The local kind cluster is the management plane.** Its Argo CD runs Crossplane and the GCP-side objects:
  the GKE cluster, the Cloud DNS zone, ExternalDNS's Google service account, Certificate Manager certificates,
  DNS authorizations and the certificate map. The GKE cluster runs the `gke` site platform (Argo CD, Dex,
  Kargo, ExternalDNS, the GKE Gateway, tenants).
- **Certificates:** Certificate Manager needs one DNS authorization per wildcard parent, so each client gets three
  (`dev.<c>.platform.arwest.dev`, `stage.…`, `prod.…`), plus one for `platform.arwest.dev`. Crossplane writes the
  authorization CNAMEs into the zone.
- **Identity on GKE:** Dex with the GitHub connector only; no password users on a public URL. Kargo SA claims and the
  Argo CD AppProject role use `groups: ["SRE-Pathway:fde-<client>"]`; platform admin maps the user's GitHub login.
- **Automated checks on GKE** can't sign in through GitHub. The GKE verify proves the same isolation through
  authorization queries (Kubernetes `SubjectAccessReview`s for each Kargo FDE ServiceAccount, and
  `argocd admin settings rbac can` for each team), plus the pipeline, network and hostname checks over real HTTPS.
  The browser walkthrough (switch teams, sign in, see one client) is a documented manual step.
- **Gateway traffic source on GKE:** Google's front ends (`35.191.0.0/16`, `130.211.0.0/22`) replace the
  `envoy-gateway-system` namespace in `allow-from-gateway`.
