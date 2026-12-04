variable "name_prefix" {
  type = string
}

variable "region" {
  type = string
}

variable "admin_cidr_ranges" {
  description = "CIDR ranges allowed to SSH to the bastion host directly."
  type        = list(string)
}
