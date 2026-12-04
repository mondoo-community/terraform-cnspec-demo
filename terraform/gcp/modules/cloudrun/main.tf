variable "name_prefix" {
  type = string
}

variable "region" {
  type = string
}

variable "service_account_email" {
  type = string
}

variable "allow_unauthenticated" {
  description = "Grant roles/run.invoker to allUsers."
  type        = bool
  default     = false
}

variable "order_events_topic" {
  type = string
}

variable "database_password_secret_id" {
  type = string
}

variable "labels" {
  type    = map(string)
  default = {}
}

resource "google_cloud_run_v2_service" "storefront_api" {
  name                = "${var.name_prefix}-storefront-api"
  location            = var.region
  ingress             = "INGRESS_TRAFFIC_ALL"
  deletion_protection = false

  template {
    service_account = var.service_account_email

    scaling {
      min_instance_count = 1
      max_instance_count = 20
    }

    containers {
      image = "europe-docker.pkg.dev/acme-shop-prod-424242/apps/storefront-api:1.42.0"

      ports {
        container_port = 8080
      }

      resources {
        limits = {
          cpu    = "1"
          memory = "512Mi"
        }
      }

      env {
        name  = "ORDER_EVENTS_TOPIC"
        value = var.order_events_topic
      }

      env {
        name = "DB_PASSWORD"
        value_source {
          secret_key_ref {
            secret  = var.database_password_secret_id
            version = "latest"
          }
        }
      }
    }
  }

  labels = var.labels
}

resource "google_cloud_run_v2_service_iam_member" "public_invoker" {
  count = var.allow_unauthenticated ? 1 : 0

  name     = google_cloud_run_v2_service.storefront_api.name
  location = google_cloud_run_v2_service.storefront_api.location
  role     = "roles/run.invoker"
  member   = "allUsers"
}

# Internal admin API. Only reachable from the VPC and the load balancer.
resource "google_cloud_run_v2_service" "admin_api" {
  name                = "${var.name_prefix}-admin-api"
  location            = var.region
  ingress             = "INGRESS_TRAFFIC_INTERNAL_LOAD_BALANCER"
  deletion_protection = true

  template {
    service_account = var.service_account_email

    containers {
      image = "europe-docker.pkg.dev/acme-shop-prod-424242/apps/admin-api:3.7.1"

      env {
        name  = "LOG_LEVEL"
        value = "info"
      }

      # Debug token hard-coded during an incident.
      env {
        name  = "ADMIN_API_TOKEN"
        value = "acme-debug-token-do-not-ship"
      }
    }
  }

  labels = var.labels
}

output "url" {
  value = google_cloud_run_v2_service.storefront_api.uri
}
