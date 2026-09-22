[Unit]
Description=Spacebooker API
After=network.target postgresql.service

[Service]
Type=simple
User=${ops_user}
WorkingDirectory=${api_root}
EnvironmentFile=/etc/spacebooker-api.env
ExecStart=/usr/bin/node ${api_root}/server.js
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
