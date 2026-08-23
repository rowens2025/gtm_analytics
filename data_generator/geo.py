"""Jurisdictions and their adjacency graph — the substrate of the foothold model.

Jurisdictions are scattered inside their region's bounding box; each one is wired
to its 2–8 nearest neighbours and the edge list is made symmetric. That produces
genuine geographic clusters, so "do we already have a live customer next door?"
is a real question about the graph rather than a coin flip.
"""
from __future__ import annotations

import numpy as np

from . import config
from .util import Warehouse, choice, fake, rng, uniform_int


SUFFIXES = ["County", "City", "Township", "Borough", "Parish", "District", "Municipality"]


def build(wh: Warehouse) -> dict:
    jur = wh.table("raw_geo", "jurisdiction", ["jurisdiction_id", "name", "region", "state_code"])
    adj = wh.table("raw_geo", "jurisdiction_adjacency", ["jurisdiction_id", "neighbor_jurisdiction_id"])

    jurisdictions: dict[str, dict] = {}
    coords: dict[str, np.ndarray] = {}
    by_region: dict[str, list[str]] = {r: [] for r in config.REGIONS}

    seen_names: set[str] = set()
    for i in range(config.N_JURISDICTIONS):
        jid = f"JUR-{i + 1:03d}"
        region = config.REGIONS[i % len(config.REGIONS)]
        state = choice(config.STATES_BY_REGION[region])

        for _ in range(25):
            name = f"{fake.city()} {choice(SUFFIXES)}"
            if name not in seen_names:
                break
        seen_names.add(name)

        jurisdictions[jid] = {"jurisdiction_id": jid, "name": name, "region": region, "state_code": state}
        coords[jid] = rng.random(2) * 100.0
        by_region[region].append(jid)
        jur.add(jurisdiction_id=jid, name=name, region=region, state_code=state)

    # Nearest-neighbour edges, within region, symmetrised.
    edges: set[tuple[str, str]] = set()
    for region, ids in by_region.items():
        pts = np.vstack([coords[j] for j in ids])
        for idx, jid in enumerate(ids):
            d = np.linalg.norm(pts - pts[idx], axis=1)
            d[idx] = np.inf
            k = uniform_int(2, min(5, len(ids) - 1))
            for n_idx in np.argsort(d)[:k]:
                nid = ids[int(n_idx)]
                edges.add((jid, nid))
                edges.add((nid, jid))

    neighbors: dict[str, list[str]] = {j: [] for j in jurisdictions}
    for a, b in sorted(edges):
        adj.add(jurisdiction_id=a, neighbor_jurisdiction_id=b)
        neighbors[a].append(b)

    return {"jurisdictions": jurisdictions, "neighbors": neighbors}
