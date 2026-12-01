param(
    [string]$GatewayHost = $(if ($env:CAKE_GATEWAY_HOST) { $env:CAKE_GATEWAY_HOST } else { "192.168.1.10" }),
    [string]$SshUser = $(if ($env:CAKE_SSH_USER) { $env:CAKE_SSH_USER } else { "user" }),
    [string]$RouterIp = $(if ($env:ROUTER_IP) { $env:ROUTER_IP } else { "192.168.1.1" }),
    [string]$RouterUser = $(if ($env:ROUTER_USER) { $env:ROUTER_USER } else { "admin" }),
    [string]$RouterPassword = $env:ROUTER_PASS
)

$ErrorActionPreference = "Stop"

if ([string]::IsNullOrEmpty($RouterPassword)) {
    $securePass = Read-Host -Prompt "Router password ($RouterIp)" -AsSecureString
    $RouterPassword = (New-Object System.Net.NetworkCredential("", $securePass)).Password
}

function Get-Sha256Hex([string]$str) {
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($str)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $hash = $sha.ComputeHash($bytes)
        return ($hash | ForEach-Object { $_.ToString("x2") }) -join ""
    }
    finally {
        $sha.Dispose()
    }
}

function Get-Base64([string]$str) {
    return [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($str))
}

$prefix = ($RouterIp.Split(".")[0..2]) -join "."

Write-Host "1. Stopping DHCP and CAKE on $GatewayHost (if reachable)..." -ForegroundColor Cyan
$remoteCmd = 'sudo systemctl disable --now cake-dhcp.service 2>/dev/null; for d in /sys/class/net/*; do dev=$(basename "$d"); [ "$dev" != "lo" ] && sudo tc qdisc del dev "$dev" root 2>/dev/null; done'
ssh -o ConnectTimeout=3 "$SshUser@$GatewayHost" $remoteCmd 2>$null

Write-Host "2. Restoring built-in DHCP and resetting Wi-Fi MAC filters on $RouterIp..." -ForegroundColor Cyan
$xml = [xml](curl.exe -s "http://$RouterIp/api/webserver/SesTokInfo")
$ses = $xml.response.SesInfo
$tok = $xml.response.TokInfo

$pwdHash = Get-Base64 (Get-Sha256Hex $RouterPassword)
$finalPwd = Get-Base64 (Get-Sha256Hex ($RouterUser + $pwdHash + $tok))
$body = "<?xml version=`"1.0`" encoding=`"UTF-8`"?><request><Username>$RouterUser</Username><Password>$finalPwd</Password><password_type>4</password_type></request>"
$loginHdr = curl.exe -s -i -b "$ses" -H "__RequestVerificationToken: $tok" -H "Content-Type: application/xml" -d "$body" "http://$RouterIp/api/user/login"
$cookieMatch = $loginHdr | Select-String "Set-Cookie:(SessionID=[^;]+)"
if (-not $cookieMatch) {
    throw "Router login failed on $RouterIp. Make sure no browser session is open and credentials are valid."
}
$cookie = $cookieMatch.Matches[0].Groups[1].Value

$st = [xml](curl.exe -s -b "$cookie" "http://$RouterIp/api/webserver/SesTokInfo")
$dhcpXml = "<?xml version=`"1.0`" encoding=`"UTF-8`"?><request><DhcpIPAddress>$RouterIp</DhcpIPAddress><DhcpLanNetmask>255.255.255.0</DhcpLanNetmask><DhcpStatus>1</DhcpStatus><DhcpStartIPAddress>$prefix.100</DhcpStartIPAddress><DhcpEndIPAddress>$prefix.200</DhcpEndIPAddress><DhcpLeaseTime>86400</DhcpLeaseTime><DnsStatus>1</DnsStatus><PrimaryDns>$RouterIp</PrimaryDns><SecondaryDns>$RouterIp</SecondaryDns></request>"
$res1 = curl.exe -s -b "$cookie" -H "__RequestVerificationToken: $($st.response.TokInfo)" -H "Content-Type: application/xml" -d "$dhcpXml" "http://$RouterIp/api/dhcp/settings"

$st = [xml](curl.exe -s -b "$cookie" "http://$RouterIp/api/webserver/SesTokInfo")
$wlanRestore = '<?xml version="1.0" encoding="UTF-8"?><request><Ssids><Ssid><Index>0</Index><WifiMacFilterStatus>0</WifiMacFilterStatus><WifiMacFilterMac0></WifiMacFilterMac0><wifihostname0></wifihostname0><WifiMacFilterMac1></WifiMacFilterMac1><wifihostname1></wifihostname1><WifiMacFilterMac2></WifiMacFilterMac2><wifihostname2></wifihostname2><WifiMacFilterMac3></WifiMacFilterMac3><wifihostname3></wifihostname3><WifiMacFilterMac4></WifiMacFilterMac4><wifihostname4></wifihostname4><WifiMacFilterMac5></WifiMacFilterMac5><wifihostname5></wifihostname5><WifiMacFilterMac6></WifiMacFilterMac6><wifihostname6></wifihostname6><WifiMacFilterMac7></WifiMacFilterMac7><wifihostname7></wifihostname7><WifiMacFilterMac8></WifiMacFilterMac8><wifihostname8></wifihostname8><WifiMacFilterMac9></WifiMacFilterMac9><wifihostname9></wifihostname9></Ssid><Ssid><Index>1</Index><WifiMacFilterStatus>0</WifiMacFilterStatus><WifiMacFilterMac0></WifiMacFilterMac0><wifihostname0></wifihostname0><WifiMacFilterMac1></WifiMacFilterMac1><wifihostname1></wifihostname1><WifiMacFilterMac2></WifiMacFilterMac2><wifihostname2></wifihostname2><WifiMacFilterMac3></WifiMacFilterMac3><wifihostname3></wifihostname3><WifiMacFilterMac4></WifiMacFilterMac4><wifihostname4></wifihostname4><WifiMacFilterMac5></WifiMacFilterMac5><wifihostname5></wifihostname5><WifiMacFilterMac6></WifiMacFilterMac6><wifihostname6></wifihostname6><WifiMacFilterMac7></WifiMacFilterMac7><wifihostname7></wifihostname7><WifiMacFilterMac8></WifiMacFilterMac8><wifihostname8></wifihostname8><WifiMacFilterMac9></WifiMacFilterMac9><wifihostname9></wifihostname9></Ssid></Ssids></request>'
$res2 = curl.exe -s -b "$cookie" -H "__RequestVerificationToken: $($st.response.TokInfo)" -H "Content-Type: application/xml" -d "$wlanRestore" "http://$RouterIp/api/wlan/multi-macfilter-settings"

$st = [xml](curl.exe -s -b "$cookie" "http://$RouterIp/api/webserver/SesTokInfo")
curl.exe -s -b "$cookie" -H "__RequestVerificationToken: $($st.response.TokInfo)" -H "Content-Type: application/xml" -d '<?xml version="1.0" encoding="UTF-8"?><request><Logout>1</Logout></request>' "http://$RouterIp/api/user/logout" | Out-Null

Write-Host "DHCP: $res1 | WLAN Filter: $res2" -ForegroundColor Green
Write-Host "Done. Router $RouterIp has been restored to default DHCP mode." -ForegroundColor Green
