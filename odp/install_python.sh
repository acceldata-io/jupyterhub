#!/usr/bin/env bash

set -euo pipefail

PYTHON_MAJOR_MINOR="${PYTHON_MAJOR_MINOR:-3.11}"

detect_os() {
  if [ -f /etc/os-release ]; then
    . /etc/os-release
  else
    echo >&2 "ERROR: Unable to detect OS."
    exit 1
  fi

  echo "Detected OS: ${ID} ${VERSION_ID}"
}

install_pip() {
  if ! "python$PYTHON_MAJOR_MINOR" -m pip --version >&2; then
    echo "Pip not installed, attempting to install it..."
    curl -sS https://bootstrap.pypa.io/get-pip.py | "python${PYTHON_MAJOR_MINOR}"
  fi
}

check_python() {
  if command -v "python${PYTHON_MAJOR_MINOR}" &>/dev/null; then
    INSTALLED_PY_VERSION=$("python$PYTHON_MAJOR_MINOR" --version 2>&1 | awk '{print $2}')
    echo "Found Python $INSTALLED_PY_VERSION"

    install_pip
    check_venv
    if "python$PYTHON_MAJOR_MINOR" -m venv --help &>/dev/null; then
      echo "Python $PYTHON_MAJOR_MINOR already installed with working venv module."
      return 0
    else
      echo >&2 "Python exists, but the venv module is broken. A reinstall is needed."
      return 1
    fi
  fi
  return 1
}

install_python_rhel() {
  echo "Installing Python ${PYTHON_MAJOR_MINOR} on ${ID} ${VERSION_ID}..."

  # RHEL 10 dropped versioned AppStream Packages, so you can't necessarily just install python3.11-*, python3.13*, etc
  if [ "$(cut -d. -f1 <<<"$VERSION_ID")" -ge 10 ]; then
    printf >&2 "Since this is running for RHEL 10 or later, ignoring the selected Python version\n"
    sudo dnf install python3 python3-devel python3-pip
  else
    sudo dnf install -y "python$PYTHON_MAJOR_MINOR" "python${PYTHON_MAJOR_MINOR}-devel" "python${PYTHON_MAJOR_MINOR}-pip"
  fi
  install_pip
}

check_venv() {
  if ! "python$PYTHON_MAJOR_MINOR" -m venv --help &>/dev/null; then
    if grep -siE "debian|ubuntu" <<<"$ID_LIKE"; then
      install_python_ubuntu
    elif grep -si "rhel" <<<"$ID_LIKE"; then
      install_python_rhel
    else
      echo >&2 "Unsupported OS $ID"
      exit 1
    fi
  fi
}

install_python_ubuntu() {
  sudo apt update -y
  sudo apt install -y software-properties-common

  echo "Adding deadsnakes PPA"
  sudo add-apt-repository -y ppa:deadsnakes/ppa
  sudo apt update -y

  echo "Installing python${PYTHON_MAJOR_MINOR}"

  sudo apt install -y "python${PYTHON_MAJOR_MINOR}" "python${PYTHON_MAJOR_MINOR}-venv" "python${PYTHON_MAJOR_MINOR}-dev"
  sudo apt install "python${PYTHON_MAJOR_MINOR}-distutils" || true

  install_pip
  echo "Finished installing Python${PYTHON_MAJOR_MINOR}"
}

detect_os

if grep -siE "ubuntu|debian" <<<"$ID_LIKE"; then
  install_python_ubuntu
fi

if check_python; then
  echo "Python ${PYTHON_MAJOR_MINOR} already installed and working"
elif grep -si "rhel" <<<"$ID_LIKE"; then
  install_python_rhel
elif grep -siE "debian|ubuntu" <<<"$ID_LIKE"; then
  install_python_ubuntu
else
  printf >&2 "ERROR: OS %s not supported\n" "$ID"
  exit 1
fi

# Now that we know python is installed, let's try this again
check_python
