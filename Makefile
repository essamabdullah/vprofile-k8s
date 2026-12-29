# make check | plan | infra | ping | cluster | app | status
TF  := terraform -chdir=terraform
ANS := cd ansible &&
APP_NS := vprofile

.PHONY: check plan infra ping cluster app status inventory

check:    ## validate everything, changes nothing
	$(TF) validate
	$(ANS) ansible-inventory --graph
	$(ANS) ansible-playbook site.yml app.yml --syntax-check

plan:     ## show what Terraform would change
	$(TF) init -input=false
	$(TF) plan

infra:    ## 1. create the VMs and ansible/inventory.ini (asks for "yes")
	$(TF) init -input=false
	$(TF) apply
	$(MAKE) inventory

ping:     ## 2. wait until SSH works on every node
	$(ANS) ansible k8s -m wait_for_connection -a 'timeout=300'

cluster: ping  ## 3. bootstrap Kubernetes (your existing site.yml)
	$(ANS) ansible-playbook site.yml

app:      ## 4. deploy the 9 vProfile manifests
	$(ANS) ansible-playbook app.yml

status:
	$(ANS) ansible 'control_plane[0]' -b -m command -a 'kubectl --kubeconfig /etc/kubernetes/admin.conf get deploy,svc,pods -n $(APP_NS) -o wide'

inventory: ## write ansible/inventory.ini from the Terraform output
	$(TF) output -raw ansible_inventory > ansible/inventory.ini.new
	mv ansible/inventory.ini.new ansible/inventory.ini
include tools.mk
