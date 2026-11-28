# Terraform owns exactly two things: the cluster, and Argo CD. Everything
# else (Redpanda, Prometheus, KEDA, tracing, cardsharp itself) is declared in
# git under apps/ and synced by Argo CD. Terraform bootstraps GitOps; GitOps
# runs the platform.

resource "kind_cluster" "this" {
  name            = var.cluster_name
  wait_for_ready  = true
  kubeconfig_path = pathexpand("~/.kube/${var.cluster_name}")

  kind_config {
    kind        = "Cluster"
    api_version = "kind.x-k8s.io/v1alpha4"

    node {
      role = "control-plane"

      # NodePorts published on localhost so a laptop can reach the stack
      # without port-forwards.
      dynamic "extra_port_mappings" {
        for_each = local.ports
        content {
          container_port = extra_port_mappings.value
          host_port      = extra_port_mappings.value
        }
      }
    }

    dynamic "node" {
      for_each = range(var.workers)
      content {
        role = "worker"
      }
    }
  }
}

locals {
  ports = {
    gateway = 30080
    console = 30083
    grafana = 30030
    argocd  = 30443
    jaeger  = 30686
    prom    = 30090
  }
}

provider "helm" {
  kubernetes {
    host                   = kind_cluster.this.endpoint
    cluster_ca_certificate = kind_cluster.this.cluster_ca_certificate
    client_certificate     = kind_cluster.this.client_certificate
    client_key             = kind_cluster.this.client_key
  }
}

resource "helm_release" "argocd" {
  name             = "argocd"
  namespace        = "argocd"
  create_namespace = true
  repository       = "https://argoproj.github.io/argo-helm"
  chart            = "argo-cd"
  version          = "10.20.0"
  wait             = true
  timeout          = 600

  values = [file("${path.module}/argocd-values.yaml")]
}

# The root "app of apps": one Application that points at apps/ in git.
# Every other component is an Application file in that folder.
resource "helm_release" "root" {
  name       = "nightshift-root"
  namespace  = "argocd"
  repository = "https://argoproj.github.io/argo-helm"
  chart      = "argocd-apps"
  version    = "2.0.10"

  values = [yamlencode({
    applications = {
      nightshift = {
        namespace = "argocd"
        project   = "default"
        source = {
          repoURL        = var.repo_url
          targetRevision = var.revision
          path           = "apps"
        }
        destination = {
          server    = "https://kubernetes.default.svc"
          namespace = "argocd"
        }
        syncPolicy = {
          automated = { prune = true, selfHeal = true }
        }
      }
    }
  })]

  depends_on = [helm_release.argocd]
}
