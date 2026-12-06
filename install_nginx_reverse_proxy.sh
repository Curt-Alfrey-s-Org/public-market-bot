#!/bin/bash
# Manual installation script - run this on the webserver (192.0.2.21)
# Copy this file to the webserver and run with: bash install_nginx_reverse_proxy.sh

echo "=========================================="
echo "Installing Nginx Reverse Proxy"
echo "=========================================="
echo ""

# Check if running as root
if [[ $EUID -ne 0 ]]; then
   echo "This script must be run as root (use: sudo bash install_nginx_reverse_proxy.sh)"
   exit 1
fi

echo "1️⃣  Installing Nginx reverse proxy config..."
CERT="/etc/letsencrypt/live/market-bot.example.com/fullchain.pem"

# [[ -f ]] follows symlinks. A fixed /tmp nginx file is installed only when
# stat says it is a regular file, not a symlink, and owned by the sudo user.
fixed_nginx_ok() {
  local path=$1
  local invoke_uid=${SUDO_UID:-}
  local kind owner
  if [[ -z "$invoke_uid" ]]; then
    echo "refusing $path: no sudo user to match"
    return 1
  fi
  if [[ -L "$path" ]]; then
    echo "refusing $path: symlink"
    return 1
  fi
  kind=$(stat -c %F -- "$path" 2>/dev/null || true)
  owner=$(stat -c %u -- "$path" 2>/dev/null || true)
  if [[ "$kind" != "regular file" || "$owner" != "$invoke_uid" ]]; then
    echo "refusing $path: not a regular file owned by the sudo user"
    return 1
  fi
}

# The TLS file references fullchain.pem. Load the HTTP file until that cert exists
# so nginx -t can pass and the HTTP challenge can be served.
SITE=/etc/nginx/sites-available/market-pie5-bot
PREVIOUS=""
if [[ -e "$SITE" && ! -L "$SITE" ]]; then
  PREVIOUS=$(mktemp)
  cp -- "$SITE" "$PREVIOUS"
fi
if [[ ! -f "$CERT" ]]; then
  if ! fixed_nginx_ok /tmp/nginx-market-pie5-bot-http.conf; then
    exit 1
  fi
  cp -- /tmp/nginx-market-pie5-bot-http.conf "$SITE"
  echo "   ✓ HTTP config installed (certificate files are not on disk yet)"
else
  # Do not install the port 443 server, and do not continue, when the
  # hybrid group is missing. OpenSSL 3.0 fails this probe.
  if ! openssl list -tls1_3 -tls-groups 2>/dev/null | grep -q X25519MLKEM768; then
    echo "OpenSSL 3.5 or newer is required for the hybrid key exchange (X25519MLKEM768)."
    echo "The port 443 server was not installed."
    exit 1
  fi
  # Test a copy before it replaces the enabled HTTP site. nginx -t uses
  # nginx's libssl, which can disagree with the openssl CLI.
  if ! fixed_nginx_ok /tmp/nginx-market-pie5-bot.conf; then
    exit 1
  fi
  CANDIDATE=$(mktemp)
  TESTCONF=$(mktemp)
  if [[ -L "$CANDIDATE" || ! -f "$CANDIDATE" || -L "$TESTCONF" || ! -f "$TESTCONF" ]]; then
    echo "refusing a temp path that is not a regular file"
    exit 1
  fi
  sed 's|^[[:space:]]*# TLS_GROUPS_LINE$|    ssl_conf_command Groups X25519MLKEM768;|' /tmp/nginx-market-pie5-bot.conf > "$CANDIDATE"
  cat > "$TESTCONF" <<EOF
worker_processes 1;
error_log /var/log/nginx/market-tls-candidate.err;
pid /run/nginx-market-tls-candidate.pid;
events { worker_connections 64; }
http {
  client_body_temp_path /var/lib/nginx/body;
  proxy_temp_path /var/lib/nginx/proxy;
  fastcgi_temp_path /var/lib/nginx/fastcgi;
  uwsgi_temp_path /var/lib/nginx/uwsgi;
  scgi_temp_path /var/lib/nginx/scgi;
  include $CANDIDATE;
}
EOF
  if [[ -L "$CANDIDATE" || ! -f "$CANDIDATE" || -L "$TESTCONF" || ! -f "$TESTCONF" ]]; then
    echo "refusing a temp path that is not a regular file"
    exit 1
  fi
  if ! nginx -t -c "$TESTCONF"; then
    rm -f "$CANDIDATE" "$TESTCONF"
    echo "nginx -t failed. The installed site was left in place. The port 443 server was not installed."
    exit 1
  fi
  cp -- "$CANDIDATE" "$SITE"
  rm -f "$CANDIDATE" "$TESTCONF"
  echo "   ✓ TLS config installed"
fi

echo ""
echo "2️⃣  Enabling the site..."
ln -sf /etc/nginx/sites-available/market-pie5-bot /etc/nginx/sites-enabled/market-pie5-bot
echo "   ✓ Site enabled"

echo ""
echo "3️⃣  Testing Nginx config..."
if ! nginx -t; then
    if [[ -n "$PREVIOUS" && -s "$PREVIOUS" && ! -L "$PREVIOUS" ]]; then
        cp -- "$PREVIOUS" "$SITE"
        echo "   nginx -t failed. The previous site file was restored."
    elif [[ ! -f "$CERT" ]] && fixed_nginx_ok /tmp/nginx-market-pie5-bot-http.conf; then
        cp -- /tmp/nginx-market-pie5-bot-http.conf "$SITE"
        echo "   nginx -t failed. No previous site existed and the certificate is absent, so the HTTP bootstrap was installed."
    else
        echo "   nginx -t failed. The HTTP bootstrap was not installed over an existing site."
    fi
    exit 1
fi
echo "   ✓ Config is valid"

echo ""
echo "4️⃣  Reloading Nginx..."
systemctl reload nginx
echo "   ✓ Nginx reloaded"

echo ""
if [[ ! -f "$CERT" ]]; then
  echo "5️⃣  Certificate files are not on disk yet."
  echo "   Port 80 serves /.well-known/acme-challenge/ only."
  echo "   The dashboard is not available on port 80."
  echo "   sudo mkdir -p /var/www/certbot"
  echo "   sudo certbot certonly --webroot -w /var/www/certbot -d market-bot.example.com"
  echo "   Then rerun this script so the TLS server is installed."
  echo "   Do not use certbot --nginx."
  echo ""
fi

echo "=========================================="
if [[ -f "$CERT" ]]; then
  echo "✅ TLS reverse proxy installed."
  echo "Dashboard: https://market-bot.example.com/"
  echo "Test: curl -I https://market-bot.example.com/"
else
  echo "✅ ACME challenge server installed."
  echo "The dashboard is not served until the TLS config is installed."
fi
echo "=========================================="
echo ""
