#!/bin/sh
# Load Contexla persistent configuration before the release starts.
# Override the config file path by setting CONTEXLA_CONFIG_FILE before calling this script.
CONTEXLA_CONFIG="${CONTEXLA_CONFIG_FILE:-/etc/contexla/.env.contexla}"
if [ -f "$CONTEXLA_CONFIG" ]; then
  while IFS='=' read -r key value; do
    case "$key" in
      ''|\#*) continue ;;
      *) export "$key=$value" ;;
    esac
  done < "$CONTEXLA_CONFIG"
fi
