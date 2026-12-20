# Multi-tenant GitOps releases with Kargo + Argo CD + Kustomize

A hands-on lab: three clients (Home Depot, Verizon, CVS) share one cluster. Each gets
dev → stage → (30 min soak) → prod, and each client's FDE can see and promote only their own releases.

Lab index, prerequisites and versions are filled in as labs land. Start with `make preflight`.
