variable "project_id" {
  description = "GCP project that hosts the Acme Shop platform."
  type        = string
}

variable "region" {
  description = "Primary GCP region."
  type        = string
  default     = "europe-west3"
}

variable "environment" {
  description = "Deployment environment (dev, staging, prod)."
  type        = string
  default     = "prod"

  validation {
    condition     = contains(["dev", "staging", "prod"], var.environment)
    error_message = "environment must be one of dev, staging, prod."
  }
}

variable "owner" {
  description = "Team that owns these resources (used for labels)."
  type        = string
  default     = "platform-team"
}

variable "cost_center" {
  description = "Cost center for chargeback (used for labels)."
  type        = string
  default     = "cc-1234"
}

variable "admin_cidr_ranges" {
  description = "CIDR ranges allowed to reach administrative endpoints (bastion SSH, GKE control plane)."
  type        = list(string)
  default     = ["10.10.0.0/16"]
}

variable "sql_authorized_networks" {
  description = "External networks allowed to connect to the Cloud SQL public endpoint."
  type = list(object({
    name  = string
    value = string
  }))
  default = []
}

variable "sql_enable_public_ip" {
  description = "Expose the Cloud SQL instance on a public IPv4 address."
  type        = bool
  default     = false
}

variable "gke_node_machine_type" {
  description = "Machine type for the GKE general-purpose node pool."
  type        = string
  default     = "e2-standard-4"
}

variable "kms_rotation_period" {
  description = "Rotation period for customer-managed encryption keys."
  type        = string
  default     = "7776000s" # 90 days
}

variable "public_api_allow_unauthenticated" {
  description = "Allow unauthenticated (allUsers) invocations of the public Cloud Run API."
  type        = bool
  default     = false
}
