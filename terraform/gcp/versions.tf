terraform {
  required_version = ">= 1.5.0"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 8.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }

  # In a real environment, state lives in a GCS bucket:
  #
  # backend "gcs" {
  #   bucket = "acme-shop-tfstate"
  #   prefix = "platform/prod"
  # }
}
