# Demo values for the "prod" environment of the fictional Acme Shop platform.
#
# Some values below are deliberately insecure. A static HCL scan only sees
# `var.*` references in the modules, so it cannot tell what they resolve to.
# The plan scan sees the resolved values and flags them.

project_id  = "acme-shop-prod-424242"
region      = "europe-west3"
environment = "prod"
owner       = "platform-team"
cost_center = "cc-1234"

admin_cidr_ranges = ["10.10.0.0/16", "203.0.113.0/24"]

# A vendor's reporting tool needs direct DB access. Someone opened it up "temporarily".
sql_enable_public_ip = true
sql_authorized_networks = [
  {
    name  = "vendor-reporting"
    value = "0.0.0.0/0"
  },
]

gke_node_machine_type = "e2-standard-4"

# 365 days. Longer than the 90-day rotation that CIS GCP 1.10 asks for.
kms_rotation_period = "31536000s"

# The storefront API is public by design.
public_api_allow_unauthenticated = true
