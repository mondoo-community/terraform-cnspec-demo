locals {
  name_prefix = "acme-shop-${var.environment}"

  common_labels = {
    app         = "acme-shop"
    environment = var.environment
    owner       = var.owner
    cost-center = var.cost_center
    managed-by  = "terraform"
  }
}
