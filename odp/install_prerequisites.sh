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
  OS_ID="${ID}"
else
  echo "ERROR: Unable to detect OS." >&2
  exit 1
fi

if grep -si "rhel" <<<"$ID_LIKE"; then
  echo "Detected ${OS_ID} - using yum/dnf..."

  echo "Installing libcurl-devel..."
  sudo dnf install -y --nobest libcurl-devel

  # --nobest: the base repos can carry a newer gcc than the matching
  # libgcc/libgomp/libstdc++, which makes dnf fail on an unsatisfiable
  # "best candidate" even though the installed toolchain is adequate.
  echo "Installing build tools..."
  sudo dnf install -y --nobest gcc gcc-c++ make automake autoconf libtool kernel-devel patch
elif grep -si "ubuntu" <<<"$ID_LIKE"; then
  echo "Detected ${OS_ID} - using apt..."

  echo "Updating package lists..."
  sudo apt update -y

  echo "Installing libcurl-dev..."
  sudo apt install -y libcurl4-openssl-dev

  echo "Installing build tools..."
  sudo apt install -y build-essential make automake autoconf libtool patch
else
  echo "WARNING: Unknown OS '${OS_ID}' - skipping prerequisites installation." >&2
  echo "You may need to manually install: libcurl-dev, gcc, make, automake, autoconf, libtool, patch" >&2
fi

write_with_border "Prerequisites installation complete!"
