terraform {
  required_version = ">= 1.6.0"

  required_providers {
    openstack = {
      source  = "terraform-provider-openstack/openstack"
      version = ">= 1.54.0, < 4.0.0"
    }
  }
}

# Credentials come from clouds.yaml (~/.config/openstack/clouds.yaml) or
# OS_* environment variables, never from this repository.
provider "openstack" {
  cloud = var.os_cloud
}
