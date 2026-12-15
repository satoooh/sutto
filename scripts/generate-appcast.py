#!/usr/bin/env python3
"""Generate a Sparkle 2.11 signed-feed compatible appcast.xml with strict validation."""

import argparse
import base64
import datetime
import email.utils
import html
import os
import re
import sys
import urllib.parse
import xml.etree.ElementTree as ET

SPARKLE_NS = "http://www.andymatuschak.org/xml-namespaces/sparkle"
DC_NS = "http://purl.org/dc/elements/1.1/"
SEMVER_RE = re.compile(r"^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$")


def validate_https_url(url: str, label: str) -> None:
    if any(ord(c) <= 0x20 or ord(c) == 0x7F for c in url):
        raise ValueError(f"{label} contains whitespace or control characters")
    parsed = urllib.parse.urlparse(url)
    try:
        port = parsed.port
    except ValueError as exc:
        raise ValueError(f"{label} has an invalid port") from exc
    if (
        parsed.scheme != "https"
        or not parsed.hostname
        or parsed.username is not None
        or parsed.password is not None
        or (port is not None and not (1 <= port <= 65535))
    ):
        raise ValueError(f"{label} must be an HTTPS URL with a valid hostname and no credentials")


def validate_ed_signature(sig: str) -> None:
    if any(ord(c) <= 0x20 or ord(c) == 0x7F for c in sig):
        raise ValueError("EdDSA signature contains whitespace or control characters")
    try:
        raw = base64.b64decode(sig, validate=True)
    except Exception as exc:
        raise ValueError(f"Invalid Base64 EdDSA signature: {exc}") from exc
    if len(raw) != 64:
        raise ValueError(f"EdDSA signature must decode to 64 bytes (got {len(raw)})")


def main() -> int:
    parser = argparse.ArgumentParser(description="Generate Sparkle 2 appcast.xml for Sutto")
    parser.add_argument("--version", required=True, help="Numeric SemVer release version (e.g. 1.4.0)")
    parser.add_argument("--zip-path", required=True, help="Path to the signed Sutto-<ver>-arm64.zip archive")
    parser.add_argument("--download-url", required=True, help="HTTPS download URL for the archive")
    parser.add_argument("--release-notes-url", required=True, help="HTTPS URL to GitHub Release notes")
    parser.add_argument("--ed-signature", required=True, help="Base64 64-byte Sparkle EdDSA signature")
    parser.add_argument("--bundle-id", default="io.github.satoooh.Sutto")
    parser.add_argument("--min-os", default="14.0")
    parser.add_argument("--output", required=True, help="Output appcast.xml path")
    args = parser.parse_args()

    if not SEMVER_RE.fullmatch(args.version):
        sys.stderr.write(f"ERROR: Version must be a strict numeric SemVer triplet (X.Y.Z): {args.version!r}\n")
        return 1

    if not os.path.isfile(args.zip_path):
        sys.stderr.write(f"ERROR: Archive not found: {args.zip_path}\n")
        return 1

    validate_https_url(args.download_url, "download-url")
    validate_https_url(args.release_notes_url, "release-notes-url")
    ed_sig = args.ed_signature.strip()
    validate_ed_signature(ed_sig)

    length = os.path.getsize(args.zip_path)
    pub_date = email.utils.format_datetime(datetime.datetime.now(datetime.timezone.utc))

    ET.register_namespace("sparkle", SPARKLE_NS)
    ET.register_namespace("dc", DC_NS)

    rss = ET.Element("rss", {"version": "2.0"})
    channel = ET.SubElement(rss, "channel")
    ET.SubElement(channel, "title").text = "Sutto"
    ET.SubElement(channel, "link").text = "https://github.com/satoooh/sutto"
    ET.SubElement(channel, "description").text = "Sutto release updates"
    ET.SubElement(channel, "language").text = "en"
    # Sparkle 2.11 SURequireFeedBundleIdentifier reads sparkle:bundleIdentifier directly under <channel>
    ET.SubElement(channel, f"{{{SPARKLE_NS}}}bundleIdentifier").text = args.bundle_id

    item = ET.SubElement(channel, "item")
    ET.SubElement(item, "title").text = f"Version {args.version}"
    ET.SubElement(item, "pubDate").text = pub_date
    ET.SubElement(item, f"{{{SPARKLE_NS}}}version").text = args.version
    ET.SubElement(item, f"{{{SPARKLE_NS}}}shortVersionString").text = args.version
    ET.SubElement(item, f"{{{SPARKLE_NS}}}minimumSystemVersion").text = args.min_os
    # Inline description is authenticated as part of the signed appcast XML
    safe_ver = html.escape(args.version)
    safe_url = html.escape(args.release_notes_url, quote=True)
    ET.SubElement(item, "description").text = (
        f"<p>Sutto {safe_ver} is available. "
        f'<a href="{safe_url}">View full release notes on GitHub</a>.</p>'
    )

    ET.SubElement(
        item,
        "enclosure",
        {
            "url": args.download_url,
            "length": str(length),
            "type": "application/octet-stream",
            f"{{{SPARKLE_NS}}}edSignature": ed_sig,
            f"{{{SPARKLE_NS}}}os": "macos",
        },
    )

    ET.indent(rss, space="  ")
    xml_bytes = ET.tostring(rss, encoding="utf-8", xml_declaration=True) + b"\n"

    tmp_path = f"{args.output}.tmp"
    with open(tmp_path, "wb") as f:
        f.write(xml_bytes)
    os.replace(tmp_path, args.output)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
