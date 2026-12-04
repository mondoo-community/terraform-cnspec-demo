variable "name_prefix" {
  type = string
}

variable "region" {
  type = string
}

variable "network_id" {
  type = string
}

variable "enable_public_ip" {
  description = "Assign a public IPv4 address to the instance."
  type        = bool
  default     = false
}

variable "authorized_networks" {
  description = "External networks allowed to reach the public IP."
  type = list(object({
    name  = string
    value = string
  }))
  default = []
}

variable "kms_key_id" {
  type = string
}

variable "labels" {
  type    = map(string)
  default = {}
}

resource "random_id" "suffix" {
  byte_length = 3
}

resource "google_sql_database_instance" "orders" {
  name                = "${var.name_prefix}-orders-${random_id.suffix.hex}"
  region              = var.region
  database_version    = "POSTGRES_16"
  deletion_protection = true
  encryption_key_name = var.kms_key_id

  settings {
    tier              = "db-custom-4-16384"
    edition           = "ENTERPRISE"
    availability_type = "REGIONAL"
    disk_type         = "PD_SSD"
    disk_size         = 100
    disk_autoresize   = true

    ip_configuration {
      ipv4_enabled    = var.enable_public_ip
      private_network = var.network_id
      ssl_mode        = "ALLOW_UNENCRYPTED_AND_ENCRYPTED"

      dynamic "authorized_networks" {
        for_each = var.authorized_networks
        content {
          name  = authorized_networks.value.name
          value = authorized_networks.value.value
        }
      }
    }

    backup_configuration {
      enabled                        = true
      start_time                     = "02:00"
      point_in_time_recovery_enabled = true
      transaction_log_retention_days = 7

      backup_retention_settings {
        retained_backups = 14
      }
    }

    maintenance_window {
      day          = 7
      hour         = 3
      update_track = "stable"
    }

    insights_config {
      query_insights_enabled  = true
      record_application_tags = true
      record_client_address   = false
    }

    database_flags {
      name  = "log_checkpoints"
      value = "on"
    }

    database_flags {
      name  = "log_lock_waits"
      value = "on"
    }

    database_flags {
      name  = "log_min_duration_statement"
      value = "-1"
    }

    user_labels = var.labels
  }
}

resource "google_sql_database" "orders" {
  name     = "orders"
  instance = google_sql_database_instance.orders.name
}

resource "random_password" "app" {
  length  = 32
  special = true
}

resource "google_sql_user" "app" {
  name     = "orders_app"
  instance = google_sql_database_instance.orders.name
  password = random_password.app.result
}

resource "google_secret_manager_secret" "db_password" {
  secret_id = "${var.name_prefix}-orders-db-password"

  replication {
    auto {}
  }

  labels = var.labels
}

resource "google_secret_manager_secret_version" "db_password" {
  secret      = google_secret_manager_secret.db_password.id
  secret_data = random_password.app.result
}

output "connection_name" {
  value = google_sql_database_instance.orders.connection_name
}

output "password_secret_id" {
  value = google_secret_manager_secret.db_password.secret_id
}
