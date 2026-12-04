# Demo walkthrough

A 10-minute talk track for showing cnspec IaC scanning in GitHub.

## 1. The setup (1 min)

- Open [`terraform/gcp/main.tf`](../terraform/gcp/main.tf): a normal GCP platform with GKE, Cloud SQL, Cloud Run, Pub/Sub, KMS, buckets and BigQuery, split into modules.
- Open [`.github/workflows/cnspec-terraform.yml`](../.github/workflows/cnspec-terraform.yml): three jobs. The scan steps use the official `mondoohq/actions`, and results go out with GitHub's own `upload-sarif`. Nothing else to install.
- Point out that the workflow lists no policies. They come from the Mondoo space, so security teams change them centrally without touching any pipeline.

## 2. The Security tab (3 min)

**Security → Code scanning**, filter `tool:cnspec`.

- Alerts are grouped by severity (Critical / High / Medium / Low), which comes from Mondoo's impact score.
- Open **"Ensure SSH access is restricted from the internet"**:
  - the annotation sits on the exact `google_compute_firewall` block,
  - the rule help has Mondoo's description and the Terraform remediation snippet.
- Filter `tag:plan-only`. These are the findings that only the plan scan sees, for example **"Cloud SQL authorized networks are not overly permissive"**. In the module the value is `var.authorized_networks`; `0.0.0.0/0` comes from `terraform.tfvars`. The alert still points at the `google_sql_database_instance` block, and its message lists the plan address.
- Search for **"Cloud Run must read secrets from Secret Manager"**: a custom company rule from [`policies/`](../policies), shown next to CIS and Mondoo checks.

## 3. A pull request (3 min)

Open the demo pull request (or create one, see below). It adds a marketing bucket and a partner SFTP rule.

- **Checks** tab: `Code scanning results / cnspec` fails because the PR adds new high-severity alerts. Existing alerts on `main` don't count against the PR.
- **Files changed** tab: the alerts are annotated on the new lines.
- The custom EU data residency check catches the `US` bucket location, a rule no built-in policy could know.
- Each job's summary page shows the score, the failed checks and the top findings, with links.

To block merges on these findings: **Settings → Rules → Rulesets → Require code scanning results** (tool `cnspec`, alerts ≥ High).

### Creating the demo pull request

```bash
git switch -c demo/marketing-bucket
cat >> terraform/gcp/modules/storage/main.tf <<'EOF'

# Landing pages for the US marketing campaign.
resource "google_storage_bucket" "marketing_landing" {
  name     = "${var.project_id}-marketing-landing"
  location = "US"

  uniform_bucket_level_access = false
  public_access_prevention    = "inherited"
}

resource "google_storage_bucket_iam_member" "marketing_landing_public" {
  bucket = google_storage_bucket.marketing_landing.name
  role   = "roles/storage.objectViewer"
  member = "allUsers"
}
EOF
cat >> terraform/gcp/modules/network/main.tf <<'EOF'

# SFTP access for the logistics partner.
resource "google_compute_firewall" "allow_partner_sftp" {
  name      = "${var.name_prefix}-allow-partner-sftp"
  network   = google_compute_network.vpc.name
  direction = "INGRESS"

  source_ranges = ["0.0.0.0/0"]
  target_tags   = ["sftp"]

  allow {
    protocol = "tcp"
    ports    = ["22"]
  }
}
EOF
git commit -am "Add marketing landing bucket and partner SFTP access"
git push -u origin demo/marketing-bucket
gh pr create --fill --draft
```

## 4. Mondoo (2 min)

Open the space **Terraform IaC Demo - GCP** in the Mondoo console.

- **Inventory**: the HCL and plan assets with their scores, findings and history per run. The CI/CD view groups them by repository and branch.
- **Policies**: Mondoo GCP Security, CIS GCP Level 1 and 2, Cost Control, Terraform Deprecations and the custom **Acme Shop GCP Terraform Guardrails**. Disable a check or add an exception here, and the next pipeline run (and so GitHub) follows.
- The same policies have runtime variants: `cnspec scan gcp project <id>` checks the deployed project against the same rules, so code and cloud use one rule set.

## 5. Wrap-up (1 min)

- Shift left: the findings arrive in the pull request, before `terraform apply`.
- HCL scanning catches what is written, plan scanning catches what will be deployed. Run both.
- Standard SARIF: GitHub's native Security tab, PR checks, rulesets and alert triage work with Mondoo's policies, including your own.
