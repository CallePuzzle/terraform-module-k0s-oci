# Terraform Module: K0s on OCI

## Project Overview

This is a Terraform module that automates the deployment of a [K0s](https://k0sproject.io/) Kubernetes cluster on [Oracle Cloud Infrastructure (OCI)](https://cloud.oracle.com/). It is designed to use **only OCI Always Free tier resources**, making it cost-effective for development, testing, and small production workloads.

The module provisions:
- A Virtual Cloud Network (VCN) with appropriate security rules for K0s
- A single OCI compute instance (VM.Standard.A1.Flex) acting as both controller and worker node
- An optional OCI **Network Load Balancer** (L4 passthrough, preserves client source IP)
- K0s cluster configuration via `k0sctl`
- Optional ArgoCD for GitOps deployment management
- Optional Traefik Ingress Controller
- Optional cert-manager for automated TLS certificate issuance/renewal

## Technology Stack

### Required Tools
- **Terraform** >= v1.4.6
- **k0sctl** >= v0.15.1
- **OCI Account** with appropriate credentials

### Providers
- `oracle/oci` >= 6.18.0 (Oracle Cloud Infrastructure provider)
- `hashicorp/local` (for generating k0sctl configuration file)
- `hashicorp/http` (to detect the caller public IP)

### Key Technologies
- **K0s**: Lightweight Kubernetes distribution (default: v1.36.4+k0s.1)
- **Ubuntu 24.04**: Base operating system for compute instances
- **ArgoCD**: Optional GitOps continuous delivery tool (default: enabled)
- **Traefik**: Optional ingress controller (default: enabled)
- **cert-manager**: Optional certificate operator via extensions.helm, CRDs included (default: disabled)

## Project Structure

```
.
├── main.tf                    # Root module - k0sctl config file generation
├── variables.tf               # Input variable definitions
├── outputs.tf                 # Output definitions (public_ip, k0s_file_content)
├── provider.tf                # Terraform provider configuration
├── instances.tf               # OCI compute instance configuration
├── vcn.tf                     # VCN and network security configuration
├── load_balancer.tf           # Load balancer module invocation
├── user-data.sh               # Cloud-init script for instance setup
├── .gitignore                 # Git ignore patterns
├── .releaserc.json            # Semantic-release configuration
├── LICENSE                    # GNU GPL v3 license
├── README.md                  # User documentation
│
├── lb/                        # Load balancer submodule
│   ├── main.tf                # LB resources (backend sets, listeners)
│   ├── nsg.tf                 # Network security group rules
│   ├── provider.tf            # Provider version constraints
│   └── variables.tf           # Submodule variables
│
├── templates/                 # Configuration templates
│   ├── k0sctl.yaml.tmpl       # K0s cluster configuration template
│   └── argocd-values.yaml.tmpl # ArgoCD Helm values template
│
├── tests/                     # terraform test (mocked providers, no credentials needed)
│   └── k0sctl.tftest.hcl      # Rendered k0sctl.yaml and input validations
│
├── test/                      # Test/example configuration
│   └── main.tf                # Example module invocation
│
├── compute-instance/          # Compute instance submodule (oracle-terraform-modules/compute-instance v2.4.1 fork)
│   ├── main.tf                # oci_core_instance (lifecycle.ignore_changes = [metadata, source_details])
│   ├── variables.tf           # Submodule variables
│   ├── outputs.tf             # Submodule outputs
│   ├── volumes.tf             # Block volumes and attachments
│   ├── versions.tf            # Version constraints
│   ├── docs/                  # Upstream docs
│   └── examples/              # Usage examples
│
└── vcn/                       # VCN submodule (oracle-terraform-modules/vcn fork)
    ├── vcn.tf                 # VCN resource definition
    ├── vcn_gateways.tf        # Internet/NAT/Service gateways
    ├── vcn_defaultresources.tf # Default security list management
    ├── variables.tf           # VCN module variables
    ├── outputs.tf             # VCN module outputs
    ├── versions.tf            # Version constraints
    ├── locals.tf              # Local values
    ├── modules/subnet/        # Subnet submodule
    └── examples/              # Usage examples
```

## Module Architecture

### Compute Configuration
- **Shape**: VM.Standard.A1.Flex (ARM-based, Always Free eligible)
- **Resources**: 2 OCPUs, 12 GB RAM
- **Boot Volume**: 200 GB
- **OS**: Canonical Ubuntu 24.04
- **Role**: Combined controller+worker node

### Network Configuration
- **VCN CIDR**: 10.2.0.0/16
- **Subnet CIDR**: 10.2.0.0/24
- **Internet Gateway**: Enabled for external connectivity

### Required Ports (Security List)
The following ports are automatically opened in the VCN security list:
- TCP 80 (HTTP) - from `lb_allowed_cidrs` (client packets reach the node with the original source IP)
- TCP 443 (HTTPS) - from `lb_allowed_cidrs` (same as above)
- TCP 6443 (kube-apiserver) - External (0.0.0.0/0)
- TCP 2380 (etcd peers) - Internal
- TCP 179 (kube-router) - Internal
- TCP 10250 (kubelet) - Internal
- TCP 9443 (k0s-api) - Internal
- TCP 8132 (konnectivity) - Internal
- UDP 4789 (Calico VXLAN) - Internal

### Load Balancer
OCI **Network Load Balancer** (submodule `lb/`): true L4 passthrough with
`is_preserve_source`, TCP listeners on 80/443, TCP health checks probing the
backend ports, and a **reserved** public IP created by the module (`oci_core_public_ip`,
survives NLB replacement). Unlike the previously used flexible LB (an L7 proxy
that SNAT-ed every connection to its own private IP), the NLB delivers the
real client IP to the node, which requires the security-list change above.

### TLS Termination
TLS is always terminated in-cluster: the NLB is pure L4 passthrough (443 goes
straight to Traefik's port 443, which terminates TLS; `https_backend_port`
probes the same port in the health check). With `enable_cert_manager = true`,
cert-manager (extensions.helm, CRDs included) issues/renews certificates;
issuers and certificates are managed outside this module (e.g. via Argo CD).
The legacy `certificate` variables are accepted but ignored — the NLB has no
certificate concept.

## Instance lifecycle

Module updates never replace running instances. The vendored `compute-instance/` submodule sets `lifecycle { ignore_changes = [metadata, source_details] }` on `oci_core_instance`, so changes to `templates/user-data.sh.tmpl` (cloud-init, first boot only) or to the latest Ubuntu image OCID (`data.oci_core_images`) are ignored on existing instances. OS patches are applied inside the guest (unattended-upgrades/apt). An instance is only re-created if you destroy it by hand (`terraform apply -replace=...` / `terraform taint`).

## Usage

### 1. Configure OCI Credentials

Create a `provider-vars.profile` file:
```bash
export TF_VAR_tenancy_ocid=ocid1.tenancy.oc1..
export TF_VAR_user_ocid=ocid1.user.oc1..
export TF_VAR_fingerprint=xx:xx:xx:...
export TF_VAR_private_key_path=./private_key.pem
export TF_VAR_region=eu-marseille-1
```

### 2. Create Main Configuration

```hcl
provider "oci" {}

module "oci-k0s" {
  source = "path/to/this/module"

  compartment_id  = "ocid1.tenancy.oc1.."
  ssh_public_key  = file("~/.ssh/id_rsa.pub")
  k0s_config_path = "${path.root}/k0sctl.yaml"
}
```

### 3. Deploy Infrastructure

```bash
source provider-vars.profile
terraform init
terraform apply
terraform apply  # Second apply required to get the public IP
```

### 4. Deploy K0s Cluster

```bash
k0sctl apply --disable-telemetry --config k0sctl.yaml
```

## Key Variables

| Variable | Description | Default |
|----------|-------------|---------|
| `compartment_id` | OCI compartment OCID (required) | - |
| `ssh_public_key` | Public SSH key for instance access | - |
| `k0s_version` | K0s version to install | "1.36.4+k0s.1" |
| `k0s_config_path` | Path to generate k0sctl.yaml | null |
| `enable_argocd` | Deploy ArgoCD | true |
| `enable_traefik` | Deploy Traefik (ingress controller) | true |
| `enable_argocd_apps` | Deploy ArgoCD Apps | true |
| `enable_openebs` | Deploy OpenEBS local storage via extensions.helm | false |
| `enable_openebs_lvm` | Run the OpenEBS LVM engine (only with `enable_openebs`) | true |
| `enable_openebs_zfs` | Run the OpenEBS ZFS engine (only with `enable_openebs`) | true |
| `enable_cert_manager` | Deploy cert-manager via extensions.helm (CRDs included) | false |
| `projects` | List of ArgoCD projects | [] |
| `argocd_values` | ArgoCD Helm values (YAML string or object); replace the module defaults, ingress included | {} |
| `traefik_resources` | Traefik `requests`/`limits` | {} |
| `argocd_resources` | `requests`/`limits` per Argo CD component, merged over the defaults or an `argocd_values` object (rejected with a YAML string) | {} |
| `cert_manager_resources` | `requests`/`limits` per cert-manager component | {} |
| `openebs_resources` | `requests`/`limits` per OpenEBS component (applied to every container of the pod) | {} |
| `argocd_host` | ArgoCD ingress hostname | null |
| `certificate` | Ignored since the NLB migration (L4 passthrough, never terminates TLS); kept for API compatibility | null |
| `ssh_allowed_cidrs` | CIDRs allowed on SSH (22); null = caller public IP /32 | null |
| `api_allowed_cidrs` | CIDRs allowed on kube-apiserver (6443); null = caller public IP /32 | null |
| `lb_allowed_cidrs` | CIDRs allowed on the LB listeners 80/443 (e.g. Cloudflare ranges) | ["0.0.0.0/0"] |
| `https_backend_port` | Backend port of the HTTPS backend-set (443 when TLS terminates in-cluster; health check probes the same port) | 80 |

## Accessing the Cluster

### Via SSH
```bash
ssh ubuntu@<public_ip>
sudo su -
kubectl get pods -A
```

### Via Kubeconfig
Retrieve the kubeconfig from the server:
```bash
k0sctl kubeconfig --config k0sctl.yaml > kubeconfig
kubectl --kubeconfig kubeconfig get pods -A
```

### ArgoCD Access
```bash
# Get admin password
echo "Admin password: $(kubectl --kubeconfig kubeconfig -n argocd get secret argocd-initial-admin-secret --template={{.data.password}} | base64 -d)"

# Port-forward ArgoCD server
kubectl --kubeconfig kubeconfig -n argocd port-forward service/argo-cd-argocd-server 8080:80
```

## ArgoCD Project Configuration

Define GitOps projects via the `projects` variable:

```hcl
projects = [
  {
    name = "my-app"
    source = {
      repo_url        = "https://github.com/org/repo"
      target_revision = "main"
      path            = "k8s/"
    }
    destination_namespace = "default"
    auto_sync = true
    # Optional: revert manual changes and deletions (requires auto_sync, default false)
    self_heal = true
    # Optional: extra namespaces allowed in the AppProject destinations
    extra_destination_namespaces = ["cnpg-system"]
    # Optional: extra cluster-scoped resources allowed in the AppProject
    extra_cluster_resource_whitelist = [
      { group = "apiextensions.k8s.io", kind = "CustomResourceDefinition" },
    ]
  }
]
```

## Release Process

This project uses [semantic-release](https://semantic-release.gitbook.io/) for automated versioning and releases.

### Configuration (`.releaserc.json`)
- Branch: `main`
- Plugins:
  - `@semantic-release/commit-analyzer` - Parse commit messages
  - `@semantic-release/release-notes-generator` - Generate release notes
  - `@semantic-release/github` - Create GitHub releases

### Triggering Releases
Push commits to `main` following [Conventional Commits](https://www.conventionalcommits.org/):
- `feat:` → Minor version bump
- `fix:` → Patch version bump
- `BREAKING CHANGE:` → Major version bump

### ⚠️ Never push tags manually
semantic-release derives the version from commits and creates the git tag
**and** the GitHub Release itself. If you push a tag by hand (e.g.
`git push origin main vX.Y.Z`), the workflow finds the tag already associated,
reports "Found 0 commits since last release", skips the release and the version
never appears at https://github.com/CallePuzzle/terraform-module-k0s-oci/releases.

If it ever happens: publish the release manually on the existing tag with
`gh release create vX.Y.Z --target main`, replicating the semantic-release
notes format (`## [X.Y.Z](compare-link) (date)` + `### Bug Fixes` section with
commit links), as done for v1.4.3.

## Code Style Guidelines

### Terraform Conventions
- Use snake_case for variable and resource names
- Always include `description` for variables
- Use type constraints for all variables
- Group related resources logically in separate files
- Use `for_each` instead of `count` for resource sets with meaningful keys

### File Organization
- `variables.tf`: All input variables
- `outputs.tf`: All outputs
- `main.tf`: Primary resource logic
- `provider.tf`: Provider configuration
- `<feature>.tf`: Feature-specific resources (e.g., `instances.tf`, `vcn.tf`)

### Tagging Standards
All resources should include consistent freeform tags:
```hcl
freeform_tags = {
  managed_by    = "terraform"
  module        = "module-name"
  component     = "component-name"
  environment   = "pro"
  part_of       = "k0s"
}
```

## Security Considerations

### SSH Access
- The module requires an SSH public key for instance access
- Private key should never be committed to the repository (see `.gitignore`)
- Default user: `ubuntu`

### Network Security
- SSH (22) and kube-apiserver (6443) are restricted by default to the public IP `/32` of whoever runs terraform (`data "http" "myip"` -> ipv4.icanhazip.com); override with `ssh_allowed_cidrs` / `api_allowed_cidrs`
- SSH (22) is solely governed by `ssh_allowed_cidrs` since v1.7.2 (the vendored vcn submodule previously injected a hardcoded 0.0.0.0/0 SSH rule; environments applied before this change will see it REMOVED on their next apply, which is the intended lockdown)
- LB listeners (80/443) are exposed to 0.0.0.0/0 by default; restrict them with `lb_allowed_cidrs` (e.g. Cloudflare ranges when the LB is behind its proxy). Since the NLB preserves the client source IP, `lb_allowed_cidrs` governs both the NLB's NSG **and** the VCN default security list for TCP 80/443 (packets reach the node with the original client IP)
- Traefik entrypoints (`web`/`websecure`) trust forwarded headers only from the Cloudflare ranges plus the node's own public IP (pod egress SNAT: the web-app proxy reaches auth-staging with that source). Without this trust, Traefik strips the incoming `X-Forwarded-For` and every client collapses into one IP for apps doing per-IP rate limiting. Refresh the ranges from https://www.cloudflare.com/ips-v4 if Cloudflare publishes new ones
- Consider restricting access via `additional_default_securty_list_ingress_rules`
- UFW and iptables are disabled on instances via `user-data.sh`

### Sensitive Data
The following files are gitignored:
- `provider-vars.profile` (OCI credentials)
- `private_key.pem` (SSH private key)
- `test/k0sctl.yaml` (generated config)
- `test/kubeconfig` (cluster credentials)
- `*.tfstate*` (Terraform state)
- `.terraform/` (Terraform cache)

### State Management
- Terraform state files may contain sensitive data
- Use remote state (OCI Object Storage, Terraform Cloud) for production
- Enable state encryption

## Troubleshooting

### Common Issues

1. **Public IP not available on first apply**
   - Run `terraform apply` a second time
   - This is a known timing issue with OCI compute instances

2. **k0sctl connection failures**
   - Ensure SSH key is correctly specified
   - Verify security list rules allow port 22
   - Wait for cloud-init to complete (`cloud-init status --wait`)

3. **ArgoCD ingress not working**
   - Verify `argocd_host` is set correctly
   - Check Traefik ingress controller is running
   - Ensure load balancer is in healthy state

## License

This project is licensed under the **GNU General Public License v3.0**.

The VCN submodule contains code derived from [oracle-terraform-modules/terraform-oci-vcn](https://github.com/oracle-terraform-modules/terraform-oci-vcn), licensed under the Universal Permissive License 1.0.

The compute-instance submodule contains code derived from [oracle-terraform-modules/terraform-oci-compute-instance](https://github.com/oracle-terraform-modules/terraform-oci-compute-instance) (v2.4.1), licensed under the Universal Permissive License 1.0. Local change: `lifecycle.ignore_changes = [metadata, source_details]` on `oci_core_instance`.

## CodeGraph (opencode AI)

This project is indexed by CodeGraph. Use `codegraph_context` / `codegraph_search`
instead of grep when looking up symbols, signatures, callers or impact.
Do not commit `opencode.jsonc` (it contains a local absolute path).
