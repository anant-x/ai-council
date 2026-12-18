"""Generate a constrained, stable-channel Sparkle appcast from verified release metadata."""
import base64
import datetime
import email.utils
import re
import sys
import xml.etree.ElementTree as ET
from pathlib import Path
NS = "http://www.andymatuschak.org/xml-namespaces/sparkle"
FEED = "https://raw.githubusercontent.com/anant-x/ai-council/mac-updates/appcast.xml"
ET.register_namespace("sparkle", NS)
def sp(name): return "{" + NS + "}" + name
def version_tuple(version):
    if not re.fullmatch(r"\d+\.\d+\.\d+", version): raise ValueError("Expected numeric version")
    return tuple(map(int, version.split(".")))
def generate(version, archive, signature, output):
    version_tuple(version)
    archive = Path(archive)
    if archive.name != f"AI_Council_Mac_{version}_arm64.zip" or archive.stat().st_size <= 0:
        raise ValueError("Unexpected Mac release archive")
    if len(base64.b64decode(signature, validate=True)) != 64: raise ValueError("Invalid EdDSA signature")
    root = ET.Element("rss", {"version":"2.0"})
    channel = ET.SubElement(root,"channel")
    ET.SubElement(channel,"title").text = "AI Council Stable"
    ET.SubElement(channel,"link").text=FEED
    ET.SubElement(channel,"description").text="Signed stable updates for AI Council on Apple Silicon."
    ET.SubElement(channel,"language").text="en"
    ET.SubElement(channel,sp("bundleIdentifier")).text="com.anantx.aicouncil"
    item=ET.SubElement(channel,"item")
    ET.SubElement(item,"title").text=f"AI Council {version}"
    ET.SubElement(item,sp("version")).text=version
    ET.SubElement(item,sp("shortVersionString")).text=version
    ET.SubElement(item,sp("minimumSystemVersion")).text="13.0"
    ET.SubElement(item,"pubDate").text=email.utils.format_datetime(datetime.datetime.now(datetime.timezone.utc),usegmt=True)
    ET.SubElement(item,"description").text=f"AI Council {version}. See GitHub Releases for the release notes."
    ET.SubElement(item,"enclosure",{
        "url":f"https://github.com/anant-x/ai-council/releases/download/mac-v{version}/{archive.name}",
        sp("edSignature"):signature,"length":str(archive.stat().st_size),"type":"application/octet-stream"
    })
    ET.indent(root,space="  ")
    ET.ElementTree(root).write(output,encoding="utf-8",xml_declaration=True)
def latest(path):
    root=ET.parse(path)
    return max((version_tuple(x.text) for x in root.findall(".//"+sp("version"))),default=(0,0,0))
if __name__=="__main__":
    if len(sys.argv)==4 and sys.argv[1]=="check":
        if version_tuple(sys.argv[2])<=latest(sys.argv[3]):
            raise SystemExit("Refusing to publish a non-increasing stable update.")
    elif len(sys.argv)==5:
        generate(*sys.argv[1:])
    else: raise SystemExit("appcast.py VERSION ARCHIVE SIGNATURE OUTPUT or check VERSION EXISTING_FEED")
