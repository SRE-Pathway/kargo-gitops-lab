# Lab 01: A local cluster, a front door, and Argo CD

**Goal:** a kind cluster where `https://argocd.localtest.me` works from your browser **and** from inside a pod,
with Argo CD installing everything else from this Git repo.

## Concepts

- **App of apps.** `scripts/up.sh` installs Argo CD with Helm, then applies one Application, `root`.
  - `root` watches `platform/sites/local/`, and every file there is another Application: cert-manager, Envoy Gateway and so on.
  - From now on, you add a component by committing a file, not by running `helm install`.
- **Sync waves.** The annotation `argocd.argoproj.io/sync-wave` orders the apps:
  - cert-manager and Envoy Gateway (wave 0) come before the Gateway config that needs their CRDs (wave 1).
  - Argo CD only waits on a child app's *health* because `platform/argocd/values.yaml` adds a health check for Applications.
- **Gateway API, not Ingress.** The ingress-nginx project is retired, so this lab uses Gateway API:
  - a `GatewayClass` names the implementation (Envoy Gateway);
  - a `Gateway` is the front door (listeners, hostnames, certificates);
  - an `HTTPRoute` maps a hostname to a Service.
  - The Gateway decides *who may attach routes to which hostname*. Lab 05 uses that to stop one client publishing on another client's addresses.
- **`*.localtest.me`** is a public DNS name that always answers 127.0.0.1, so every subdomain reaches your laptop without editing `/etc/hosts`.

## The traffic path

```text
browser ──https://argocd.localtest.me──▶ 127.0.0.1:443
   ──▶ kind node :30443 (kind/cluster.yaml)
   ──▶ Service gateway-nodeport (envoy-gateway-system)
   ──▶ Envoy pod :10443  (Envoy shifts privileged ports by +10000)
   ──▶ Gateway "platform", listener "platform" (TLS with cert tls-platform)
   ──▶ HTTPRoute argocd ──▶ Service argocd-server:80
```

**Why pods need the CoreDNS rewrite.** Inside a pod, `argocd.localtest.me` resolves to 127.0.0.1, which is *the pod itself*.
Later, Argo CD and Kargo must call Dex at `https://dex.localtest.me`, so `platform/coredns/coredns.yaml` rewrites every
`*.localtest.me` lookup to the `gateway-nodeport` Service. Pods and your browser then use the same URLs.

**Why a local CA.** OIDC sign-in (Lab 04 and Lab 06) needs HTTPS.
- `scripts/lab-ca.sh` creates a CA in `~/.kargo-lab/` and keeps the key private.
- The CA is *name-constrained*: it can only sign `localtest.me` names.
- cert-manager uses it, through `ClusterIssuer lab-ca`, to issue the Gateway's certificates.
- Pods that call `*.localtest.me` mount ConfigMap `lab-ca` to trust it.

## Before you start (once per Mac)

1. Run `make preflight`. It lists any tool that's missing, with its install command.
2. If preflight says `*.localtest.me does not resolve`, your router is filtering DNS answers that point to 127.0.0.1.
   Run the `/etc/resolver/localtest.me` command it prints. It needs `sudo`, so run it in a normal Terminal window.

## Steps

```bash
make up                        # kind + CA + CoreDNS + Argo CD + root app (about 5 minutes)
kubectl get applications -n argocd -w
```

After the first `make up`, trust the CA in your login keychain, for HTTPS only. You don't need `sudo`:

```bash
security add-trusted-cert -r trustRoot -p ssl -k ~/Library/Keychains/login.keychain-db ~/.kargo-lab/ca.crt
```

Open https://argocd.localtest.me, choose **Log in via Dex**, and sign in as `platform@lab` / `lab-password`.
Argo CD's local `admin` account is disabled: everyone, the platform team included, signs in through Dex
(installed by the platform apps a minute or two after `make up`).

## You should see

- In Argo CD: `root` and the platform apps (`cert-manager`, `envoy-gateway`, `gateway-config`, `dex`, `kargo`, …), **Synced / Healthy**.
  On the finished repo the tenant apps appear too; they're explained in Labs 04–05.
- `kubectl get gateway -n gateway` shows `platform` with `PROGRAMMED True`.
- `make verify LAB=01` prints three `PASS` lines. The second proves that a pod reaches Argo CD over the same HTTPS URL as your browser.

## Troubleshooting

| Symptom | Cause / fix |
|---|---|
| `Could not resolve host: *.localtest.me` | Router DNS filtering. See "Before you start". |
| Gateway `PROGRAMMED False`, "No addresses have been assigned" | Envoy's Service type is LoadBalancer, and kind has none. `EnvoyProxy envoy-proxy` sets it to ClusterIP. |
| `gateway-config` stuck `Progressing` | Same as above, or the certificate isn't ready yet: check `kubectl get certificate -n gateway`. |
| Port 443 in use | Another local proxy is running. Stop it, or change `hostPort` in `kind/cluster.yaml` (URLs then need `:<port>`). |
