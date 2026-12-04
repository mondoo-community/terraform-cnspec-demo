output "network_id" {
  description = "ID of the shared VPC network."
  value       = module.network.network_id
}

output "gke_cluster_name" {
  description = "Name of the GKE cluster."
  value       = module.gke.cluster_name
}

output "gke_cluster_endpoint" {
  description = "Endpoint of the GKE control plane."
  value       = module.gke.endpoint
  sensitive   = true
}

output "sql_connection_name" {
  description = "Cloud SQL connection name used by the Cloud SQL Auth Proxy."
  value       = module.cloudsql.connection_name
}

output "storefront_url" {
  description = "Public URL of the storefront API."
  value       = module.cloudrun.url
}

output "bastion_internal_ip" {
  description = "Internal IP of the bastion host."
  value       = module.compute.bastion_internal_ip
}
