# Lab 03: One base, three environments, deployed by hand

**Goal:** see how Kustomize turns one app definition into dev, stage and prod for Home Depot.
Then deploy dev by hand with Argo CD, and feel the problem Kargo solves in Lab 04.

## Concepts

```
clients/homedepot/
├── app/
│   ├── base/                  # Deployment, Service, HTTPRoute: identical for every env
│   ├── components/prod-pool/  # prod-only scheduling (empty on kind, filled on GKE)
│   └── overlays/local/{dev,stage,prod}/
└── tenant/                    # namespaces + wildcard certificate for the client
```

| Overlay sets | dev | stage | prod |
|---|---|---|---|
| namespace | `homedepot-dev` | `homedepot-stage` | `homedepot-prod` |
| `ENVIRONMENT` env var | `dev` | `stage` | `prod` |
| hostname | `app.dev.homedepot.localtest.me` | `app.stage.…` | `app.prod.…` |
| Gateway listener (`sectionName`) | `client-homedepot-dev` | `client-homedepot-stage` | `client-homedepot-prod` |
| image tag | **not set on `main`**: Kargo writes it per env | | |

- **DNS strategy: `<app>.<env>.<client>.<domain>`.**
  - Each client env gets its own wildcard listener on the shared Gateway.
  - The listener only accepts routes from namespaces labelled `tenant=<client>` **and** `env=<env>`.
  - So `homedepot-dev` can never publish a route on a prod hostname, and Verizon can never claim a Home Depot hostname. On GKE, `localtest.me` becomes `platform.arwest.dev`.
- **The overlays never hold the release tag.**
  - The base says `0.1.0` only so the render is valid.
  - Which build runs in which env is a *release decision*. It doesn't belong in the source of truth for *how* the app is configured.

## Steps

1. Render each env and compare:
   ```bash
   kubectl kustomize clients/homedepot/app/overlays/local/dev  > /tmp/dev.yaml
   kubectl kustomize clients/homedepot/app/overlays/local/prod > /tmp/prod.yaml
   diff /tmp/dev.yaml /tmp/prod.yaml
   ```
2. Create the tenant (in Lab 05 an ApplicationSet does this for every client):
   ```bash
   kubectl apply -f clients/homedepot/tenant/namespaces.yaml
   kubectl apply -f clients/homedepot/tenant/certificate.yaml
   kubectl -n gateway get certificate tls-homedepot   # READY True
   ```
3. Deploy dev by hand with an Argo CD Application pointing at the overlay on `main`:
   ```bash
   kubectl apply -f labs/03-kustomize-manual-deploy/manual-app.yaml
   ```
4. Open https://app.dev.homedepot.localtest.me. It shows `client=homedepot env=dev`.
5. Check: `make verify LAB=03`.

## The problem this leaves you with

Try shipping a new build to dev, then to stage, then to prod:

- **Who changes the tag?** Someone has to edit the overlay on `main` for every build, and for every env.
  - Three envs × three clients is nine hand edits per release, all on the branch that defines the app.
- **What moves from env to env?** Nothing records that prod got *the same build* that stage tested.
  - Nothing stops a typo from sending an untested tag to prod.
- **The soak.** Nothing enforces "30 minutes in stage before prod".
- **Access.** An FDE who can edit `main` can edit every client's overlays.

Kargo answers each one (Lab 04):
- *Warehouses* discover builds;
- *Freight* is the exact build that moves;
- *Stages* record what each env runs, and enforce `requiredSoakTime`;
- *Projects* scope who may promote.

## Clean up

Kargo will own the env Applications from Lab 04, so remove the hand-made one:

```bash
kubectl -n argocd delete application homedepot-dev-manual
```
