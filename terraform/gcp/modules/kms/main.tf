variable "project_id" {
  type = string
}

variable "name_prefix" {
  type = string
}

variable "region" {
  type = string
}

variable "rotation_period" {
  description = "Rotation period for all keys in the key ring."
  type        = string
  default     = "7776000s" # 90 days
}

variable "labels" {
  type    = map(string)
  default = {}
}

locals {
  # One customer-managed key per data store keeps the blast radius small.
  keys = toset(["storage", "sql", "pubsub", "gke", "secrets", "bigquery"])

  key_ring_name = "${var.name_prefix}-keyring"
  key_ring_id   = "projects/${var.project_id}/locations/${var.region}/keyRings/${local.key_ring_name}"
}

resource "google_kms_key_ring" "main" {
  name     = local.key_ring_name
  location = var.region
}

resource "google_kms_crypto_key" "keys" {
  for_each = local.keys

  name            = "${var.name_prefix}-${each.key}"
  key_ring        = google_kms_key_ring.main.id
  purpose         = "ENCRYPT_DECRYPT"
  rotation_period = var.rotation_period

  version_template {
    algorithm        = "GOOGLE_SYMMETRIC_ENCRYPTION"
    protection_level = "SOFTWARE"
  }

  labels = var.labels

  lifecycle {
    prevent_destroy = true
  }
}

# Legacy key from the first migration. Never rotated, and still in use by an old export job.
resource "google_kms_crypto_key" "legacy_export" {
  name     = "${var.name_prefix}-legacy-export"
  key_ring = google_kms_key_ring.main.id
  purpose  = "ENCRYPT_DECRYPT"

  labels = var.labels
}

output "key_ring_id" {
  value = google_kms_key_ring.main.id
}

# Key IDs are built from known values, so consumers see the real key name in
# `terraform plan` instead of "(known after apply)". depends_on keeps the keys
# created before anything that uses them.
output "key_ids" {
  value      = { for k in local.keys : k => "${local.key_ring_id}/cryptoKeys/${var.name_prefix}-${k}" }
  depends_on = [google_kms_crypto_key.keys]
}
