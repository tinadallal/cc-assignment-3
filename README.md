# Assignment 3 — Reproducible infrastructure

**Name:** Tina Dallal · **Campus:** Segovia

Terraform builds an Ubuntu VM in Azure with its network, firewall and a data disk. An
Ansible playbook turns that bare VM into a server for my Assignment 1 Flask app: nginx in
front, systemd keeping it alive, and the counter on the data disk. To test reproducibility I
destroyed everything, rebuilt it from this repository alone, and ran the playbook twice.
The second run reported `changed=0`.

```
terraform/                 ansible/
  versions.tf  provider      site.yml              the playbook
  variables.tf every input   group_vars/all.yml    its variables
  main.tf      13 resources  templates/*.j2        env file, systemd unit, nginx site
  outputs.tf   IP, URL, ssh  files/                app.py + requirements.txt (from A1)
                             inventory.tftpl       inventory template, rendered by Terraform
evidence/                    every apply, destroy and playbook run, as text
```

## Run it

Prerequisites: Terraform ≥ 1.6, Ansible ≥ 2.16 (the `ansible` package, or `ansible-core`
plus `ansible-galaxy collection install -r ansible/requirements.yml`), `az login`, and an
SSH key at `~/.ssh/id_rsa(.pub)` (`ssh-keygen -t rsa -b 4096` if you have none).

```bash
export TF_VAR_owner=<you>                              # 2-20 lowercase letters/digits/hyphens
export ARM_SUBSCRIPTION_ID=$(az account show --query id -o tsv)

cd terraform
terraform init
terraform fmt -check && terraform validate
terraform plan -out=tfplan && terraform apply tfplan   # ~1.5 min; writes ../ansible/inventory.ini

cd ../ansible
ansible-playbook site.yml                              # several minutes on a B1s (not timed): apt, venv, pip
ansible-playbook site.yml                              # again: changed=0
curl "$(terraform -chdir=../terraform output -raw app_url)"

cd ../terraform && terraform destroy                   # always, when done
```

Every value has a variable with a default (`variables.tf`): region, VM size, image, admin
user, key paths, address space, NSG rules, disk sizes and types, DNS label. Override any of
them with `-var` or a `terraform.tfvars` (see `terraform.tfvars.example`; real `*.tfvars`
files are git-ignored).

**On the IE campus network**, use the URL output, not the IP. The campus proxy answers
`http://<IP>/` itself with "Web Page Blocked". The Azure DNS name (`domain_name_label` on the
public IP) gets through, and it also stays the same across rebuilds, while the IP changed
from `9.205.24.49` to `9.205.152.248`.

## Choosing the region and size

The brief's three checks ([`evidence/region-check.txt`](evidence/region-check.txt)):

- **Policy** allows `francecentral, austriaeast, polandcentral, denmarkeast, switzerlandnorth`.
- **SKUs.** France Central offers *no* unrestricted B-series size to this subscription.
  Denmark East offers all of them.
- **Quota.** 4 vCPUs of the BS family in Denmark East, 0 in use.

So the region is `denmarkeast`. The smallest size passing all three is **Standard_B1ls**
(1 vCPU, 0.5 GiB), and I tried it first. It failed in practice: the VM has **384 MiB**
usable, and `apt-get install nginx python3-venv` was still running after almost 10 minutes (09:49) with
43 MiB available and `kswapd0` busy reclaiming memory
([`evidence/0-b1ls-too-small.txt`](evidence/0-b1ls-too-small.txt)). I moved to the next size,
**Standard_B1s** (1 GiB). That was one variable, and `terraform plan` showed it as an
in-place update (`~ size`), not a replacement. The same playbook then completed with
`failed=0` ([`evidence/1b-first-build-playbook.txt`](evidence/1b-first-build-playbook.txt)); I did not time that run.

## What Terraform builds (Part A)

13 resources: resource group, VNet, subnet, NSG, two NSG rules, NSG↔subnet association,
static public IP with a DNS label, NIC, the VM, a managed data disk, its attachment, and the
generated Ansible inventory.

- **Only SSH and HTTP in.** The two rules come from a `for_each` over `var.inbound_rules`.
  Anything not listed hits the NSG's built-in `DenyAllInBound`. The NSG is attached to the
  *subnet*, so a second VM in it would be covered too.
- **Key-only SSH.** `disable_password_authentication = true` and an `admin_ssh_key` read from
  `var.ssh_public_key_path`. The private key never enters Terraform; only its *path* is written
  into the inventory.
- **Storage the application needs.** The counter (`/data/counter.json`) lives on a separate
  4 GB managed disk (`azurerm_managed_disk` + attachment on LUN 0). Ansible formats and mounts
  it.
- **Outputs:** `public_ip`, `fqdn`, `app_url`, `ssh`, `resource_group`.
- **Hand-over to Ansible.** `local_file.inventory` renders `ansible/inventory.tftpl` with the
  new IP and the disk's LUN. Nobody copies an IP by hand, and a rebuild updates it.

`terraform fmt -check` and `terraform validate` both pass. The provider lock file is
committed, so a clean clone gets the same `azurerm` (4.81.0) and `local` (2.9.1).

## What Ansible configures (Part B)

`ansible/site.yml`, against the `web` group from the generated inventory:

1. `apt` installs `nginx` and `python3-venv` (the list is a variable).
2. `stat` in a **loop** over the two paths Azure may expose a data disk at
   (`/dev/disk/azure/data/by-lun/0` on current images, `.../scsi1/lun0` on older ones).
   `set_fact` picks the first that exists.
3. `community.general.filesystem` makes ext4 and `ansible.posix.mount` mounts `/data` and
   writes fstab. Both run **only `when:`** a disk was found, so the same playbook works on a
   VM without one (I tested it against a local Ubuntu 24.04 container, where both skip).
4. `user` creates a system account `ccapp`. `file` in a **loop** creates `/opt/ccapp` and
   `/data`, owned by the right users.
5. `copy` deploys `app.py` and `requirements.txt`, and `pip` installs them into a virtualenv.
6. **Jinja2 templates:** `app.env.j2` → `/etc/ccapp.env` (the app's `GREETING`, `DATA_DIR`,
   `PORT`, from variables); `app.service.j2` → a systemd unit with `RequiresMountsFor=/data`
   and a sandbox (`ProtectSystem=strict`, writable only `/data`); `nginx-site.conf.j2` → a
   reverse proxy to `127.0.0.1:8000` that adds `X-Served-By: {{ inventory_hostname }}`.
7. `systemd_service` and `service` keep `ccapp` and `nginx` started and enabled.
8. `lineinfile` in a **loop**, **`when: harden_ssh`**, writes `PasswordAuthentication no` and
   `PermitRootLogin no` into `sshd_config.d`, validated with `sshd -t` before saving.
9. **Handlers** restart the app, reload nginx or reload ssh only when their inputs changed.
   `meta: flush_handlers` runs them before the final check.
10. `uri` checks `http://localhost/healthz` through nginx, with retries.

There is **no `shell:` or `command:` anywhere**. Every task uses a module that compares desired
state with actual state.

## Proving reproducibility (Part C)

| Step | Evidence | Result |
|:--|:--|:--|
| First build, configured | `1-first-apply.txt`, `1b-first-build-playbook.txt`, `1c-first-build-app.txt` | 13 added; app answering |
| 1. `terraform destroy` | `3-destroy.txt` | 13 destroyed; `az group exists` → `false`; state empty; inventory gone |
| 2. `terraform apply` from code | `4-rebuild-apply.txt` | 13 added in ~1.5 min; new IP, same URL |
| 2. Playbook, first run | `5-playbook-run1.txt` | `ok=21 changed=15 failed=0 skipped=0` |
| 4. Playbook, second run | `6-playbook-run2.txt` | **`ok=18 changed=0 failed=0`** |
| 3. Rebuilt system working | `7-app-after-rebuild.txt` | All endpoints `200` via nginx, `/data` on `/dev/sdc`, SSH key-only; `terraform plan -detailed-exitcode` → **0, no drift** |
| Final teardown | `8-final-destroy.txt` | 13 destroyed |

On the second run, `ok` drops from 21 to 18 because the three handlers had nothing to react
to.

On run 1, **15** tasks changed and **6** reported `ok` without changing (fact gathering, the
disk lookup and `set_fact`, the sshd directory, the final `uri` check, and "Keep nginx
running"). "Keep nginx running" was `ok` because Ubuntu's
nginx package enables and starts the service on install. The playbook declared a state that
the package had already produced.

One thing the rebuild did *not* reproduce, by design: the counter started again at 1. The
data disk is a Terraform resource, so `destroy` deleted it with everything else.
Reproducible infrastructure is not the same as durable data. Keeping the data would mean
putting the disk in a separate state (or `prevent_destroy`) and restoring from a snapshot or
backup.

### Where is the line?

**My rule: Terraform owns anything that exists in the Azure control plane and has an Azure
resource ID. Ansible owns anything that exists only inside the operating system.** Terraform
asks the Azure API "does this resource exist with these properties?" and can delete what it
created. Ansible asks the machine over SSH "is this package installed, this file identical,
this service running?". A VM is a resource; nginx is a file on a disk. The test is *who can
destroy it*: `terraform destroy` can remove a disk but cannot uninstall a package, so the
package belongs to Ansible.

**The task that could have gone either way is the data disk's filesystem and mount.** The disk
itself is clearly Terraform's (an `azurerm_managed_disk`). Formatting it and mounting `/data`
could also be done at creation time with cloud-init (`custom_data` on the VM, `fs_setup` and
`mounts`), and then Terraform would own the whole "VM with a usable `/data`". I gave it to
Ansible for three reasons:

- Cloud-init runs **once**, at first boot. If the mount were later broken by hand, nothing
  would notice. The playbook re-checks it on every run, which is the drift detection that
  Session 10 showed a script cannot give you.
- A change to `custom_data` forces Terraform to **replace** the VM.
- The mount is an OS concern that the app's systemd unit depends on
  (`RequiresMountsFor=/data`), so it belongs with the unit.

The disk's LUN is the one fact that crosses the boundary, and Terraform passes it to Ansible
through the generated inventory.

### Idempotency

The playbook was idempotent from its first version: the second run showed `changed=0`,
both against a local Ubuntu 24.04 test container and on Azure. While testing in the container
I did hit one *failure*, but it was not an idempotency problem. `lineinfile`'s
`validate: sshd -t` failed because `/run/sshd` did not exist (the container ran no sshd), so I
added a `file` task ensuring the directory exists.

**The module that would most easily have broken idempotency is `ansible.builtin.pip`.** It is
idempotent only because `requirements.txt` pins `flask==3.1.0`. With an unpinned `flask`, or
`state: latest`, the module would report `changed` whenever PyPI published a new release. A
second run could then differ from the first: changed, a restart, possibly a broken app. The
same applies to `apt` with `state: latest` or `update_cache` without `cache_valid_time`. I
used `state: present` with `cache_valid_time: 3600`, so a second run within the hour does
not even refresh the cache. (The other obvious breaker, the Session 10 `shell: echo >> log`,
is not used here at all.)

### State

`terraform.tfstate` is Terraform's record of **what it created and what it last saw**. For
each of the 13 resources it holds the Azure resource ID, every attribute as read back from
Azure, and the dependencies between them. That includes values that exist nowhere in the
`.tf` files: the public IP `9.205.152.248`, the NIC's private IP, the VM's ID, the disk's ID
and the FQDN.

**Why it matters.** `plan` is a three-way comparison between the code, the state and reality.
Without the state, Terraform cannot know that `vm-cc-a3-tinadallal` is *its* VM. A new
`apply` would try to create everything again and fail with "a resource with the ID … already
exists". `destroy` would know of nothing to delete, leaving 13 billed resources behind. The
state also holds sensitive values in plain text (for other resources: database passwords,
storage keys). That is why `*.tfstate` is in `.gitignore` and was never committed.

**Two people running `apply` at the same time from different machines**, each with a local
state, means two independent records of one subscription. Each `plan` is computed against a
snapshot that the other is about to invalidate. Person A adds a rule while person B changes
the VM size. B's plan does not know about A's rule, so B's next apply will want to delete it.
Both may try to create the same resource and one fails half-way with "already exists". The
two state files then diverge from reality and from each other, and a later `destroy` from
either machine leaves orphans. The fix is a **remote backend with locking**: the `azurerm`
backend stores the state in a blob container and takes a blob **lease** during
`plan`/`apply`, so the second person gets "Error acquiring the state lock" instead of
corrupting anything. In a team, applies should also go through one CI pipeline rather than
laptops.

## Hygiene

- Never committed: `terraform.tfstate*`, `.terraform/`, `tfplan`, `*.tfvars`, the generated
  `inventory.ini`, and any private key (see `.gitignore`). `git log --all -- '*.tfstate'` is
  empty.
- `terraform fmt -check` and `terraform validate` pass. `ansible-playbook --syntax-check`
  passes ([`evidence/9-static-checks.txt`](evidence/9-static-checks.txt)).
- No region, size or username is hardcoded in a resource. The VM admin user, the app's
  service account and the greeting are all variables.

## AI use

I used Claude (Anthropic) through Claude Code as an assistant.
It helped write the Terraform and Ansible code, ran the apply/destroy/playbook cycle with me, and helped give me structure for this README. 
I checked the resources and tasks with Claude's help. All the evidence is real output from my own subscription, captured on 13 Dec 2026.
A final audit/fix pass of README and evidence consistency was done with an AI coding agent (Claude Code) on 14 Dec 2026.

## Sources

- Course labs (IE Cloud Computing repository): `session-10/starter` (playbook structure) and `session-11/starter` (Terraform
  baseline: provider block, VM resource).
- Terraform `azurerm` provider docs: [`azurerm_managed_disk`](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/managed_disk),
  [`azurerm_virtual_machine_data_disk_attachment`](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/virtual_machine_data_disk_attachment),
  [`azurerm_public_ip.domain_name_label`](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/public_ip);
  [`azurerm` backend (state locking)](https://developer.hashicorp.com/terraform/language/backend/azurerm).
- Ansible docs: [`community.general.filesystem`](https://docs.ansible.com/ansible/latest/collections/community/general/filesystem_module.html),
  [`ansible.posix.mount`](https://docs.ansible.com/ansible/latest/collections/ansible/posix/mount_module.html),
  [`ansible.builtin.pip`](https://docs.ansible.com/ansible/latest/collections/ansible/builtin/pip_module.html).
- Microsoft Learn: [*Azure VM data disk device paths*](https://learn.microsoft.com/en-us/troubleshoot/azure/virtual-machines/linux/troubleshoot-device-names-problems) (`/dev/disk/azure/...`).
