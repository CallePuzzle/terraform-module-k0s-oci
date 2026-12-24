locals {
  # Validate required variables
  _validate_compartment_id = var.compartment_id != null && var.compartment_id != "" ? true : error("compartment_id is required")
  _validate_k0s_version    = var.k0s_version != null && var.k0s_version != "" ? true : error("k0s_version is required")

  # argocd_values is untyped (YAML string or object). Always resolve it to a
  # string: Terraform rejects conditionals that mix strings and objects.
  argocd_default_values = var.argocd_host == null ? "" : templatefile("${path.module}/templates/argocd-values.yaml.tmpl", {
    argocd_host = var.argocd_host
  })
  argocd_values = try(
    tostring(var.argocd_values),
    length(var.argocd_values) > 0 ? yamlencode(var.argocd_values) : local.argocd_default_values,
  )

  # Component name in argocd_resources => top-level key in the argo-cd chart.
  argocd_chart_keys = {
    application_set   = "applicationSet"
    commit_server     = "commitServer"
    controller        = "controller"
    dex               = "dex"
    notifications     = "notifications"
    redis             = "redis"
    redis_secret_init = "redisSecretInit"
    repo_server       = "repoServer"
    server            = "server"
  }

  # Without argocd_resources the values are passed through untouched, because
  # decoding and re-encoding them drops comments and formatting.
  argocd_decoded_values = length(var.argocd_resources) > 0 ? yamldecode(local.argocd_values) : null
  argocd_final_values = length(var.argocd_resources) > 0 ? yamlencode(merge(local.argocd_decoded_values, {
    for component, resources in var.argocd_resources : local.argocd_chart_keys[component] => merge(
      try(local.argocd_decoded_values[local.argocd_chart_keys[component]], {}),
      {
        resources = merge(
          try(local.argocd_decoded_values[local.argocd_chart_keys[component]].resources, {}),
          { for kind, quantities in resources : kind => merge(
            try(local.argocd_decoded_values[local.argocd_chart_keys[component]].resources[kind], {}),
            quantities,
          ) },
        )
      },
    )
  })) : local.argocd_values

  k0s_file_content = var.enable_k0s ? templatefile("${path.module}/templates/k0sctl.yaml.tmpl", {
    traefik_resources      = var.traefik_resources
    openebs_resources      = var.openebs_resources
    cert_manager_resources = var.cert_manager_resources

    private_ip           = module.instance[local.controller_key].private_ip[0]
    public_ip            = module.instance[local.controller_key].public_ip[0]
    k0s_version          = var.k0s_version
    projects             = var.projects
    enable_argocd        = var.enable_argocd
    enable_argocd_apps   = var.enable_argocd_apps
    enable_traefik       = var.enable_traefik
    enable_openebs       = var.enable_openebs
    enable_cert_manager  = var.enable_cert_manager
    argocd_values        = <<EOF
${local.argocd_final_values}
EOF
    ssh_user             = var.ssh_user
    ssh_private_key_path = var.ssh_private_key_path
    environment          = var.environment
  }) : null
}

resource "local_file" "k0sctl" {
  count    = var.enable_k0s && var.k0s_create_file ? 1 : 0
  filename = var.k0s_config_path
  content  = local.k0s_file_content
}
