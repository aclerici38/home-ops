# Talos

Machine configs are never committed: `talosctl gen config` regenerates each one
from the secrets bundle and
[patches](https://docs.siderolabs.com/talos/latest/configure-your-talos-cluster/system-configuration/patching).

| Path                                 | Contents                                             |
| ------------------------------------ | ---------------------------------------------------- |
| `<cluster>/.env`                     | Versions, platform and SANs, on top of `globals.env` |
| `<cluster>/talsecret.sops.yaml`      | `talosctl gen secrets` bundle                        |
| `<cluster>/schematics/<node>.yaml`   | Image Factory schematic: extensions and kernel args  |
| `<cluster>/nodes/<role>/<node>.yaml` | Node patch; the path sets its hostname and role      |

Patches apply in this order, alphabetically within a directory, later ones winning:

1. `global/*.yaml`
2. `<cluster>/patches/global/*.yaml`
3. `global/<role>/*.yaml`
4. `<cluster>/patches/<role>/*.yaml`
5. `<cluster>/nodes/<role>/<node>.yaml`

`${VAR}` in a patch value comes from the environment; an unset one fails the render.

`TALOS_VERSION` also picks the config format and defaults, so a minor bump can
fail validation until patches are migrated, and its diff shows what is new. Apply
only after every node runs the new version: older ones can't read newer formats.

## Tasks

| Task                             | Does                                           |
| -------------------------------- | ---------------------------------------------- |
| `talos:gen <cluster>`            | Write the cluster's talosconfig                |
| `talos:render <cluster> <node>`  | Print a node's config, secrets included        |
| `talos:validate`                 | Validate every node with throwaway secrets     |
| `talos:diff [ref]`               | Diff every rendered config against a git ref   |
| `talos:apply <cluster> [node]`   | Diff against the live node, prompt, then apply |
| `talos:upgrade <cluster> [node]` | Roll out a Talos version or schematic change   |

To add a node, create its node patch and schematic, set `<NODE>_IP` in the env,
then run `talos:apply <cluster> <node> --insecure`.
