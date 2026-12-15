# Proxmox HA Web Cluster (Terraform + Ansible + Docker + Nginx + Observability)

Automated Infrastructure-as-Code and configuration management pipeline that provisions 5 Ubuntu 24.04 VMs on Proxmox VE 9 via Cloud-Init and deploys a hardened, load-balanced Docker Nginx cluster with full Prometheus and Grafana observability. Traffic enters through a dedicated Nginx reverse proxy (`lb-nginx`) distributing requests across 3 containerized web backends (`worker-1`–`worker-3`) with automatic failover, while a dedicated monitoring node (`monitor`) scrapes host and HTTP health metrics in real time.

![Proxmox VE 9](https://img.shields.io/badge/Proxmox_VE-9-E57000?style=flat-square&logo=proxmox&logoColor=white)
![Terraform](https://img.shields.io/badge/Terraform-IaC-7B42BC?style=flat-square&logo=terraform&logoColor=white)
![Ansible](https://img.shields.io/badge/Ansible-Roles-EE0000?style=flat-square&logo=ansible&logoColor=white)
![Docker](https://img.shields.io/badge/Docker-Nginx_Alpine-2496ED?style=flat-square&logo=docker&logoColor=white)
![Nginx](https://img.shields.io/badge/Nginx-Load_Balancer-009639?style=flat-square&logo=nginx&logoColor=white)
![Prometheus](https://img.shields.io/badge/Prometheus-Metrics-E6522C?style=flat-square&logo=prometheus&logoColor=white)
![Grafana](https://img.shields.io/badge/Grafana-Dashboards-F46800?style=flat-square&logo=grafana&logoColor=white)
![GitHub Actions](https://img.shields.io/badge/GitHub_Actions-CI_Lint-2088FF?style=flat-square&logo=githubactions&logoColor=white)

---

## Architecture

```mermaid
flowchart TD
    subgraph IAC["1. Provisioning & Configuration Pipeline (IaC)"]
        direction LR
        WS["Workstation / CI"] -->|"terraform apply"| TF["Terraform (bpg/proxmox)<br/>5 VMs from Cloud-Init Template 9000"]
        TF -->|"Auto-generates inventory.ini"| ANS["Ansible Roles<br/>common · docker · nginx_docker · loadbalancer · monitoring"]
    end

    ANS ==>|"Converges 5 VMs (UFW + DOCKER-USER)"| CLUSTER

    subgraph CLUSTER["2. Live Proxmox HA Cluster (192.168.100.0/24)"]
        direction TB
        Client(["HTTP Client"]) -->|"GET / & /lb-health (:80)"| LB["Nginx Load Balancer (lb-nginx · .210)<br/>Round-Robin + Auto Failover"]

        LB -->|"proxy_pass :8080"| W1["worker-1 (.211)<br/>Docker nginx:1.31.11-alpine"]
        LB -->|"proxy_pass :8080"| W2["worker-2 (.212)<br/>Docker nginx:1.31.11-alpine"]
        LB -->|"proxy_pass :8080"| W3["worker-3 (.213)<br/>Docker nginx:1.31.11-alpine"]

        MON["monitor (.214)<br/>Prometheus :9090 · Blackbox (internal) · Grafana :3000<br/>Self-scrapes :9100"] -.->|"Scrape :9100 + HTTP 2xx (:80/lb-health)"| LB
        MON -.->|"Scrape :9100 + HTTP 2xx (:8080/health)"| W1
        MON -.->|"Scrape :9100 + HTTP 2xx (:8080/health)"| W2
        MON -.->|"Scrape :9100 + HTTP 2xx (:8080/health)"| W3
    end
```

### Cluster Topology

| VM ID | Hostname | IP Address | Role | Specs |
| :--- | :--- | :--- | :--- | :--- |
| `100` | `lb-nginx` | `192.168.100.210` | Nginx Reverse Proxy / LB (`:80`) + Node Exporter (`:9100`) | 1 vCPU, 1024 MB RAM, 10 GB |
| `101` | `worker-1` | `192.168.100.211` | Docker Nginx Worker (`:8080`) + Node Exporter (`:9100`) | 2 vCPU, 1536 MB RAM, 10 GB |
| `102` | `worker-2` | `192.168.100.212` | Docker Nginx Worker (`:8080`) + Node Exporter (`:9100`) | 2 vCPU, 1536 MB RAM, 10 GB |
| `103` | `worker-3` | `192.168.100.213` | Docker Nginx Worker (`:8080`) + Node Exporter (`:9100`) | 2 vCPU, 1536 MB RAM, 10 GB |
| `104` | `monitor` | `192.168.100.214` | Prometheus (`:9090`) + Blackbox (internal) + Grafana (`:3000`) + Node Exporter (`:9100`) | 2 vCPU, 1536 MB RAM, 10 GB |

---

## Prerequisites

### 1. Client Workstation Tools

- `terraform >= 1.6.0`
- `ansible-core >= 2.16`
- `make`, `curl`, `bash >= 3.2`, and an Ed25519 SSH keypair (`~/.ssh/id_ed25519` / `.pub`)
- **WSL2 Note:** Windows DrvFs mounts (`/mnt/c/...`) expose `0777` permissions, causing Ansible to ignore `ansible/ansible.cfg` by default. Always pass `ANSIBLE_CONFIG=./ansible.cfg` when running Ansible manually inside `ansible/` (handled automatically by `make deploy` and `make lint`).

### 2. Proxmox Ubuntu 24.04 Cloud-Init Template (`VM 9000`)

Run on the Proxmox host (`pve`) to create the base Ubuntu 24.04 Cloud-Init template referenced by `var.template_vm_id = 9000`:

```bash
wget -q https://cloud-images.ubuntu.com/noble/current/noble-server-cloudimg-amd64.img
qm create 9000 --name ubuntu-2404-template --memory 2048 --cores 2 --net0 virtio,bridge=vmbr0
qm importdisk 9000 noble-server-cloudimg-amd64.img local --format qcow2
qm set 9000 --scsihw virtio-scsi-pci --scsi0 local:9000/vm-9000-disk-0.qcow2
qm set 9000 --ide2 local:cloudinit --boot order=scsi0 --serial0 socket --vga serial0
qm template 9000
```

### 3. Least-Privilege Proxmox API Token (`TerraformProv`)

Create a scoped Proxmox role and privilege-separated API token (`--privsep=1`) instead of using `root@pam` or `PVEAdmin`:

```bash
pveum user add terraform@pve --comment "Terraform provisioning user"
pveum role add TerraformProv -privs "Datastore.AllocateSpace,Datastore.Audit,SDN.Audit,SDN.Use,Sys.Audit,VM.Allocate,VM.Audit,VM.Clone,VM.Config.CDROM,VM.Config.CPU,VM.Config.Cloudinit,VM.Config.Disk,VM.Config.HWType,VM.Config.Memory,VM.Config.Network,VM.Config.Options,VM.PowerMgmt"
pveum user token add terraform@pve tf-token --privsep=1
pveum acl modify /vms --users terraform@pve --tokens 'terraform@pve!tf-token' --roles TerraformProv
pveum acl modify /storage/local --users terraform@pve --tokens 'terraform@pve!tf-token' --roles TerraformProv
pveum acl modify /sdn --users terraform@pve --tokens 'terraform@pve!tf-token' --roles TerraformProv
pveum acl modify /nodes --users terraform@pve --tokens 'terraform@pve!tf-token' --roles TerraformProv
```

### 4. Grafana Admin Bootstrap

Grafana runs anonymous read-only Viewer mode for the dashboard (`http://192.168.100.214:3000`). Admin login defaults to user `admin` and reads the `GRAFANA_ADMIN_PASSWORD` environment variable during Ansible deployment (falling back to `admin` for lab bootstrap if unset).

---

## 3-Step Quick Start

### 1. Provision with Terraform

Copy the example variables file, provide your Proxmox endpoint, API token, and SSH public key (kept gitignored), and provision the 5 VMs:

```bash
cp terraform/terraform.tfvars.example terraform/terraform.tfvars
# Edit terraform/terraform.tfvars with your Proxmox endpoint, API token, and SSH key
make provision
```

Terraform clones Cloud-Init template `9000`, assigns static LAN IPs, injects your SSH key, and automatically renders `ansible/inventory.ini`.

### 2. Configure & Deploy with Ansible

Install Ansible Galaxy collections and converge all 5 VMs (`common`, `docker`, `nginx_docker`, `loadbalancer`, and `monitoring` roles):

```bash
make deploy
```

### 3. Verify Load Balancing, Failover & Observability

Run the automated verification script to check `/lb-health`, confirm round-robin distribution across workers, and verify Prometheus & Grafana readiness:

```bash
make verify
# Or pass custom Load Balancer and Monitor IPs:
./scripts/verify.sh 192.168.100.210 192.168.100.214
```

Open **`http://192.168.100.214:3000`** in a browser to view the auto-provisioned Grafana dashboard immediately (zero login clicks required). To verify automatic failover live, stop one backend VM on Proxmox (`qm stop 102`), watch `worker-2` drop to `DOWN` (`0`) while `lb-nginx` stays `UP` (`1`) on Grafana, and confirm `verify.sh` returns `100%` HTTP `200 OK` from `worker-1` and `worker-3`.

---

## Observability Dashboard (Grafana)

The `monitoring` Ansible role deploys a pinned Docker Compose stack (`prom/prometheus:v3.17.0`, `prom/blackbox-exporter:v0.30.0`, `grafana/grafana:13.4.0`; worker containers pinned to `nginx:1.31.11-alpine`; Galaxy collections `community.docker ==3.7.0` and `community.general ==8.3.0`) on `104 monitor` (`192.168.100.214`) with zero manual UI setup:

![Proxmox HA Web Cluster Overview - Grafana Dashboard](docs/grafana-dashboard.png)

- **Auto-Provisioned Datasource & Home Dashboard:** Grafana starts with anonymous read-only Viewer mode (`GF_AUTH_ANONYMOUS_ENABLED=true`) and loads **`Proxmox HA Web Cluster Overview`** (`uid: ha-cluster-overview`) directly at `http://192.168.100.214:3000`.
- **5-Second Scrape & Retention Policy:** Prometheus scrapes `prometheus-node-exporter` (`:9100`) on all 5 VMs and probes HTTP `2xx` health via internal **Blackbox Exporter** (`blackbox:9115`, not exposed on the host) against `http://192.168.100.210/lb-health` and `http://192.168.100.211..213:8080/health` every `5s`, with `--storage.tsdb.retention.time=15d` and `--storage.tsdb.retention.size=2GB` caps and `--web.enable-lifecycle` disabled.
- **Dashboard Panels:**
  - **Row 1 (Health Status):** Load Balancer HTTP Health, `worker-1` / `worker-2` / `worker-3` HTTP Health (`UP`/`DOWN`), Healthy Workers count (`0–3`), and Nodes Online (`0–5`).
  - **Row 2 (Latency & Compute):** HTTP Probe Latency (`ms`) across LB + workers and per-VM CPU Usage (`%`).
  - **Row 3 (Capacity & I/O):** Per-VM Memory Usage (`%`), Root Disk Usage (`%`), and physical NIC Network RX/TX (`bytes/s`, filtered to `eth.*|ens.*|enp.*` to exclude Docker virtual bridges/veths).

---

## Security & Hardening Architecture

- **Real Docker + UFW Enforcement (`DOCKER-USER`):** Because Docker's `iptables` `DOCKER` chain normally bypasses UFW input rules, `roles/docker` injects a `DOCKER-USER` block into `/etc/ufw/after.rules` (`-F DOCKER-USER`, `ESTABLISHED,RELATED` return, allow `192.168.100.0/24` on the primary interface, `DROP` external ingress) and binds published container ports to each VM's LAN IPv4 address (`ansible_facts['default_ipv4']['address']`), eliminating `[::]` wildcard exposure.
- **Minimal Attack Surface:** Blackbox Exporter (`:9115`) is reachable only inside the `monitoring` Docker Compose network; `prometheus-node-exporter` (`:9100`) is UFW-restricted to `192.168.100.0/24` (and Docker bridge on `monitor`); Prometheus lifecycle reload/quit API is disabled.
- **SSH Hardening (VMs & Hypervisor):** All 5 VMs enforce `PasswordAuthentication no` and `PermitRootLogin no`; the Proxmox host (`pve`) enforces `PasswordAuthentication no` and `PermitRootLogin prohibit-password`.

> [!NOTE]
> **Lab vs Production Scope:** This project targets an isolated home/lab LAN (`192.168.100.0/24`) and makes intentional homelab tradeoffs:
> - Plain HTTP on LAN (`lb-nginx`, Grafana, Prometheus) with no TLS termination or reverse-proxy Ingress.
> - Anonymous read-only Grafana Viewer mode enabled and bootstrap password configurable via `GRAFANA_ADMIN_PASSWORD` (defaults to `admin` if unset).
> - `proxmox_insecure = true` by default in Terraform for Proxmox's self-signed API certificate.
> - `full = true` VM clones on Proxmox `local` SSD storage for independent VM lifecycles.
> - Terraform `local_file` auto-generates `ansible/inventory.ini` (overwriting manual edits to that file).

---

## Evolution from Coursework (v1 -> v2)

This repository rebuilds an earlier Semester 4 Server Administration project from manual VM cloning and monolithic scripts into an idempotent, observable, CI-linted infrastructure stack.

| Dimension | v1 (Original Coursework) | v2 (This Repository) |
| :--- | :--- | :--- |
| **VM Provisioning** | Manual Proxmox Full Clone + manual `/etc/machine-id` reset & static IP edits | Declarative **Terraform** (`bpg/proxmox`) cloning Ubuntu 24.04 **Cloud-Init Template 9000** + auto-generated `ansible/inventory.ini` |
| **Playbook Structure** | Single flat playbook with hardcoded host expectations | Modular **Ansible Roles** (`common`, `docker`, `nginx_docker`, `loadbalancer`, `monitoring`) with `group_vars/all.yml` & FQCN modules |
| **Docker Repo Setup** | Deprecated `apt_key` module (broken on modern Ubuntu releases) | Modern keyring pipeline (`/etc/apt/keyrings/docker.asc` + `signed-by`) for Ubuntu 24.04 |
| **Service & Port Alignment** | Port mismatch across tasks & isolated default `"Welcome to nginx!"` pages | Unified `webapp_port: 8080` behind an **Nginx HA Load Balancer** (`:80`) + per-worker identity HTML & `X-Served-By` header |
| **Security Baseline** | Default SSH settings and no host firewall automation | **UFW + `DOCKER-USER`** LAN-scoped firewall, least-privilege `TerraformProv` API role (`privsep=1`), and **SSH key-only hardening** |
| **Observability** | No monitoring, metrics, or health probing | **Prometheus + Blackbox Exporter + Node Exporter + Grafana** auto-provisioned via IaC (`5s` scrape, retention caps & live failover dashboard) |
| **Quality & Verification** | Ad-hoc manual checks | **GitHub Actions CI** (`terraform fmt/validate`, `yamllint`, `ansible-lint`, `shellcheck`) + `scripts/verify.sh` & live failover test |

---

## Repository Layout

```text
.
├── .github/workflows/
│   └── lint.yml                # CI: Terraform, yamllint, ansible-lint, shellcheck
├── ansible/
│   ├── ansible.cfg
│   ├── group_vars/all.yml
│   ├── inventory.ini.example
│   ├── requirements.yml        # Pinned community.docker & community.general
│   ├── site.yml                # Master convergence playbook
│   └── roles/
│       ├── common/             # Base packages, node_exporter, SSH hardening, UFW
│       ├── docker/             # Modern Docker CE apt keyring & DOCKER-USER UFW rules
│       ├── nginx_docker/       # Custom worker page + pinned nginx:alpine container
│       ├── loadbalancer/       # Nginx upstream round-robin + /lb-health
│       └── monitoring/         # Pinned Prometheus, Blackbox Exporter & provisioned Grafana
├── docs/
│   └── grafana-dashboard.png   # Live Grafana dashboard screenshot
├── scripts/
│   └── verify.sh               # Portable Bash verification (LB, rotation & monitoring)
├── terraform/
│   ├── .terraform.lock.hcl     # Locked provider versions
│   ├── inventory.tftpl         # Generates ansible/inventory.ini
│   ├── main.tf                 # 5 Proxmox Cloud-Init VMs
│   ├── outputs.tf
│   ├── providers.tf
│   ├── terraform.tfvars.example
│   └── variables.tf
├── .ansible-lint               # production profile
├── .gitignore
├── .yamllint.yml
├── Makefile
└── README.md
```

---

## Verification & Failover Evidence

All automated checks, observability probes, and live Proxmox HA failover tests were executed against the 5-VM cluster (`lb-nginx` `.210`, `worker-1..3` `.211..213`, and `monitor` `.214`):

### 1. Static Analysis & CI Linting (`make lint`)

- `terraform -chdir=terraform fmt -check -recursive` -> **PASS** (exit `0`)
- `terraform -chdir=terraform init -backend=false -input=false` -> **PASS** (exit `0`)
- `terraform -chdir=terraform validate` -> `Success! The configuration is valid.`
- `yamllint .` -> **PASS** (exit `0`)
- `ANSIBLE_CONFIG=./ansible/ansible.cfg ansible-lint ansible/site.yml` -> `Passed: 0 failure(s), 0 warning(s) on 11 files.` (`production` profile)
- `shellcheck scripts/verify.sh` -> **PASS** (exit `0`)

### 2. End-to-End Verification (`make verify` / `scripts/verify.sh`)

```text
==> Checking Load Balancer health endpoint: http://192.168.100.210/lb-health
    /lb-health -> HTTP 200 (OK)

==> Sending 6 round-robin requests to http://192.168.100.210/
Req#  Status   Served By          X-Served-By
----  ------   ---------          -----------
1     200      worker-2           192.168.100.212:8080
2     200      worker-3           192.168.100.213:8080
3     200      worker-1           192.168.100.211:8080
4     200      worker-2           192.168.100.212:8080
5     200      worker-3           192.168.100.213:8080
6     200      worker-1           192.168.100.211:8080

==> Backend Distribution Summary
Backend            Hits
-------            ----
worker-1           2
worker-2           2
worker-3           2

Distinct healthy backends: 3 (minimum required: 2)
PASS: Load balancer and backend rotation verified.

==> Checking Observability Stack on 192.168.100.214
    Prometheus (/-/ready)       -> HTTP 200
    Grafana (/api/health)       -> HTTP 200
```

### 3. Live Failover + Observability Proof (`qm stop 102` -> `qm start 102`)

- **During `worker-2` (VM `102`) outage (`qm stop 102` + 10s scrape):**
  - Prometheus `probe_success`: `lb-nginx-http` = `1`, `worker-1` = `1`, `worker-3` = `1`, **`worker-2` = `0`**; `sum(probe_success{job="blackbox_workers"})` = **`2`**.
  - `bash scripts/verify.sh 192.168.100.210 192.168.100.214` -> **`6/6` HTTP `200`** (`worker-1`: `3`, `worker-3`: `3`; automatic upstream failover observed via `X-Served-By: 192.168.100.212:8080, 192.168.100.213:8080`, zero `502`/`504` errors).
- **After `worker-2` recovery (`qm start 102` + `/health` 200 + 10s scrape):**
  - Prometheus `probe_success`: all 4 HTTP probes (`lb-nginx-http`, `worker-1`, `worker-2`, `worker-3`) = **`1`**; `sum(probe_success{job="blackbox_workers"})` = **`3`**.
  - `bash scripts/verify.sh 192.168.100.210 192.168.100.214` -> **`6/6` HTTP `200`** (`worker-1`: `2`, `worker-2`: `2`, `worker-3`: `2`; `3` distinct healthy backends).

### 4. Security Hardening & Ansible Idempotency (5 VMs)

- **UFW + `DOCKER-USER` Enforcement:** `ufw status` is `active` on all 5 VMs (`.210`–`.214`); `/etc/ufw/after.rules` enforces `DOCKER-USER` LAN-scoping (`192.168.100.0/24`) on published Docker ports, `:9115` Blackbox Exporter is internal-only, and Prometheus `--web.enable-lifecycle` is disabled.
- **SSH Hardening:** `sshd -T` confirms `permitrootlogin no` and `passwordauthentication no` on all 5 VMs (`prohibit-password` + key-only on Proxmox host `pve`).
- **Ansible Re-run Idempotency (`ANSIBLE_CONFIG=./ansible.cfg ansible-playbook -i inventory.ini site.yml`):**

```text
lb-nginx                   : ok=17   changed=0    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
monitor                    : ok=28   changed=0    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
worker-1                   : ok=22   changed=0    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
worker-2                   : ok=22   changed=0    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
worker-3                   : ok=22   changed=0    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
```
