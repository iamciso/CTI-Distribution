"""Valida un paquete STIX de cti-case con las librerías de referencia: python3 check-case.py BUNDLE CASO.

stix2 (OASIS) comprueba el esquema y los identificadores; misp-stix es el conversor que usa MISP al importar.
"""
import json
import sys

import stix2
from misp_stix_converter import ExternalSTIX2toMISPParser

raw = json.load(open(sys.argv[1]))
bundle = stix2.parse(raw, allow_custom=True)
kinds = {}
for obj in bundle.objects:
    kinds.setdefault(obj["type"], []).append(obj)
ids = [o["id"] for o in raw["objects"]]
assert len(ids) == len(set(ids)), "identificadores repetidos"

# Toda referencia apunta a algo del paquete.
for obj in raw["objects"]:
    for ref in obj.get("object_refs", []) + obj.get("object_marking_refs", []) + [obj.get("created_by_ref", ids[0])]:
        assert ref in ids, f"{obj['id']} apunta a {ref}, que no está"
    if obj["type"] in ("report", "indicator", "observed-data", "note"):
        assert obj.get("object_marking_refs"), f"{obj['id']} sin TLP"

# Los observables llevan el identificador determinista que calcula la librería.
classes = {"file": stix2.File, "url": stix2.URL, "domain-name": stix2.DomainName, "ipv4-addr": stix2.IPv4Address,
           "ipv6-addr": stix2.IPv6Address, "email-addr": stix2.EmailAddress}
for kind, cls in classes.items():
    for obj in kinds.get(kind, []):
        props = {k: v for k, v in json.loads(obj.serialize()).items() if k not in ("id", "type", "spec_version")}
        assert cls(**props).id == obj["id"], f"identificador no determinista: {obj['id']}"

report = kinds["report"][0]
assert report["name"] == 'Campaña "Ñandú" contra ejemplo.es', report["name"]
assert "correos falsos" in report["description"]
assert len(kinds["observed-data"]) == 3, "dos ficheros y una captura"
assert sorted(i["pattern"] for i in kinds["indicator"]) == sorted([
    "[domain-name:value = 'malo.ejemplo.es']", "[ipv4-addr:value = '203.0.113.7']",
    "[url:value = 'https://malo.ejemplo.es/a?b=1|2']", "[email-addr:value = 'estafa@ejemplo.es']",
    "[file:hashes.'SHA-256' = '" + "ab" * 32 + "']"]), [i["pattern"] for i in kinds["indicator"]]
assert "ana" not in {o.get("name") for o in raw["objects"]}

parser = ExternalSTIX2toMISPParser()
parser.load_stix_bundle(bundle)
parser.parse_stix_bundle()
assert not parser.errors, parser.errors
event = json.loads(parser.misp_event.to_json())
text = json.dumps(event)
for value in ("malo.ejemplo.es", "203.0.113.7", "estafa@ejemplo.es", "ab" * 32):
    assert value in text, f"MISP pierde {value}"
tags = {t["name"].lower() for t in event.get("Tag", [])} | {
    t["name"].lower() for a in event.get("Attribute", []) for t in a.get("Tag", [])}
assert any("amber+strict" in t for t in tags), f"MISP no recibe el TLP: {tags}"
print(f"stix2 y misp-stix: {len(ids)} objetos, evento MISP '{event['info']}' con {tags}")
