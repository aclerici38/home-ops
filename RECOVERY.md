# Recovery access

Daily logins go through Pocket ID. Use these when it, or something it depends on, is down.
They need this repo, `mise install`, and either 1Password or files already on the machine.

## home

From a trusted VLAN or an admin WireGuard peer. WireGuard goes through the cloud server, so
it is down whenever that is. The admin login lasts 8 hours; run this again for a new one.

```fish
mise run kube:talos home
kubectl --context admin@dormammu get nodes
```

For `talosctl`:

```fish
set -x TALOSCONFIG $PWD/talos/home/clusterconfig/talosconfig
talosctl -n 10.0.30.25 services
```

`mise run talos:login home` replaces that file with a 12-hour Pocket ID login. Until it
expires, it can also fetch an admin login without 1Password. If bonds is down, use cain
(`10.0.30.18`) or posey (`10.0.30.28`):

```fish
talosctl -n 10.0.30.25 kubeconfig --force
```

## cloud

The Talos and Kubernetes APIs are only reachable through the router's tunnel to the VPS, so
from a trusted VLAN or an admin WireGuard peer. Away from home, that needs the VPS too.

```fish
mise run talos:gen cloud
set -x TALOSCONFIG $PWD/talos/cloud/clusterconfig/talosconfig
talosctl -n 10.38.0.5 dmesg

mise run kube:talos cloud
kubectl --context admin@cloud --server https://10.38.0.5:6443 get nodes
```

If the tunnel is down, allow TCP 50000 to the VPS in the Oracle console's firewall rules, and
remove the rule afterwards. Over IPv6, this works even when the node has lost its IPv4:

```fish
set v6 2603:c024:c01e:3c40:0:ed89:a4b3:3d24
talosctl -e $v6 -n $v6 dmesg
```

Try network changes with `mise run talos:apply cloud --mode try`, which reverts by itself.

## raphael and the router

Both accept the admin SSH key in 1Password (`homelab-admin-ssh`):

```fish
mise run ssh:admin 192.168.71.193
mise run ssh:admin 10.0.20.1
```

On raphael, use `sudo k3s kubectl`. `mise run kube:raphael` needs a Pocket ID SSH login.

## During a secrets rotation

Between `talos:rotate <cluster> trust` and `finish`, don't run `talos:gen`, `talos:login` or `kube:talos`
as above: they read the old bundle. Use the existing talosconfig. If it is lost and every
node has been swapped, read the new bundle instead:

```fish
env TALOS_SECRETS=(op document get talos-dormammu-next --vault Private | string collect) mise run kube:talos home
```
