server {
    listen 80 default_server;
    listen [::]:80 default_server;
    server_name _;
    return 301 https://$host$request_uri;
}

# Requests by IP or an unknown name get dropped — each app is only reachable
# through its own hostname.
server {
    listen 443 ssl default_server;
    listen [::]:443 ssl default_server;
    server_name _;

    ssl_certificate     /etc/ssl/certs/${cert_name}.crt;
    ssl_certificate_key /etc/ssl/private/${cert_name}.key;

    return 444;
}
