# Acme Shop: a fictional e-commerce platform on Google Cloud.
#
#   Internet ──► Cloud Run (storefront API) ──► Pub/Sub (order events)
#                       │                              │
#                       ▼                              ▼
#   Bastion VM ──► GKE (order + payment services) ──► Cloud SQL (PostgreSQL)
#                       │
#                       ▼
#   GCS (assets, uploads, audit logs) · BigQuery (analytics) · KMS (CMEK) · Secret Manager

resource "google_project_service" "apis" {
  for_each = toset([
    "compute.googleapis.com",
    "container.googleapis.com",
    "sqladmin.googleapis.com",
    "servicenetworking.googleapis.com",
    "run.googleapis.com",
    "pubsub.googleapis.com",
    "cloudkms.googleapis.com",
    "secretmanager.googleapis.com",
    "bigquery.googleapis.com",
    "logging.googleapis.com",
  ])

  project            = var.project_id
  service            = each.value
  disable_on_destroy = false
}

module "kms" {
  source = "./modules/kms"

  project_id      = var.project_id
  name_prefix     = local.name_prefix
  region          = var.region
  rotation_period = var.kms_rotation_period
  labels          = local.common_labels

  depends_on = [google_project_service.apis]
}

module "network" {
  source = "./modules/network"

  name_prefix       = local.name_prefix
  region            = var.region
  admin_cidr_ranges = var.admin_cidr_ranges

  depends_on = [google_project_service.apis]
}

module "iam" {
  source = "./modules/iam"

  project_id  = var.project_id
  name_prefix = local.name_prefix
}

module "storage" {
  source = "./modules/storage"

  project_id   = var.project_id
  name_prefix  = local.name_prefix
  region       = var.region
  kms_key_id   = module.kms.key_ids["storage"]
  app_sa_email = module.iam.service_account_emails["app"]
  labels       = local.common_labels
}

module "gke" {
  source = "./modules/gke"

  name_prefix              = local.name_prefix
  region                   = var.region
  network_id               = module.network.network_id
  subnet_id                = module.network.subnet_ids["gke"]
  pods_range_name          = module.network.gke_pods_range_name
  services_range_name      = module.network.gke_services_range_name
  master_authorized_ranges = var.admin_cidr_ranges
  node_service_account     = module.iam.service_account_emails["gke-nodes"]
  node_machine_type        = var.gke_node_machine_type
  database_encryption_key  = module.kms.key_ids["gke"]
  workload_pool            = "${var.project_id}.svc.id.goog"
  labels                   = local.common_labels
}

module "cloudsql" {
  source = "./modules/cloudsql"

  name_prefix         = local.name_prefix
  region              = var.region
  network_id          = module.network.network_id
  enable_public_ip    = var.sql_enable_public_ip
  authorized_networks = var.sql_authorized_networks
  kms_key_id          = module.kms.key_ids["sql"]
  labels              = local.common_labels

  depends_on = [module.network]
}

module "compute" {
  source = "./modules/compute"

  name_prefix           = local.name_prefix
  zone                  = "${var.region}-a"
  subnet_id             = module.network.subnet_ids["mgmt"]
  service_account_email = module.iam.service_account_emails["bastion"]
  labels                = local.common_labels
}

module "pubsub" {
  source = "./modules/pubsub"

  name_prefix  = local.name_prefix
  kms_key_id   = module.kms.key_ids["pubsub"]
  app_sa_email = module.iam.service_account_emails["app"]
  labels       = local.common_labels
}

module "cloudrun" {
  source = "./modules/cloudrun"

  name_prefix                 = local.name_prefix
  region                      = var.region
  service_account_email       = module.iam.service_account_emails["storefront"]
  allow_unauthenticated       = var.public_api_allow_unauthenticated
  order_events_topic          = module.pubsub.order_events_topic_id
  database_password_secret_id = module.cloudsql.password_secret_id
  labels                      = local.common_labels
}

module "analytics" {
  source = "./modules/analytics"

  project_id            = var.project_id
  name_prefix           = local.name_prefix
  region                = var.region
  audit_log_bucket_name = module.storage.audit_log_bucket_name
  labels                = local.common_labels
}
