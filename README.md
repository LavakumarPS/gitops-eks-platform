# gitops-eks-platform

Production-grade, multi-environment GitOps platform on AWS EKS: Terraform for cluster
infrastructure, ArgoCD for continuous delivery, Helm for application packaging, GitHub
Actions for CI and the Git-write side of the deployment loop.

See **[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)** for the full design rationale,
the code-to-pod flow, and the dev/staging/prod comparison table.

## Repo layout

```
terraform/
  modules/          vpc, eks, irsa, argocd-bootstrap — reusable across all envs
  envs/{dev,staging,prod}/   thin per-env composition of the modules above
argocd/
  bootstrap/        the one manifest applied by hand (or by Terraform) to start everything
  applicationsets/  ApplicationSet generating one Application per environment
  projects/         AppProject RBAC boundary
helm-charts/
  sample-app/       chart + per-env values (dev/staging/prod)
.github/workflows/
  terraform-plan-apply.yml     PR plan / merge apply, per-env, OIDC to AWS, prod gated
  ci-build-push.yml            app repo: test, build, scan, push to ECR
  update-gitops-manifest.yml   bumps image tag in this repo, PR-gated for staging/prod
docs/
  ARCHITECTURE.md
```

## Bootstrap order (first time only)

```bash
# 1. Stand up the cluster + IAM for one environment
cd terraform/envs/dev
terraform init
terraform apply

# 2. Point kubectl at it
aws eks update-kubeconfig --name platform-dev --region us-east-1

# 3. ArgoCD is already installed by module.argocd (terraform/modules/argocd-bootstrap)
#    and the root Application is already applied. Confirm it's syncing:
kubectl get applications -n argocd

# 4. Get the initial ArgoCD admin password (rotate/replace with SSO afterward)
kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d
```

From here on, infra changes go through PRs against `terraform/envs/<env>/` (plan/apply
via `terraform-plan-apply.yml`), and application changes flow through the app repo's CI
into `helm-charts/sample-app/values-<env>.yaml` automatically. Nobody runs `kubectl
apply` or `helm upgrade` by hand against these clusters.

## Placeholders to replace before this is real

- AWS account IDs in `values-*.yaml` (`eks.amazonaws.com/role-arn`) and env `variables.tf`
- `acme.com` domains, GitHub org/repo names, S3 state bucket name in `backend.tf`
- `github-actions-terraform` / `github-actions-ci` IAM roles (OIDC trust to your GitHub org)
- staging's `public_access_cidrs` office/VPN range
- IRSA policy JSON for External Secrets Operator and the ALB controller (currently empty)
