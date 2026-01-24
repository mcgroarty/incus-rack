# lxc-rack

Ansible playbooks to create a multi-container lab environment on a single Debian 13 VM using Incus.

## Prerequisites

- Debian 13 (Trixie) VM with SSH access as root
- Ansible installed on your control machine

## Quick Start

1. **Configure** — Edit `ansible/inventory/group_vars/all.yml`:

   ```yaml
   labhost_fqdn: 192.168.1.100 # Your VM's IP or hostname
   ```

2. **Generate inventory**:

   ```bash
   ansible localhost -m template -a "src=ansible/inventory/hosts.j2 dest=ansible/inventory/hosts"
   ```

3. **Run**:

   ```bash
   ansible-playbook ansible/playbooks/site.yml
   ```

## What You Get

- 3 Debian containers (`node-1`, `node-2`, `node-3`) with static IPs
- DNS resolution between host and containers (`*.lab.incus`)
- NAT for outbound internet access
- SSH access to containers from the host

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
