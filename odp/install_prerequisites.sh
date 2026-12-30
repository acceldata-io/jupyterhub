#!/usr/bin/env bash
# Install prerequisites for JupyterHub environment
# Run this script as root
# Supported OS: RHEL 8+, Rocky 8+, Ubuntu 20.04/22.04
set -euo pipefail

write_with_border() {
  local message
  local border

  message="$1"
  border=$(printf "%*s" "${#message}" "" | tr ' ' '=')

  echo "$border"
  echo "$message"
  echo "$border"
}

write_with_border "Installing Prerequisites"

# Detect OS
if [ -f /etc/os-release ]; then
  . /etc/os-release
else
  echo "ERROR: Unable to detect OS." >&2
  exit 1
fi

# Normalize into lower case
ID=${ID,,}

case "${ID}" in
rhel | rocky | almalinux | centos | fedora)
  echo "Detected ${ID} - using yum/dnf..."

  echo "Installing libcurl-devel..."
  sudo yum install -y --nobest libcurl-devel

  # --nobest: the base repos can carry a newer gcc than the matching
  # libgcc/libgomp/libstdc++, which makes dnf fail on an unsatisfiable
  # "best candidate" even though the installed toolchain is adequate.
  echo "Installing build tools..."
  sudo yum install -y --nobest gcc gcc-c++ make automake autoconf libtool kernel-devel patch
  ;;
ubuntu | debian)
  echo "Detected ${ID} - using apt..."

  echo "Updating package lists..."
  sudo apt update -y

  echo "Installing libcurl-dev..."
  sudo apt install -y libcurl4-openssl-dev

  echo "Installing build tools..."
  sudo apt install -y build-essential make automake autoconf libtool patch
  ;;
*)
  echo "WARNING: Unknown OS '${ID}' - skipping prerequisites installation." >&2
  echo "You may need to manually install: libcurl-dev, gcc, make, automake, autoconf, libtool, patch" >&2
  ;;
esac

write_with_border "Prerequisites installation complete!"
