param(
    [string]$Rate = "20mbit",
    [string]$GatewayHost = $(if ($env:CAKE_GATEWAY_HOST) { $env:CAKE_GATEWAY_HOST } else { "192.168.1.10" }),
    [string]$SshUser = $(if ($env:CAKE_SSH_USER) { $env:CAKE_SSH_USER } else { "user" }),
    [string]$RouterIp = $(if ($env:ROUTER_IP) { $env:ROUTER_IP } else { "192.168.1.1" })
)

$ErrorActionPreference = "Stop"

Write-Host "Starting CAKE ($Rate) and DHCP on $GatewayHost and switching router $RouterIp..." -ForegroundColor Cyan
ssh "$SshUser@$GatewayHost" "/usr/local/bin/enable-cake $Rate"
Write-Host "Done. After router $RouterIp applies DHCP settings (~45s), LAN clients will route through CAKE." -ForegroundColor Green
