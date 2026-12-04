variable "project_id" {
  type = string
}

variable "name_prefix" {
  type = string
}

variable "region" {
  type = string
}

variable "kms_key_id" {
  type = string
}

variable "app_sa_email" {
  type = string
}

variable "labels" {
  type    = map(string)
  default = {}
}

# ---------------------------------------------------------------------------
# Audit-log bucket: the reference configuration
# ---------------------------------------------------------------------------

resource "google_storage_bucket" "audit_logs" {
  name     = "${var.project_id}-audit-logs"
  location = var.region

  storage_class               = "STANDARD"
  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"
  force_destroy               = false

  versioning {
    enabled = true
  }

  retention_policy {
    retention_period = 31536000 # 365 days
    is_locked        = false
  }

  encryption {
    default_kms_key_name = var.kms_key_id
  }

  lifecycle_rule {
    condition {
      age = 400
    }
    action {
      type          = "SetStorageClass"
      storage_class = "ARCHIVE"
    }
  }

  labels = merge(var.labels, { data-classification = "internal" })
}

# ---------------------------------------------------------------------------
# Customer uploads (invoices, return labels). Private and CMEK-encrypted.
# ---------------------------------------------------------------------------

resource "google_storage_bucket" "customer_uploads" {
  name     = "${var.project_id}-customer-uploads"
  location = var.region

  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"

  versioning {
    enabled = true
  }

  encryption {
    default_kms_key_name = var.kms_key_id
  }

  logging {
    log_bucket = google_storage_bucket.audit_logs.name
  }

  lifecycle_rule {
    condition {
      age = 30
    }
    action {
      type          = "SetStorageClass"
      storage_class = "NEARLINE"
    }
  }

  labels = merge(var.labels, { data-classification = "confidential" })
}

resource "google_storage_bucket_iam_member" "uploads_app_writer" {
  bucket = google_storage_bucket.customer_uploads.name
  role   = "roles/storage.objectAdmin"
  member = "serviceAccount:${var.app_sa_email}"
}

# ---------------------------------------------------------------------------
# Static storefront assets (product images, JS bundles).
# Created before the CDN existed, with fine-grained ACLs and public read.
# ---------------------------------------------------------------------------

resource "google_storage_bucket" "public_assets" {
  name     = "${var.project_id}-public-assets"
  location = "EU"

  uniform_bucket_level_access = false
  public_access_prevention    = "inherited"
  force_destroy               = true

  website {
    main_page_suffix = "index.html"
    not_found_page   = "404.html"
  }

  cors {
    origin          = ["*"]
    method          = ["GET", "HEAD"]
    response_header = ["Content-Type"]
    max_age_seconds = 3600
  }
}

resource "google_storage_bucket_iam_member" "public_assets_read" {
  bucket = google_storage_bucket.public_assets.name
  role   = "roles/storage.objectViewer"
  member = "allUsers"
}

# ---------------------------------------------------------------------------
# Data-export bucket shared with the BI vendor.
# ---------------------------------------------------------------------------

resource "google_storage_bucket" "data_exports" {
  name     = "${var.project_id}-data-exports"
  location = var.region

  uniform_bucket_level_access = true

  lifecycle_rule {
    condition {
      age = 7
    }
    action {
      type = "Delete"
    }
  }

  labels = var.labels
}

resource "google_storage_bucket_iam_member" "data_exports_vendor" {
  bucket = google_storage_bucket.data_exports.name
  role   = "roles/storage.objectViewer"
  member = "allAuthenticatedUsers"
}

output "audit_log_bucket_name" {
  value = google_storage_bucket.audit_logs.name
}

output "bucket_names" {
  value = {
    audit_logs       = google_storage_bucket.audit_logs.name
    customer_uploads = google_storage_bucket.customer_uploads.name
    public_assets    = google_storage_bucket.public_assets.name
    data_exports     = google_storage_bucket.data_exports.name
  }
}
