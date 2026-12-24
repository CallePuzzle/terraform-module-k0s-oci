mock_provider "oci" {
  mock_resource "oci_core_instance" {
    defaults = { public_ip = "192.0.2.10", private_ip = "10.2.0.10" }
  }
  mock_data "oci_identity_availability_domains" {
    defaults = { availability_domains = [{ name = "AD-1" }] }
  }
  mock_data "oci_core_dhcp_options" {
    defaults = { options = [{ id = "ocid1.dhcpoptions.oc1..test" }] }
  }
  mock_data "oci_core_vnic_attachments" {
    defaults = { vnic_attachments = [{ vnic_id = "ocid1.vnic.oc1..test" }] }
  }
  mock_data "oci_core_private_ips" {
    defaults = { private_ips = [{ id = "ocid1.privateip.oc1..test" }] }
  }
  mock_data "oci_core_shapes" {
    defaults = { shapes = [{ name = "VM.Standard.A1.Flex", memory_in_gbs = 12, ocpus = 2 }] }
  }
  mock_data "oci_core_images" {
    defaults = { images = [{ id = "ocid1.image.oc1..test" }] }
  }
}
mock_provider "http" {
  mock_data "http" {
    defaults = { response_body = "192.0.2.1" }
  }
}
mock_provider "local" {}

variables {
  compartment_id      = "ocid1.tenancy.oc1..test"
  ssh_public_key      = "ssh-ed25519 test"
  k0s_config_path     = "k0sctl.yaml"
  argocd_host         = "argocd.example.com"
  enable_openebs      = true
  enable_cert_manager = true
  projects = [
    {
      name                  = "one"
      source                = { repo_url = "https://example.com/one.git", target_revision = "main" }
      destination_namespace = "one"
    },
    {
      name                  = "two"
      source                = { repo_url = "https://example.com/two.git", target_revision = "main" }
      destination_namespace = "two"
      auto_sync             = false
    },
  ]
}

run "defaults_add_nothing" {
  assert {
    condition     = !strcontains(output.k0s_file_content, "selfHeal") && !strcontains(output.k0s_file_content, "resources:") && !strcontains(output.k0s_file_content, "local:\n")
    error_message = "selfHeal and resources must not be rendered unless requested."
  }

  assert {
    condition     = can(yamldecode(output.k0s_file_content))
    error_message = "k0sctl.yaml must be valid YAML."
  }
}

run "self_heal_only_on_the_chosen_project" {
  variables {
    projects = [
      {
        name                  = "one"
        source                = { repo_url = "https://example.com/one.git", target_revision = "main" }
        destination_namespace = "one"
        self_heal             = true
      },
      {
        name                  = "two"
        source                = { repo_url = "https://example.com/two.git", target_revision = "main" }
        destination_namespace = "two"
      },
    ]
  }

  assert {
    condition = {
      for name, app in yamldecode([
        for chart in yamldecode(output.k0s_file_content).spec.k0s.config.spec.extensions.helm.charts : chart.values if chart.name == "argocd-apps"
      ][0]).applications : name => jsonencode(app.syncPolicy.automated)
      } == {
      one = jsonencode({ prune = true, selfHeal = true })
      two = jsonencode({ prune = true })
    }
    error_message = "Only project one must self-heal."
  }
}

run "self_heal_requires_auto_sync" {
  command = plan

  variables {
    projects = [{
      name                  = "one"
      source                = { repo_url = "https://example.com/one.git", target_revision = "main" }
      destination_namespace = "one"
      auto_sync             = false
      self_heal             = true
    }]
  }

  expect_failures = [var.projects]
}

run "resources_reach_every_component" {
  variables {
    traefik_resources = { requests = { memory = "1Mi" } }
    cert_manager_resources = {
      controller      = { requests = { memory = "2Mi" } }
      webhook         = { requests = { memory = "3Mi" } }
      cainjector      = { requests = { memory = "4Mi" } }
      startupapicheck = { requests = { memory = "5Mi" } }
    }
    openebs_resources = {
      localpv_provisioner = { requests = { memory = "6Mi" } }
      lvm_controller      = { requests = { memory = "7Mi" } }
      lvm_node            = { requests = { memory = "8Mi" } }
      zfs_controller      = { requests = { memory = "9Mi" } }
      zfs_node            = { requests = { memory = "10Mi" } }
    }
    argocd_values = {
      repoServer = {
        replicas  = 1
        resources = { limits = { memory = "512Mi" }, requests = { cpu = "10m", memory = "64Mi" } }
      }
      redis = { resources = { requests = { memory = "128Mi" } } }
    }
    argocd_resources = {
      controller  = { requests = { memory = "11Mi" } }
      repo_server = { requests = { memory = "12Mi" } }
    }
  }

  assert {
    condition = {
      for chart in yamldecode(output.k0s_file_content).spec.k0s.config.spec.extensions.helm.charts : chart.name => [
        for path in {
          traefik      = [["resources"]]
          cert-manager = [["resources"], ["webhook", "resources"], ["cainjector", "resources"], ["startupapicheck", "resources"]]
          openebs = [
            ["localpv-provisioner", "localpv", "resources"],
            ["lvm-localpv", "lvmController", "resources"], ["lvm-localpv", "lvmNode", "resources"],
            ["zfs-localpv", "zfsController", "resources"], ["zfs-localpv", "zfsNode", "resources"],
          ]
          }[chart.name] : (
          length(path) == 1 ? yamldecode(chart.values)[path[0]].requests.memory :
          length(path) == 2 ? yamldecode(chart.values)[path[0]][path[1]].requests.memory :
          yamldecode(chart.values)[path[0]][path[1]][path[2]].requests.memory
        )
      ] if contains(["traefik", "cert-manager", "openebs"], chart.name)
      } == {
      traefik      = ["1Mi"]
      cert-manager = ["2Mi", "3Mi", "4Mi", "5Mi"]
      openebs      = ["6Mi", "7Mi", "8Mi", "9Mi", "10Mi"]
    }
    error_message = "Every component must get its own resources."
  }

  assert {
    condition = jsonencode(yamldecode([
      for chart in yamldecode(output.k0s_file_content).spec.k0s.config.spec.extensions.helm.charts : chart.values if chart.name == "argo-cd"
      ][0])) == jsonencode({
      controller = { resources = { requests = { memory = "11Mi" } } }
      redis      = { resources = { requests = { memory = "128Mi" } } }
      repoServer = {
        replicas  = 1
        resources = { limits = { memory = "512Mi" }, requests = { cpu = "10m", memory = "12Mi" } }
      }
    })
    error_message = "argocd_resources must be merged over argocd_values without losing anything."
  }
}

run "unknown_components_are_rejected" {
  command = plan

  variables {
    traefik_resources      = { request = { memory = "1Mi" } }
    argocd_resources       = { repoServer = { requests = { memory = "1Mi" } } }
    cert_manager_resources = { controller = { request = { memory = "1Mi" } } }
    openebs_resources      = { lvm = { requests = { memory = "1Mi" } } }
  }

  expect_failures = [
    var.traefik_resources,
    var.argocd_resources,
    var.cert_manager_resources,
    var.openebs_resources,
  ]
}

run "argocd_disabled" {
  variables {
    enable_argocd = false
    argocd_host   = null
    projects      = []
  }

  assert {
    condition     = !strcontains(output.k0s_file_content, "argo")
    error_message = "Argo CD must not be rendered when disabled."
  }
}

run "argocd_resources_without_argocd" {
  variables {
    enable_argocd    = false
    argocd_host      = null
    projects         = []
    argocd_resources = { controller = { requests = { memory = "1Mi" } } }
  }

  assert {
    condition     = !strcontains(output.k0s_file_content, "argo")
    error_message = "argocd_resources must be harmless when Argo CD is disabled."
  }
}

run "argocd_resources_keep_the_default_values" {
  variables {
    argocd_resources = { server = { requests = { memory = "1Mi" } } }
  }

  assert {
    condition = jsonencode(yamldecode([
      for chart in yamldecode(output.k0s_file_content).spec.k0s.config.spec.extensions.helm.charts : chart.values if chart.name == "argo-cd"
      ][0])) == jsonencode({
      global         = { domain = "argocd.example.com" }
      redis-ha       = { enabled = false }
      controller     = { replicas = 1 }
      repoServer     = { replicas = 1 }
      applicationSet = { replicaCount = 1 }
      configs        = { params = { "server.insecure" = true } }
      server = {
        replicas  = 1
        ingress   = { enabled = true, ingressClassName = "nginx" }
        resources = { requests = { memory = "1Mi" } }
      }
    })
    error_message = "argocd_resources must only add the resources to the default values."
  }
}

run "argocd_values_string_is_passed_through" {
  variables {
    argocd_values = "repoServer:\n  volumes: [{name: x, configMap: {name: x, defaultMode: 0755}}] # kept\n"
  }

  assert {
    condition     = strcontains(output.k0s_file_content, "defaultMode: 0755}}] # kept")
    error_message = "An argocd_values string must be rendered verbatim."
  }
}

run "argocd_resources_reject_an_argocd_values_string" {
  command = plan

  variables {
    argocd_values    = "repoServer:\n  volumes: [{name: x, configMap: {name: x, defaultMode: 0755}}]\n"
    argocd_resources = { controller = { requests = { memory = "1Mi" } } }
  }

  expect_failures = [var.argocd_resources]
}

run "openebs_engines_can_be_disabled" {
  variables {
    enable_openebs_lvm = false
    enable_openebs_zfs = false
    openebs_resources  = { localpv_provisioner = { requests = { memory = "1Mi" } } }
  }

  assert {
    condition = jsonencode(yamldecode([
      for chart in yamldecode(output.k0s_file_content).spec.k0s.config.spec.extensions.helm.charts : chart.values if chart.name == "openebs"
      ][0]).engines) == jsonencode({
      local      = { lvm = { enabled = false }, zfs = { enabled = false } }
      replicated = { mayastor = { enabled = false } }
    })
    error_message = "Both engines must be disabled."
  }
}

run "openebs_engines_are_independent" {
  variables {
    enable_openebs_lvm = false
    openebs_resources  = { zfs_node = { requests = { memory = "1Mi" } } }
  }

  assert {
    condition = jsonencode(yamldecode([
      for chart in yamldecode(output.k0s_file_content).spec.k0s.config.spec.extensions.helm.charts : chart.values if chart.name == "openebs"
    ][0]).engines.local) == jsonencode({ lvm = { enabled = false } })
    error_message = "Only the LVM engine must be disabled."
  }
}

run "resources_for_a_disabled_lvm_engine_are_rejected" {
  command = plan

  variables {
    enable_openebs_lvm = false
    openebs_resources  = { lvm_node = { requests = { memory = "1Mi" } } }
  }

  expect_failures = [var.openebs_resources]
}

run "resources_for_a_disabled_zfs_engine_are_rejected" {
  command = plan

  variables {
    enable_openebs_zfs = false
    openebs_resources  = { zfs_controller = { requests = { memory = "1Mi" } } }
  }

  expect_failures = [var.openebs_resources]
}
