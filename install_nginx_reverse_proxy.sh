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
# The TLS file references fullchain.pem. Load the HTTP file until that cert exists
# so nginx -t can pass and the HTTP challenge can be served.
if [[ ! -f "$CERT" && -f /tmp/nginx-market-pie5-bot-http.conf ]]; then
  cp /tmp/nginx-market-pie5-bot-http.conf /etc/nginx/sites-available/market-pie5-bot
  echo "   ✓ HTTP config installed (certificate files are not on disk yet)"
else
  cp /tmp/nginx-market-pie5-bot.conf /etc/nginx/sites-available/market-pie5-bot
  if openssl list -tls1_3 -tls-groups 2>/dev/null | grep -q X25519MLKEM768; then
    sed -i 's|^[[:space:]]*# TLS_GROUPS_LINE$|    ssl_conf_command Groups X25519MLKEM768/secp384r1;|' /etc/nginx/sites-available/market-pie5-bot
  fi
  echo "   ✓ TLS config installed"
fi

echo ""
echo "2️⃣  Enabling the site..."
ln -sf /etc/nginx/sites-available/market-pie5-bot /etc/nginx/sites-enabled/market-pie5-bot
echo "   ✓ Site enabled"

echo ""
echo "3️⃣  Testing Nginx config..."
nginx -t
if [ $? -ne 0 ]; then
    echo "   ❌ Config test failed!"
    exit 1
fi
echo "   ✓ Config is valid"

echo ""
echo "4️⃣  Reloading Nginx..."
systemctl reload nginx
echo "   ✓ Nginx reloaded"

echo ""
if [[ ! -f "$CERT" ]]; then
  echo "5️⃣  Certificate files are not on disk yet. nginx is serving HTTP only."
  echo "   sudo mkdir -p /var/www/certbot"
  echo "   sudo certbot certonly --webroot -w /var/www/certbot -d market-bot.example.com"
  echo "   Then rerun this script so the TLS server is installed."
  echo "   Do not use certbot --nginx."
  echo ""
fi

echo "=========================================="
echo "✅ Nginx reverse proxy installed!"
echo "=========================================="
echo ""
echo "Your dashboard is now available at:"
echo "  🌐 http://market-bot.example.com/ (will be HTTPS after SSL setup)"
echo ""
echo "Test it:"
echo "  curl -I http://market-bot.example.com/"
echo ""
