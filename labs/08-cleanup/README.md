# Lab 08: Clean up

## Local (Phase 1)

```bash
make down                    # deletes the kind cluster kargo-lab and everything in it
kind get clusters            # kargo-lab is gone
```

That's the only thing running. What stays behind, and how to remove each:

| Left behind | Remove with |
|---|---|
| Lab CA in your login keychain (if you trusted it) | `security delete-certificate -c "kargo-lab local CA" ~/Library/Keychains/login.keychain-db` |
| CA files `~/.kargo-lab/` (`ca.key` is private to you) | `rm -rf ~/.kargo-lab` |
| DNS override for `localtest.me` (only if you added it) | `sudo rm /etc/resolver/localtest.me` |
| Kargo's fine-grained GitHub token | revoke it at https://github.com/settings/personal-access-tokens |
| Rendered branches `env/local/<client>/<env>` | `git push origin --delete $(git ls-remote --heads origin 'env/local/*' \| awk '{print $2}' \| sed 's#refs/heads/##')` |
| Images in GHCR | package settings → **Delete this package** (https://github.com/orgs/SRE-Pathway/packages/container/package/sample-app) |
| The repos | `gh repo delete SRE-Pathway/kargo-gitops-lab` and `gh repo delete SRE-Pathway/sample-app` (irreversible) |

To start over instead, keep everything and run `make up`. The CA is reused, so the browser trust stays valid.
Re-run `scripts/kargo-git-secret.sh <client>` for each client, because Secrets lived only in the old cluster.

## GKE (Phase 2)

Covered by the Phase 2 plan: the GKE cluster, Cloud DNS zone `platform.arwest.dev` (and its NS records at the
registrar), Certificate Manager certificates and the service accounts.
