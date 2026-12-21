# Lab 06: Each FDE operates only their own client

**Goal:** Alice (Home Depot), Vic (Verizon) and Carl (CVS) each sign in once and can see and release only their own client, in Kargo, in Argo CD and with `kubectl`.

| FDE | Client | Kargo Project | Argo CD apps | Namespaces |
|---|---|---|---|---|
| `alice@homedepot.lab` | Home Depot | `homedepot` | `homedepot-{dev,stage,prod}` | `homedepot-*` |
| `vic@verizon.lab` | Verizon | `verizon` | `verizon-*` | `verizon-*` |
| `carl@cvs.lab` | CVS | `cvs` | `cvs-*` | `cvs-*` |

Password for every lab user: `lab-password`. `platform@lab` is the platform team (admin everywhere).

## Concepts: one identity, three enforcement points

```
browser ──► Kargo / Argo CD ──► Dex (dex.localtest.me) ──► signed ID token { email: alice@homedepot.lab, groups: [...] }
                                                                   │
        ┌──────────────────────────────────────────────────────────┼─────────────────────────────────┐
        ▼                                                          ▼                                 ▼
 Kargo: ServiceAccount homedepot/fde                     Argo CD: AppProject homedepot        Kubernetes: Role fde-readonly
   rbac.kargo.akuity.io/claims {"email":[alice@…]}        role fde, groups [alice@…]          RoleBinding User alice@… in
   → kargo-viewer + fde-promoter (promote dev/stage/prod)  → get + sync homedepot/*            homedepot-{dev,stage,prod}
```

- **Kargo** maps the token's claims to a ServiceAccount *inside the client's Project namespace*. That SA's
  RoleBindings are the user's rights. Alice gets `kargo-viewer` plus `fde-promoter`, but not `kargo-admin`, so she can't edit
  Warehouses or Stages: pipeline changes go through git, where they're reviewed.
- **Argo CD** reads the `fde` role inside each client's `AppProject`. `policy.default` is empty, so a signed-in user
  who matches no role sees an empty list, not a read-only view of everything.
- **Kubernetes** RBAC lets FDEs debug (pods, logs, events) and nothing else. Locally we test it with `kubectl --as`;
  on GKE the same RoleBinding names a Google identity.
- **Phase 2 (GKE)** swaps emails for GitHub teams (`SRE-Pathway:fde-homedepot`). Only the claim values in
  `clients/<client>/` change; the model stays the same.

The soak still applies to FDEs: Alice can promote to prod, but only Freight that has soaked 30 minutes in stage.
She can't use **Manually approve** for prod to skip it either: the platform's admission policy refuses that, and the
check proves it for every FDE.

## Steps

1. If Argo CD's settings changed (OIDC, RBAC), re-run `make up`. It's idempotent and upgrades the Argo CD release.
2. Open a **private window**, go to https://kargo.localtest.me/project/homedepot and sign in as `alice@homedepot.lab`.
   - Kargo can't filter its project list per user: anyone allowed to list projects sees every client's name.
     So FDEs aren't allowed to list at all. Alice's home page is empty and she bookmarks her project URL.
     Neither Verizon's nor CVS's name, releases or settings are visible to her.
   - Promote the current dev Freight to dev again: it works.
   - Paste `https://kargo.localtest.me/project/cvs` into the address bar: refused.
3. Same window, https://argocd.localtest.me → **Log in via Dex** → Alice. You see `homedepot-dev`, `-stage` and `-prod` only.
   **Sync** works; **Delete** is refused.
4. `kubectl`, acting as Alice:
   ```bash
   kubectl auth can-i get pods --as=alice@homedepot.lab -n homedepot-prod   # yes
   kubectl auth can-i get pods --as=alice@homedepot.lab -n cvs-dev          # no
   ```
5. Onboard a fourth client with its FDE: `scripts/new-client.sh acme --fde dana@acme.lab`. Then add a Dex user for
   `dana@acme.lab` in `platform/sites/local/dex.yaml` and push.

## Check

`make verify LAB=06` runs the whole matrix: every FDE against their own client and both other clients, in
Kargo, Argo CD and Kubernetes. It also checks that `platform@lab` still sees everything.
