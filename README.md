# Multi-tenant GitOps releases with Kargo + Argo CD + Kustomize

A hands-on lab: three clients (Home Depot, Verizon, CVS) share one cluster. Each gets
dev → stage → (30-minute soak) → prod, and each client's FDE can see and promote only their own releases.

```
sample-app@dev  ──CI──► ghcr.io/sre-pathway/sample-app:dev-N-sha ─► Kargo ─auto─► <client>-dev
sample-app@main ──CI──► ghcr.io/sre-pathway/sample-app:x.y.z     ─► Kargo ─auto─► <client>-stage ─(soak 30m, FDE promotes)─► <client>-prod
Kargo renders each release into branch env/local/<client>/<env>; Argo CD deploys that branch.
```

## Labs

| # | Lab | You learn | Check |
|---|---|---|---|
| 01 | [Cluster and Argo CD](labs/01-cluster-and-argocd/README.md) | kind, a local CA, Envoy Gateway, the CoreDNS trick, app-of-apps | `make verify LAB=01` |
| 02 | [The app and its CI](labs/02-sample-app-ci/README.md) | two build streams, multi-arch images, immutable release tags | `make verify LAB=02` |
| 03 | [Kustomize, by hand](labs/03-kustomize-manual-deploy/README.md) | base/overlays, the hostname strategy, why hand-editing tags doesn't scale | `make verify LAB=03` |
| 04 | [The Kargo pipeline](labs/04-kargo-pipeline/README.md) | Warehouse → Freight → Stage, rendered branches, the soak | `make verify LAB=04` |
| 05 | [Three clients](labs/05-multi-tenant/README.md) | a client template, ApplicationSets, quotas, network policies, hostname fences | `make verify LAB=05` |
| 06 | [FDE access](labs/06-fde-access/README.md) | one identity (Dex) enforced by Kargo, Argo CD and Kubernetes RBAC | `make verify LAB=06` |
| 07 | GKE with `platform.arwest.dev` | the same lab on GKE, Cloud DNS, Certificate Manager, GitHub SSO | Phase 2 (planned separately) |
| 08 | [Clean up](labs/08-cleanup/README.md) | what the lab leaves behind and how to remove it | — |

`make static` renders and validates everything without a cluster. It runs in seconds; run it before every push.

## Prerequisites (macOS)

- Docker Desktop with **≥ 6 GiB** memory; `kind`, `kubectl`, `helm`, `yq`, `jq`, `gh`, `kubeconform`, `kargo` CLI, GNU bash 5.
- Port 443 free on 127.0.0.1.
- `*.localtest.me` must resolve to 127.0.0.1. Some home routers block that (DNS-rebinding protection); `make preflight`
  detects it and prints the one-line fix (`/etc/resolver/localtest.me`).
- A GitHub account in org `SRE-Pathway` (or your fork), and a fine-grained token with **Contents: read and write**
  on `kargo-gitops-lab` only, for Kargo (Lab 04).

```bash
make preflight && make up && make verify LAB=01
```

## Versions (from `versions.env`)

| Component | Version |
|---|---|
| Kubernetes (kind node) | v1.35.0 |
| Argo CD | v3.6.6 (chart 10.20.12) |
| Kargo | v1.12.10 |
| cert-manager | v1.22.0 |
| Envoy Gateway | v1.10.1 |
| Dex | v2.46.0 (chart 0.26.0) |

## Cost

Phase 1 runs entirely on your laptop and is free, apart from GitHub (public repos, Actions minutes and GHCR storage
for public packages are free). Phase 2 uses a GKE cluster in your own GCP project; the cleanup lab removes it.

## Layout

```
platform/            everything the platform team owns (Argo CD apps, Gateway, Dex, Kargo, ApplicationSets)
clients/_template/   the shape of a client; scripts/new-client.sh <name> --fde <email> copies it
clients/<client>/    tenant fence + Kargo pipeline + app base/overlays
labs/NN-*/           README (concepts + steps) and verify.sh for each lab
tests/               static checks (no cluster) and shared helpers
```
