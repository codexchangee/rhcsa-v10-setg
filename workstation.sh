#!/bin/bash
set -u

bash <<'WRAP'
#####################################
# CONFIG
#####################################
REPO_URL="https://github.com/codexchangee/rhcsa-v10-setg.git"
BRANCH="main"
SERVERA_URL="https://raw.githubusercontent.com/codexchangee/rhcsa-v10-setg/refs/heads/main/servera.sh"
SERVERB_URL="https://raw.githubusercontent.com/codexchangee/rhcsa-v10-setg/refs/heads/main/serverb.sh"

HOST_A="servera"
HOST_B="serverb"
SERVER_SSH_USER="root"
HTML_DIR="/var/www/html"
NFS_DIR="/ourhome/remoteuser7"

TMPDIR="$(mktemp -d /tmp/runall.XXXX)"
trap 'echo "Cleaning $TMPDIR"; rm -rf "$TMPDIR"' EXIT

#####################################
# HELPERS
#####################################
pkg_mgr() {
  if command -v dnf >/dev/null 2>&1; then
    echo dnf
  else
    echo yum
  fi
}

need_pkg() {
  local pkg="$1"
  if ! rpm -q "$pkg" >/dev/null 2>&1; then
    "$PKG" -y install "$pkg"
  fi
}

safe_systemctl_enable_now() {
  local svc="$1"
  systemctl enable --now "$svc" 2>/dev/null || systemctl enable "$svc" || true
  systemctl start "$svc" 2>/dev/null || true
}

#####################################
# WORKSTATION SETUP
#####################################
PKG="$(pkg_mgr)"

echo "[1/7] Installing required packages..."
need_pkg git
need_pkg httpd
need_pkg nfs-utils
need_pkg firewalld || true

echo "[2/7] Ensuring firewalld is running..."
safe_systemctl_enable_now firewalld || true

echo "[3/7] Cloning repository: $REPO_URL (branch: $BRANCH)"
if git ls-remote "$REPO_URL" &>/dev/null; then
  git clone --depth 1 --branch "$BRANCH" "$REPO_URL" "$TMPDIR/repo"
else
  echo "ERROR: Repository is private or unreachable: $REPO_URL"
  exit 1
fi

echo "[4/7] Deploying HTML question paper to $HTML_DIR..."
mkdir -p "$HTML_DIR"
if [ -d "$TMPDIR/repo/html" ]; then
  find "$TMPDIR/repo/html" -type f -name "*.html" -exec cp -f {} "$HTML_DIR"/ \;
else
  echo "No html/ directory found; checking for root-level *.html files..."
  find "$TMPDIR/repo" -maxdepth 1 -type f -name "*.html" -exec cp -f {} "$HTML_DIR"/ \; || true
fi

# Ensure index.html exists
if [ ! -f "$HTML_DIR/index.html" ]; then
  cat > "$HTML_DIR/index.html" <<'HTML'
<!doctype html>
<html><head><meta charset="utf-8"><title>Site</title></head>
<body>
<h1>Site Deployed</h1>
<p>No index.html was present in the repository, so this placeholder was created.</p>
</body></html>
HTML
fi

# Optional: set ownership for Apache
if id apache &>/dev/null; then
  chown -R apache:apache "$HTML_DIR"
fi

echo "[5/7] Enabling and starting httpd..."
safe_systemctl_enable_now httpd

echo "[6/7] Configuring NFS export for remoteuser7..."
safe_systemctl_enable_now rpcbind
safe_systemctl_enable_now nfs-server

# Temporarily set SELinux permissive if command exists (same behavior as the old script)
if command -v setenforce >/dev/null 2>&1; then
  setenforce 0 || true
fi

# Open firewall for NFS (ignore if firewalld is not active)
if systemctl is-active --quiet firewalld; then
  firewall-cmd --permanent --add-service=nfs || true
  firewall-cmd --permanent --add-service=mountd || true
  firewall-cmd --permanent --add-service=rpc-bind || true
  firewall-cmd --reload || true
fi

mkdir -p "$NFS_DIR"
chmod 777 "$NFS_DIR"

# Avoid duplicate export line
grep -qE '^[[:space:]]*/ourhome/remoteuser7[[:space:]]' /etc/exports \
  || echo "$NFS_DIR *(rw,sync)" >> /etc/exports

exportfs -rv || true
systemctl restart nfs-server || true
systemctl restart rpcbind || true

echo "[7/7] Running server scripts on $HOST_A and $HOST_B over SSH..."

run_remote() {
  local host="$1"
  local script_url="$2"
  local log_file="$3"

  echo "==> Executing setup script on $host..."
  if ! curl -fsSL "$script_url" -o "$TMPDIR/$(basename "$log_file").sh"; then
    echo "ERROR: Failed to download $script_url"
    return 1
  fi

  ssh -o StrictHostKeyChecking=no "${SERVER_SSH_USER}@${host}" \
    'bash -s' < "$TMPDIR/$(basename "$log_file").sh" \
    2>&1 | tee "$TMPDIR/$log_file"
  return "${PIPESTATUS[0]}"
}

run_remote "$HOST_A" "$SERVERA_URL" "servera.log" \
  || echo "[run-all] servera finished with errors"

run_remote "$HOST_B" "$SERVERB_URL" "serverb.log" \
  || echo "[run-all] serverb finished with errors"

echo "All workstation, NFS, and remote setup tasks have been triggered."
WRAP

exit 0
