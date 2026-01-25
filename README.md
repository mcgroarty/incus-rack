# incus-rack

[![CI](https://github.com/mcgroarty/lxc-rack/actions/workflows/pre-commit.yml/badge.svg)](https://github.com/mcgroarty/lxc-rack/actions/workflows/pre-commit.yml)
[![License](https://img.shields.io/badge/License-Apache_2.0-blue.svg)](https://opensource.org/licenses/Apache-2.0)

Ansible playbooks to create a multi-container lab environment on a Debian host using Incus.

## Prerequisites

- Debian (Trixie tested) host or VM with SSH access as root (x64 and ARM64 tested)
- Ansible installed on your control machine

## Quick Start

1. **Configure** — Edit `ansible/inventory/group_vars/all.yml`:

   ```yaml
   labhost_fqdn: 192.168.1.100 # Your VM's IP or hostname
   ```

2. **Run**:

   ```bash
   ansible-playbook ansible/playbooks/site.yml
   ```

### Using Local Overrides

The repository defaults use example values. For actual deployments, create gitignored local override files:

```bash
# Create your base configuration
cp ansible/inventory/group_vars/all.yml ansible/inventory/group_vars/all.local.yml
# Edit with your actual hostnames, domains, and container definitions

# Create environment-specific config
touch ansible/inventory/group_vars/env-dev.local.yml
```

Then deploy with the wrapper script:

```bash
./deploy.sh dev              # Lint + deploy
./deploy.sh dev --check      # Dry run
```

See [DESIGN.md](DESIGN.md#deployment) for the full configuration layering system.

The playbook automatically generates the inventory file from your configuration before provisioning.

## What You Get

- 3 Debian containers (`node-1`, `node-2`, `node-3`) with static IPs
- DNS resolution between host and containers (`*.lab.incus`)
- NAT for outbound internet access
- SSH access to containers from the host

## Resource Allocation

Containers share all available host CPU and memory without limits. This is intentional for homelab
use where you're the sole user — no artificial constraints, maximum flexibility. The only fixed
allocation is the shared 50GiB btrfs storage pool.

To add limits later, use `incus config set <container> limits.memory 2GiB` or `limits.cpu 2`.

## SSH Access to Containers

Containers are on a private network behind the labhost. To SSH directly from your workstation, add a ProxyJump
configuration to `~/.ssh/config`:

```text
Host lxc-test
    HostName lxc-test.brianm.net
    User root

Host *.lab.incus
    ProxyJump lxc-test
    User root
```

Then connect directly:

```bash
ssh node-1.lab.incus
```

## Container Management

Common commands (run on the labhost or via `ssh lxc-test`):

| Action               | Command                     |
| -------------------- | --------------------------- |
| List all containers  | `incus list`                |
| Start a container    | `incus start node-1`        |
| Stop a container     | `incus stop node-1`         |
| Restart a container  | `incus restart node-1`      |
| Shell into container | `incus exec node-1 -- bash` |
| Start all containers | `incus start --all`         |
| Stop all containers  | `incus stop --all`          |

For more advanced usage, see the [Incus documentation](https://linuxcontainers.org/incus/docs/main/).

## Customization

All settings are in `ansible/inventory/group_vars/all.yml` — container names, IPs, network ranges, etc.

See [DESIGN.md](DESIGN.md) for architecture details.
