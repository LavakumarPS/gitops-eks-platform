# Architecture

## Flow: code to running pod

1. Developer merges to an application repo's `main`.
2. `ci-build-push.yml` runs tests, builds the image, pushes to ECR with an immutable
   `sha-<commit>` tag (never `latest`), and Trivy-scans it. On success it fires a
   `repository_dispatch` event at the GitOps repo.
3. `update-gitops-manifest.yml` in the GitOps repo bumps `image.tag` in the relevant
   `values-<env>.yaml`. Dev is a direct commit (fast inner loop); staging and prod open
   a PR — a human has to approve a prod deploy by merging it.
4. ArgoCD's `ApplicationSet` (`argocd/applicationsets/platform-appset.yaml`) is watching
   the repo. Dev and staging have `automated.prune/selfHeal` on, so they roll out within
   the default 3-minute reconciliation poll (or instantly via the repo webhook). Prod's
   `autoSync` is `"false"` — someone clicks Sync in the ArgoCD UI/CLI after reviewing the
   diff. That's the actual production promotion gate, not a CI approval step.
5. Kubernetes does a rolling update: `maxUnavailable: 0`, readiness probe gates traffic,
   `preStop` sleep gives the ALB time to deregister the pod before SIGTERM.

## Why app-of-apps + ApplicationSet, not one Application per env

A single root `Application` points at `argocd/applicationsets/`. Everything under it —
today just one `ApplicationSet` for `sample-app` — is reconciled from that one root.
Adding environment #4 (e.g. a second prod region) is a values file and one element in the
`ApplicationSet`'s list generator, not a new Application manifest to hand-write and keep
in sync with the others. At platform scale this pattern extends to a `git generator`
pulling a directory-per-service instead of a hardcoded list, so onboarding a new
microservice doesn't touch ArgoCD config at all.

## Why Terraform stops at "bootstrap ArgoCD" and nothing past that

Terraform owns anything that isn't safely reconcilable by a Kubernetes controller:
VPC, EKS control plane, IAM/IRSA roles, and the one-time `helm_release.argocd` +
root `Application` manifest. Everything that runs *inside* the cluster after that —
add-ons, the sample app, future services — is ArgoCD's job. Mixing the two (e.g.
`helm_release` resources for every workload) creates a split-brain: Terraform state
and ArgoCD's view of the world both think they own the same object, and whichever
ran most recently wins the next `terraform apply` vs. the next sync. Drawing the line
at "control plane + IAM only" avoids that entirely.

## Environment differences (dev / staging / prod)

| | dev | staging | prod |
|---|---|---|---|
| AZs | 2 | 2 | 3 |
| NAT | 1 shared | 1 shared | 1 per AZ (HA) |
| EKS public endpoint | open | CIDR-restricted | private only |
| Baseline nodes | t3.large x2 | m6i.large x2 | m6i.xlarge x3-6 |
| App replicas | 1, no HPA | 2-6 | 3-20, PDB minAvailable=2 |
| Anti-affinity | none | none | required, per-AZ |
| ArgoCD sync | auto | auto | manual |
| Image tag | moving `dev-latest` | immutable, PR-gated | immutable, PR-gated |

The dev/staging/prod split intentionally is not "three copies of the same Terraform
run" — dev optimizes for iteration speed and cost, prod optimizes for blast-radius
containment. Sharing modules but varying `az_count`, `single_nat_gateway`, and
`endpoint_public_access` per env keeps that asymmetry explicit in code instead of
implicit tribal knowledge.

## Baseline node group + Karpenter split

The Terraform-managed EKS module provisions a small **tainted** managed node group
(`node-role=baseline-system:NoSchedule`) sized only for cluster add-ons and the
Karpenter controller itself. Karpenter (deployed by ArgoCD like everything else) then
owns all elastic workload capacity via `NodePool`/`EC2NodeClass` CRDs — this avoids the
common failure mode where the Karpenter controller's own pod gets evicted by the very
node group it's supposed to be managing.

## Secrets

No secrets live in Git. External Secrets Operator (IRSA-scoped, one role per env via
the `irsa` module) syncs from AWS Secrets Manager into Kubernetes `Secret` objects at
the namespace level, referenced by `envFrom`/`env.valueFrom` in the Helm chart — not
shown in the base `deployment.yaml` here for brevity, but that's the intended
extension point in `values.yaml`'s `env:` list.

## What's deliberately out of scope in this reference build

- Karpenter `NodePool`/`EC2NodeClass` manifests (would live under
  `argocd/applicationsets/` as another ApplicationSet entry).
- cert-manager + Route 53 DNS-01 ClusterIssuer.
- Aurora PostgreSQL module + Flyway migration workflow (see prior work — same repo
  pattern applies: Terraform for the cluster, GitHub Actions for schema migrations).
- Multi-account wiring via IAM Identity Center / Control Tower — this build assumes
  one AWS account per env for clarity; the account-per-env boundary is a straight
  swap of `provider "aws" { assume_role { role_arn = ... } }` per environment.
