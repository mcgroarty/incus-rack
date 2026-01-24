# lxc-rack

Ansible playbooks to create a multi-container lab environment on a single Debian 13 VM using Incus.

## Prerequisites

- Debian 13 (Trixie) VM with SSH access as root
- Ansible installed on your control machine

## Quick Start

1. **Configure** — Edit `ansible/inventory/group_vars/all.yml`:

   ```yaml
   labhost_fqdn: 192.168.1.100  # Your VM's IP or hostname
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

## Customization

All settings are in `ansible/inventory/group_vars/all.yml` — container names, IPs, network ranges, etc.

See [DESIGN.md](DESIGN.md) for architecture details.
