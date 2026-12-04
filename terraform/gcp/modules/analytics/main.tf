variable "project_id" {
  type = string
}

variable "name_prefix" {
  type = string
}

variable "region" {
  type = string
}

variable "audit_log_bucket_name" {
  type = string
}

variable "labels" {
  type    = map(string)
  default = {}
}

# Sales and clickstream analytics. Default Google-managed encryption, no CMEK.
resource "google_bigquery_dataset" "analytics" {
  dataset_id                 = replace("${var.name_prefix}_analytics", "-", "_")
  location                   = var.region
  delete_contents_on_destroy = false

  default_table_expiration_ms = 7776000000 # 90 days

  access {
    role          = "OWNER"
    special_group = "projectOwners"
  }

  access {
    role          = "READER"
    special_group = "allAuthenticatedUsers"
  }

  labels = var.labels
}

# Ship all admin-activity and data-access audit logs to the audit bucket.
resource "google_logging_project_sink" "audit_to_gcs" {
  name        = "${var.name_prefix}-audit-to-gcs"
  destination = "storage.googleapis.com/${var.audit_log_bucket_name}"
  filter      = "logName:\"cloudaudit.googleapis.com\""

  unique_writer_identity = true
}

resource "google_storage_bucket_iam_member" "sink_writer" {
  bucket = var.audit_log_bucket_name
  role   = "roles/storage.objectCreator"
  member = google_logging_project_sink.audit_to_gcs.writer_identity
}

# Turn on Data Access audit logs for every service.
resource "google_project_iam_audit_config" "all_services" {
  project = var.project_id
  service = "allServices"

  audit_log_config {
    log_type = "ADMIN_READ"
  }

  audit_log_config {
    log_type = "DATA_READ"
  }

  audit_log_config {
    log_type = "DATA_WRITE"
  }
}
