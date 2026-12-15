LB_IP ?= 192.168.100.210
MONITOR_IP ?= 192.168.100.214

.PHONY: help provision deploy verify lint destroy

help:
	@echo "Available targets:"
	@echo "  make provision  - Initialize and apply Terraform to provision 5 Proxmox VMs"
	@echo "  make deploy     - Install Galaxy collections and run Ansible site.yml"
	@echo "  make verify     - Verify LB health, rotation, and monitoring (LB_IP=$(LB_IP) MONITOR_IP=$(MONITOR_IP))"
	@echo "  make lint       - Run Terraform, YAML, Ansible, and ShellCheck linters"
	@echo "  make destroy    - Destroy Terraform-managed Proxmox VMs"

provision:
	terraform -chdir=terraform init
	terraform -chdir=terraform apply

deploy:
	cd ansible && ansible-galaxy collection install -r requirements.yml && ANSIBLE_CONFIG=./ansible.cfg ansible-playbook -i inventory.ini site.yml

verify:
	bash scripts/verify.sh $(LB_IP) $(MONITOR_IP)

lint:
	terraform -chdir=terraform fmt -check -recursive
	terraform -chdir=terraform init -backend=false -input=false >/dev/null
	terraform -chdir=terraform validate
	yamllint .
	ANSIBLE_CONFIG=./ansible/ansible.cfg ansible-lint ansible/site.yml
	shellcheck scripts/verify.sh

destroy:
	terraform -chdir=terraform destroy
