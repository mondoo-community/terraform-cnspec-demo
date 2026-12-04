# Terraform IaC scanning with Mondoo cnspec → GitHub code scanning

This repository shows how [Mondoo cnspec](https://github.com/mondoohq/cnspec) scans Terraform **before anything is deployed**, at two stages:

- **HCL**: the `.tf` source as written, the moment a pull request opens.
- **Plan**: the output of `terraform plan`, with every variable, `tfvars` value, `for_each` and module input resolved.

Findings land in **GitHub code scanning** as SARIF, so they show up in the **Security tab**, as **pull request checks**, and as **annotations on the exact Terraform block**. The same results are stored in a **Mondoo space**, where the policies are managed centrally.

```mermaid
flowchart LR
    dev[Pull request / push] --> gha[GitHub Actions]
    subgraph gha[GitHub Actions: cnspec Terraform scan]
        lint[policy lint] 
        hcl[cnspec scan terraform<br/>HCL source]
        plan[terraform plan → JSON<br/>cnspec scan terraform plan]
        hcl --> plan
    end
    mondoo[(Mondoo space<br/>assigned policies)] -- policies --> hcl & plan
    hcl & plan -- results --> mondoo
    lint & hcl & plan -- SARIF --> cs[GitHub code scanning<br/>Security tab · PR checks · annotations]
```

## What's in the repo

| Path | What it is |
|---|---|
| [`terraform/gcp/`](terraform/gcp) | A medium-sized GCP platform for the fictional **Acme Shop**: 10 modules, ~1,600 lines, 78 resources of 33 types. |
| [`policies/acme-gcp-terraform-guardrails.mql.yaml`](policies/acme-gcp-terraform-guardrails.mql.yaml) | A custom cnspec policy with company guardrails, with HCL and plan variants. |
| [`.github/workflows/cnspec-terraform.yml`](.github/workflows/cnspec-terraform.yml) | The pipeline: policy lint, HCL scan, plan scan, SARIF upload. |
| [`scripts/cnspec_sarif_for_github.py`](scripts/cnspec_sarif_for_github.py) | Prepares cnspec SARIF for GitHub (see [below](#why-the-sarif-is-post-processed)). Standard library only. |
| [`Makefile`](Makefile) | The same flow, locally. |
| [`examples/sarif/`](examples/sarif) | Sample SARIF of a plan scan: what cnspec writes and what is uploaded to GitHub, with one finding before and after. |
| [`docs/demo-walkthrough.md`](docs/demo-walkthrough.md) | A talk track for showing the demo. |

### The Terraform project

Acme Shop runs in `europe-west3`:

| Module | Resources |
|---|---|
| `network` | VPC, 3 subnets with secondary ranges, Cloud Router + NAT, Private Service Access, 5 firewall rules |
| `gke` | Private regional GKE cluster (Workload Identity, CMEK for secrets, release channel), 2 node pools |
| `cloudsql` | PostgreSQL 16 (regional HA, PITR, CMEK), database, user, password in Secret Manager |
| `storage` | 4 buckets: audit logs, customer uploads, public assets, vendor data exports |
| `cloudrun` | Public storefront API and internal admin API (Cloud Run v2) |
| `pubsub` | Order events with a dead-letter topic, clickstream with a push subscription |
| `kms` | Key ring with one CMEK key per data store, plus a legacy key |
| `iam` | 5 service accounts, least-privilege role bindings, a CI deployer |
| `compute` | Bastion host and an internal reporting VM |
| `analytics` | BigQuery dataset, audit log sink to GCS, Data Access audit logs |

Most of it follows good practice. Like any real code base it also carries drift: a "temporary" firewall rule open to the internet, a bucket from before the CDN with public read, a CI service account with `roles/editor` and a JSON key, a debug token hard-coded in a Cloud Run env var, and a database opened to `0.0.0.0/0` through `terraform.tfvars`. Comments in the code tell each story.

There is no real GCP project behind the demo. `terraform plan` runs with a placeholder token and `-refresh=false`, so no Google API is called.

## Mondoo setup

All of this lives in the Mondoo space **Terraform IaC Demo - GCP**:

| Policy | Source | Covers |
|---|---|---|
| Mondoo Google Cloud (GCP) Security | Mondoo | Terraform HCL, plan and state variants of the GCP security checks |
| CIS Google Cloud Platform Foundation Benchmark, Level 1 and Level 2 | Mondoo | CIS GCP 5.0 controls with Terraform variants |
| Google Cloud Cost Control | Mondoo | Cost hygiene |
| Terraform HCL Deprecations | Mondoo | Deprecated Terraform syntax |
| Mondoo Risk Factors analysis | Mondoo | Risk scoring context |
| **Acme Shop GCP Terraform Guardrails** | **this repo** | Company rules, see below |

The default policies that a new space gets (AWS, Azure, Linux, Windows, Kubernetes, ...) are unassigned to keep the results focused.

The **custom policy** adds rules that no built-in policy can know about:

| Check | HCL | Plan |
|---|:-:|:-:|
| Cloud Run must read secrets from Secret Manager, not plaintext env vars | ✓ | ✓ |
| Data stores and compute must be created in EU locations | ✓ | ✓ |
| Cloud Run services must run images from the Acme Shop Artifact Registry | ✓ | ✓ |
| Pub/Sub push subscriptions must deliver to HTTPS endpoints | ✓ | ✓ |
| Resources must carry the Acme Shop label set | | ✓ |
| Buckets and BigQuery datasets must carry a data-classification label | | ✓ |

The two label checks only have a plan variant. Labels here come from `var.labels`, `merge(...)` and the provider's `default_labels`, which a static scan cannot resolve. The plan's `effective_labels` holds the labels each resource really gets.

The pipeline authenticates with a Mondoo **service account** (agent role, scoped to the space). Its credentials are in the repository secret `MONDOO_CONFIG_BASE64`.

## The pipeline

[`.github/workflows/cnspec-terraform.yml`](.github/workflows/cnspec-terraform.yml) runs on pull requests, on pushes to `main`, weekly (Mondoo keeps adding checks), and on demand.

| Job | Does | Code scanning category |
|---|---|---|
| `cnspec · policy lint` | `cnspec policy lint` of `policies/` ([`mondoohq/actions/cnspec-lint`](https://github.com/mondoohq/actions/tree/main/cnspec-lint)) | `cnspec-policy-lint` |
| `cnspec · Terraform HCL` | `cnspec scan terraform terraform/gcp` ([`mondoohq/actions`](https://github.com/mondoohq/actions)) | `cnspec-terraform-hcl` |
| `cnspec · Terraform plan` | `terraform plan` → `terraform show -json` → `cnspec scan terraform plan` | `cnspec-terraform-plan` |

Each scan job writes a summary (score, failed checks, alerts by severity, top findings with links) to the run's summary page and keeps the raw and processed SARIF as artifacts.

The jobs never fail on findings. GitHub decides what blocks a merge: its code scanning check fails a pull request that introduces new alerts of high or critical severity (cnspec sets `security-severity` on every rule). To block merges, add a branch ruleset with **Require code scanning results**. To fail the job itself as well, pass `--risk-threshold <0-100>` to cnspec.

## HCL vs. plan: why scan both

The HCL scan runs on the source, needs nothing but the files, and points at the exact line. It misses what is only decided at plan time. With the current policies (numbers change as Mondoo adds checks):

| | Checks failed | GitHub alerts |
|---|---|---|
| Terraform HCL | 63 of 125 | 84 |
| Terraform plan | 65 of 123 | 89, of which **7 plan-only** |

The **plan-only** findings are tagged `plan-only` in GitHub and say so in their message:

| Finding | Severity | Why HCL misses it |
|---|---|---|
| Cloud SQL authorized networks are not overly permissive | Critical | `0.0.0.0/0` comes from `terraform.tfvars` through a `dynamic` block |
| Cloud SQL PostgreSQL instances are not publicly exposed | Critical | `ipv4_enabled = var.enable_public_ip`, set in `tfvars` |
| Cloud SQL does not implicitly whitelist all public IPs (CIS 6.5) | High | Same `tfvars` value |
| KMS keys are rotated within 90 days | Low | `rotation_period` is a variable, the keys come from `for_each` |
| Buckets and BigQuery datasets carry a data-classification label (custom, 3×) | Medium | Labels come from module inputs and `merge(...)` |

## Run it locally

Needs Terraform ≥ 1.5, [cnspec](https://mondoo.com/docs/cnspec/) 14 and Python 3.

```bash
make plan          # offline terraform plan -> terraform/gcp/tfplan.json
make scan-custom   # only the custom policy, no Mondoo login needed
make lint          # lint the custom policy

# Everything assigned to the Mondoo space, without reporting the results:
make scan CNSPEC_FLAGS="--config /path/to/service-account.json --incognito"
```

`make scan` writes `reports/cnspec-{hcl,plan}.sarif` (as produced by cnspec) and `reports/cnspec-{hcl,plan}.github.sarif` (as uploaded to GitHub).

## Why the SARIF is post-processed

cnspec's SARIF already carries what GitHub needs: repo-relative paths and line ranges for HCL findings, `security-severity`, `security` tags, remediation help and fingerprints. [`scripts/cnspec_sarif_for_github.py`](scripts/cnspec_sarif_for_github.py) fixes four gaps (cnspec 14.17):

1. **Nested-block duplicates (HCL).** cnspec reports a failing resource once for its block and once for each nested block (`release_channel`, `ip_allocation_policy`, ...). One GKE check became 12 alerts. The script keeps one alert per check and resource block, and drops passing checks. About 310 results become about 85 alerts.
2. **No file locations in plan results.** A plan has no line numbers, so cnspec reports plan findings against the plan asset only, and GitHub rejects results without a file. The script finds the failing resources in each result (by address, or by matching attribute values against `tfplan.json`), follows the module tree in the plan's `configuration` to the module directory, and points each alert at the `resource` block in the `.tf` source. Findings for `for_each` instances share one alert that lists every address.
3. **Count-style checks** ("no resource of type X may exist") carry no resource at all. The script points them at every block of the type named in the check's MQL.
4. **Code scanning category.** cnspec sets the SARIF `automationDetails.id` from the asset name (`cnspec/<asset name>`), and `upload-sarif` keeps an existing ID rather than applying its `category` input. GitHub derives the category from everything before the last `/`, so assets named `x/gcp-hcl` and `x/gcp-plan` share one category, and each upload replaces the other's alerts. The script sets the ID to `cnspec-terraform-hcl/` or `cnspec-terraform-plan/` (`--category`).

With `--hcl-sarif` it also marks plan findings that have no HCL counterpart as `plan-only`.

[`examples/sarif/`](examples/sarif) has the plan SARIF of a real run, both as cnspec writes it and as it is uploaded.

## Using this with a real GCP project

- Authenticate the plan job with [Workload Identity Federation](https://github.com/google-github-actions/auth) and drop the placeholder token and `-refresh=false`.
- Configure the `gcs` backend in [`versions.tf`](terraform/gcp/versions.tf).
- Keep the plan JSON out of artifacts and logs: it can contain secrets.
- After `terraform apply`, scan the live project with `cnspec scan gcp project <id>`. The same policies have runtime variants, so drift between code and cloud shows up in the same space.

## Known issues

- **Google Cloud Tagging Policy (`mondoo-gcp-standard-tagging`, v1.0.0)**: its Terraform checks run `labels.containsAll(props.defaultTags)` on a label *map*. MQL fails with `cannot compute difference of lists, argument is not a list`, so every labeled resource fails, whatever the `defaultTags` property says. `labels.keys.containsAll(...)` works. The policy is unassigned in this demo; the custom policy's label checks cover the same ground.
- **Unknown values in plans**: in a first plan, attributes that depend on resources not yet created are `(known after apply)` and appear as `null` to cnspec. Checks such as "uses CMEK" then fail even though the key is set. This repo builds KMS key IDs from known values (see [`modules/kms`](terraform/gcp/modules/kms/main.tf)), which avoids it.
