# Virtual Lab Environment Design

## Goal

Create a portable, multi-node lab environment running inside a single VMware virtual machine that:

- Exposes only one IP address from VMware's perspective
- Hosts multiple Debian containers on an internal network
- Provides full bidirectional DNS resolution (host ↔ containers, container ↔ container)
- Routes outbound traffic through a single NAT layer
- Works identically on VMware Workstation (Windows) and VMware Fusion (macOS, including Apple Silicon)
- Can be deployed to multiple independent VMware guests by changing only `inventory/group_vars/all.yml`

## Why This Approach

### Constraints

| Constraint                                 | Impact                                                                              |
| ------------------------------------------ | ----------------------------------------------------------------------------------- |
| Apple Silicon has no nested virtualization | Cannot run KVM/QEMU VMs inside a VMware guest on ARM64 Macs                         |
| Cross-platform consistency required        | Solution must work on Windows (x64), Intel Mac (x64), and Apple Silicon Mac (ARM64) |
| Single external IP desired                 | Simplifies network topology; VMware host sees one VM                                |
| Debian-packaged software only              | All host software must come from Debian repos; no pip/snap/external sources         |
| Avoid snap packages                        | Use native Debian packages for cleaner dependency management                        |

### Solution: Incus System Containers

Incus (community fork of LXD) provides system containers that:

- Run full init systems (systemd) — behave like lightweight VMs for most purposes
- Share the host kernel — no nested virtualization required
- Support the same operational model across architectures
- Are natively packaged in Debian 13 (Trixie) (Debian stable, since August 9, 2025)

**Trade-off acknowledged:** Containers share the host kernel, so this approach is unsuitable for testing kernel-level
features or running untrusted workloads. For trusted workloads and Ansible/service prototyping, this is acceptable.

### Single NAT Layer

Many Incus/LXD tutorials enable NAT on the bridge (`ipv4.nat=true`). Combined with VMware NAT, this creates double NAT:

```text
container → Incus NAT → Debian VM → VMware NAT → physical network
```

Double NAT works for outbound but complicates:

- Inbound port forwarding (two layers to configure)
- Debugging connectivity issues
- Future service exposure

This design uses **single NAT**: containers route through the Debian host, which forwards traffic to VMware's NAT. Only
one masquerade point exists.

### Code Quality Requirements

This project enforces linting via pre-commit hooks. All commits must pass:

| Linter       | Scope                      | Bypass Policy |
| ------------ | -------------------------- | ------------- |
| markdownlint | `*.md` files               | Never bypass  |
| ansible-lint | Playbooks, roles, tasks    | Never bypass  |
| yamllint     | All `*.yml`/`*.yaml` files | Never bypass  |

**Policy:** Linting errors must be fixed, not suppressed or bypassed with `--no-verify`. If a lint rule conflicts with
functionality, discuss and adjust the rule configuration rather than skipping the check.

---

## Architecture

The diagram below shows default values; actual IPs and names are configured in `inventory/group_vars/all.yml`.

```text
┌─────────────────────────────────────────────────────────────────┐
│  VMware Host (Windows Workstation / macOS Fusion)               │
│                                                                 │
│  ┌───────────────────────────────────────────────────────────┐  │
│  │  Debian 13 (Trixie) VM                                    │  │
│  │  Hostname: {{ labhost_hostname }}                                        │  │
│  │                                                           │  │
│  │  eth0: VMware NAT interface                               │  │
│  │        IP assigned by VMware DHCP (e.g., 192.168.x.x)     │  │
│  │                                                           │  │
│  │  {{ incus_bridge_name }}: {{ incus_bridge_ip }}/{{ incus_bridge_netmask }}                            │  │
│  │            DNS domain: {{ incus_dns_domain }}                          │  │
│  │            DHCP range: {{ incus_dhcp_range }}                 │  │
│  │            NAT: disabled (routing only)                   │  │
│  │                                                           │  │
│  │  ┌───────────┐  ┌───────────┐  ┌───────────┐             │  │
│  │  │  node-1   │  │  node-2   │  │  node-3   │  ...        │  │
│  │  │ (from     │  │ (from     │  │ (from     │             │  │
│  │  │ containers│  │ containers│  │ containers│             │  │
│  │  │ list)     │  │ list)     │  │ list)     │             │  │
│  │  └─────┬─────┘  └─────┬─────┘  └─────┬─────┘             │  │
│  │        │              │              │                    │  │
│  │        └──────────────┴──────────────┘                    │  │
│  │               {{ incus_bridge_name }}                               │  │
│  │                       │                                   │  │
│  │              ┌────────┴────────┐                          │  │
│  │              │ IP forwarding   │                          │  │
│  │              │ + masquerade    │                          │  │
│  │              └────────┬────────┘                          │  │
│  │                       │                                   │  │
│  │                     eth0                                  │  │
│  └───────────────────────┼───────────────────────────────────┘  │
│                          │                                      │
│                    VMware NAT                                   │
│                          │                                      │
└──────────────────────────┼──────────────────────────────────────┘
                           │
                      Physical Network
```

---

## Components

| Component          | Package Source                 | Purpose                                           |
| ------------------ | ------------------------------ | ------------------------------------------------- |
| Debian 13 (Trixie) | VMware guest OS                | Host VM (ARM64 on Apple Silicon, AMD64 elsewhere) |
| incus              | `apt install incus`            | Container runtime and management                  |
| dnsmasq-base       | `apt install dnsmasq-base`     | DNS/DHCP for bridge (pulled by Incus)             |
| nftables           | Pre-installed in Trixie        | Packet filtering and NAT                          |
| systemd-resolved   | `apt install systemd-resolved` | Host DNS resolution with per-interface config     |
| openssh-server     | `apt install openssh-server`   | SSH access to containers for Ansible              |
| squid              | `apt install squid`            | HTTP/HTTPS caching proxy for containers           |

**Note:** On minimal Debian installations (netinst with only SSH server selected), `systemd-resolved` is not
pre-installed and must be installed explicitly.

---

## Network Configuration

All network values below are defaults defined in `inventory/group_vars/all.yml` and can be customized.

### Bridge: `{{ incus_bridge_name }}`

| Parameter    | Variable                  | Default Value                    |
| ------------ | ------------------------- | -------------------------------- |
| IPv4 address | `incus_bridge_ip/netmask` | 192.168.100.1/24                 |
| IPv4 NAT     | —                         | **disabled**                     |
| IPv4 DHCP    | —                         | enabled                          |
| DHCP range   | `incus_dhcp_range`        | 192.168.100.10 - 192.168.100.200 |
| DNS domain   | `incus_dns_domain`        | lab.incus                        |
| IPv6         | —                         | disabled                         |

### Static Container IPs

Defined in the `containers` list in `inventory/group_vars/all.yml`:

```yaml
containers:
  - name: node-1
    ip: 192.168.100.10
  - name: node-2
    ip: 192.168.100.11
  - name: node-3
    ip: 192.168.100.12
```

### NAT Configuration (nftables)

Single masquerade rule for container traffic leaving via the default gateway interface. Rather than hardcoding an
interface name (which varies: `eth0`, `ens33`, `ens160`, etc.), the rule matches traffic that is **not** destined for
the bridge:

```nft
table ip nat {
    chain postrouting {
        type nat hook postrouting priority srcnat; policy accept;
        ip saddr {{ incus_bridge_network }}/{{ incus_bridge_netmask }} oifname != "{{ incus_bridge_name }}" masquerade
    }
}
```

This approach:

- Works regardless of the external interface name
- Automatically handles interface renaming or multiple external interfaces
- Only masquerades traffic leaving the lab network

### DNS Resolution

#### Host → Containers

systemd-resolved with per-interface configuration:

```bash
resolvectl dns {{ incus_bridge_name }} {{ incus_bridge_ip }}
resolvectl domain {{ incus_bridge_name }} ~{{ incus_dns_domain }}
```

Containers resolvable as `<name>.{{ incus_dns_domain }}` from the host.

#### Containers → Host

Static DNS record injected via Incus bridge configuration:

```text
raw.dnsmasq: host-record={{ labhost_hostname }}.{{ incus_dns_domain }},{{ incus_bridge_ip }}
```

#### Containers → Containers

Handled automatically by Incus's dnsmasq on the bridge.

#### Containers → External

Incus's dnsmasq on the bridge automatically forwards non-local DNS queries to upstream servers by reading the host's
`/etc/resolv.conf` (managed by systemd-resolved). No explicit `server=` directive is needed—dnsmasq handles this by
default.

---

## Deployment

### Configuration Layering

The repository uses a layered configuration approach to separate public defaults from private deployment values:

```text
ansible/inventory/group_vars/
├── all.yml                    # Defaults (checked into git)
├── all.local.yml              # Your base overrides (gitignored)
└── env-<environment>.local.yml # Per-environment overrides (gitignored)
```

**Precedence (lowest to highest):**

1. `all.yml` — Repository defaults with example values
2. `all.local.yml` — Your private base configuration (hostnames, domains, etc.)
3. `env-<environment>.local.yml` — Environment-specific overrides (dev, staging, prod)

Variables in later files completely replace those in earlier files. This is **full replacement**, not deep merging—a
`containers` list in your local file replaces the entire default list, not individual items.

### Local Override Files

Files matching `*.local.yml` are gitignored and never committed. This allows:

- Keeping actual hostnames, IPs, and domains private
- Maintaining multiple environment configurations locally
- Sharing the repository publicly with safe example values

**Minimal override example** — only specify what differs from defaults:

```yaml
# all.local.yml
---
labhost_fqdn: myhost.example.com
labhost_hostname: myhost
incus_dns_domain: lab.example.com

containers:
  - name: web01
    ip: 192.168.100.10
  - name: db01
    ip: 192.168.100.11
```

```yaml
# env-dev.local.yml
---
containers:
  - name: dev01
    ip: 192.168.100.10
```

### Deploy Script

The `deploy.sh` script handles configuration layering and validation:

```bash
./deploy.sh <environment> [ansible-playbook options...]
```

**What it does:**

1. Changes to the repository root directory (enables running from anywhere)
2. Validates that required local config files exist
3. Runs ansible-lint with your local overrides
4. If lint passes, runs ansible-playbook with layered overrides

**Examples:**

```bash
./deploy.sh dev                    # Deploy to dev environment
./deploy.sh dev --check            # Dry run (no changes)
./deploy.sh staging --tags containers  # Deploy only container tasks
./deploy.sh prod -v                # Verbose output
./deploy.sh --lint-only dev        # Validate only, don't deploy
```

**Required files for `./deploy.sh dev`:**

- `ansible/inventory/group_vars/all.local.yml`
- `ansible/inventory/group_vars/env-dev.local.yml`

### Direct Ansible Usage

You can also run ansible-playbook directly with explicit overrides:

```bash
ansible-playbook ansible/playbooks/site.yml \
  -e @ansible/inventory/group_vars/all.local.yml \
  -e @ansible/inventory/group_vars/env-dev.local.yml
```

Later `-e @file` arguments take precedence over earlier ones.

---

## Setup Stages

**Idempotency:** All playbook tasks are designed to be idempotent. Running the playbook multiple times will:

- Report no changes if the system is already in the desired state
- Not restart services or containers unnecessarily
- Not disrupt a running system

### Stage 1: VMware Guest Creation

**Manual step** — cannot be automated with Ansible (Ansible runs inside the guest).

#### VM Specifications

| Setting  | Value                                               |
| -------- | --------------------------------------------------- |
| Guest OS | Debian 13 (ARM64 on Apple Silicon, AMD64 otherwise) |
| RAM      | 8 GB minimum (adjust based on container count)      |
| Disk     | 60 GB thin provisioned                              |
| CPUs     | 4+ recommended                                      |
| Network  | NAT mode                                            |
| Firmware | UEFI (required for ARM64)                           |

#### Debian Installation Notes

- Use netinst ISO for minimal installation
- Select only "SSH server" and "standard system utilities" during tasksel
- Set hostname to `{{ labhost_hostname }}` (from configuration)
- Enable root SSH access (PermitRootLogin yes) for Ansible provisioning
- Copy your SSH public key to root's authorized_keys

**Prerequisite:** Before running Ansible, ensure SSH from your control machine to `root@<labhost-ip>` works without
password prompts.

---

### Stage 2: Base System Configuration

Ansible target: labhost (the Debian VM)

#### 2.1 System Updates

```yaml
tasks:
  - name: Update apt cache and upgrade packages
    apt:
      update_cache: yes
      upgrade: dist
```

#### 2.2 Container Name Resolution

Container hostnames are added to `/etc/hosts` for simple, reliable name resolution from the host. This approach:

- Requires no additional packages or services
- Works on any Linux distribution
- Survives reboots without service dependencies
- Is fully idempotent via Ansible's `blockinfile` module

```yaml
- name: Add container entries to /etc/hosts
  blockinfile:
    path: /etc/hosts
    marker: "# {mark} ANSIBLE MANAGED - Incus containers"
    block: |
      {% for container in containers %}
      {{ container.ip }} {{ container.name }} {{ container.name }}.incus
      {% endfor %}
```

This produces:

```text
# BEGIN ANSIBLE MANAGED - Incus containers
192.168.100.10 node-1 node-1.incus
192.168.100.11 node-2 node-2.incus
192.168.100.12 node-3 node-3.incus
# END ANSIBLE MANAGED - Incus containers
```

#### 2.3 Install Required Packages

```yaml
packages:
  - btrfs-progs # required for btrfs storage driver
  - dnsmasq-base # dependency, but explicit is clearer
  - nftables
  - python3 # for Ansible on containers
  - curl
  - ca-certificates
```

After installing `systemd-resolved`, the service must be restarted to properly register its D-Bus interface. Ansible
should use a handler triggered by the package installation:

```yaml
- name: Install base packages (excluding incus)
  apt:
    name: "{{ packages }}"
    state: present
  notify: Restart systemd-resolved

- name: Enable and start systemd-resolved
  systemd:
    name: systemd-resolved
    enabled: yes
    state: started

- name: Flush handlers to restart systemd-resolved if needed
  meta: flush_handlers

- name: Wait for systemd-resolved to be ready
  command: resolvectl status
  register: resolved_status
  until: resolved_status.rc == 0
  retries: 10
  delay: 2
  changed_when: false
```

##### Step 2: Install incus (after DNS is working)

```yaml
- name: Install incus
  apt:
    name:
      - incus
    state: present
```

#### 2.4 Enable IP Forwarding

Create `/etc/sysctl.d/99-ip-forward.conf`:

```ini
net.ipv4.ip_forward = 1
```

Apply with `sysctl --system`.

#### 2.5 Configure nftables for NAT

Debian Trixie's default `/etc/nftables.conf` does not include a drop-in directory. Ansible should set this up
idempotently:

```yaml
- name: Create nftables.d directory
  file:
    path: /etc/nftables.d
    state: directory
    mode: "0755"

- name: Check if nftables.conf includes nftables.d
  command: grep -q 'include "/etc/nftables.d/\*\.nft"' /etc/nftables.conf
  register: nftables_include_check
  failed_when: false
  changed_when: false

- name: Add include directive to nftables.conf
  lineinfile:
    path: /etc/nftables.conf
    line: 'include "/etc/nftables.d/*.nft"'
    insertafter: EOF
  when: nftables_include_check.rc != 0

- name: Create NAT rules file
  copy:
    dest: /etc/nftables.d/incus-nat.nft
    content: |
      table ip nat {
          chain postrouting {
              type nat hook postrouting priority srcnat; policy accept;
              ip saddr {{ incus_bridge_network }}/{{ incus_bridge_netmask }} oifname != "{{ incus_bridge_name }}" masquerade
          }
      }
    mode: "0644"
  notify: Reload nftables

handlers:
  - name: Reload nftables
    systemd:
      name: nftables
      state: reloaded
```

This approach:

- Creates `/etc/nftables.d/` if it doesn't exist
- Checks whether the include directive is already present (idempotent)
- Appends the include only if missing
- Places our NAT rules in the drop-in directory for clean separation

Reload with `systemctl reload nftables`.

#### 2.6 Add Ansible User to Incus Groups

```yaml
- name: Add user to incus-admin group
  user:
    name: "{{ ansible_user }}"
    groups: incus-admin
    append: yes
```

---

### Stage 3: Incus Initialization

Ansible target: labhost

#### 3.1 Initialize Incus with Preseed

Incus supports non-interactive initialization via preseed YAML.

**Note:** The snippet below is a Jinja2 template (`incus-preseed.yaml.j2`). Variables like `{{ incus_bridge_name }}` are
rendered by Ansible before the file is used. Do not copy this directly as raw YAML—it must be processed as a template
first.

```jinja
config: {}
networks:
  - name: {{ incus_bridge_name }}
    type: bridge
    config:
      ipv4.address: {{ incus_bridge_ip }}/{{ incus_bridge_netmask }}
      ipv4.dhcp: "true"
      ipv4.dhcp.ranges: {{ incus_dhcp_range }}
      ipv4.nat: "false"
      dns.domain: {{ incus_dns_domain }}
      raw.dnsmasq: host-record={{ labhost_hostname }}.{{ incus_dns_domain }},{{ incus_bridge_ip }}
      ipv6.address: none
storage_pools:
  - name: default
    driver: {{ incus_storage_driver }}
    config:
      size: {{ incus_storage_size }}
```

#### Storage Driver Choice: btrfs (loop-backed)

This design uses a loop-backed btrfs sparse file on the ext4 host.

When `driver: btrfs` is specified with `size:` but no `source:`, Incus automatically creates a sparse loop-backed image
file at `/var/lib/incus/disks/default.img`. This is the intended behavior—no explicit `source:` path is needed.

Benefits:

- **Clean host filesystem:** Container files live inside the btrfs image, avoiding scattered files with unusual
  UIDs/permissions in `/var/lib/incus/`
- **Native snapshots:** Instant, space-efficient snapshots via btrfs subvolumes
- **Copy-on-write cloning:** Fast container copies without duplicating data
- **No repartitioning:** Works on the existing ext4 root filesystem

| Driver         | Snapshots   | Copy-on-Write | Host FS Cleanliness                   |
| -------------- | ----------- | ------------- | ------------------------------------- |
| `dir`          | Full copies | No            | Files scattered with varied ownership |
| `btrfs` (loop) | Native      | Yes           | Single image file                     |
| `zfs`          | Native      | Yes           | Requires kernel module (DKMS)         |

**Alternative configurations (not used):**

- **Native btrfs host:** If Debian were installed on btrfs, could use `source:` instead of `size:` to create subvolumes
  directly
- **Dedicated block device:** Would require a second VMware virtual disk—overkill for this use case

```yaml
profiles:
  - name: default
    devices:
      eth0:
        name: eth0
        network: { { incus_bridge_name } }
        type: nic
      root:
        path: /
        pool: default
        type: disk
```

**Idempotent initialization:**

```yaml
- name: Check if Incus is already initialized
  command: incus storage list --format csv
  register: incus_storage_check
  changed_when: false
  failed_when: false

- name: Copy Incus preseed file
  template:
    src: incus-preseed.yaml.j2
    dest: /root/incus-preseed.yaml
    mode: "0600"
  when: incus_storage_check.stdout == ""

- name: Initialize Incus with preseed
  shell: incus admin init --preseed < /root/incus-preseed.yaml
  when: incus_storage_check.stdout == ""
```

If Incus is already initialized (storage pools exist), the preseed step is skipped entirely.

#### 3.2 Verify Bridge Creation

```bash
incus network list
incus network show incusbr0
```

---

### Stage 4: Host DNS - Container Name Resolution

Ansible target: labhost

#### 4.1 Add Container Entries to /etc/hosts

Simple static entries in `/etc/hosts` provide reliable container name resolution:

```yaml
- name: Add container entries to /etc/hosts
  blockinfile:
    path: /etc/hosts
    marker: "# {mark} ANSIBLE MANAGED - Incus containers"
    block: |
      {% for container in containers %}
      {{ container.ip }} {{ container.name }} {{ container.name }}.{{ incus_dns_domain }}
      {% endfor %}
```

The `blockinfile` module is idempotent—it only modifies the file if the content differs.

#### 4.2 Verify Name Resolution

```bash
ping node-1.incus
ssh root@node-1.incus
```

---

### Stage 5: Squid Caching Proxy

Ansible target: labhost

A caching proxy significantly improves package download performance for containers and reduces external bandwidth usage.
When multiple containers install the same packages, only the first download hits the internet—subsequent requests are
served from the host's cache.

#### 5.1 Install and Configure Squid

```yaml
- name: Install squid
  apt:
    name:
      - squid
    state: present
  when: squid_enabled | default(true)

- name: Deploy squid configuration
  template:
    src: squid.conf.j2
    dest: /etc/squid/squid.conf
    mode: "0644"
    backup: yes
  notify: Restart squid
  when: squid_enabled | default(true)

- name: Ensure squid cache directory exists
  file:
    path: "{{ squid_cache_dir }}"
    state: directory
    owner: proxy
    group: proxy
    mode: "0750"
  when: squid_enabled | default(true)

- name: Initialize squid cache directories
  command: squid -z
  args:
    creates: "{{ squid_cache_dir }}/00"
  when: squid_enabled | default(true)

- name: Enable and start squid service
  systemd:
    name: squid
    enabled: yes
    state: started
  when: squid_enabled | default(true)
```

#### 5.2 Squid Configuration Highlights

The squid configuration (`templates/squid.conf.j2`) includes:

| Setting                | Value                                                   | Purpose                           |
| ---------------------- | ------------------------------------------------------- | --------------------------------- |
| Cache size             | `{{ squid_cache_size_mb }}` MB (default 1024)           | Disk cache for downloaded content |
| Cache directory        | `{{ squid_cache_dir }}`                                 | Location of disk cache            |
| Listen port            | `{{ squid_port }}`                                      | Proxy port (default 3128)         |
| Access control         | `{{ incus_bridge_network }}/{{ incus_bridge_netmask }}` | Only containers can use proxy     |
| Debian package caching | 90-day retention                                        | `.deb` files cached aggressively  |
| Maximum object size    | 512 MB                                                  | Accommodates large packages       |

#### 5.3 Verify Squid is Running

```bash
systemctl status squid
# Should show active (running)

curl -x http://{{ incus_bridge_ip }}:{{ squid_port }} http://example.com
# Should return the page content
```

---

### Stage 6: Container Creation

Ansible target: labhost

#### 6.1 Launch Containers

Using the `containers` list from `inventory/group_vars/all.yml`:

```yaml
- name: Get list of existing containers
  command: incus list --format csv --columns n
  register: existing_containers
  changed_when: false

- name: Create containers
  command: incus launch {{ item.image | default(container_image) }} {{ item.name }}
  loop: "{{ containers }}"
  when: item.name not in existing_containers.stdout_lines
```

Or manually:

```bash
incus launch images:debian/13 node-1
incus launch images:debian/13 node-2
incus launch images:debian/13 node-3
```

#### 6.2 Assign Static IPs (Optional)

For containers with `ip` defined in the configuration:

```yaml
- name: Get current container IP configuration
  shell: incus config device get {{ item.name }} eth0 ipv4.address 2>/dev/null || echo ""
  loop: "{{ containers | selectattr('ip', 'defined') | list }}"
  register: current_ips
  changed_when: false

- name: Assign static IPs to containers
  command: incus config device override {{ item.item.name }} eth0 ipv4.address={{ item.item.ip }}
  loop: "{{ current_ips.results }}"
  when: item.stdout != item.item.ip
  register: ip_changes

- name: Restart containers to apply IP changes
  command: incus restart {{ item.item.item.name }}
  loop: "{{ ip_changes.results }}"
  when: item.changed | default(false)
```

Or manually:

```bash
incus config device override node-1 eth0 ipv4.address=192.168.100.10
incus config device override node-2 eth0 ipv4.address=192.168.100.11
incus config device override node-3 eth0 ipv4.address=192.168.100.12
```

Restart containers to apply:

```bash
incus restart node-1 node-2 node-3
```

#### 6.3 Configure Auto-Start

Ensure containers start automatically when the host boots:

```yaml
- name: Get current auto-start configuration
  shell: incus config get {{ item.name }} boot.autostart 2>/dev/null || echo ""
  loop: "{{ containers }}"
  register: current_autostart
  changed_when: false
  when: container_autostart | default(true)

- name: Enable container auto-start
  command: incus config set {{ item.item.name }} boot.autostart=true
  loop: "{{ current_autostart.results }}"
  when:
    - container_autostart | default(true)
    - item.stdout != "true"
```

Or manually:

```bash
incus config set node-1 boot.autostart=true
incus config set node-2 boot.autostart=true
incus config set node-3 boot.autostart=true
```

#### 6.4 Verify Container Networking

```bash
incus list
# Should show containers with IPs from configured range

incus exec {{ containers[0].name }} -- ping -c1 {{ containers[1].name }}.{{ incus_dns_domain }}
incus exec {{ containers[0].name }} -- ping -c1 {{ labhost_hostname }}.{{ incus_dns_domain }}
incus exec {{ containers[0].name }} -- curl -I https://example.com
```

---

### Stage 7: Container Provisioning

Ansible target: containers (via labhost as bastion or direct)

#### 7.1 Configure Proxy Settings

Containers are configured to use the host's squid proxy for HTTP/HTTPS traffic:

```yaml
- name: Configure system-wide proxy in containers
  shell: |
    incus exec {{ item.name }} -- tee /etc/environment > /dev/null << 'EOF'
    http_proxy=http://{{ incus_bridge_ip }}:{{ squid_port }}/
    https_proxy=http://{{ incus_bridge_ip }}:{{ squid_port }}/
    HTTP_PROXY=http://{{ incus_bridge_ip }}:{{ squid_port }}/
    HTTPS_PROXY=http://{{ incus_bridge_ip }}:{{ squid_port }}/
    no_proxy=localhost,127.0.0.1,{{ incus_dns_domain }}
    NO_PROXY=localhost,127.0.0.1,{{ incus_dns_domain }}
    EOF
  loop: "{{ containers }}"
  when: squid_enabled | default(true)

- name: Configure apt proxy in containers
  shell: |
    incus exec {{ item.name }} -- tee /etc/apt/apt.conf.d/01proxy > /dev/null << 'EOF'
    Acquire::http::Proxy "http://{{ incus_bridge_ip }}:{{ squid_port }}/";
    Acquire::https::Proxy "http://{{ incus_bridge_ip }}:{{ squid_port }}/";
    EOF
  loop: "{{ containers }}"
  when: squid_enabled | default(true)
```

This provides two layers of proxy configuration:

- **`/etc/environment`**: System-wide environment variables (used by most applications including curl, wget)
- **`/etc/apt/apt.conf.d/01proxy`**: Explicit apt configuration (ensures apt always uses the proxy)

#### 7.2 Install SSH in Containers

```yaml
- name: Check if openssh-server is installed in containers
  shell: incus exec {{ item.name }} -- dpkg -l openssh-server 2>/dev/null | grep -q '^ii'
  loop: "{{ containers }}"
  register: ssh_installed
  changed_when: false
  failed_when: false

- name: Install SSH and Python in containers
  shell: |
    incus exec {{ item.item.name }} -- apt-get update
    incus exec {{ item.item.name }} -- apt-get install -y openssh-server python3
  loop: "{{ ssh_installed.results }}"
  when: item.rc != 0
```

#### 7.3 Configure SSH Keys for Root Access

```yaml
- name: Ensure .ssh directory exists in containers
  shell: incus exec {{ item.name }} -- mkdir -p /root/.ssh && incus exec {{ item.name }} -- chmod 700 /root/.ssh
  loop: "{{ containers }}"
  changed_when: false # mkdir -p is inherently idempotent

- name: Get current authorized_keys from containers
  shell: incus exec {{ item.name }} -- cat /root/.ssh/authorized_keys 2>/dev/null || echo ""
  loop: "{{ containers }}"
  register: current_auth_keys
  changed_when: false

- name: Push authorized_keys to containers
  shell:
    incus file push {{ ansible_env.HOME }}/.ssh/authorized_keys {{ item.item.name }}/root/.ssh/authorized_keys
    --mode=600
  loop: "{{ current_auth_keys.results }}"
  when: item.stdout != lookup('file', ansible_env.HOME + '/.ssh/authorized_keys')

- name: Check PermitRootLogin setting
  shell: incus exec {{ item.name }} -- grep -E '^PermitRootLogin yes' /etc/ssh/sshd_config
  loop: "{{ containers }}"
  register: root_login_check
  changed_when: false
  failed_when: false

- name: Enable root login in sshd_config
  shell: |
    incus exec {{ item.item.name }} -- sed -i 's/^#*PermitRootLogin.*/PermitRootLogin yes/' /etc/ssh/sshd_config
    incus exec {{ item.item.name }} -- systemctl restart sshd
  loop: "{{ root_login_check.results }}"
  when: item.rc != 0
```

**Note:** These containers are generic base images. Downstream projects that use this lab environment are responsible
for hardening SSH access as appropriate for their use case.

#### 7.4 Verify SSH Access

From labhost:

```bash
ssh root@node-1.lab.incus
```

---

### Stage 8: Ansible Inventory Setup

#### 8.1 Configuration File

Create `inventory/group_vars/all.yml` as the central configuration for the lab environment:

```yaml
# =============================================================================
# Lab Environment Configuration
# =============================================================================

# Lab host (Debian VM) connection settings
labhost_fqdn: labhost.example.com # Replace with actual FQDN or IP
labhost_hostname: labhost # Hostname for the Debian VM
labhost_user: root

# -----------------------------------------------------------------------------
# Container definitions
# -----------------------------------------------------------------------------
# Each container will be created with the specified name and optional static IP.
# If ip is omitted, the container will receive a DHCP address from the pool.

containers:
  - name: node-1
    ip: 192.168.100.10
  - name: node-2
    ip: 192.168.100.11
  - name: node-3
    ip: 192.168.100.12

# Container defaults
container_image: images:debian/13
container_autostart: true

# -----------------------------------------------------------------------------
# Network settings (modify only if defaults conflict with your environment)
# -----------------------------------------------------------------------------
incus_bridge_name: incusbr0
incus_bridge_ip: 192.168.100.1
incus_bridge_netmask: 24
incus_bridge_network: 192.168.100.0 # Derived: network address
incus_dhcp_range: 192.168.100.10-192.168.100.200
incus_dns_domain: lab.incus

# Storage pool
incus_storage_driver: btrfs
incus_storage_size: 50GiB
```

**Prerequisite:** SSH from your Ansible control machine to `root@{{ labhost_fqdn }}` must work without password prompts
before running any playbooks.

This configuration file is referenced throughout the playbooks for:

- Container creation loops (Stage 6)
- Static IP assignment
- Network/bridge configuration (Stage 3)
- Squid proxy settings (Stage 5)
- Inventory generation

#### 8.2 Inventory Template

The inventory file is automatically generated from a Jinja2 template (`inventory/hosts.j2`) as the first step of the
playbook. This allows the container list to be dynamically built from the `containers` variable in `group_vars/all.yml`.

The playbook includes a localhost play that renders the template before connecting to the labhost:

```yaml
- name: Generate inventory from configuration
  hosts: localhost
  connection: local
  gather_facts: false
  tasks:
    - name: Render inventory file from template
      ansible.builtin.template:
        src: "{{ playbook_dir }}/../inventory/hosts.j2"
        dest: "{{ playbook_dir }}/../inventory/hosts"
        mode: "0644"
```

**Template content (`inventory/hosts.j2`):**

```jinja
[labhost]
{{ labhost_hostname }} ansible_host={{ labhost_fqdn }} ansible_user={{ labhost_user }}

[containers]
{% for container in containers %}
{{ container.name }}.{{ incus_dns_domain }}
{% endfor %}

[containers:vars]
ansible_user=root
ansible_python_interpreter=/usr/bin/python3
ansible_ssh_common_args='-o ProxyJump={{ labhost_user }}@{{ labhost_fqdn }}'
```

#### 8.3 Alternative: Direct Access via labhost

If running Ansible from within labhost, no proxy jump needed:

```jinja
[containers]
{% for container in containers %}
{{ container.name }}.{{ incus_dns_domain }}
{% endfor %}

[containers:vars]
ansible_user=root
ansible_python_interpreter=/usr/bin/python3
```

---

## Verification Checklist

The verification commands below use example values from the default configuration. Substitute your actual configured
values.

### Verify DNS Resolution

| Test                  | Command                                                                                       | Expected Result                       |
| --------------------- | --------------------------------------------------------------------------------------------- | ------------------------------------- |
| Host → container      | `ping {{ containers[0].name }}.{{ incus_dns_domain }}`                                        | Resolves to container's configured IP |
| Container → container | `incus exec {{ containers[0].name }} -- ping {{ containers[1].name }}.{{ incus_dns_domain }}` | Resolves and succeeds                 |
| Container → host      | `incus exec {{ containers[0].name }} -- ping {{ labhost_hostname }}.{{ incus_dns_domain }}`   | Resolves to `{{ incus_bridge_ip }}`   |

### Network Connectivity

| Test               | Command                                                                   | Expected Result |
| ------------------ | ------------------------------------------------------------------------- | --------------- |
| Container outbound | `incus exec {{ containers[0].name }} -- curl -I https://example.com`      | HTTP 200        |
| SSH to container   | `ssh root@{{ containers[0].name }}.{{ incus_dns_domain }}` (from labhost) | Login succeeds  |

### NAT Verification

```bash
# On labhost, check NAT rule exists
nft list table ip nat
# Should show masquerade rule for {{ incus_bridge_network }}/{{ incus_bridge_netmask }} with oifname != "{{ incus_bridge_name }}"

# Verify only one NAT layer (no Incus NAT)
incus network show {{ incus_bridge_name }} | grep nat
# Should show: ipv4.nat: "false"
```

### Reboot Persistence

After rebooting labhost, verify:

| Test                   | Command                                                       | Expected Result                                                           |
| ---------------------- | ------------------------------------------------------------- | ------------------------------------------------------------------------- |
| nftables rules persist | `nft list table ip nat`                                       | Masquerade rule present                                                   |
| incus-dns.service      | `systemctl status incus-dns.service`                          | Active (exited), no errors                                                |
| DNS resolution         | `resolvectl status {{ incus_bridge_name }}`                   | Shows DNS server `{{ incus_bridge_ip }}`, domain `{{ incus_dns_domain }}` |
| Containers auto-start  | `incus list`                                                  | All containers in RUNNING state                                           |
| Container networking   | `incus exec {{ containers[0].name }} -- ping -c1 example.com` | Ping succeeds                                                             |

---

## File Manifest

Files to be created by Ansible:

| Path                                    | Purpose                             |
| --------------------------------------- | ----------------------------------- |
| `/etc/sysctl.d/99-ip-forward.conf`      | Enable IPv4 forwarding              |
| `/etc/nftables.d/incus-nat.nft`         | NAT masquerade rule                 |
| `/etc/nftables.conf`                    | Include statement for incus-nat.nft |
| `/etc/systemd/system/incus-dns.service` | Resolver configuration service      |
| `/root/incus-preseed.yaml`              | Incus initialization preseed        |

Ansible template files (in playbook repo):

| Template                       | Generates                               |
| ------------------------------ | --------------------------------------- |
| `incus-preseed.yaml.j2`        | `/root/incus-preseed.yaml`              |
| `incus-dns.service.j2`         | `/etc/systemd/system/incus-dns.service` |
| `incus-nat.nft.j2`             | `/etc/nftables.d/incus-nat.nft`         |
| `inventory/hosts.j2`           | `inventory/hosts` (generated inventory) |
| `inventory/group_vars/all.yml` | Configuration variables (not templated) |

---

## Future Considerations

### Port Forwarding to Containers

With single NAT, inbound forwarding requires only one rule on the Debian host:

```bash
# Forward host port 8080 to container port 80
nft add rule ip nat prerouting tcp dport 8080 dnat to {{ containers[0].ip }}:80
```

### Additional Container Images

Incus supports multiple distributions. Override `container_image` in the configuration or per-container:

```yaml
containers:
  - name: debian-node
    ip: 192.168.100.10
    image: images:debian/13 # Override per container
  - name: ubuntu-node
    ip: 192.168.100.11
    image: images:ubuntu/24.04
```

Available images:

```bash
incus image list images: | grep -i debian
incus image list images: | grep -i ubuntu
incus image list images: | grep -i alpine
```

### Snapshots and Cloning

```bash
incus snapshot {{ containers[0].name }} baseline
incus copy {{ containers[0].name }}/baseline node-4
```

### Resource Limits

By default, containers have **no CPU or memory limits** — they share all available host resources. This is intentional
for homelab use where you're the sole user: no artificial constraints, maximum flexibility. The only fixed allocation is
the shared btrfs storage pool (default 50GiB).

To add limits if needed:

```bash
incus config set {{ containers[0].name }} limits.memory=2GB
incus config set {{ containers[0].name }} limits.cpu=2
```
