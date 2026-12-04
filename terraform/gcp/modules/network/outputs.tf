output "network_id" {
  value = google_compute_network.vpc.id
}

output "network_name" {
  value = google_compute_network.vpc.name
}

output "subnet_ids" {
  value = {
    gke  = google_compute_subnetwork.gke.id
    data = google_compute_subnetwork.data.id
    mgmt = google_compute_subnetwork.mgmt.id
  }
}

output "gke_pods_range_name" {
  value = "pods"
}

output "gke_services_range_name" {
  value = "services"
}

output "private_service_access_connection" {
  value = google_service_networking_connection.private_service_access.id
}
