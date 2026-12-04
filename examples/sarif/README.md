# Sample SARIF: cnspec scan of the Terraform plan

Real output of the `cnspec · Terraform plan` job, from the pipeline run on commit `96f06d1` (cnspec 14.17.0, 2026-12-04), with the policies assigned in the Mondoo space.

| File | What it is | Results |
|---|---|---|
| [`cnspec-terraform-plan.sarif`](cnspec-terraform-plan.sarif) | What `cnspec scan terraform plan tfplan.json -o sarif,file=...` writes | 123: 65 failed checks, plus 58 passed (`"level": "none"`) |
| [`cnspec-terraform-plan.github.sarif`](cnspec-terraform-plan.github.sarif) | What the pipeline uploads to GitHub code scanning, after [`scripts/cnspec_sarif_for_github.py`](../../scripts/cnspec_sarif_for_github.py) | 89 alerts, all with file locations, 7 tagged `plan-only` |

The scan scored **39/100 (grade C)**: 123 checks, 65 failed. Each file is about 2.5 MB, mostly rule help and remediation text. Download them or open them as raw. Two changes from the CI artifact:

- They are pretty-printed. cnspec writes SARIF on a single line.
- The Mondoo space ID in the asset and custom-policy MRNs is replaced with `your-space-id`.

Both files go stale as Mondoo adds checks. To regenerate them, run `make scan-plan` (see the [README](../../README.md#run-it-locally)) or download the `cnspec-terraform-plan` artifact of a workflow run.

## One finding, before and after

The Cloud SQL instance is open to `0.0.0.0/0`. The value comes from `terraform.tfvars` through a `dynamic "authorized_networks"` block, so only the plan scan sees it.

**As cnspec writes it.** The only location is the plan asset, and GitHub rejects a result without a file:

```json
{
  "ruleId": "mondoo-gcp-security-cloud-sql-no-overly-permissive-authorized-networks-terraform-plan",
  "kind": "fail",
  "level": "error",
  "message": {
    "text": "Ensure Cloud SQL authorized networks are not overly permissive: FAIL · CRITICAL · score 10/100\n\n[failed] [].all()\n  actual:   [\n    0: terraform.plan.resourceChange {\n      address: \"module.cloudsql.google_sql_database_instance.orders\"\n      change.after.settings: [ … authorized_networks: [ 0: { name: \"vendor-reporting\" value: \"0.0.0.0/0\" } ] … ipv4_enabled: true … ]"
  },
  "locations": [
    {
      "logicalLocations": [
        {
          "name": "terraform-cnspec-demo/gcp-plan",
          "fullyQualifiedName": "terraform-cnspec-demo/gcp-plan (Terraform Plan)",
          "kind": "asset"
        }
      ]
    }
  ],
  "partialFingerprints": {
    "https://cnspec.io/fingerprint/v1": "45dfe41efca81d63f67ff1b9758f5945e91961c5c96fd2d910f5bd491e975a00"
  },
  "properties": { "severity": "CRITICAL", "score": 10, "status": "fail", "…": "…" }
}
```

**As uploaded to GitHub.** The script added the following:

- the `resource` block in the module source as the location;
- the plan addresses at the top of the message;
- the `plan-only` tag, because the HCL scan has no matching alert;
- a fingerprint per rule and source block.

```json
{
  "ruleId": "mondoo-gcp-security-cloud-sql-no-overly-permissive-authorized-networks-terraform-plan",
  "kind": "fail",
  "level": "error",
  "message": {
    "text": "[plan-only] The static HCL scan cannot see this: the insecure value comes from tfvars, a variable, for_each or a module input, and only the plan resolves it.\n\nEnsure Cloud SQL authorized networks are not overly permissive: FAIL · CRITICAL · score 10/100\n\nResources in the Terraform plan:\n  - module.cloudsql.google_sql_database_instance.orders\n\n[failed] [].all() …"
  },
  "locations": [
    {
      "physicalLocation": {
        "artifactLocation": { "uri": "terraform/gcp/modules/cloudsql/main.tf" },
        "region": { "startLine": 41, "endLine": 110 }
      },
      "logicalLocations": [ { "name": "terraform-cnspec-demo/gcp-plan", "kind": "asset", "…": "…" } ]
    }
  ],
  "partialFingerprints": {
    "cnspecTerraformPlan/v1": "06d01c2d87f76ed487f15b89ac308cc5d8d2d044165ac69962d69e134e946af3"
  },
  "properties": { "severity": "CRITICAL", "score": 10, "status": "fail", "tags": ["plan-only"], "…": "…" }
}
```

At run level, the script also sets `automationDetails.id` to `cnspec-terraform-plan/`. cnspec sets it to `cnspec/terraform-cnspec-demo/gcp-plan`. The rule's own entry (`tool.driver.rules[]`) is unchanged apart from the `plan-only` tag. It carries the `security-severity` (`9.0`), the MQL, and the help and remediation text that GitHub shows on the alert.
