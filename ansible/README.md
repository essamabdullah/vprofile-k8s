# Ansible: install the kubeadm HA cluster on the 6 OpenStack nodes

Automates steps 1-8 of the install guide on the VMs Terraform built:
containerd, kubeadm/kubelet/kubectl v1.38, HAProxy + keepalived for the API
VIP, `kubeadm init` on k8s-master-1, Calico, then joins the other 2 masters
(one at a time) and the 3 workers. Re-running it is safe: finished steps are
skipped.

```
ansible.cfg            inventory.ini, user ubuntu, key ~/.ssh/n-keypair.pem
inventory.ini.example  shape of the inventory Terraform generates
group_vars/all.yml     versions, pod CIDR, Calico, keepalived settings
site.yml               the whole install
reset.yml              wipe Kubernetes from all nodes (asks for confirmation)
roles/
  common               step 1: hostname, /etc/hosts, swap, modules, sysctl
  containerd           step 2
  kube_packages        step 3
  api_lb               step 4: HAProxy :8443 + keepalived (unicast VRRP)
  cluster_init         step 5: kubeadm init, fetches admin.conf
  cni_calico           step 6: Tigera operator + Calico (VXLAN)
  join                 steps 7-8: fresh token/cert key on every run
```

## Steps

1. **Install Ansible** on your workstation (WSL):
   ```bash
   sudo apt update && sudo apt install -y pipx && pipx install --include-deps ansible
   ansible --version        # ansible-core 2.16 or newer
   ```

2. **Generate the inventory from Terraform.** Copy the new `outputs.tf` and
   `templates/inventory.ini.tftpl` into the Terraform folder first (they add
   the VIP and floating IP to the inventory), then:
   ```bash
   cd ~/terraform/vprofile-k8s
   terraform apply            # plan should show only output changes, no resources
   terraform output -raw ansible_inventory > ~/k8s-ansible/inventory.ini
   cat ~/k8s-ansible/inventory.ini
   ```

3. **Review `group_vars/all.yml`:**
   - `calico_version`: set it to the current release from the Calico docs.
   - `keepalived_auth_pass`: change it (8 characters max).
   - `pod_network_cidr: 10.244.0.0/16`: keep it unless it clashes with a
     network you route to. Never use 192.168.0.0/16 here, it contains your
     node subnet.

4. **Check connectivity:**
   ```bash
   cd ~/k8s-ansible
   chmod 600 ~/.ssh/n-keypair.pem
   ansible k8s -m ping
   ```

5. **Run the install** (about 10-15 minutes):
   ```bash
   ansible-playbook site.yml
   ```
   The last task prints `kubectl get nodes`; all 6 should be `Ready`.

6. **Use kubectl** from a master (`ssh ubuntu@<master-1>` then `kubectl get
   nodes`), or from your workstation with the fetched `artifacts/admin.conf`
   if you can reach the VIP:
   ```bash
   export KUBECONFIG=~/k8s-ansible/artifacts/admin.conf
   kubectl get nodes -o wide
   ```
   From outside through the VIP's floating IP, edit `server:` in that file to
   `https://<floating-ip>:8443` (the certificate already includes it) and make
   sure your IP is in Terraform's `api_allowed_cidrs`.

## Verify HA (guide "Verify the cluster")

```bash
kubectl get pods -A                          # calico, coredns, 3x etcd/apiserver Running
ssh ubuntu@<master-1> 'ip -4 addr | grep <vip>'   # VIP is on master-1
openstack server stop k8s-master-1
kubectl get nodes                            # still answers; VIP moved
openstack server start k8s-master-1
```

## Start over

```bash
ansible-playbook reset.yml -e confirm_reset=yes
ansible-playbook site.yml
```

## OpenStack specifics already handled

- keepalived uses **unicast** VRRP between the masters; Neutron often drops
  multicast. Terraform already allows the VIP on the master ports
  (allowed address pairs), otherwise the VIP would not pass port security.
- Calico uses **VXLAN** everywhere (UDP 4789 between nodes, allowed by the
  `k8s-nodes` security group). Un-encapsulated pod IPs would be dropped by
  Neutron port security.
- `kubeadm init` adds the VIP and its floating IP to the API certificate.
