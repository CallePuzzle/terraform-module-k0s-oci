provider "oci" {
}

module "oci-k0s" {
  source = "../"

  compartment_id  = "ocid1.tenancy.oc1..XXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXX"
  ssh_public_key  = file("~/.ssh/id_rsa.pub")
  k0s_config_path = "${path.root}/k0sctl.yaml"
  argocd_host     = "argocd.example.com"

  projects = [
    {
      name = "my-app"
      source = {
        repo_url        = "https://github.com/org/repo"
        target_revision = "main"
      }
      destination_namespace = "my-app"
      self_heal             = true
    }
  ]

  traefik_resources = {
    requests = { memory = "128Mi" }
  }
}
