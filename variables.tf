variable "name" {
  description = "The name of the k0s cluster"
  type        = string
  default     = "k0s"
}

variable "environment" {
  description = "Environment tag applied to all resources (e.g. dev, staging, prod). Defaults to 'dev' since the module is intended for Always Free tier."
  type        = string
  default     = "dev"
}

variable "enable_k0s" {
  description = "Enable k0s deployment and its associated resources. If false, a plain instance with only basic networking is created."
  type        = bool
  default     = true
}

variable "compartment_id" {
  description = "The OCID of the compartment"
  type        = string
}

variable "source_ocid" {
  description = "The OCID of the source image"
  type        = string
  default     = null
}

variable "ssh_public_key" {
  description = "The public SSH key to use for the k0s cluster"
  type        = string
}

variable "ssh_user" {
  description = "The SSH user to use for connecting to instances"
  type        = string
  default     = "ubuntu"
}

variable "ssh_private_key_path" {
  description = "Path to the private key k0sctl should use to SSH into the instances. Null lets k0sctl fall back to the SSH agent / default identity files."
  type        = string
  default     = null
}

variable "k0s_config_path" {
  description = "The path to the k0s config file"
  type        = string
  default     = null
}

variable "k0s_version" {
  description = "The version of k0s to install"
  type        = string
  default     = "1.36.4+k0s.1"

  validation {
    condition     = can(regex("^\\d+\\.\\d+\\.\\d+\\+k0s\\.\\d+$", var.k0s_version))
    error_message = "k0s_version must follow the format MAJOR.MINOR.PATCH+k0s.N (e.g. 1.30.0+k0s.0)."
  }
}

variable "k0s_create_file" {
  description = "Create the k0s config file"
  type        = bool
  default     = true
}

variable "enable_argocd" {
  description = "Enable ArgoCD"
  type        = bool
  default     = true
}

variable "enable_traefik" {
  description = "Enable Traefik (ingress controller)"
  type        = bool
  default     = true
}

variable "enable_argocd_apps" {
  description = "Enable ArgoCD apps"
  type        = bool
  default     = true
}

variable "enable_openebs" {
  description = "Deploy OpenEBS local storage via the extensions.helm chart (https://docs.k0sproject.io/head/examples/openebs/). Replaces the deprecated no-op extensions.storage.type field."
  type        = bool
  default     = false
}

variable "enable_openebs_lvm" {
  description = "Run the OpenEBS LVM engine (only with enable_openebs). Disable it if no volume uses the local.csi.openebs.io provisioner."
  type        = bool
  default     = true
  nullable    = false
}

variable "enable_openebs_zfs" {
  description = "Run the OpenEBS ZFS engine (only with enable_openebs). Disable it if no volume uses the zfs.csi.openebs.io provisioner."
  type        = bool
  default     = true
  nullable    = false
}

variable "enable_cert_manager" {
  description = "Deploy cert-manager via the extensions.helm chart (https://cert-manager.io/). Installs CRDs; issuers and certificates are managed separately (e.g. via Argo CD)."
  type        = bool
  default     = false
}

variable "argocd_host" {
  description = "The hostname of the ArgoCD server. Required when enable_argocd=true and argocd_values is left empty (default), because the default values deploy an ingress that needs a host."
  type        = string
  default     = null

  validation {
    condition     = var.enable_k0s && var.enable_argocd && var.argocd_values == {} ? var.argocd_host != null && var.argocd_host != "" : true
    error_message = "argocd_host is required when enable_k0s=true, enable_argocd=true and argocd_values is empty. Either set argocd_host or provide a custom argocd_values object."
  }
}

variable "projects" {
  description = "ArgoCD projects. self_heal (requires auto_sync) makes Argo CD revert manual changes to the live resources of the application, including deletions."
  type = list(object({
    name = string
    source = object({
      repo_url        = string
      target_revision = string
      path            = optional(string, ".")
      plugin          = optional(string, "")
    })
    destination_namespace        = string
    auto_sync                    = optional(bool, true)
    self_heal                    = optional(bool, false)
    environment                  = optional(string, null)
    source_repos                 = optional(list(string), [])
    extra_destination_namespaces = optional(list(string), [])
    extra_cluster_resource_whitelist = optional(list(object({
      group = string
      kind  = string
    })), [])
  }))
  default = []

  validation {
    condition     = alltrue([for project in var.projects : project.auto_sync || !project.self_heal])
    error_message = "self_heal requires auto_sync=true: Argo CD only self-heals applications with automated sync. Offending projects: ${join(", ", [for project in var.projects : project.name if project.self_heal && !project.auto_sync])}."
  }
}

variable "argocd_values" {
  description = "Values for the argo-cd chart (YAML string or object). They replace the module defaults, including the ingress for argocd_host and server.insecure."
  default     = {}
}

variable "traefik_resources" {
  description = "Kubernetes resources (requests/limits) for the Traefik container, e.g. { requests = { memory = \"128Mi\" } }. Empty keeps the chart defaults."
  type        = map(map(string))
  default     = {}
  nullable    = false

  validation {
    condition     = alltrue([for kind in keys(var.traefik_resources) : contains(["requests", "limits"], kind)])
    error_message = "traefik_resources only accepts the keys requests and limits."
  }
}

variable "argocd_resources" {
  description = "Kubernetes resources (requests/limits) per Argo CD component, e.g. { repo_server = { requests = { memory = \"64Mi\" } } }. Components: application_set, commit_server, controller, dex, notifications, redis, redis_secret_init, repo_server, server. Merged over the module defaults or an argocd_values object; not allowed with an argocd_values YAML string, where resources are set directly. Empty keeps the current values."
  type        = map(map(map(string)))
  default     = {}
  nullable    = false

  validation {
    condition     = length(setsubtract(keys(var.argocd_resources), ["application_set", "commit_server", "controller", "dex", "notifications", "redis", "redis_secret_init", "repo_server", "server"])) == 0
    error_message = "argocd_resources only accepts these components: application_set, commit_server, controller, dex, notifications, redis, redis_secret_init, repo_server, server."
  }

  validation {
    condition     = alltrue([for kind in flatten([for resources in values(var.argocd_resources) : keys(resources)]) : contains(["requests", "limits"], kind)])
    error_message = "Each component in argocd_resources only accepts the keys requests and limits."
  }

  validation {
    condition     = length(var.argocd_resources) == 0 || try(trimspace(tostring(var.argocd_values)), "") == ""
    error_message = "argocd_resources can't be combined with argocd_values as a YAML string, because rewriting that YAML could change other values. Set the resources inside argocd_values, or pass argocd_values as an HCL object."
  }
}

variable "cert_manager_resources" {
  description = "Kubernetes resources (requests/limits) per cert-manager component, e.g. { controller = { requests = { memory = \"64Mi\" } } }. Components: cainjector, controller, startupapicheck, webhook. Empty keeps the current values."
  type        = map(map(map(string)))
  default     = {}
  nullable    = false

  validation {
    condition     = length(setsubtract(keys(var.cert_manager_resources), ["cainjector", "controller", "startupapicheck", "webhook"])) == 0
    error_message = "cert_manager_resources only accepts these components: cainjector, controller, startupapicheck, webhook."
  }

  validation {
    condition     = alltrue([for kind in flatten([for resources in values(var.cert_manager_resources) : keys(resources)]) : contains(["requests", "limits"], kind)])
    error_message = "Each component in cert_manager_resources only accepts the keys requests and limits."
  }
}

variable "openebs_resources" {
  description = "Kubernetes resources (requests/limits) per OpenEBS component, e.g. { localpv_provisioner = { requests = { memory = \"64Mi\" } } }. Components: localpv_provisioner, lvm_controller, lvm_node, zfs_controller, zfs_node. Each value applies to every container of the component: the *_controller pods run 5 containers and the *_node pods run 2. Empty keeps the current values."
  type        = map(map(map(string)))
  default     = {}
  nullable    = false

  validation {
    condition     = length(setsubtract(keys(var.openebs_resources), ["localpv_provisioner", "lvm_controller", "lvm_node", "zfs_controller", "zfs_node"])) == 0
    error_message = "openebs_resources only accepts these components: localpv_provisioner, lvm_controller, lvm_node, zfs_controller, zfs_node."
  }

  validation {
    condition     = alltrue([for kind in flatten([for resources in values(var.openebs_resources) : keys(resources)]) : contains(["requests", "limits"], kind)])
    error_message = "Each component in openebs_resources only accepts the keys requests and limits."
  }

  validation {
    condition = alltrue([
      for component in keys(var.openebs_resources) :
      (var.enable_openebs_lvm || !startswith(component, "lvm_")) && (var.enable_openebs_zfs || !startswith(component, "zfs_"))
    ])
    error_message = "openebs_resources sets resources for an engine disabled with enable_openebs_lvm or enable_openebs_zfs. Remove them or enable the engine."
  }
}

variable "additional_security_list_rules" {
  description = "Additional ingress rules for the default security list"
  type = list(object({
    protocol    = string
    source      = string
    tcp_options = optional(map(number), null)
    udp_options = optional(map(number), null)
  }))
  default = []
}

variable "ssh_allowed_cidrs" {
  description = "CIDR blocks allowed to access the instances via SSH (TCP 22). Defaults to null = automatically restrict to the public IP (/32) of whoever runs terraform, detected via ipv4.icanhazip.com."
  type        = list(string)
  default     = null
}

variable "api_allowed_cidrs" {
  description = "CIDR blocks allowed to reach the Kubernetes API server (TCP 6443). Defaults to null = automatically restrict to the public IP (/32) of whoever runs terraform, detected via ipv4.icanhazip.com."
  type        = list(string)
  default     = null
}

variable "lb_allowed_cidrs" {
  description = "CIDR blocks allowed to reach the load balancer listeners (TCP 80 and 443). Defaults to 0.0.0.0/0; behind a CDN/proxy (e.g. Cloudflare), restrict it to the proxy's published ranges so clients can't bypass it."
  type        = list(string)
  default     = ["0.0.0.0/0"]
}

variable "certificate" {
  type = object({
    name               = string
    public_certificate = string
    private_key        = string
    ca_certificate     = optional(string)
  })
  description = "Certificate configuration for the load balancer"
  sensitive   = true
  default     = null
}

variable "https_backend_port" {
  type        = number
  description = "Port of the backend behind the HTTPS backend-set. 80 when the LB terminates TLS (default); 443 when TLS is terminated in-cluster (LB passthrough)."
  default     = 80
}

# DEPRECATED: use `certificate` object
variable "certificate_certificate_name" {
  type        = string
  description = "DEPRECATED: use `certificate` object"
  default     = null
}

variable "certificate_public_certificate" {
  type        = string
  description = "DEPRECATED: use `certificate` object"
  default     = null
  sensitive   = true
}

variable "certificate_private_key" {
  type        = string
  description = "DEPRECATED: use `certificate` object"
  default     = null
  sensitive   = true
}

variable "certificate_ca_certificate" {
  type        = string
  description = "DEPRECATED: use `certificate` object"
  default     = null
  sensitive   = true
}
