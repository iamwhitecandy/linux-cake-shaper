#!/usr/bin/env python3
import base64
import hashlib
import http.client
import os
import sys
import xml.etree.ElementTree as ET


def load_env_file(path="/etc/router-cake.env"):
    if not os.path.isfile(path):
        return
    try:
        with open(path, "r", encoding="utf-8") as f:
            for raw_line in f:
                line = raw_line.strip()
                if not line or line.startswith("#") or "=" not in line:
                    continue
                key, value = line.split("=", 1)
                key = key.strip()
                value = value.strip().strip('"').strip("'")
                if key and key not in os.environ:
                    os.environ[key] = value
    except OSError:
        pass


load_env_file()

ROUTER_IP = os.environ.get("ROUTER_IP", "192.168.1.1")
ROUTER_USER = os.environ.get("ROUTER_USER", "admin")
ROUTER_PASS = os.environ.get("ROUTER_PASS", "")


def sha256_hex(s):
    return hashlib.sha256(s.encode("utf-8")).hexdigest()


def b64(s):
    return base64.b64encode(s.encode("utf-8")).decode("utf-8")


def http_req(method, path, headers=None, body=None):
    conn = http.client.HTTPConnection(ROUTER_IP, 80, timeout=5)
    conn.request(method, path, body=body.encode("utf-8") if body else None, headers=headers or {})
    resp = conn.getresponse()
    data = resp.read().decode("utf-8", errors="ignore").strip()
    hdrs = dict(resp.getheaders())
    conn.close()
    return data, hdrs


def get_ses_tok(cookie=None):
    hdrs = {"Cookie": cookie} if cookie else {}
    data, _ = http_req("GET", "/api/webserver/SesTokInfo", hdrs)
    root = ET.fromstring(data)
    return root.findtext("SesInfo"), root.findtext("TokInfo")


def post_xml(cookie, path, xml_str):
    _, tok = get_ses_tok(cookie)
    hdrs = {
        "Cookie": cookie,
        "__RequestVerificationToken": tok,
        "Content-Type": "application/xml",
    }
    data, _ = http_req("POST", path, hdrs, xml_str)
    return data


def set_dhcp(enable_flag):
    if not ROUTER_PASS:
        print("ERROR: ROUTER_PASS is not set. Export ROUTER_PASS or configure /etc/router-cake.env.")
        sys.exit(1)

    prefix = ".".join(ROUTER_IP.split(".")[:3])
    try:
        ses, tok = get_ses_tok()
        pwd_hash = b64(sha256_hex(ROUTER_PASS))
        final_pwd = b64(sha256_hex(ROUTER_USER + pwd_hash + tok))
        login_xml = (
            '<?xml version="1.0" encoding="UTF-8"?>'
            f"<request><Username>{ROUTER_USER}</Username>"
            f"<Password>{final_pwd}</Password><password_type>4</password_type></request>"
        )

        login_data, login_hdrs = http_req(
            "POST",
            "/api/user/login",
            {"Cookie": ses, "__RequestVerificationToken": tok, "Content-Type": "application/xml"},
            login_xml,
        )
        if "<error>" in login_data:
            print(f"ERROR: Router {ROUTER_IP} rejected login (wrong password or active browser admin session).")
            print(f"Log out of http://{ROUTER_IP} in any open browser tab and try again.")
            sys.exit(1)

        cookie = ses
        for k, v in login_hdrs.items():
            if k.lower() == "set-cookie" and "SessionID=" in v:
                cookie = "SessionID=" + v.split("SessionID=")[1].split(";")[0]
                break

        cur_data, _ = http_req("GET", "/api/dhcp/settings", {"Cookie": cookie})
        cur_status = None
        if "<DhcpStatus>" in cur_data:
            cur_status = ET.fromstring(cur_data).findtext("DhcpStatus")

        if cur_status == str(enable_flag):
            try:
                post_xml(
                    cookie,
                    "/api/user/logout",
                    '<?xml version="1.0" encoding="UTF-8"?><request><Logout>1</Logout></request>',
                )
            except Exception:
                pass
            print(f"OK: Router DHCP is already {enable_flag} (no router reboot needed).")
            sys.exit(0)

        dhcp_xml = f"""<?xml version="1.0" encoding="UTF-8"?>
<request>
<DhcpIPAddress>{ROUTER_IP}</DhcpIPAddress>
<DhcpLanNetmask>255.255.255.0</DhcpLanNetmask>
<DhcpStatus>{enable_flag}</DhcpStatus>
<DhcpStartIPAddress>{prefix}.100</DhcpStartIPAddress>
<DhcpEndIPAddress>{prefix}.200</DhcpEndIPAddress>
<DhcpLeaseTime>86400</DhcpLeaseTime>
<DnsStatus>1</DnsStatus>
<PrimaryDns>{ROUTER_IP}</PrimaryDns>
<SecondaryDns>{ROUTER_IP}</SecondaryDns>
</request>"""
        try:
            res = post_xml(cookie, "/api/dhcp/settings", dhcp_xml)
            if "<response>OK</response>" in res:
                print(f"OK: Router DHCP set to {enable_flag} (restarting ~40s)")
            else:
                print(f"Router response: {res}")
        except Exception:
            print(f"OK: Router DHCP set to {enable_flag} (router is restarting ~40s)")

        try:
            post_xml(
                cookie,
                "/api/user/logout",
                '<?xml version="1.0" encoding="UTF-8"?><request><Logout>1</Logout></request>',
            )
        except Exception:
            pass
    except Exception as e:
        print(f"Error communicating with router: {e}")
        sys.exit(1)


if __name__ == "__main__":
    mode = sys.argv[1] if len(sys.argv) > 1 else "1"
    set_dhcp(mode)
