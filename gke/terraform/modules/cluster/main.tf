resource "google_service_account" "cluster" {
  account_id   = var.cluster_name
  display_name = "Service account for ${var.cluster_name} worker nodes"
}

resource "google_project_iam_member" "default_worker_node" {
  project = google_service_account.cluster.project
  role    = "roles/container.defaultNodeServiceAccount"
  member  = google_service_account.cluster.member
}

################################################################################
# Cluster
################################################################################

data "google_container_engine_versions" "this" {
  location       = var.region
  version_prefix = "${var.kubernetes_version}."
}

data "google_container_engine_versions" "all" {
  location = var.region
}

# `latest_master_version` on the filtered data source ignores `version_prefix`
# and returns the overall latest GKE master version in the region — using it
# would silently create a cluster at a version the caller did not request. Pick
# the head of `valid_master_versions` instead, which honors the prefix.
locals {
  resolved_master_version = try(data.google_container_engine_versions.this.valid_master_versions[0], null)
  supported_master_minors_in_region = distinct([
    for v in data.google_container_engine_versions.all.valid_master_versions : regex("^\\d+\\.\\d+", v)
  ])
}

resource "google_container_cluster" "cluster" {
  #checkov:skip=CKV_GCP_67:Rule no longer applicable - oldest master version possible is much newer than 1.12
  #checkov:skip=CKV_GCP_24:Pod Security Policy has been deprecated in Kubernetes
  #checkov:skip=CKV_GCP_12:Solace is not opinionated on the use of Network Policies in the cluster
  #checkov:skip=CKV_GCP_66:Binary authorization cannot be used as-is with Solace images
  #checkov:skip=CKV_GCP_65:Solace is not opinionated on how Kubernetes RBAC users are managed

  name       = var.cluster_name
  location   = var.region
  network    = var.network_name
  subnetwork = var.subnetwork_name

  min_master_version = local.resolved_master_version

  resource_labels = var.common_labels

  enable_intranode_visibility = true
  enable_l4_ilb_subsetting    = true

  initial_node_count        = 1
  default_max_pods_per_node = 16
  remove_default_node_pool  = true

  deletion_protection = false

  networking_mode   = "VPC_NATIVE"
  datapath_provider = "ADVANCED_DATAPATH"

  monitoring_config {
    managed_prometheus {
      enabled = false
    }
  }

  ip_allocation_policy {
    cluster_secondary_range_name  = var.secondary_range_name_pods
    services_secondary_range_name = var.secondary_range_name_services
  }

  private_cluster_config {
    enable_private_nodes    = true
    enable_private_endpoint = !var.kubernetes_api_public_access
    master_ipv4_cidr_block  = var.master_ipv4_cidr_block
  }

  master_auth {
    client_certificate_config {
      issue_client_certificate = false
    }
  }

  workload_identity_config {
    workload_pool = "${var.project}.svc.id.goog"
  }

  master_authorized_networks_config {
    # Public GCE CIDR access to the control plane is only valid when the public
    # endpoint is enabled. For private clusters (enable_private_endpoint = true)
    # the GKE API rejects gcp_public_cidrs_access_enabled = true, so tie it to
    # the same toggle that drives the private endpoint. Left unset, the provider
    # force-sends the API's computed value (true), which breaks private clusters.
    gcp_public_cidrs_access_enabled = var.kubernetes_api_public_access

    dynamic "cidr_blocks" {
      for_each = var.kubernetes_api_authorized_networks
      content {
        cidr_block = cidr_blocks.value
      }
    }
  }

  node_config {
    #checkov:skip=CKV_GCP_69:GKE Metadata Server configuration not required, default node pool will be deleted
    #checkov:skip=CKV_GCP_21:Node label configuration not required, default node pool wil be deleted
    #checkov:skip=CKV_GCP_68:Secure boot onfiguration not required, default node pool wil be deleted

    service_account = google_service_account.cluster.email
    resource_labels = var.common_labels
  }

  release_channel {
    channel = "UNSPECIFIED"
  }

  lifecycle {
    ignore_changes = [min_master_version]

    precondition {
      condition     = local.resolved_master_version != null
      error_message = "kubernetes_version '${var.kubernetes_version}' matches no supported GKE master versions in ${var.region}. Supported minor versions: ${join(", ", local.supported_master_minors_in_region)}."
    }
  }
}
