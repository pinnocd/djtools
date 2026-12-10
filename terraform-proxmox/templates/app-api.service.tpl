[Unit]
Description=${description}
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=${ops_user}
WorkingDirectory=${api_root}
EnvironmentFile=/etc/${name}-api.env
ExecStart=/usr/bin/node ${api_root}/server.js
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
