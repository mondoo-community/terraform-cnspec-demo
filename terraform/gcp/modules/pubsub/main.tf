variable "name_prefix" {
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

resource "google_pubsub_topic" "order_events" {
  name         = "${var.name_prefix}-order-events"
  kms_key_name = var.kms_key_id

  message_retention_duration = "604800s"

  message_storage_policy {
    allowed_persistence_regions = ["europe-west3"]
  }

  labels = var.labels
}

resource "google_pubsub_topic" "order_events_dlq" {
  name         = "${var.name_prefix}-order-events-dlq"
  kms_key_name = var.kms_key_id

  labels = var.labels
}

resource "google_pubsub_subscription" "fulfillment" {
  name  = "${var.name_prefix}-fulfillment"
  topic = google_pubsub_topic.order_events.id

  ack_deadline_seconds       = 30
  message_retention_duration = "604800s"

  dead_letter_policy {
    dead_letter_topic     = google_pubsub_topic.order_events_dlq.id
    max_delivery_attempts = 10
  }

  retry_policy {
    minimum_backoff = "10s"
    maximum_backoff = "600s"
  }

  labels = var.labels
}

# Marketing analytics topic. Added by another team without CMEK or labels.
resource "google_pubsub_topic" "clickstream" {
  name = "${var.name_prefix}-clickstream"
}

resource "google_pubsub_subscription" "clickstream_push" {
  name  = "${var.name_prefix}-clickstream-push"
  topic = google_pubsub_topic.clickstream.id

  push_config {
    push_endpoint = "http://analytics.partner.example.com/ingest"
  }
}

resource "google_pubsub_topic_iam_member" "app_publisher" {
  topic  = google_pubsub_topic.order_events.name
  role   = "roles/pubsub.publisher"
  member = "serviceAccount:${var.app_sa_email}"
}

output "order_events_topic_id" {
  value = google_pubsub_topic.order_events.id
}
