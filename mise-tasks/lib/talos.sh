# shellcheck shell=bash
# Sourced by the talos tasks, not a task itself. Layout: talos/README.md
# inherit_errexit: a failed step inside "$(render ...)" must not yield a partial config
shopt -s inherit_errexit nullglob

# Enters <talos dir>/<cluster> and loads its settings
load_cluster() {
  cd "$1" || return
  set -a
  # shellcheck disable=SC1091
  source ../../globals.env
  # shellcheck disable=SC1091
  source .env
  set +a
  export TALOSCONFIG="$PWD/clusterconfig/talosconfig"
}

require_talosconfig() {
  [[ -f "$TALOSCONFIG" ]] && return
  echo "ERROR: $TALOSCONFIG missing. Run 'mise run talos:gen $usage_cluster' (or talos:login) first." >&2
  return 1
}

nodes() {
  basename -s .yaml nodes/*/*.yaml
}

node_ip() {
  local var="${1^^}_IP"
  echo "${!var:?}"
}

# Points the current talosconfig at the cluster's control planes
set_endpoints() {
  for node in $(basename -s .yaml nodes/controlplane/*.yaml); do node_ip "$node"; done | xargs talosctl config endpoint
}

installer_image() {
  local id
  id="$(curl -fsS --retry 3 --data-binary "@schematics/$1.yaml" https://factory.talos.dev/schematics | jq -er .id)"
  echo "factory.talos.dev/$TALOS_PLATFORM-installer/$id:$TALOS_VERSION"
}

# Prints a secrets bundle from 1Password
bundle() { # <title>
  op document get "$1" --vault Private
}

# Stands in for 1Password when only checking configs
throwaway_secrets() {
  TALOS_SECRETS="$(talosctl gen secrets --output-file -)" || return
  CLOUD_WG_PRIVATE_KEY="$(openssl rand -base64 32)" || return
  CLOUD_WG_PSK="$(openssl rand -base64 32)" || return
  export TALOS_SECRETS CLOUD_WG_PRIVATE_KEY CLOUD_WG_PSK
}

gen_config() {
  local secrets client
  # Asked for a newer minor than its own, talosctl silently generates the older config
  client="$(talosctl version --client --short | sed -n 's/^Talos v1\.\([0-9]*\).*/\1/p')"
  ((client >= $(cut -d. -f2 <<< "$TALOS_VERSION"))) || {
    echo "ERROR: talosctl 1.$client is older than Talos $TALOS_VERSION; bump it in .mise.toml" >&2
    return 1
  }
  secrets="${TALOS_SECRETS:-$(bundle "talos-$CLUSTER_NAME")}"
  talosctl gen config "$CLUSTER_NAME" "$CLUSTER_ENDPOINT_URL" \
    --with-secrets /dev/stdin --talos-version "$TALOS_VERSION" "$@" <<< "$secrets"
}

# Prints a node's machine config, failing if it is invalid
render() {
  local node="$1" files role flag image config file mode=cloud patches=()
  files=(nodes/*/"$node.yaml")
  [[ ${#files[@]} -eq 1 ]] || {
    echo "ERROR: no node '$node' in $PWD/nodes" >&2
    return 1
  }
  role="$(basename "$(dirname "${files[0]}")")"
  if [[ "$CLUSTER_NAME" == cloud && -z "${CLOUD_WG_PRIVATE_KEY:-}" ]]; then
    CLOUD_WG_PRIVATE_KEY="$(op read op://Private/cloud-wireguard/private-key)" || return
    CLOUD_WG_PSK="$(op read op://router/router/wg-psk-cloud)" || return
    export CLOUD_WG_PRIVATE_KEY CLOUD_WG_PSK
  fi
  image="$(installer_image "$node")"
  # Not plain --config-patch: gen config also builds the other role, where role patches can fail
  flag="--config-patch-${role/controlplane/control-plane}"

  patches+=("$flag" "{apiVersion: v1alpha1, kind: HostnameConfig, auto: 'off', hostname: $node}")
  patches+=("$flag" "{apiVersion: v1alpha1, kind: UnattendedInstallConfig, installer: {image: '$image'}}")
  files=(../global/*.yaml patches/global/*.yaml ../global/"$role"/*.yaml patches/"$role"/*.yaml "${files[0]}")
  # Set by talos:rotate, along with the values these need
  if [[ "${TALOS_ROTATING:-false}" == true ]]; then files+=("../rotate/$role.yaml"); fi
  for file in "${files[@]}"; do
    # yq rather than envsubst, which would also eat the key in `$patch: delete`
    patches+=("$flag" "$(yq '(.. | select(tag == "!!str" and test("\$\{"))) |= envsubst(nu)' "$file")")
  done

  config="$(gen_config --kubernetes-version "${KUBE_VERSION#v}" --additional-sans "$TALOS_SANS" \
    --install-disk "" --with-docs=false --with-examples=false \
    --output-types "$role" --output - "${patches[@]}")"
  [[ "$TALOS_PLATFORM" == metal ]] && mode=metal
  echo "$config"
  talosctl validate --strict --mode "$mode" --config /dev/stdin <<< "$config" >&2
}
