output "kubeconfig" {
  description = "Use with: export KUBECONFIG=$(terraform output -raw kubeconfig)"
  value       = kind_cluster.this.kubeconfig_path
}

output "urls" {
  value = {
    gateway = "http://localhost:${local.ports.gateway}/v1/transactions"
    console = "http://localhost:${local.ports.console}"
    grafana = "http://localhost:${local.ports.grafana}"
    argocd  = "http://localhost:${local.ports.argocd}"
    jaeger  = "http://localhost:${local.ports.jaeger}"
    prom    = "http://localhost:${local.ports.prom}"
  }
}
