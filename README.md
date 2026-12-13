# vantage_agents

An Ansible role that installs the Vantage agents on a Slurm node and connects it to a Vantage cluster:

- **cluster-presence-agent** reports once a minute that this cluster is alive, which is what makes it show as Connected in Vantage. It is installed last.
- **slurm-accounts-reconciler** keeps Slurm users and accounts in step with the LDAP directory of your Vantage organization.
- **vref-agent** watches job state on the cluster and reports it to vref-api. It runs as a systemd timer (every 10 seconds), makes only outbound calls, and holds no database credential.

The Vantage Compute `v8x` tool applies this role, together with `vantage_tunnel`, when it deploys the `slurm-single-qemu` application. You can apply the same role to your own nodes.

## Install

```bash
ansible-galaxy role install vantagecompute.vantage_agents
```

Pin an exact version in production: `ansible-galaxy role install vantagecompute.vantage_agents,X.Y.Z`. A version is a git tag of this repository.

Full documentation is at https://docs.vantagecompute.ai/developer/ansible-vantage-agents/ and its source is in `docusaurus/`.

## What this role does not do

It does not install Slurm, MariaDB, InfluxDB or SSSD. The node must already run Slurm with slurmrestd and a JWT signing key at `/etc/slurm/jwt_hs256.key`, as the Vantage image does. The role checks this first and stops with a clear message when something is missing. It does not install the tunnel or the auth proxy; that is the `vantage_tunnel` role.

## Requirements

- Ubuntu 26.04 on x86_64. Other platforms are not supported yet.
- Ansible 2.16 or newer on the control machine, and `become: true` on the play.
- A Vantage cluster and its Keycloak client credentials. The client ID is the cluster ID.
- Outbound HTTPS from the node to the artifact CDN, the Keycloak realm and vref-api.
- A Slurm whose `slurm` user (`vantage_agents_slurm_user`, the user slurmctld runs as) sees every user's jobs, which it does unless that variable names another user. vref-agent reads jobs as that user.

## Terms

- **slurmrestd** is Slurm's REST API service. The agents talk to Slurm through it.
- **Keycloak and OIDC**: Keycloak is the sign-in service Vantage uses, and OIDC is the protocol it speaks. The cluster signs in with a client ID and secret and receives a short-lived token.
- **JWT signing key**: the key Slurm uses to sign and check the login tokens it hands out.
- **LDAP** is the user directory of your organization. The reconciler copies its users and groups into Slurm accounts.
- **Accounting operator**: a Slurm user allowed to see all jobs in the accounting database. `PrivateData=jobs` is the Slurm setting that hides jobs from other users.
- **systemd timer and path unit**: systemd features that start a service on a schedule (timer) or when a file appears (path unit).
- **systemd-setup**: a command each Vantage binary has that installs itself as a systemd service (its own user, directories and unit file).
- **ansible-vault**: Ansible's tool for keeping secrets encrypted in a file. `no_log` is the task setting that keeps a secret out of Ansible's output.
- **Presence agent**: a small program that tells Vantage this cluster is alive. A cluster with no presence agent shows as Not Connected.
- **OnCalendar** is a systemd schedule expression, such as `daily` or `*-*-* 03:00:00`.

## Variables

Required (the role fails when one is empty):

| Variable | Meaning |
| --- | --- |
| `vantage_agents_client_id` | The cluster's Keycloak client ID, which is the cluster ID. |
| `vantage_agents_client_secret` | The client secret. Keep it in `ansible-vault`. |
| `vantage_agents_oidc_base_url` | Keycloak base URL without `/realms/vantage`, for example `https://auth.vantagecompute.ai`. |
| `vantage_agents_ldap_url` | LDAP URL of your organization. |
| `vantage_agents_ldap_organization_id` | Your organization ID. |
| `vantage_agents_ldap_bind_password` | The LDAP bind password. Keep it in `ansible-vault`. |
| `vantage_agents_vref_api_url` | The base URL of vref-api, with no `/vref` path, for example `https://apis.vantagecompute.ai`. vref-agent adds `/vref` to every route itself. |
| `vantage_agents_api_base_url` | The base URL of the Vantage API the presence agent reports to, for example `https://apis.vantagecompute.ai`. |

Optional:

| Variable | Default | Meaning |
| --- | --- | --- |
| `vantage_agents_artifacts_url` | `https://vantage-artifacts.vantagecompute.ai` | Where the binaries are downloaded from. |
| `vantage_agents_release_track` | `0.1` | The release line, `MAJOR.MINOR`, each binary follows: the newest release on it. A `0.2` release never reaches a cluster on `0.1`. |
| `vantage_agents_reconciler_version` | the release track | Reconciler version. Pin it in production. |
| `vantage_agents_vref_agent_version` | the release track | vref-agent version. Pin it in production. |
| `vantage_agents_presence_agent_version` | the release track | Presence agent version. Pin it in production. |
| `vantage_agents_slurmrestd_url` | `http://127.0.0.1:6820` | The cluster's slurmrestd. With vref-agent installed: `https`, or `http` on the host's loopback address. |
| `vantage_agents_slurmrestd_tls_ca_file` | empty | Path on the host of a PEM bundle to verify an `https` slurmrestd with, for a cluster whose Slurm TLS chains to its own authority. |
| `vantage_agents_slurm_user` | `slurm` | The user slurmctld runs as. Both agents sign their Slurm tokens for it. Not `root`. |
| `vantage_agents_vref_container_engine` | empty | `pyxis` or `apptainer`; leave empty when the cluster runs neither. |

## Example

```yaml
- hosts: slurm_head
  become: true
  vars:
    vantage_agents_client_id: my-cluster
    vantage_agents_client_secret: "{{ vault_vantage_client_secret }}"
    vantage_agents_oidc_base_url: https://auth.vantagecompute.ai
    vantage_agents_ldap_url: ldaps://ldap.vantagecompute.ai
    vantage_agents_ldap_organization_id: "{{ vault_vantage_org_id }}"
    vantage_agents_ldap_bind_password: "{{ vault_vantage_ldap_password }}"
    vantage_agents_vref_api_url: https://apis.vantagecompute.ai
    vantage_agents_api_base_url: https://apis.vantagecompute.ai
    vantage_agents_reconciler_version: "X.Y.Z"
    vantage_agents_vref_agent_version: "X.Y.Z"
  roles:
    - vantagecompute.vantage_agents
```

## How it works

For each binary the role gets a Keycloak token with the cluster's credentials, downloads the binary and its `.sha256` file from the artifact CDN, and checks the checksum. When `/usr/bin` holds a different build it runs the binary's own `systemd-setup` command, which creates the service user, directories and unit. The role then writes the root-only (`0600`) settings files and starts the services. A second run changes nothing. Upgrading means changing the version variable and running again.

The role records what it installed, one line per binary (name, requested version, sha256), in `/etc/vantage/artifacts.lock`, the same file and format `v8x` writes.

The checksum comes from the same CDN as the binary, so it catches a damaged download, not a compromised CDN. Tasks that handle secrets use `no_log`.

vref-agent reads Slurm the way the reconciler does: the role gives it its own copy of the Slurm JWT signing key, and it signs its own short-lived tokens for the Slurm user, so nothing mints or refreshes a token for it. Slurm wants its key readable by its own user alone, so each agent signs with a copy, and a path unit (`vantage-agents-jwt-key-sync.path`) refreshes both copies whenever Slurm's key changes; it never creates a copy, so an agent that was not set up to sign is never handed the key. Signing needs a vref-agent release that reads `VREF_AGENT_SLURM_TOKEN_KEY_FILE`: before it changes anything, and whether or not the binary is being replaced, the role asks the build, and on an older one it fails with a clear message and leaves the host's settings, token and token timer as they were. A host installed by an earlier release of this role has its `vref-agent-slurm-token` timer, script and token file removed. The slurmctld wake-up hook is not wired: that means editing `slurm.conf`, which belongs to whoever owns your Slurm configuration. The vref repository's agent runbook (`docusaurus/docs/runbooks/agent-systemd-setup.md`) explains how to wire it.

## Leaving a component out

`vref-agent` and the presence agent carry the Ansible tags `vref_agent` and `presence_agent`. Run with `--skip-tags vref_agent` to leave `vref-agent` out.

Releases from 0.1.5 include the on-cluster agent and its `systemd-setup` command. The older 0.1.3 build is the cloud-side agent and has none, so the role stops with a clear message when it reaches that step.

## Testing and releasing

`just release X.Y.Z` tags a release from an up-to-date `main` and pushes the tag; CI then publishes that version to Ansible Galaxy and deploys the documentation.

`just lint` runs ansible-lint. `just test <inventory>` runs the role twice against a throwaway Ubuntu 26.04 host that you point it at, with a stub token endpoint and artifact server, and checks that the second run changes nothing. It proves the Ansible logic only. It does not prove the real binaries, the real `systemd-setup`, or that a cluster shows up in Vantage; for that, apply the role to a host from the Vantage image with a real cluster.

## License

GPL-3.0-or-later. See `LICENSE`.

## Optional LDAP Grafana reconciler

On a dedicated monitoring host, use the role entry point below. It skips the
Slurm prerequisites and installs just the reconciler. On a Slurm node the
normal role also runs these tasks when the mode is set. Leaving the mode
empty preserves existing installations.

```yaml
- hosts: monitoring
  become: true
  tasks:
    - name: Review Grafana reconciliation
      ansible.builtin.include_role:
        name: vantagecompute.vantage_agents
        tasks_from: grafana_reconciler
      vars:
        vantage_agents_grafana_reconciler_mode: plan
        vantage_agents_grafana_url: https://grafana.example.org
        vantage_agents_grafana_token_file: /root/grafana-admin-token
        vantage_agents_grafana_dashboard_dir: /srv/vantage-grafana-reconciler/dashboards
```

Supply the usual client ID, client secret, OIDC base URL and LDAP variables
through inventory or Vault. The role uses the organization's SSSD binder
and requires LDAPS. Provide an existing Grafana organization Admin service
account token file on the remote host and an inventory readable by the
dynamic service user. Place [inventory.yaml and its dashboard JSON files](https://github.com/vantagecompute/vantage-grafana-reconciler/tree/main/examples/dashboards)
in the configured directory. Review the complete catalog. Go may delete
managed dashboards omitted from it.

`plan` stops any role-managed Go writer and prints a read-only comparison.
Disable other writers before setting `apply`. Only one host should reconcile
an organization. Reapply the role to pick up rotated credentials. Set
`vantage_agents_grafana_reconciler_prune: true` only after verifying child
cluster visibility, teams and memberships. The pinned binary defaults to
0.1.1 and can be changed with `vantage_agents_grafana_reconciler_version`.
Use mode `"off"` to stop and disable the unit and remove its credential copies
before restoring the previous writer.
