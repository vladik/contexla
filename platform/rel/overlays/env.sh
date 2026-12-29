#!/bin/sh
# Load Contexla persistent configuration before the release starts.
# Override the config file path by setting CONTEXLA_CONFIG_FILE before calling this script.
# Uses RELEASE_NODE to namespace config per installation on the same machine.
_node="${RELEASE_NODE:-contexla@127.0.0.1}"
_node_name="${_node%%@*}"
CONTEXLA_CONFIG="${CONTEXLA_CONFIG_FILE:-/etc/contexla/${_node_name}/.env.contexla}"
if [ -f "$CONTEXLA_CONFIG" ]; then
  while IFS='=' read -r key value; do
    case "$key" in
      ''|\#*) continue ;;
      *) export "$key=$value" ;;
    esac
  done < "$CONTEXLA_CONFIG"
fi
