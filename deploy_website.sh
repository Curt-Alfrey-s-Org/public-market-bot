#!/bin/bash
# Deploy dashboard to public website via reverse proxy

set -e

WEBSERVER_IP="${WEBSERVER_IP:-192.0.2.21}"
BOT_IP="${BOT_IP:-192.0.2.21}"
BOT_PORT="${API_PORT:-8001}"
DOMAIN="market-bot.example.com"

echo "=========================================="
echo "Deploying Dashboard to Public Website"
echo "=========================================="
echo ""
echo "Setup:"
echo "  - Webserver: $WEBSERVER_IP"
echo "  - Bot API: $BOT_IP:$BOT_PORT"
echo "  - Domain: $DOMAIN"
echo ""

# Create Nginx reverse proxy config
NGINX_CONFIG="/etc/nginx/sites-available/market-pie5-bot"
NGINX_ENABLED="/etc/nginx/sites-enabled/market-pie5-bot"

echo "🔧 Creating Nginx reverse proxy config..."

cat > /tmp/nginx-market-pie5-bot.conf << 'NGINX_EOF'
# Reverse proxy to Market Pie5 Bot API
# Forward traffic from market-bot.example.com to the bot API

upstream bot_api {
    server 192.0.2.21:8001;
    keepalive 32;
}

server {
    listen 80;
    server_name market-bot.example.com;

    # Certbot challenge. This location is served before the redirect.
    location /.well-known/acme-challenge/ {
        root /var/www/certbot;
    }

    location / {
        return 301 https://$server_name$request_uri;
    }
}

server {
    listen 443 ssl http2;
    server_name market-bot.example.com;
    
    # SSL certificates managed by Certbot/Let's Encrypt
    ssl_certificate /etc/letsencrypt/live/market-bot.example.com/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/market-bot.example.com/privkey.pem;
    
    # NSA CSA PP-26-4956. This server is TLS 1.3 only. One ssl_protocols line.
    # Groups is unset in this file. Do not pin secp384r1: that replaces
    # OpenSSL 3.5 defaults, and OpenSSL 3.0 rejects both "?" and the name
    # X25519MLKEM768, so nginx -t of this sample still passes on 3.0.
    # The install step writes "Groups X25519MLKEM768" only when
    # `openssl list -tls1_3 -tls-groups` shows that group. No classical
    # group is added on that line. If the probe misses, the install exits
    # and does not load this port 443 server.
    # ssl_conf_command needs nginx 1.19.4+. RSA is not post-quantum.
    ssl_protocols TLSv1.3;
    ssl_conf_command Ciphersuites TLS_AES_256_GCM_SHA384;
    # TLS_GROUPS_LINE
    
    # Security headers
    add_header Strict-Transport-Security "max-age=31536000; includeSubDomains" always;
    add_header X-Content-Type-Options "nosniff" always;
    add_header X-Frame-Options "SAMEORIGIN" always;
    add_header X-XSS-Protection "1; mode=block" always;
    
    # Logging
    access_log /var/log/nginx/market-pie5-bot-access.log;
    error_log /var/log/nginx/market-pie5-bot-error.log;
    
    # Root location - serve dashboard
    location / {
        proxy_pass http://bot_api;
        proxy_http_version 1.1;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection 'upgrade';
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_cache_bypass $http_upgrade;
    }
    
    # API endpoints
    location /api/ {
        proxy_pass http://bot_api;
        proxy_http_version 1.1;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
    }
    
    # WebSocket support for real-time updates
    location /ws {
        proxy_pass http://bot_api;
        proxy_http_version 1.1;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_read_timeout 86400;
    }
    
    # Static files and docs
    location /static/ {
        proxy_pass http://bot_api;
        proxy_set_header Host $host;
        expires 1h;
    }
    
    location /docs {
        proxy_pass http://bot_api;
        proxy_set_header Host $host;
    }
}
NGINX_EOF

cat > /tmp/nginx-market-pie5-bot-http.conf << 'NGINX_EOF'
# ACME bootstrap only. Install this file and pass nginx -t before
# fullchain.pem exists. It serves /.well-known/acme-challenge/ and nothing
# else. Do not proxy the dashboard or API on port 80. After the certificate
# exists, install nginx-market-pie5-bot.conf, which serves the challenge and
# redirects every other port 80 request to HTTPS.
server {
    listen 80;
    server_name market-bot.example.com;

    location /.well-known/acme-challenge/ {
        root /var/www/certbot;
    }

    location / {
        return 404;
    }
}
NGINX_EOF

echo "✓ Config created at /tmp/nginx-market-pie5-bot.conf"
echo "✓ HTTP-only config created at /tmp/nginx-market-pie5-bot-http.conf"
echo ""
echo "📋 Next steps:"
echo ""
echo "1. Copy configs to the webserver:"
echo "   scp /tmp/nginx-market-pie5-bot-http.conf /tmp/nginx-market-pie5-bot.conf operator@$WEBSERVER_IP:/tmp/"
echo ""
echo "2. On the webserver, serve the HTTP challenge only when fullchain.pem is absent."
echo "   Do not reload the HTTP-only site when that certificate already exists."
echo "   if [[ ! -f /etc/letsencrypt/live/market-bot.example.com/fullchain.pem ]]; then"
echo "     sudo mkdir -p /var/www/certbot"
echo "     if [[ -L /tmp/nginx-market-pie5-bot-http.conf ]] || [[ \"\$(stat -c %F -- /tmp/nginx-market-pie5-bot-http.conf 2>/dev/null)\" != 'regular file' ]] || [[ \"\$(stat -c %u -- /tmp/nginx-market-pie5-bot-http.conf 2>/dev/null)\" != \"\$(id -u)\" ]]; then echo 'refusing a temp path that is not a regular file owned by the sudo user'; exit 1; fi"
echo "     sudo cp -- /tmp/nginx-market-pie5-bot-http.conf $NGINX_CONFIG"
echo "     sudo ln -sf $NGINX_CONFIG $NGINX_ENABLED"
echo "     sudo nginx -t && sudo systemctl reload nginx"
echo "     sudo certbot certonly --webroot -w /var/www/certbot -d market-bot.example.com"
echo "   fi"
echo ""
echo "3. Test the TLS file before it replaces the HTTP site. nginx -t uses nginx's libssl."
echo "   if ! openssl list -tls1_3 -tls-groups 2>/dev/null | grep -q X25519MLKEM768; then echo 'OpenSSL 3.5 or newer is required for the hybrid key exchange (X25519MLKEM768). The port 443 server was not installed.'; exit 1; fi"
echo "   tls=\$(mktemp); testconf=\$(mktemp)"
echo "   if [[ ! -f \"\$tls\" || -L \"\$tls\" || ! -f \"\$testconf\" || -L \"\$testconf\" ]]; then echo 'refusing a temp path that is not a regular file'; exit 1; fi"
echo "   if [[ -L /tmp/nginx-market-pie5-bot.conf ]] || [[ \"\$(stat -c %F -- /tmp/nginx-market-pie5-bot.conf 2>/dev/null)\" != 'regular file' ]] || [[ \"\$(stat -c %u -- /tmp/nginx-market-pie5-bot.conf 2>/dev/null)\" != \"\$(id -u)\" ]]; then echo 'refusing a temp path that is not a regular file owned by the sudo user'; exit 1; fi"
echo "   sed 's|^[[:space:]]*# TLS_GROUPS_LINE\$|    ssl_conf_command Groups X25519MLKEM768;|' /tmp/nginx-market-pie5-bot.conf > \"\$tls\""
echo "   printf '%s\n' 'worker_processes 1;' 'error_log /var/log/nginx/market-tls-candidate.err;' 'pid /run/nginx-market-tls-candidate.pid;' 'events { worker_connections 64; }' 'http {' \"  include \$tls;\" '}' > \"\$testconf\""
echo "   if [[ -L \"\$tls\" || ! -f \"\$tls\" || -L \"\$testconf\" || ! -f \"\$testconf\" ]]; then echo 'refusing a temp path that is not a regular file'; exit 1; fi"
echo "   if ! sudo nginx -t -c \"\$testconf\"; then echo 'nginx -t failed. The installed site was left in place. The port 443 server was not installed.'; exit 1; fi"
echo "   prev=\$(mktemp); had_prev=0; if [[ -e $NGINX_CONFIG && ! -L $NGINX_CONFIG ]]; then sudo cp -- $NGINX_CONFIG \"\$prev\"; had_prev=1; fi"
echo "   sudo cp -- \"\$tls\" $NGINX_CONFIG"
echo "   if ! sudo nginx -t; then if [[ \"\$had_prev\" -eq 1 && -s \"\$prev\" && ! -L \"\$prev\" ]]; then sudo cp -- \"\$prev\" $NGINX_CONFIG; echo 'nginx -t failed. The previous site file was restored.'; elif [[ ! -f /etc/letsencrypt/live/market-bot.example.com/fullchain.pem ]]; then if [[ -L /tmp/nginx-market-pie5-bot-http.conf ]] || [[ \"\$(stat -c %F -- /tmp/nginx-market-pie5-bot-http.conf 2>/dev/null)\" != 'regular file' ]] || [[ \"\$(stat -c %u -- /tmp/nginx-market-pie5-bot-http.conf 2>/dev/null)\" != \"\$(id -u)\" ]]; then echo 'refusing a temp path that is not a regular file owned by the sudo user'; exit 1; fi; sudo cp -- /tmp/nginx-market-pie5-bot-http.conf $NGINX_CONFIG; echo 'nginx -t failed. No previous site existed and the certificate is absent, so the HTTP bootstrap was installed.'; else echo 'nginx -t failed. The HTTP bootstrap was not installed over an existing site.'; fi; exit 1; fi"
echo "   sudo systemctl reload nginx"
echo ""
echo "4. Test:"
echo "   curl -I https://market-bot.example.com/"
echo ""
