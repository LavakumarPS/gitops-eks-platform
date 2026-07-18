# Bootstraps ArgoCD itself via the Helm provider (chicken-and-egg problem: something has to
# install ArgoCD before ArgoCD can manage everything else). After this, ArgoCD takes over —
# no more `helm upgrade` commands for anything in the cluster; the root Application in
# argocd/bootstrap/app-of-apps.yaml is applied once and it reconciles everything else.

resource "kubernetes_namespace" "argocd" {
  metadata {
    name = "argocd"
    labels = {
      "app.kubernetes.io/managed-by" = "terraform"
    }
  }
}

resource "helm_release" "argocd" {
  name       = "argocd"
  namespace  = kubernetes_namespace.argocd.metadata[0].name
  repository = "https://argoproj.github.io/argo-helm"
  chart      = "argo-cd"
  version    = var.argocd_chart_version

  values = [yamlencode({
    global = {
      domain = var.argocd_domain
    }
    configs = {
      params = {
        "server.insecure" = true # TLS terminated at ALB in prod; internal traffic stays in-mesh
      }
      cm = {
        "application.resourceTrackingMethod" = "annotation"
        "timeout.reconciliation"              = "180s"
      }
      rbac = {
        "policy.default" = "role:readonly"
      }
    }
    server = {
      autoscaling = {
        enabled     = var.env == "prod"
        minReplicas = 2
      }
    }
    controller = {
      replicas = var.env == "prod" ? 2 : 1
    }
    repoServer = {
      autoscaling = {
        enabled     = var.env == "prod"
        minReplicas = 2
      }
    }
  })]
}

# Root Application (app-of-apps). Points at the argocd/applicationsets directory in the
# GitOps repo — everything downstream is then driven by Git, not Terraform.
resource "kubernetes_manifest" "root_app" {
  manifest = {
    apiVersion = "argoproj.io/v1alpha1"
    kind       = "Application"
    metadata = {
      name      = "root-app-of-apps"
      namespace = kubernetes_namespace.argocd.metadata[0].name
    }
    spec = {
      project = "default"
      source = {
        repoURL        = var.gitops_repo_url
        targetRevision = var.gitops_repo_revision
        path           = "argocd/applicationsets"
      }
      destination = {
        server    = "https://kubernetes.default.svc"
        namespace = "argocd"
      }
      syncPolicy = {
        automated = {
          prune    = true
          selfHeal = true
        }
        syncOptions = ["CreateNamespace=true"]
      }
    }
  }

  depends_on = [helm_release.argocd]
}
