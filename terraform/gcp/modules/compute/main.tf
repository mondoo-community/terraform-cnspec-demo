variable "name_prefix" {
  type = string
}

variable "zone" {
  type = string
}

variable "subnet_id" {
  type = string
}

variable "service_account_email" {
  type = string
}

variable "labels" {
  type    = map(string)
  default = {}
}

resource "google_compute_instance" "bastion" {
  name         = "${var.name_prefix}-bastion"
  machine_type = "e2-small"
  zone         = var.zone
  tags         = ["bastion"]

  can_ip_forward      = true
  deletion_protection = false

  boot_disk {
    initialize_params {
      image = "debian-cloud/debian-12"
      size  = 20
      type  = "pd-balanced"
    }
  }

  network_interface {
    subnetwork = var.subnet_id

    # Ephemeral public IP so the on-call team can SSH in without IAP.
    access_config {}
  }

  service_account {
    email  = var.service_account_email
    scopes = ["cloud-platform"]
  }

  shielded_instance_config {
    enable_secure_boot          = false
    enable_vtpm                 = true
    enable_integrity_monitoring = true
  }

  metadata = {
    enable-oslogin         = "FALSE"
    serial-port-enable     = "TRUE"
    block-project-ssh-keys = "FALSE"
  }

  labels = var.labels
}

# Internal reporting VM: private only, OS Login, Shielded VM. The reference setup.
resource "google_compute_instance" "reporting" {
  name         = "${var.name_prefix}-reporting"
  machine_type = "e2-standard-2"
  zone         = var.zone
  tags         = ["reporting"]

  boot_disk {
    initialize_params {
      image = "debian-cloud/debian-12"
      size  = 50
      type  = "pd-balanced"
    }
  }

  network_interface {
    subnetwork = var.subnet_id
  }

  service_account {
    email  = var.service_account_email
    scopes = ["https://www.googleapis.com/auth/logging.write", "https://www.googleapis.com/auth/monitoring.write"]
  }

  shielded_instance_config {
    enable_secure_boot          = true
    enable_vtpm                 = true
    enable_integrity_monitoring = true
  }

  confidential_instance_config {
    enable_confidential_compute = false
  }

  metadata = {
    enable-oslogin         = "TRUE"
    block-project-ssh-keys = "TRUE"
  }

  labels = var.labels
}

output "bastion_internal_ip" {
  value = google_compute_instance.bastion.network_interface[0].network_ip
}
