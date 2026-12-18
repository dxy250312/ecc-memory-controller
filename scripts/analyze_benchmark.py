"""Describe measured tradeoffs, without assuming progress feedback wins.

Compare nearest faster and slower fixed-threshold cases using observed paired
revisit intervals. This is a finite synthetic window, not a deadline proof.
"""
from pathlib import Path
import csv
import json

ROOT = Path(__file__).resolve().parents[1]
E = ROOT / "evidence"


def describe(row):
    fields = ["case", "mode", "limit", "budget", "feedback", "guard", "completed_per_1000_cycles",
              "mean_completed_latency", "p99_completed_latency", "unfinished", "oldest_unfinished_age",
              "complete_rounds", "max_complete_round_cycles", "max_observed_revisit_cycles",
              "max_right_censored_revisit_age", "unvisited_addresses", "completed_round_deadline_misses"]
    return {k: row[k] for k in fields}


def main():
    with (E / "scrub_benchmark.csv").open(newline="", encoding="utf-8-sig") as stream:
        table = [{k: (v if k == "sequence_fingerprint" else float(v) if "." in v else int(v))
                  for k, v in r.items()} for r in csv.DictReader(stream)]
    results = []
    for load in range(4):
        group = [r for r in table if r["load"] == load]
        fixed = [r for r in group if r["mode"] == 2]
        for target in [r for r in group if r["case"] in (11, 12)]:
            target_revisit = target["max_observed_revisit_cycles"]
            valid = [r for r in fixed if r["paired_visits"] > 0 and r["unvisited_addresses"] == 0]
            faster = [r for r in valid if r["max_observed_revisit_cycles"] <= target_revisit]
            slower = [r for r in valid if r["max_observed_revisit_cycles"] >= target_revisit]
            # At equal measured timeliness and throughput, select the baseline
            # with the better latency, not whichever CSV row happened to be first.
            near_fast = min(faster, key=lambda r: (target_revisit-r["max_observed_revisit_cycles"], -r["completed_per_1000_cycles"], r["p99_completed_latency"], r["mean_completed_latency"])) if faster else None
            near_slow = min(slower, key=lambda r: (r["max_observed_revisit_cycles"]-target_revisit, -r["completed_per_1000_cycles"], r["p99_completed_latency"], r["mean_completed_latency"])) if slower else None
            comparisons = []
            for label, baseline in [("nearest_fixed_at_least_as_timely", near_fast), ("nearest_fixed_no_more_timely", near_slow)]:
                if baseline is None:
                    comparisons.append({"selection": label, "baseline": None})
                    continue
                comparisons.append({
                    "selection": label,
                    "baseline": describe(baseline),
                    "throughput_change_percent": 100*(target["completed_per_1000_cycles"] / baseline["completed_per_1000_cycles"]-1),
                    "observed_revisit_change_percent": 100*(target_revisit / baseline["max_observed_revisit_cycles"]-1),
                    "p99_change_cycles": target["p99_completed_latency"]-baseline["p99_completed_latency"],
                    "mean_latency_change_cycles": target["mean_completed_latency"]-baseline["mean_completed_latency"],
                    "unfinished_change": target["unfinished"]-baseline["unfinished"],
                })
            dominates = []
            dominated_by = []
            latency_dominates = []
            latency_dominated_by = []
            three_axis_dominates = []
            three_axis_dominated_by = []
            def dominates_both(a, b):
                # Only throughput and observed revisit are used for this frontier.
                return (a["completed_per_1000_cycles"] >= b["completed_per_1000_cycles"] and
                        a["max_observed_revisit_cycles"] <= b["max_observed_revisit_cycles"] and
                        (a["completed_per_1000_cycles"] > b["completed_per_1000_cycles"] or
                         a["max_observed_revisit_cycles"] < b["max_observed_revisit_cycles"]))
            def dominates_latency(a, b):
                return (a["p99_completed_latency"] <= b["p99_completed_latency"] and
                        a["max_observed_revisit_cycles"] <= b["max_observed_revisit_cycles"] and
                        (a["p99_completed_latency"] < b["p99_completed_latency"] or
                         a["max_observed_revisit_cycles"] < b["max_observed_revisit_cycles"]))
            def dominates_three(a, b):
                weak = (a["completed_per_1000_cycles"] >= b["completed_per_1000_cycles"] and
                        a["p99_completed_latency"] <= b["p99_completed_latency"] and
                        a["max_observed_revisit_cycles"] <= b["max_observed_revisit_cycles"])
                strict = (a["completed_per_1000_cycles"] > b["completed_per_1000_cycles"] or
                          a["p99_completed_latency"] < b["p99_completed_latency"] or
                          a["max_observed_revisit_cycles"] < b["max_observed_revisit_cycles"])
                return weak and strict
            for baseline in valid:
                if dominates_both(target, baseline): dominates.append(baseline["limit"])
                if dominates_both(baseline, target): dominated_by.append(baseline["limit"])
                if dominates_latency(target, baseline): latency_dominates.append(baseline["limit"])
                if dominates_latency(baseline, target): latency_dominated_by.append(baseline["limit"])
                if dominates_three(target, baseline): three_axis_dominates.append(baseline["limit"])
                if dominates_three(baseline, target): three_axis_dominated_by.append(baseline["limit"])
            results.append({"load": load, "target": describe(target), "comparisons": comparisons,
                            "dominates_fixed_limits_on_two_measured_axes": dominates,
                            "dominated_by_fixed_limits_on_two_measured_axes": dominated_by,
                            "dominates_fixed_limits_on_p99_revisit": latency_dominates,
                            "dominated_by_fixed_limits_on_p99_revisit": latency_dominated_by,
                            "dominates_fixed_limits_on_throughput_p99_revisit": three_axis_dominates,
                            "dominated_by_fixed_limits_on_throughput_p99_revisit": three_axis_dominated_by})
    payload = {
        "interpretation": "Finite-window descriptive comparisons; observed paired revisit is not a guaranteed upper bound. Completed-request latency excludes unfinished requests, which are reported separately. Two-axis throughput/revisit relations omit latency and cannot establish overall dominance. Three-axis relations add P99 but still omit hardware cost and use completed-request latency. Read all comparisons with backlog and censoring.",
        "comparisons": results,
    }
    (E / "benchmark_pareto_analysis.json").write_text(json.dumps(payload, ensure_ascii=False, indent=2), encoding="utf-8")
    for r in results:
        print("load", r["load"], "progress_budget", r["target"]["budget"],
              "dominates", r["dominates_fixed_limits_on_two_measured_axes"],
              "dominated_by", r["dominated_by_fixed_limits_on_two_measured_axes"])


if __name__ == "__main__":
    main()
