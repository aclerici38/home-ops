# Talos

Machine configs are never committed: `talosctl gen config` regenerates each one
from the secrets bundle (`talos-<cluster name>` in the 1Password Private vault) and
[patches](https://docs.siderolabs.com/talos/latest/configure-your-talos-cluster/system-configuration/patching).

| Path                                 | Contents                                             |
| ------------------------------------ | ---------------------------------------------------- |
| `<cluster>/.env`                     | Versions, platform and SANs, on top of `globals.env` |
| `<cluster>/schematics/<node>.yaml`   | Image Factory schematic: extensions and kernel args  |
| `<cluster>/nodes/<role>/<node>.yaml` | Node patch; the path sets its hostname and role      |

Patches apply in this order, alphabetically within a directory, later ones winning:

1. `global/*.yaml`
2. `<cluster>/patches/global/*.yaml`
3. `global/<role>/*.yaml`
4. `<cluster>/patches/<role>/*.yaml`
5. `<cluster>/nodes/<role>/<node>.yaml`

`${VAR}` in a patch value comes from the environment; an unset one fails the render.
Cloud's WireGuard keys come from 1Password too: `cloud-wireguard` in Private and
`wg-psk-cloud` in the router's item.

`TALOS_VERSION` also picks the config format and defaults, so a minor bump can
fail validation until patches are migrated, and its diff shows what is new. Apply
only after every node runs the new version: older ones can't read newer formats.

## Tasks

| Task                             | Does                                           |
| -------------------------------- | ---------------------------------------------- |
| `talos:login <cluster>`          | Log in with Pocket ID for 12 hours             |
| `talos:gen <cluster>`            | Write an admin talosconfig from 1Password      |
| `talos:render <cluster> <node>`  | Print a node's config, secrets included        |
| `talos:validate`                 | Validate every node with throwaway secrets     |
| `talos:diff [ref]`               | Diff every rendered config against a git ref   |
| `talos:apply <cluster> [node]`   | Diff against the live node, prompt, then apply |
| `talos:upgrade <cluster> [node]` | Roll out a Talos version or schematic change   |
| `talos:rotate <cluster> <step>`  | Replace every key in the secrets bundle        |

`talos:login` and `talos:gen` write the same file, so the other tasks work with either.
Admin logins for emergencies are in [RECOVERY.md](../RECOVERY.md).

To add a node, create its node patch and schematic, set `<NODE>_IP` in the env,
then run `talos:apply <cluster> <node> --insecure`.

## Rotating the secrets bundle

`trust` and `swap` add the patches in `rotate/`, so nodes accept the old and the
new keys. To back out before `finish`, run `trust`: it issues with the old keys again.
Don't run a plain `talos:apply` between `trust` and `finish`: it uses the old bundle
alone, so Secrets written since the swap become unreadable. Don't run `talos:login`
either: it trusts only one of the two CAs.

1. `talos:rotate <cluster> new` stores the new bundle as `talos-<cluster name>-next`.
2. `talos:rotate <cluster> trust`. Skipping it cuts the API servers off from etcd.
3. Restart every pod, one node at a time, by draining or rebooting: many only load the
   cluster CA when they start.
4. `talos:rotate <cluster> swap`, then wait 90 minutes, so pods get tokens signed with the
   new key.
5. `talos:rotate <cluster> finish` re-encrypts Secrets, promotes the new bundle and
   drops the old keys.
