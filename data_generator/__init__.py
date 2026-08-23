"""Seeded generator for the GTM raw layer.

Emits source-shaped, deliberately messy tables into six `raw_*` schemas. The
statistical signals the warehouse is meant to discover — segment win rates, the
foothold uplift, segment-specific expansion and churn — are declared once in
`config.py` and nowhere else.
"""
