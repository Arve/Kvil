#!/usr/bin/python3
"""Asks the WiiM devices on this network what they support. Run by a human (TEST-001, TEST-002).

It only reads. It never plays, pauses, or changes the volume or any setting.
Results go to build/wiim-check, without serial numbers, network names, addresses or track names.

    Scripts/wiim-check.py              finds devices with Bonjour
    Scripts/wiim-check.py 192.168.1.20 asks one device
"""
import http.client
import json
import re
import socket
import ssl
import subprocess
import sys
import urllib.error
import urllib.request
import xml.etree.ElementTree as ET
from pathlib import Path
from urllib.parse import urljoin, urlsplit

SERVICE = "_linkplay._tcp"
OUTPUT = Path(__file__).resolve().parent.parent / "build" / "wiim-check"
DESCRIPTION_PORTS = (49152, 59152)
API_BASES = ("https://{}", "http://{}")

# The only requests that are sent. All of them read.
SOAP_READS = {
    "ConnectionManager": [("GetProtocolInfo", "")],
    "AVTransport": [
        (name, "<InstanceID>0</InstanceID>")
        for name in (
            "GetTransportInfo", "GetPositionInfo", "GetMediaInfo", "GetTransportSettings",
            "GetCurrentTransportActions", "GetDeviceCapabilities")
    ],
    "RenderingControl": [
        (name, "<InstanceID>0</InstanceID><Channel>Master</Channel>")
        for name in ("GetVolume", "GetMute")
    ],
}
API_READS = ("getStatusEx", "getPlayerStatus", "getPlayerStatusEx", "getMetaInfo")

# Values that are kept. Of everything else, only the name of the field is kept.
KEEP = {
    # Device
    "project", "priv_prj", "firmware", "Release", "build", "hardware", "upnp_version",
    "communication_port", "mcu_ver", "capability", "volume_control", "netstat", "group",
    # Player
    "type", "ch", "mode", "loop", "eq", "status", "curpos", "offset_pts", "totlen", "plicount",
    "plicurr", "vol", "mute", "vendor", "sampleRate", "bitDepth", "bitRate",
    # UPnP
    "Source", "Sink", "CurrentTransportState", "CurrentTransportStatus", "CurrentSpeed", "Track",
    "TrackDuration", "RelTime", "AbsTime", "RelCount", "AbsCount", "NrTracks", "MediaDuration",
    "PlayMedium", "RecordMedium", "WriteStatus", "PlayMode", "RecQualityMode", "Actions",
    "PlayMedia", "RecMedia", "RecQualityModes", "CurrentVolume", "CurrentMute", "TrackSource",
}
# Of the device description
KEEP_TAGS = {
    "major", "minor", "deviceType", "manufacturer", "modelName", "modelNumber",
    "modelDescription", "serviceType", "serviceId", "SCPDURL", "controlURL", "eventSubURL",
}


def scrub(text):
    """Second line of defence: removes anything that looks like an address or identifier."""
    text = re.sub(r"(?i)uuid:[^\s<\",]+", "uuid:removed", text)
    text = re.sub(r"(?i)\b[0-9a-f]{2}(?:[:-][0-9a-f]{2}){5}\b", "mac-removed", text)
    return re.sub(r"\b\d{1,3}(?:\.\d{1,3}){3}\b(?!\.\d)", "address-removed", text)


def local(tag):
    return tag.rsplit("}", 1)[-1]


def keep(fields):
    return {
        key: value if key in KEEP or value in ("", None) else "removed"
        for key, value in fields.items()
    }


# Finding devices

def dns_sd(arguments, seconds):
    """dns-sd never ends by itself."""
    process = subprocess.Popen(
        ["/usr/bin/dns-sd", *arguments], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    try:
        output, _ = process.communicate(timeout=seconds)
    except subprocess.TimeoutExpired:
        process.kill()
        output, _ = process.communicate()
    return output.decode("utf-8", "replace")


def find(service=SERVICE):
    """Returns (host, port, names of the TXT fields) of each device."""
    names = []
    for line in dns_sd(["-B", service, "local."], 5).splitlines():
        parts = line.split(None, 6)
        if len(parts) == 7 and parts[1] == "Add" and parts[6] not in names:
            names.append(parts[6])
    found = []
    for name in names:
        text = dns_sd(["-L", name, service, "local."], 3)
        match = re.search(r"can be reached at (\S+?)\.?:(\d+) \(interface[^\n]*\n([^\n]*)", text)
        if match:
            fields = re.findall(r"(?:^|\s)([\w.-]+)=", match[3])
            found.append((match[1], int(match[2]), fields))
    return found


def locations(address):
    """Where the device description may be: what the device answers, then the usual ports."""
    found = []
    request = (
        "M-SEARCH * HTTP/1.1\r\nHOST: {}:1900\r\nMAN: \"ssdp:discover\"\r\nMX: 1\r\n"
        "ST: urn:schemas-upnp-org:device:MediaRenderer:1\r\n\r\n").format(address)
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
        sock.settimeout(3)
        try:
            sock.sendto(request.encode(), (address, 1900))
            answer = sock.recv(4096).decode("utf-8", "replace")
            match = re.search(r"(?im)^location:\s*(\S+)", answer)
            if match and urlsplit(match[1]).hostname == address:
                found.append(match[1])
        except OSError:
            pass
    usual = ["http://{}:{}/description.xml".format(address, port) for port in DESCRIPTION_PORTS]
    return found + [url for url in usual if url not in found]


# Asking

def fetch(url, data=None, headers=None):
    # The device signs its own certificate, so it cannot be verified. Nothing secret is sent.
    context = ssl.create_default_context()
    context.check_hostname = False
    context.verify_mode = ssl.CERT_NONE
    opener = urllib.request.build_opener(
        urllib.request.ProxyHandler({}), urllib.request.HTTPSHandler(context=context))
    request = urllib.request.Request(url, data=data, headers=headers or {})
    with opener.open(request, timeout=6) as response:
        return response.read(2_000_000).decode("utf-8", "replace")


def describe(root):
    kept = []
    for element in root.iter():
        name = local(element.tag)
        text = (element.text or "").strip()
        if text:
            kept.append([name, text if name in KEEP_TAGS else "removed"])
    return kept


def actions(text):
    """Every action of a service with its arguments."""
    result = {}
    for action in ET.fromstring(text).iter():
        if local(action.tag) != "action":
            continue
        name, arguments = "", []
        for child in action:
            if local(child.tag) == "name":
                name = (child.text or "").strip()
            for argument in child:
                values = {local(x.tag): (x.text or "").strip() for x in argument}
                arguments.append("{direction} {name}".format(
                    direction=values.get("direction", "?"), name=values.get("name", "?")))
        result[name] = arguments
    return result


def soap(url, service, action, arguments):
    body = (
        '<?xml version="1.0" encoding="utf-8"?><s:Envelope '
        'xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" '
        's:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/"><s:Body>'
        '<u:{0} xmlns:u="{1}">{2}</u:{0}></s:Body></s:Envelope>').format(action, service, arguments)
    answer = fetch(url, body.encode(), {
        "Content-Type": 'text/xml; charset="utf-8"',
        "SOAPAction": '"{}#{}"'.format(service, action)})
    for element in ET.fromstring(answer).iter():
        if local(element.tag) == action + "Response":
            return keep({local(x.tag): (x.text or "").strip() for x in element})
    raise ValueError("no {}Response in the answer".format(action))


def attempt(errors, name, work):
    """One failing question must not hide the answers to the others."""
    try:
        return work()
    except (OSError, ValueError, ET.ParseError, http.client.HTTPException) as error:
        errors[name] = scrub("{}: {}".format(type(error).__name__, error))
        return None


def read_api(address, errors):
    for base in API_BASES:
        base = base.format(address)
        answers = {}
        for command in API_READS:
            def ask():
                text = fetch("{}/httpapi.asp?command={}".format(base, command))
                try:
                    value = json.loads(text)
                except ValueError:
                    raise ValueError("not JSON, {} characters".format(len(text))) from None
                if not isinstance(value, dict):
                    raise ValueError("not a JSON object")
                if isinstance(value.get("metaData"), dict):
                    return {"metaData": keep(value["metaData"])}
                return keep(value)
            answer = attempt(errors, "{} {}".format(base.split(":")[0], command), ask)
            if answer is not None:
                answers[command] = answer
            elif command == API_READS[0]:
                break  # Nothing answers here.
        if answers:
            return {"scheme": base.split(":")[0], "answers": answers}
    return None


def read(address):
    errors = {}
    report = {"services": {}, "answers": {}, "errors": errors}
    for location in locations(address):
        text = attempt(errors, "description " + str(urlsplit(location).port), lambda: fetch(location))
        root = text and attempt(errors, "description", lambda: ET.fromstring(text))
        if root is None or text is None:
            continue
        report["descriptionPort"] = urlsplit(location).port
        report["descriptionPath"] = urlsplit(location).path
        report["description"] = describe(root)
        for service in root.iter():
            if local(service.tag) != "service":
                continue
            values = {local(x.tag): (x.text or "").strip() for x in service}
            kind = values.get("serviceType", "")
            name = kind.split(":")[-2] if kind.count(":") > 1 else kind
            scpd, control = (
                urljoin(location, values.get(key, "")) for key in ("SCPDURL", "controlURL"))
            # A description must not send this script to another machine.
            if any(urlsplit(url).hostname != urlsplit(location).hostname for url in (scpd, control)):
                errors[name] = "points to another address"
                continue
            report["services"][name] = attempt(
                errors, name + " actions", lambda: actions(fetch(scpd)))
            for action, arguments in SOAP_READS.get(name, []):
                report["answers"][action] = attempt(
                    errors, action, lambda: soap(control, kind, action, arguments))
        break
    report["api"] = read_api(address, errors)
    return report


def summary(report):
    status = ((report.get("api") or {}).get("answers") or {}).get("getStatusEx") or {}
    model = next((v for k, v in report.get("description", []) if k == "modelName"), "unknown")
    volume = (report["answers"].get("GetVolume") or {}).get("CurrentVolume", "not read")
    sink = (report["answers"].get("GetProtocolInfo") or {}).get("Sink", "")
    services = report["services"]
    return "\n".join([
        "  Model:            {}".format(status.get("project") or model),
        "  Firmware:         {}".format(status.get("firmware", "not read")),
        "  Volume:           {}".format(volume),
        "  Formats listed:   {}".format(len([x for x in sink.split(",") if x])),
        "  Next track ahead: {}".format(
            "yes" if "SetNextAVTransportURI" in (services.get("AVTransport") or {}) else "no"),
        "  WiiM playlists:   {}".format("yes" if services.get("PlayQueue") else "no"),
        "  Not answered:     {}".format(len(report["errors"])),
    ])


BLOCKED = (
    "  This Mac did not let the script connect. Nothing reached the device.\n"
    "  Most likely the app you ran this from may not use the local network. Either\n"
    "  - run the script in Apple's Terminal, which needs no permission, or\n"
    "  - allow the app under System Settings > Privacy & Security > Local Network, then\n"
    "    quit it, open it again and repeat.")


def is_blocked(report):
    """macOS answers "No route to host" for an app without permission for the local network."""
    errors = report["errors"].values()
    return bool(errors) and not report["services"] and not report["api"] and all(
        "[Errno 65]" in error for error in errors)


def addresses(host):
    """All IPv4 addresses, because a device can be on both cable and Wi-Fi."""
    found = socket.getaddrinfo(host, None, socket.AF_INET, socket.SOCK_STREAM)
    return list(dict.fromkeys(entry[4][0] for entry in found))


def main():
    if len(sys.argv) > 2 or any(x.startswith("-") for x in sys.argv[1:]):
        print(__doc__)
        return 2
    if len(sys.argv) == 2:
        devices = [(sys.argv[1], None, [])]
    else:
        print("Looking for WiiM devices...")
        devices = find()
    if not devices:
        print(
            "None found. Check that the WiiM is on and on the same network, and that your terminal "
            "is allowed under System Settings > Privacy & Security > Local Network. Apple's Terminal "
            "needs no permission.\n"
            "You can also give the address, shown in the WiiM Home app: "
            "Scripts/wiim-check.py <address>")
        return 1
    OUTPUT.mkdir(parents=True, exist_ok=True)
    answered = 0
    for number, (host, port, fields) in enumerate(devices, 1):
        print("Device {}:".format(number))
        try:
            candidates = addresses(host)
        except OSError:
            print("  Its address could not be found.")
            continue
        for address in candidates:
            report = read(address)
            if report["services"] or report["api"]:
                break
        report["bonjour"] = {"port": port, "fields": fields}
        if report["services"] or report["api"]:
            answered += 1
        path = OUTPUT / "device-{}.json".format(number)
        path.write_text(scrub(json.dumps(report, indent=2, ensure_ascii=False)) + "\n")
        print(BLOCKED if is_blocked(report) else summary(report))
        print("  Saved in {}".format(path))
    return 0 if answered else 1


if __name__ == "__main__":
    sys.exit(main())
