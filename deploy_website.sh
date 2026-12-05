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
    
    # NSA CSA PP-26-4956. TLS 1.2 is ECDHE + AES-256-GCM only (no static RSA,
    # 3DES, RC4, SHA-1, MD5, or DHE). Groups is unset so OpenSSL's own default
    # list applies (3.5+ already offers X25519MLKEM768). Do not pin secp384r1:
    # that replaces those defaults. The webserver install step inserts
    # X25519MLKEM768/secp384r1 only when `openssl list -tls1_3 -tls-groups`
    # shows that group. The slash is a separate preference tier
    # (SSL_CTX_set1_groups_list), so a secp384r1 key share gets
    # HelloRetryRequest. A colon does not prefer the earlier name.
    # OpenSSL 3.0 has no hybrid name and rejects "?", so the marker below
    # stays a comment and nginx -t still passes.
    # ssl_conf_command needs nginx 1.19.4+. One ssl_protocols line only.
    # RSA certificates are not rotated here. RSA is not post-quantum.
    ssl_protocols TLSv1.2 TLSv1.3;
    ssl_prefer_server_ciphers off;
    ssl_ciphers ECDHE-ECDSA-AES256-GCM-SHA384:ECDHE-RSA-AES256-GCM-SHA384;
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
# HTTP only. Install this file, pass nginx -t, and obtain the certificate
# before installing nginx-market-pie5-bot.conf (that file's port 443 server
# requires fullchain.pem).
server {
    listen 80;
    server_name market-bot.example.com;

    location /.well-known/acme-challenge/ {
        root /var/www/certbot;
    }

    location / {
        proxy_pass http://192.0.2.21:8001;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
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
echo "2. On the webserver, serve the HTTP challenge and pass nginx -t before any 443 server:"
echo "   sudo mkdir -p /var/www/certbot"
echo "   sudo cp /tmp/nginx-market-pie5-bot-http.conf $NGINX_CONFIG"
echo "   sudo ln -sf $NGINX_CONFIG $NGINX_ENABLED"
echo "   sudo nginx -t && sudo systemctl reload nginx"
echo "   sudo certbot certonly --webroot -w /var/www/certbot -d market-bot.example.com"
echo ""
echo "3. Install the TLS server only after fullchain.pem exists (Groups stays unset on OpenSSL 3.0):"
echo "   sudo cp /tmp/nginx-market-pie5-bot.conf $NGINX_CONFIG"
echo "   if openssl list -tls1_3 -tls-groups 2>/dev/null | grep -q X25519MLKEM768; then sudo sed -i 's|^[[:space:]]*# TLS_GROUPS_LINE$|    ssl_conf_command Groups X25519MLKEM768/secp384r1;|' $NGINX_CONFIG; fi"
echo "   sudo nginx -t && sudo systemctl reload nginx"
echo ""
echo "4. Test:"
echo "   curl -I https://market-bot.example.com/"
echo ""
