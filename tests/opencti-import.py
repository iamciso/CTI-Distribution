"""Importa en un OpenCTI real un caso de cti-case y comprueba lo que llega. Lo lanza check-podman.sh."""
import json
import sys
from pathlib import Path

from pycti import OpenCTIApiClient

env = dict(line.split("=", 1) for line in (Path.home() / "cti-stacks/opencti/.env").read_text().splitlines()
           if "=" in line and not line.startswith("#"))
api = OpenCTIApiClient("http://localhost:8080", env["OPENCTI_ADMIN_TOKEN"].strip(), log_level="error")
path = sys.argv[1]
name = next(o["name"] for o in json.load(open(path))["objects"] if o["type"] == "report")


def by_name(value):
    return {"mode": "and", "filterGroups": [], "filters": [{"key": "name", "values": [value]}]}


for _ in range(2):  # la segunda importación debe actualizar, no duplicar
    api.stix2.import_bundle_from_file(path, update=True)
reports = api.report.list(filters=by_name(name))
assert len(reports) == 1, f"{len(reports)} informes en vez de 1"
report = api.report.read(id=reports[0]["id"])
marks = [m["definition"] for m in report["objectMarking"]]
kinds = sorted({o["entity_type"] for o in report["objects"]})
assert marks == ["TLP:AMBER+STRICT"], marks
assert {"Indicator", "Observed-Data", "StixFile", "Domain-Name"} <= set(kinds), kinds
indicators = api.indicator.list(filters=by_name("malo.ejemplo.es"))
assert len(indicators) == 1, indicators
print(f"OpenCTI: informe '{name}' con {marks} y {len(report['objects'])} objetos: {', '.join(kinds)}")
