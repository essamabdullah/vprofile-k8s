# ---------- OpenStack (names from your terraform.tfvars) ----------

variable "os_cloud" {
  description = "Entry in clouds.yaml to use."
  type        = string
  default     = "openstack"
}

variable "image_name" {
  description = "Glance image to boot from."
  type        = string
  default     = "Ubuntu 24.04 LTS (old-20260712)"
}

variable "control_plane_flavor_name" {
  description = "Flavor for the 3 masters. Target: 4 vCPU, 8 GB RAM."
  type        = string
}

variable "worker_flavor_name" {
  description = "Flavor for the 3 workers. Target: 4-8 vCPU, 16 GB RAM."
  type        = string
}

variable "network_name" {
  description = "Tenant network the nodes attach to."
  type        = string
  default     = "internal"
}

variable "subnet_name" {
  description = "Subnet of network_name that holds the node IPs. Null picks the network's only subnet."
  type        = string
  default     = null
}

variable "use_fixed_ips" {
  description = "Pin the node IPs from var.nodes (and reserve the VIP). Set false to let Neutron assign IPs by DHCP."
  type        = bool
  default     = true
}

variable "key_pair_name" {
  description = "Nova key pair injected for the default ubuntu user."
  type        = string
  default     = "n-keypair"
}

variable "external_network_name" {
  description = "External network for floating IPs. Empty = no floating IPs (reach nodes through the internal network)."
  type        = string
  default     = ""
}

variable "vip_floating_ip" {
  description = "Map one floating IP to the API VIP port (needs external_network_name and use_fixed_ips)."
  type        = bool
  default     = true
}

variable "vip_floating_ip_address" {
  description = "Specific floating IP address to request for the VIP (e.g. one already allocated to the project), or null for any free one."
  type        = string
  default     = null
}

variable "floating_ip_nodes" {
  description = "Extra nodes that get their own floating IP. Normally empty: reach the cluster through the VIP's floating IP."
  type        = list(string)
  default     = []
}

variable "ssh_allowed_cidr" {
  description = "CIDR allowed to SSH to the nodes and reach the API (8443) and NodePorts."
  type        = string
  default     = "192.168.100.0/24"
}

variable "api_allowed_cidrs" {
  description = "Extra CIDRs (e.g. office or VPN egress) allowed to reach the API on 8443 through the VIP floating IP."
  type        = list(string)
  default     = []
}

variable "ubuntu_password" {
  description = "Console password for the ubuntu user (SSH stays key-only). Empty = no password."
  type        = string
  default     = ""
  sensitive   = true
}

variable "dns_servers" {
  description = "DNS forced inside the VMs; [] if DNS is set on the subnet."
  type        = list(string)
  default     = []
}

variable "boot_volume_size" {
  description = "Boot volume size in GB (Cinder), independent of the flavor's root disk."
  type        = number
  default     = 100
}

variable "boot_volume_type" {
  description = "Cinder volume type for boot disks, e.g. an SSD type. Null = cloud default."
  type        = string
  default     = null
}

variable "availability_zone" {
  description = "Nova availability zone, or null."
  type        = string
  default     = null
}

# ---------- Cluster layout ----------

variable "nodes" {
  description = "The cluster VMs. Matches the example table in the install guide."
  type = map(object({
    role = string # "control-plane" or "worker"
    ip   = string
  }))
  default = {
    "k8s-master-1" = { role = "control-plane", ip = "192.168.100.211" }
    "k8s-master-2" = { role = "control-plane", ip = "192.168.100.212" }
    "k8s-master-3" = { role = "control-plane", ip = "192.168.100.213" }
    "k8s-worker-1" = { role = "worker", ip = "192.168.100.214" }
    "k8s-worker-2" = { role = "worker", ip = "192.168.100.215" }
    "k8s-worker-3" = { role = "worker", ip = "192.168.100.216" }
  }

  validation {
    condition     = alltrue([for n in values(var.nodes) : contains(["control-plane", "worker"], n.role)])
    error_message = "Each node role must be \"control-plane\" or \"worker\"."
  }

  validation {
    condition     = length([for n in values(var.nodes) : n if n.role == "control-plane"]) % 2 == 1
    error_message = "Use an odd number of control-plane nodes so etcd keeps quorum."
  }
}

variable "vip_hostname" {
  description = "Hostname of the API virtual IP (keepalived)."
  type        = string
  default     = "k8s-vip"
}

variable "vip_address" {
  description = "API virtual IP. Reserved as a Neutron port and allowed on the master ports."
  type        = string
  default     = "192.168.100.210"
}

variable "timezone" {
  description = "Node timezone."
  type        = string
  default     = "UTC"
}
