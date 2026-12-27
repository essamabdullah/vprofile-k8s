data "openstack_networking_network_v2" "net" {
  name = var.network_name
}

data "openstack_networking_subnet_v2" "subnet" {
  name       = var.subnet_name
  network_id = data.openstack_networking_network_v2.net.id
}

data "openstack_images_image_v2" "ubuntu" {
  name        = var.image_name
  most_recent = true
}

locals {
  control_plane = { for k, v in var.nodes : k => v if v.role == "control-plane" }
  flavor = {
    "control-plane" = var.control_plane_flavor_name
    "worker"        = var.worker_flavor_name
  }
  # With DHCP IPs the names in /etc/hosts would be wrong, so only write
  # them when IPs are pinned.
  hosts = var.use_fixed_ips ? { for k, v in var.nodes : k => v.ip } : {}
}

# ---------- Security group (guide: "Network, ports and OS prerequisites") ----------

resource "openstack_networking_secgroup_v2" "k8s" {
  name        = "k8s-nodes"
  description = "kubeadm cluster nodes, managed by Terraform"
}

# Everything between cluster nodes: etcd, kubelet, Calico (BGP/VXLAN/IPIP), VRRP.
resource "openstack_networking_secgroup_rule_v2" "intra_v4" {
  security_group_id = openstack_networking_secgroup_v2.k8s.id
  direction         = "ingress"
  ethertype         = "IPv4"
  remote_group_id   = openstack_networking_secgroup_v2.k8s.id
}

resource "openstack_networking_secgroup_rule_v2" "admin_tcp" {
  for_each = {
    ssh       = [22, 22]
    api_vip   = [8443, 8443]
    apiserver = [6443, 6443]
    nodeport  = [30000, 32767]
  }

  security_group_id = openstack_networking_secgroup_v2.k8s.id
  direction         = "ingress"
  ethertype         = "IPv4"
  protocol          = "tcp"
  port_range_min    = each.value[0]
  port_range_max    = each.value[1]
  remote_ip_prefix  = var.ssh_allowed_cidr
  description       = each.key
}

resource "openstack_networking_secgroup_rule_v2" "api_external" {
  for_each = toset(var.api_allowed_cidrs)

  security_group_id = openstack_networking_secgroup_v2.k8s.id
  direction         = "ingress"
  ethertype         = "IPv4"
  protocol          = "tcp"
  port_range_min    = 8443
  port_range_max    = 8443
  remote_ip_prefix  = each.value
  description       = "api via VIP floating IP"
}

resource "openstack_networking_secgroup_rule_v2" "icmp" {
  security_group_id = openstack_networking_secgroup_v2.k8s.id
  direction         = "ingress"
  ethertype         = "IPv4"
  protocol          = "icmp"
  remote_ip_prefix  = var.ssh_allowed_cidr
}

# ---------- Ports (fixed IPs + keepalived VIP) ----------

# Reserve the VIP so Neutron never hands it to another VM.
resource "openstack_networking_port_v2" "vip" {
  count = var.use_fixed_ips ? 1 : 0

  name               = "${var.vip_hostname}-port"
  network_id         = data.openstack_networking_network_v2.net.id
  admin_state_up     = true
  security_group_ids = [openstack_networking_secgroup_v2.k8s.id]

  fixed_ip {
    subnet_id  = data.openstack_networking_subnet_v2.subnet.id
    ip_address = var.vip_address
  }
}

resource "openstack_networking_port_v2" "node" {
  for_each = var.nodes

  name               = "${each.key}-port"
  network_id         = data.openstack_networking_network_v2.net.id
  admin_state_up     = true
  security_group_ids = [openstack_networking_secgroup_v2.k8s.id]

  fixed_ip {
    subnet_id  = data.openstack_networking_subnet_v2.subnet.id
    ip_address = var.use_fixed_ips ? each.value.ip : null
  }

  # Port security drops traffic to an IP the port does not own. keepalived
  # moves the VIP between masters, so each master port must allow it.
  dynamic "allowed_address_pairs" {
    for_each = each.value.role == "control-plane" && var.use_fixed_ips ? [var.vip_address] : []
    content {
      ip_address = allowed_address_pairs.value
    }
  }
}

# ---------- Spread masters and workers across hypervisors ----------

resource "openstack_compute_servergroup_v2" "role" {
  for_each = toset(["control-plane", "worker"])

  name     = "k8s-${each.key}"
  policies = ["soft-anti-affinity"]
}

# ---------- Instances ----------

resource "openstack_compute_instance_v2" "node" {
  for_each = var.nodes

  name              = each.key
  flavor_name       = local.flavor[each.value.role]
  key_pair          = var.key_pair_name
  availability_zone = var.availability_zone
  metadata = {
    role       = each.value.role
    managed_by = "terraform"
  }

  block_device {
    uuid                  = data.openstack_images_image_v2.ubuntu.id
    source_type           = "image"
    destination_type      = "volume"
    volume_size           = var.boot_volume_size
    volume_type           = var.boot_volume_type
    boot_index            = 0
    delete_on_termination = true
  }

  network {
    port = openstack_networking_port_v2.node[each.key].id
  }

  scheduler_hints {
    group = openstack_compute_servergroup_v2.role[each.value.role].id
  }

  user_data = templatefile("${path.module}/templates/user-data.yaml.tftpl", {
    hostname         = each.key
    timezone         = var.timezone
    console_password = var.ubuntu_password
    dns_servers      = var.dns_servers
    vip_hostname     = var.vip_hostname
    vip_address      = var.vip_address
    hosts            = local.hosts
  })

  lifecycle {
    # user_data only runs on first boot; changing it would rebuild the VM.
    ignore_changes = [user_data, block_device[0].uuid]
  }
}

# ---------- Floating IPs ----------

locals {
  want_vip_fip = var.external_network_name != "" && var.vip_floating_ip && var.use_fixed_ips
}

# One floating IP on the VIP port: external clients reach the API at
# <floating IP>:8443 and keepalived decides which master answers.
resource "openstack_networking_floatingip_v2" "vip" {
  count = local.want_vip_fip ? 1 : 0

  pool        = var.external_network_name
  address     = var.vip_floating_ip_address
  description = "${var.vip_hostname} (Kubernetes API)"
}

resource "openstack_networking_floatingip_associate_v2" "vip" {
  count = local.want_vip_fip ? 1 : 0

  floating_ip = openstack_networking_floatingip_v2.vip[0].address
  port_id     = openstack_networking_port_v2.vip[0].id
  fixed_ip    = var.vip_address
}

# Optional per-node floating IPs (off by default).
resource "openstack_networking_floatingip_v2" "node" {
  for_each = var.external_network_name != "" ? toset(var.floating_ip_nodes) : toset([])

  pool = var.external_network_name
}

resource "openstack_networking_floatingip_associate_v2" "node" {
  for_each = openstack_networking_floatingip_v2.node

  floating_ip = each.value.address
  port_id     = openstack_networking_port_v2.node[each.key].id
}
