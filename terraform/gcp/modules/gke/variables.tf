variable "name_prefix" {
  type = string
}

variable "region" {
  type = string
}

variable "network_id" {
  type = string
}

variable "subnet_id" {
  type = string
}

variable "pods_range_name" {
  type = string
}

variable "services_range_name" {
  type = string
}

variable "master_authorized_ranges" {
  description = "CIDR ranges allowed to reach the GKE control plane."
  type        = list(string)
}

variable "node_service_account" {
  description = "Least-privilege service account for GKE nodes."
  type        = string
}

variable "node_machine_type" {
  type    = string
  default = "e2-standard-4"
}

variable "database_encryption_key" {
  description = "KMS key used for application-layer encryption of Kubernetes secrets."
  type        = string
}

variable "workload_pool" {
  type = string
}

variable "labels" {
  type    = map(string)
  default = {}
}
