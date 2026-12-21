# Lab 05: Three clients from one template

**Goal:** onboarding a client is one script and one push. Each client is fenced in, so it can't take another
client's resources, traffic, hostnames or deploy targets.

## Concepts

```
clients/_template/        the shape of every client (__CLIENT__ placeholders); never deployed
clients/<client>/         = _template with the name filled in (scripts/new-client.sh)
  tenant/                 namespaces, quota, limits, network policies, AppProject, certificate
  kargo/                  Project, Warehouses, Stages, PromotionTask, ProjectConfig
  app/                    base + overlays (read by Kargo when it renders a release)

platform/tenants/
  tenants      ApplicationSet: clients/*/sites/local (minus _template) -> app <client>-tenant  (path clients/<client>/sites/local)
  tenant-envs  ApplicationSet: clients/*/sites/local x [dev,stage,prod] -> app <client>-<env> (branch env/local/<client>/<env>)
```

Two generators see the same folders, so adding a folder is the whole onboarding.
`clients/_template` is excluded in both, which a static test checks, so the template never becomes a tenant.

### Isolation, layer by layer

| Layer | Per client |
|---|---|
| Namespaces | `<client>-dev`, `<client>-stage`, `<client>-prod`, plus Kargo Project namespace `<client>`. Label `tenant=<client>` on all. |
| Quotas | A `ResourceQuota` (1 CPU / 1Gi requested, 2 CPU / 2Gi limit, 10 pods) and a `LimitRange` in each app namespace |
| Network | Default-deny ingress. Allow from the Gateway and from the same namespace. No traffic across tenants. |
| Hostnames | One Gateway listener per client env (`*.<env>.<client>.localtest.me`), accepting routes only from the namespace with that `tenant` and `env` |
| Argo CD | An `AppProject <client>`: source repo `kargo-gitops-lab`, destinations `<client>-*` only, no cluster-scoped resources |
| Argo CD RBAC | AppProject role `fde`: `get` and `sync` on `<client>/*`, bound to the FDE identities (Lab 06) |
| Kargo RBAC | ServiceAccount `fde` in namespace `<client>` with `kargo-viewer` + `fde-promoter`, never `kargo-admin` (Lab 06) |
| Kubernetes | Role `fde-readonly` (pods, logs, events) in the three app namespaces (Lab 06) |

**Known gap, on purpose:** every Kargo Project uses the same GitHub token, which can write the whole GitOps repo.
The fix is a GitOps repo, or at least a token, per client. Phase 2 discusses it.

## Steps

1. Onboard two clients:
   ```bash
   scripts/new-client.sh verizon --fde vic@verizon.lab
   scripts/new-client.sh cvs --fde carl@cvs.lab
   git add clients platform/gateway && git commit -m "onboard verizon and cvs" && git push
   ```
   The script refuses names that already exist or aren't short lowercase DNS labels, and requires the client's FDE (used in Lab 06).
2. Watch Argo CD create `verizon-tenant`, `verizon-dev`, … `cvs-prod` (https://argocd.localtest.me).
   The env apps need the client's AppProject, which the tenant app creates. If `tenant-envs` reports
   `references project … which does not exist`, nudge it once the projects exist:
   `kubectl -n argocd annotate applicationset tenant-envs argocd.argoproj.io/application-set-refresh=true --overwrite`.
   `<client>-prod` shows `Unknown` until the client's first prod release creates `env/local/<client>/prod`.
3. Give each new Kargo Project its git credential. Reuse the token you gave Home Depot, without printing it:
   ```bash
   for c in verizon cvs; do
     kubectl -n homedepot get secret gitops-repo -o json \
       | jq --arg ns "$c" '.metadata |= {name, namespace: $ns, labels}' | kubectl apply -f -
   done
   ```
   Do this as soon as the namespaces `verizon` and `cvs` exist. If Kargo's first auto-promotion ran before the
   credential arrived, the Stage shows `could not read Username for 'https://github.com'`: promote the same
   Freight again from the UI (or `kargo promote`). Auto-promotion doesn't retry a Freight that failed.
4. Within a couple of minutes Kargo promotes the current dev and release builds into each client's dev and stage:
   https://app.dev.verizon.localtest.me, https://app.stage.cvs.localtest.me.
   Prod stays empty until an FDE promotes after the soak.
5. Try to break the fences (the check does all of these):
   - from a pod in `cvs-dev`, `curl http://sample-app.homedepot-dev.svc:8080` times out;
   - an HTTPRoute in `cvs-dev` for `app.dev.homedepot.localtest.me` is **not accepted** by the Gateway;
   - an Application in project `cvs` can't deploy into `homedepot-dev`.

## Check

`make verify LAB=05`
