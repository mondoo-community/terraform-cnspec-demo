# Local equivalent of .github/workflows/cnspec-terraform.yml
#
#   make plan        terraform init + offline plan -> terraform/gcp/tfplan.json
#   make scan        cnspec scan of the HCL and of the plan, SARIF prepared for GitHub
#   make scan-hcl    only the static HCL scan
#   make scan-plan   only the plan scan (runs `make plan` first)
#   make scan-custom only the custom policy bundle in policies/, no Mondoo login needed
#   make lint        lint the custom policy bundle
#   make clean       remove plans, reports and .terraform
#
# scan, scan-hcl and scan-plan run the policies assigned to the Mondoo space that
# cnspec is logged in to. Point cnspec at the demo space's service account:
#   make scan CNSPEC_FLAGS="--config /path/to/service-account.json --incognito"
# --incognito keeps local runs out of the space; drop it to report the results.

TF_DIR       := terraform/gcp
REPORTS      := reports
CNSPEC_FLAGS ?= --incognito
POLICY       := policies/acme-gcp-terraform-guardrails.mql.yaml

# No GCP project is needed to plan this demo: a placeholder token satisfies the
# provider, and -refresh=false keeps Terraform from calling any Google API.
export GOOGLE_OAUTH_ACCESS_TOKEN ?= offline-plan-placeholder-token

.PHONY: plan scan scan-hcl scan-plan scan-custom lint clean

plan: $(TF_DIR)/tfplan.json

$(TF_DIR)/tfplan.json: $(wildcard $(TF_DIR)/*.tf $(TF_DIR)/*.tfvars $(TF_DIR)/modules/*/*.tf)
	terraform -chdir=$(TF_DIR) init -input=false -backend=false
	terraform -chdir=$(TF_DIR) plan -input=false -lock=false -refresh=false -out=tfplan.binary
	terraform -chdir=$(TF_DIR) show -json tfplan.binary > $@

$(REPORTS):
	mkdir -p $(REPORTS)

scan: scan-hcl scan-plan

scan-hcl: | $(REPORTS)
	cnspec scan terraform $(TF_DIR) --ignore-dot-terraform $(CNSPEC_FLAGS) \
	  --asset-name terraform-cnspec-demo/gcp-hcl \
	  -o summary -o "sarif,file=$(REPORTS)/cnspec-hcl.sarif"
	python3 scripts/cnspec_sarif_for_github.py hcl --tf-root $(TF_DIR) \
	  --in $(REPORTS)/cnspec-hcl.sarif --out $(REPORTS)/cnspec-hcl.github.sarif

scan-plan: plan | $(REPORTS)
	cnspec scan terraform plan $(TF_DIR)/tfplan.json $(CNSPEC_FLAGS) \
	  --asset-name terraform-cnspec-demo/gcp-plan \
	  -o summary -o "sarif,file=$(REPORTS)/cnspec-plan.sarif"
	python3 scripts/cnspec_sarif_for_github.py plan --tf-root $(TF_DIR) \
	  --plan-json $(TF_DIR)/tfplan.json \
	  $(if $(wildcard $(REPORTS)/cnspec-hcl.github.sarif),--hcl-sarif $(REPORTS)/cnspec-hcl.github.sarif) \
	  --in $(REPORTS)/cnspec-plan.sarif --out $(REPORTS)/cnspec-plan.github.sarif

scan-custom: plan
	cnspec scan terraform $(TF_DIR) --ignore-dot-terraform --incognito -f $(POLICY)
	cnspec scan terraform plan $(TF_DIR)/tfplan.json --incognito -f $(POLICY)

lint:
	cnspec policy lint $(POLICY)

clean:
	rm -rf $(REPORTS) $(TF_DIR)/.terraform $(TF_DIR)/tfplan.binary $(TF_DIR)/tfplan.json
