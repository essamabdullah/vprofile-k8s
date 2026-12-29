# Loaded by the Makefile with: include tools.mk
KC := kubectl --kubeconfig /etc/kubernetes/admin.conf

.PHONY: tools jenkins argocd monitoring awx tools-status passwords

tools:         ## Helm, storage, Jenkins, Argo CD, Prometheus, Grafana
	cd ansible && ansible-playbook tools.yml

# One tool at a time (Helm and storage are installed first if missing)
jenkins argocd monitoring:
	cd ansible && ansible-playbook tools.yml --tags $@ -e tools_min_worker_memory_gb=4

awx:           ## AWX (separate, because it is heavy)
	cd ansible && ansible-playbook tools.yml --tags awx

tools-status:
	cd ansible && ansible 'control_plane[0]' -b -m shell -a 'for n in jenkins argocd monitoring awx; do echo "== $$n"; $(KC) get pods,svc,pvc -n $$n 2>&1; done'

passwords:     ## shows the admin passwords on your screen
	@cd ansible && ansible 'control_plane[0]' -b -m shell -a 'g() { printf "%s: " "$$1"; $(KC) get secret "$$3" -n "$$2" -o jsonpath="{.data.$$4}" 2>/dev/null | base64 -d; echo; }; g jenkins jenkins jenkins jenkins-admin-password; g argocd argocd argocd-initial-admin-secret password; g grafana monitoring grafana admin-password; g awx awx awx-admin-password password'

# One tool at a time
.PHONY: jenkins argocd monitoring
jenkins argocd monitoring:
	cd ansible && ansible-playbook tools.yml --tags $@ -e tools_min_worker_memory_gb=4
