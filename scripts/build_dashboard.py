"""Generates charts/cardsharp/dashboards/cardsharp.json.

Written as code rather than exported from the Grafana UI so the dashboard
reviews like any other change: every panel, query and threshold is here.
Run: python3 scripts/build_dashboard.py
"""
import json
from pathlib import Path

DS = {"type": "prometheus", "uid": "prometheus"}
panels = []
_id = 0


def panel(title, targets, x, y, w, h, kind="timeseries", unit="short", desc="", thresholds=None, decimals=None, extra=None):
    global _id
    _id += 1
    p = {
        "id": _id, "type": kind, "title": title, "description": desc, "datasource": DS,
        "gridPos": {"x": x, "y": y, "w": w, "h": h},
        "targets": [{"datasource": DS, "expr": e, "legendFormat": l, "refId": chr(65 + i)} for i, (e, l) in enumerate(targets)],
        "fieldConfig": {"defaults": {"unit": unit}, "overrides": []},
        "options": {},
    }
    if decimals is not None:
        p["fieldConfig"]["defaults"]["decimals"] = decimals
    if thresholds:
        p["fieldConfig"]["defaults"]["thresholds"] = {"mode": "absolute", "steps": thresholds}
        p["fieldConfig"]["defaults"]["color"] = {"mode": "thresholds"}
    if kind == "timeseries":
        p["fieldConfig"]["defaults"]["custom"] = {"lineWidth": 2, "fillOpacity": 8, "showPoints": "never"}
        p["options"] = {"legend": {"displayMode": "list", "placement": "bottom"}, "tooltip": {"mode": "multi"}}
    if kind == "stat":
        p["options"] = {"reduceOptions": {"calcs": ["lastNotNull"]}, "colorMode": "value", "graphMode": "area", "textMode": "value"}
    if extra:
        p.update(extra)
    panels.append(p)


def row(title, y):
    global _id
    _id += 1
    panels.append({"id": _id, "type": "row", "title": title, "collapsed": False, "gridPos": {"x": 0, "y": y, "w": 24, "h": 1}, "panels": []})


RED, AMBER, GREEN = "#e5484d", "#f5a524", "#30a46c"

row("Service level objectives", 0)
panel("Freshness budget left (3d)", [("cardsharp:freshness_budget_remaining", "")], 0, 1, 6, 5, "stat", "percentunit",
      "Share of the error budget for '99% scored within 500 ms' still unspent over three days.",
      [{"color": RED, "value": None}, {"color": AMBER, "value": 0.25}, {"color": GREEN, "value": 0.5}], 1)
panel("Ingest budget left (3d)", [("cardsharp:ingest_budget_remaining", "")], 6, 1, 6, 5, "stat", "percentunit",
      "Share of the error budget for '99.9% of transactions stored' still unspent.",
      [{"color": RED, "value": None}, {"color": AMBER, "value": 0.25}, {"color": GREEN, "value": 0.5}], 1)
panel("Scored within 500 ms (5m)", [("1 - cardsharp:freshness_errors:ratio_rate5m", "")], 12, 1, 6, 5, "stat", "percentunit",
      "", [{"color": RED, "value": None}, {"color": AMBER, "value": 0.99}, {"color": GREEN, "value": 0.995}], 2)
panel("Duplicate alerts (must be 0)", [("sum(cardsharp_console_duplicate_alerts_total) or vector(0)", "")], 18, 1, 6, 5, "stat", "short",
      "Exactly-once witness. Any non-zero value pages.", [{"color": GREEN, "value": None}, {"color": RED, "value": 1}])
panel("Error budget burn rate", [
    ("cardsharp:freshness_errors:ratio_rate1h / 0.01", "freshness 1h"),
    ("cardsharp:freshness_errors:ratio_rate6h / 0.01", "freshness 6h"),
    ("cardsharp:ingest_errors:ratio_rate1h / 0.001", "ingest 1h"),
], 0, 6, 24, 7, unit="x", desc="1x spends the budget exactly over the SLO window. 14.4x for an hour pages; 6x for six hours opens a ticket.",
    extra={"fieldConfig": {"defaults": {"unit": "x", "custom": {"lineWidth": 2, "fillOpacity": 0, "showPoints": "never",
           "thresholdsStyle": {"mode": "line"}}, "thresholds": {"mode": "absolute", "steps": [{"color": "transparent", "value": None},
           {"color": AMBER, "value": 6}, {"color": RED, "value": 14.4}]}}, "overrides": []}})

row("Pipeline", 13)
panel("Throughput", [
    ("sum(rate(cardsharp_gateway_accepted_total[1m]))", "accepted by gateway"),
    ("sum(rate(cardsharp_scorer_records_total{outcome=\"scored\"}[1m]))", "scored"),
    ("sum(rate(cardsharp_scorer_records_total{outcome=\"dlq\"}[1m]))", "dead-lettered"),
    ("sum(rate(cardsharp_scorer_records_total{outcome=\"duplicate\"}[1m]))", "client retries skipped"),
], 0, 14, 12, 8, unit="reqps")
panel("End-to-end latency (gateway receipt to scorer commit)", [
    ("histogram_quantile(0.5, sum by (le) (rate(cardsharp_e2e_seconds_bucket[1m])))", "p50"),
    ("histogram_quantile(0.95, sum by (le) (rate(cardsharp_e2e_seconds_bucket[1m])))", "p95"),
    ("histogram_quantile(0.99, sum by (le) (rate(cardsharp_e2e_seconds_bucket[1m])))", "p99"),
], 12, 14, 12, 8, unit="s")
panel("Consumer lag", [("max by (group) (cardsharp_consumer_lag)", "{{group}}")], 0, 22, 8, 7, unit="short",
      desc="Records the scorers have not committed yet. KEDA adds a replica per 1,500.")
panel("Scorer replicas and partitions", [
    ("count(cardsharp_scorer_partitions > 0)", "replicas owning partitions"),
    ("sum(cardsharp_scorer_partitions)", "partitions owned"),
], 8, 22, 8, 7, unit="short")
panel("Kafka transaction commit and aborts", [
    ("histogram_quantile(0.99, sum by (le) (rate(cardsharp_scorer_txn_commit_seconds_bucket[1m])))", "commit p99 (s)"),
    ("sum(rate(cardsharp_scorer_txn_aborts_total[5m])) * 60", "aborts per minute"),
], 16, 22, 8, 7)
panel("Gateway request latency", [
    ("histogram_quantile(0.99, sum by (le) (rate(cardsharp_gateway_request_seconds_bucket[1m])))", "p99"),
    ("histogram_quantile(0.5, sum by (le) (rate(cardsharp_gateway_request_seconds_bucket[1m])))", "p50"),
], 0, 29, 12, 7, unit="s")
panel("State restore after rebalance", [
    ("histogram_quantile(0.99, sum by (le) (rate(cardsharp_scorer_restore_seconds_bucket[10m])))", "restore p99"),
    ("sum(cardsharp_scorer_cards)", "cards in memory"),
], 12, 29, 12, 7)

row("Fraud", 36)
panel("Alerts by severity", [("sum by (severity) (rate(cardsharp_alerts_total[5m])) * 60", "{{severity}} / min")], 0, 37, 8, 8)
panel("Which rules are firing", [("sum by (rule) (rate(cardsharp_rule_fired_total[5m])) * 60", "{{rule}}")], 8, 37, 8, 8,
      desc="A rule that suddenly fires far more often is either a new attack or a bug. Both need a human.")
panel("Live quality vs chargebacks", [
    ("max(cardsharp_live_precision)", "precision"),
    ("max(cardsharp_live_recall)", "recall"),
], 16, 37, 5, 8, unit="percentunit")
panel("Flagged merchants", [("max(cardsharp_flagged_merchants)", "")], 21, 37, 3, 8, "stat", "short", "",
      [{"color": GREEN, "value": None}, {"color": RED, "value": 1}])

dash = {
    "title": "cardsharp: fraud pipeline",
    "uid": "cardsharp",
    "tags": ["cardsharp", "slo"],
    "timezone": "browser",
    "refresh": "10s",
    "time": {"from": "now-30m", "to": "now"},
    "schemaVersion": 39,
    "panels": panels,
}
out = Path(__file__).resolve().parent.parent / "charts/cardsharp/dashboards/cardsharp.json"
out.write_text(json.dumps(dash, indent=2) + "\n")
print(f"wrote {out} ({len(panels)} panels)")
