output "nodes" {
  description = "Name, role, internal IP and floating IP of each node."
  value = {
    for name, n in var.nodes : name => {
      role        = n.role
      ip          = openstack_compute_instance_v2.node[name].access_ip_v4
      floating_ip = try(openstack_networking_floatingip_v2.node[name].address, null)
    }
  }
}

output "vip_floating_ip" {
  description = "Public address of the API VIP. Add it to kubeadm init --apiserver-cert-extra-sans."
  value       = try(openstack_networking_floatingip_v2.vip[0].address, null)
}

output "control_plane_endpoint" {
  description = "Value for kubeadm init --control-plane-endpoint."
  value       = "${var.vip_hostname}:8443"
}

output "ansible_inventory" {
  description = "INI inventory for the install steps."
  value = templatefile("${path.module}/templates/inventory.ini.tftpl", {
    vip_hostname   = var.vip_hostname
    api_extra_sans = join(",", concat([var.vip_address], openstack_networking_floatingip_v2.vip[*].address))
    vip_address    = var.vip_address
    nodes          = { for k, v in var.nodes : k => merge(v, { ip = openstack_compute_instance_v2.node[k].access_ip_v4 }) }
    admin_user     = "ubuntu"
  })
}
