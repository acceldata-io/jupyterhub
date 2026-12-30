#!/usr/bin/env bash

set -eo pipefail

write_with_border() {
  local message
  local border

  message="$1"
  border=$(printf "%*s" "${#message}" "" | tr ' ' '=')

  echo "$border"
  echo "$message"
  echo "$border"
}

PYTHON="{$PYTHON:-}"
PYTHON_VER="{$PYTHON_VER:-}"

while getopts ":p:h" opt; do
  case "$opt" in
  p)
    PYTHON="$OPTARG"
    ;;
  h)
    echo "You can provide -p (Python version) in the format python3.MINORVERSION. Example: -p python3.11"
    echo "Otherwise, you must define the PYTHON_VER environment variable"
    exit 0
    ;;
  \?)
    echo "Invalid option: -$OPTARG" >&2
    exit 1
    ;;
  :)
    echo "Option -$OPTARG requires an argument" >&2
    exit 1
    ;;
  esac

done

# Get script directory for resolving relative paths
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# =============================================================================
# VERSION CONFIGURATION
# =============================================================================
# This does seem to be passed by bigtop
if [ -z "$PYTHON" ] && [ -n "$PYTHON_VER" ]; then
  PYTHON="$PYTHON_VER"
fi

if [ -z "$PYTHON" ]; then
  echo >&2 "\$PYTHON variable not defined. Cannot continue"
  exit 1
fi
# Set after handling the above so the script doesn't fail right away
set -u

# NOTE: JUPYTERHUB_VERSION is used only for tarball naming convention.
# Grab the actual version from pyproject.toml (source of truth)
JUPYTERHUB_VERSION=$(grep -m 1 "^[[:space:]]*version[[:space:]]*" "${SCRIPT_DIR}/../pyproject.toml" | cut -d '"' -f2)

# Read ODP version from VERSION file
VERSION_FILE="${SCRIPT_DIR}/VERSION"
if [ ! -f "${VERSION_FILE}" ]; then
  echo "ERROR: VERSION file not found at ${VERSION_FILE}" >&2
  exit 1
fi

ODP_VERSION=$(tr -d '[:space:]' <"${VERSION_FILE}")
if [ -z "${ODP_VERSION}" ]; then
  echo "ERROR: could not read ODP version from ${VERSION_FILE}" >&2
  exit 1
fi

# Combined version: upstream.odp (e.g., 5.2.1.3.2.3.5-3)
COMBINED_VERSION="${JUPYTERHUB_VERSION}.${ODP_VERSION}"

# Transform for tarball naming: dots and hyphens to underscores
COMBINED_VERSION_UNDERSCORE="${COMBINED_VERSION//./_}"
COMBINED_VERSION_UNDERSCORE="${COMBINED_VERSION_UNDERSCORE//-/_}"

TARBALL_NAME="jupyterhub_environment_${COMBINED_VERSION_UNDERSCORE}.tar.gz"

echo "Building JupyterHub environment tarball"
printf "\tJupyterHub Version: %s\n" "${JUPYTERHUB_VERSION}"
printf "\tODP Version: %s\n" "${ODP_VERSION}"
printf "\tCombined Version: %s\n" "${COMBINED_VERSION}"
printf "\tTarball Name: %s\n\n" "${TARBALL_NAME}"

# =============================================================================
# BUILD PROCESS
# =============================================================================
declare OS_RELEASE
if [ -f /etc/os-release ]; then
  OS_RELEASE="/etc/os-release"
elif [ -f "/usr/lib/os-release" ]; then
  OS_RELEASE="/usr/lib/os-release"
else
  echo "Unsupported OS '$(uname -s)'. " >&2
  echo "Could not find '/etc/os-release'" >&2
  exit 1
fi

# Check if running on unsupported OS
VERSION_ID="$(grep '^[[:space:]]*VERSION_ID' $OS_RELEASE)"
OS_MAJOR=""

ID_LIKE="$(grep '^[[:space:]]*ID_LIKE' $OS_RELEASE)"

if [[ "$VERSION_ID" =~ ^[0-9]+ ]]; then
  OS_MAJOR="${BASH_REMATCH[0]}"
fi

if [[ "$ID_LIKE" == *"rhel"* ]]; then

  case "$OS_MAJOR" in
  "7")
    echo "JupyterHub with Python $PYTHON on CentOS 7 is not supported." >&2
    exit 1
    ;;
  "10")
    if [ "$PYTHON" != "python3.12" ]; then
      echo "WARNING - Invalid configuration detected" >&2
      echo "RHEL ${OS_MAJOR} only ships Python 3.12; use python3.12 instead of ${PYTHON}" >&2
      exit 1
    fi
    ;;
  esac
fi

# Install prerequisites
bash "${SCRIPT_DIR}/install_prerequisites.sh"

#This will look like 311, 312, etc
PYTHON_VERSION_NUMBERS="$("$PYTHON" -c "import sys; print(f'{sys.version_info[0]}{sys.version_info[1]}', end='')")"

# Install the selected interpreter if it is not already available
PYTHON_MAJOR_MINOR="$PYTHON_VERSION_NUMBERS" bash "${SCRIPT_DIR}/install_python.sh"

echo "Creating virtual environment..."
"$PYTHON" -m venv "${SCRIPT_DIR}/env"

echo "Installing requirements..."
"${SCRIPT_DIR}/env/bin/python" -m pip install --upgrade pip
"${SCRIPT_DIR}/env/bin/python" -m pip install --no-cache-dir -r "${SCRIPT_DIR}/requirements.txt"

echo "Detecting site-packages path..."
site_packages=$("${SCRIPT_DIR}/env/bin/python" -c "import site; print(site.getsitepackages()[0])")

# Copy custom files from scripts/site-packages to the virtual environment
echo "Copying custom files to site-packages..."
cp "${SCRIPT_DIR}/scripts/site-packages/yarnspawner/jupyter_labhub.py" "${site_packages}/yarnspawner/jupyter_labhub.py"
cp "${SCRIPT_DIR}/scripts/site-packages/hdfscm/checkpoints.py" "${site_packages}/hdfscm/checkpoints.py"
cp "${SCRIPT_DIR}/scripts/site-packages/hdfscm/hdfsmanager.py" "${site_packages}/hdfscm/hdfsmanager.py"
cp "${SCRIPT_DIR}/scripts/site-packages/hdfscm/utils.py" "${site_packages}/hdfscm/utils.py"

# =============================================================================
# KERNEL SPECIFICATIONS
# =============================================================================
# Each kernel has its own launcher.sh inside the kernel directory.
# Launchers self-locate the venv using relative paths from {resource_dir}.
# This makes kernels portable across LocalSpawner and YarnSpawner modes.

KERNEL_DIR="${SCRIPT_DIR}/env/share/jupyter/kernels"
mkdir -p "${KERNEL_DIR}"

# Install Toree kernel specs (toree package installed via requirements.txt)
# Note: --spark_home here is overwritten by custom kernel.json files that remove SPARK_HOME
echo "Installing Toree kernels (Scala/SQL)..."
"${SCRIPT_DIR}/env/bin/jupyter" toree install \
  --sys-prefix \
  --interpreters=Scala,SQL \
  --spark_home=/usr/odp/current/spark3-client \
  --spark_opts="--conf spark.sql.catalogImplementation=hive"

# Shared helpers for custom launchers (sourced as ../_common.sh from each kernel dir)
cp "${SCRIPT_DIR}/scripts/kernels/_common.sh" "${KERNEL_DIR}/_common.sh"
chmod +x "${KERNEL_DIR}/_common.sh"

# Copy custom kernel specs (pyspark, sparkr, sql) with their launchers
echo "Installing custom kernel specifications..."
for kernel in pyspark-odp sparkr-odp sql-odp; do
  mkdir -p "${KERNEL_DIR}/${kernel}"
  cp "${SCRIPT_DIR}/scripts/kernels/${kernel}/kernel.json" "${KERNEL_DIR}/${kernel}/kernel.json"
  cp "${SCRIPT_DIR}/scripts/kernels/${kernel}/launcher.sh" "${KERNEL_DIR}/${kernel}/launcher.sh"
  chmod +x "${KERNEL_DIR}/${kernel}/launcher.sh"
  echo -e "\tInstalled kernel: ${kernel}"
done

# Copy Toree kernel.json overrides (removes hardcoded SPARK_HOME)
echo "Updating Toree kernel specs..."
for kernel in apache_toree_scala apache_toree_sql; do
  cp "${SCRIPT_DIR}/scripts/kernels/${kernel}/kernel.json" "${KERNEL_DIR}/${kernel}/kernel.json"
  echo -e "\tUpdated kernel: ${kernel}"
done

# Verify no SPARK_HOME in kernel specs
echo "Verifying kernel specs have no hardcoded SPARK_HOME..."
SPARK_HOME_MATCHES=$(grep -r "SPARK_HOME" "${KERNEL_DIR}"/*/kernel.json 2>/dev/null || true)
if [ -n "$SPARK_HOME_MATCHES" ]; then
  echo "WARNING: Found SPARK_HOME in kernel specs (this may cause issues):"
  echo "$SPARK_HOME_MATCHES"
else
  echo -e "\tVerified: No SPARK_HOME found in kernel specs"
fi

# List installed kernels
echo
echo "Installed kernel specs:"
"${SCRIPT_DIR}/env/bin/jupyter" kernelspec list

# =============================================================================
# BUILD_INFO MANIFEST
# =============================================================================
echo
echo "Generating BUILD_INFO manifest..."

# Detect build OS
if [ -f /etc/os-release ]; then
  . /etc/os-release
  BUILD_OS="${ID}-${VERSION_ID}"
else
  BUILD_OS="unknown"
  printf >&2 "Unable to determine build OS\n"
fi

# Get Python version
PYTHON_VERSION=$("${SCRIPT_DIR}/env/bin/python" --version 2>&1 | awk '{print $2}')

# Create BUILD_INFO inside the venv (will be included in tarball)
BUILD_INFO_FILE="${SCRIPT_DIR}/env/BUILD_INFO"
cat >"${BUILD_INFO_FILE}" <<EOF
JUPYTERHUB_VERSION=${JUPYTERHUB_VERSION}
ODP_VERSION=${ODP_VERSION}
ODP_JUPYTERHUB_VERSION=${COMBINED_VERSION}
BUILD_DATE=$(date -u +"%Y-%m-%d %H:%M:%S UTC")
BUILD_OS=${BUILD_OS}
PYTHON_VERSION=${PYTHON_VERSION}
EOF

echo "BUILD_INFO contents:"
cat "${BUILD_INFO_FILE}"
echo

# =============================================================================
# PACK TARBALL
# =============================================================================
# Pip writes "#!/usr/bin/env python" for some entry points. EL10 has
# python3.12 and no unversioned python, so those scripts fail at exec.
# TODO: Verify the above - when used in a virtual env, that shouldn't matter?
echo "Pointing entry points at ${PY}..."
while IFS= read -r -d '' script; do
  if head -n 1 "${script}" | grep -qx '#!/usr/bin/env python'; then
    sed -i "1s|#!/usr/bin/env python|#!/usr/bin/env ${PY}|" "${script}"
  fi
done < <(find "${SCRIPT_DIR}/env/bin" -type f -print0)

echo "Packing environment..."
# venv-pack must run from within the activated environment
. "${SCRIPT_DIR}/env/bin/activate"

venv-pack -o "${SCRIPT_DIR}/${TARBALL_NAME}"
deactivate

write_with_border "Successfully created ${SCRIPT_DIR}/${TARBALL_NAME}"
