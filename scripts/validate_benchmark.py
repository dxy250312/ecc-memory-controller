"""Validate benchmark result integrity without assuming any policy wins."""
from pathlib import Path
import csv
import json
import math
from collections import defaultdict

ROOT = Path(__file__).resolve().parents[1]
E = ROOT / "evidence"


def read(name):
    with (E / name).open(newline="", encoding="utf-8-sig") as f:
        rows = list(csv.DictReader(f))
    assert rows and all(None not in r and None not in r.values() for r in rows), name
    return rows


def main():
    table = read("scrub_benchmark.csv")
    hist = read("scrub_latency_histogram.csv")
    rounds = read("scrub_rounds.csv")
    trace = read("scrub_input_trace.csv")
    faults = read("scrub_fault_accumulation.csv")
    assert len(table) == 64 and len(faults) == 384
    assert len({(r["load"], r["case"]) for r in table}) == 64
    h = defaultdict(list)
    rs = defaultdict(list)
    traces = defaultdict(list)
    for r in hist:
        h[(r["load"], r["case"])].append((int(r["completed_latency_cycles"]), int(r["count"])))
    for r in rounds:
        rs[(r["load"], r["case"])].append(r)
    for r in trace:
        traces[r["load"]].append(r)
    for row in table:
        key = row["load"], row["case"]
        i = lambda k: int(row[k])
        assert i("arrived") == i("completed") + i("unfinished")
        assert i("arrived") == i("accepted") + i("not_accepted")
        assert 0 <= i("accepted") - i("completed") <= 1
        assert len(traces[row["load"]]) == i("arrived")
        assert sum(n for _, n in h[key]) == i("completed")
        assert math.isclose(sum(l * n for l, n in h[key]) / i("completed"), float(row["mean_completed_latency"]), abs_tol=0.000001)
        cumulative = 0
        for latency, count in sorted(h[key]):
            cumulative += count
            if cumulative * 100 >= i("completed") * 99:
                assert latency == i("p99_completed_latency")
                break
        durations = [int(r["duration_cycles"]) for r in rs[key]]
        assert len(durations) == i("complete_rounds")
        assert max(durations, default=0) == i("max_complete_round_cycles")
        assert sum(durations) + i("incomplete_round_age") == i("window_cycles")
        assert sum(d > i("budget") for d in durations) == i("completed_round_deadline_misses")
        assert i("round_duration_lower_bound") == max(i("max_complete_round_cycles"), i("incomplete_round_age"))
        assert i("revisit_lower_bound") == max(i("max_observed_revisit_cycles"), i("max_right_censored_revisit_age"))
        assert (i("max_observed_revisit_cycles") == -1) == (i("paired_visits") == 0)
    for load in range(4):
        rows = [r for r in table if int(r["load"]) == load]
        assert len({r["sequence_fingerprint"] for r in rows}) == 1
        assert len({r["arrived"] for r in rows}) == 1
        for index, r in enumerate(traces[str(load)]):
            assert int(r["request_index"]) == index
            assert 0 <= int(r["arrival_cycle"]) < 65536
        by_case = {int(r["case"]): r for r in rows}
        # With both mode3 mechanisms disabled, only idle grants remain (mode0).
        # With feedback disabled and guard128 enabled, mode3 equals fixed128.
        config_fields = {"case", "mode", "limit", "feedback", "guard"}
        for left, right in [(0, 15), (10, 13)]:
            for field in by_case[left]:
                if field not in config_fields:
                    assert by_case[left][field] == by_case[right][field], (load, left, right, field)
    for r in faults:
        repaired = int(r["first_repaired_before_second"])
        assert int(r["ce_immediately_after_second"]) == repaired
        assert int(r["ue_immediately_after_second"]) == 1 - repaired
        assert int(r["address"]) == 255
        assert int(r["first_fault_cycle"]) in (100, 1700, 6000)
        if repaired:
            assert int(r["first_fault_cycle"]) <= int(r["first_repair_cycle"]) < int(r["first_fault_cycle"]) + int(r["delta_cycles"])
    assert len({(r["case"], r["first_fault_cycle"], r["delta_cycles"]) for r in faults}) == 384
    for phase in (100, 1700, 6000):
        assert sum(int(r["first_fault_cycle"]) == phase for r in faults) == 128
    collision_rows = [r for r in faults if int(r["first_snapshot_collision"]) or int(r["second_snapshot_collision"])]
    out = {
        "passed": True,
        "comparative_cases": len(table),
        "fault_cases": len(faults),
        "immutable_request_rows": len(trace),
        "completed_latency_histogram_rows": len(hist),
        "complete_scan_observations": len(rounds),
        "snapshot_collision_cases": len(collision_rows),
        "snapshot_collision_details": collision_rows,
        "notes": [
            "P99 and mean describe completed requests; unfinished requests remain right-censored.",
            "An observed revisit maximum of -1 means no paired observations.",
            "Revisit lower bound includes end-of-window censoring and initially unvisited addresses.",
            "Fault CE/UE classification is taken immediately after the second flip, before a subsequent scrub operation.",
        ],
    }
    (E / "benchmark_data_validation.json").write_text(json.dumps(out, ensure_ascii=False, indent=2), encoding="utf-8")
    print(json.dumps({k: v for k, v in out.items() if k not in ("notes", "snapshot_collision_details")}, ensure_ascii=False))


if __name__ == "__main__":
    main()
