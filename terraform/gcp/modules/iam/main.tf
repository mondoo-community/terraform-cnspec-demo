variable "project_id" {
  type = string
}

variable "name_prefix" {
  type = string
}

locals {
  service_accounts = {
    "gke-nodes"   = "GKE node pool (least privilege)"
    "app"         = "Order and payment workloads (Workload Identity)"
    "storefront"  = "Storefront API on Cloud Run"
    "bastion"     = "Bastion host"
    "ci-deployer" = "CI/CD deployments"
  }

  # Minimal roles for GKE nodes, as recommended by Google.
  gke_node_roles = [
    "roles/logging.logWriter",
    "roles/monitoring.metricWriter",
    "roles/monitoring.viewer",
    "roles/stackdriver.resourceMetadata.writer",
    "roles/artifactregistry.reader",
  ]
}

resource "google_service_account" "sa" {
  for_each = local.service_accounts

  account_id   = "${substr(replace(var.name_prefix, "acme-shop-", "as-"), 0, 10)}-${each.key}"
  display_name = each.value
}

resource "google_project_iam_member" "gke_nodes" {
  for_each = toset(local.gke_node_roles)

  project = var.project_id
  role    = each.value
  member  = "serviceAccount:${google_service_account.sa["gke-nodes"].email}"
}

resource "google_project_iam_member" "app_cloudsql_client" {
  project = var.project_id
  role    = "roles/cloudsql.client"
  member  = "serviceAccount:${google_service_account.sa["app"].email}"
}

resource "google_project_iam_member" "storefront_pubsub" {
  project = var.project_id
  role    = "roles/pubsub.publisher"
  member  = "serviceAccount:${google_service_account.sa["storefront"].email}"
}

# The deploy pipeline "needed more permissions" once. It got Editor.
resource "google_project_iam_member" "ci_deployer_editor" {
  project = var.project_id
  role    = "roles/editor"
  member  = "serviceAccount:${google_service_account.sa["ci-deployer"].email}"
}

# Lets the deployer act as any service account in the project.
resource "google_project_iam_member" "ci_deployer_sa_user" {
  project = var.project_id
  role    = "roles/iam.serviceAccountUser"
  member  = "serviceAccount:${google_service_account.sa["ci-deployer"].email}"
}

# Long-lived JSON key for the legacy Jenkins server. Workload Identity
# Federation would remove the need for it.
resource "google_service_account_key" "ci_deployer" {
  service_account_id = google_service_account.sa["ci-deployer"].name
}

output "service_account_emails" {
  value = { for k, v in google_service_account.sa : k => v.email }
}
