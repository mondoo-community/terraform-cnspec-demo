#!/usr/bin/env python3
"""Prepare cnspec SARIF reports for GitHub code scanning.

cnspec writes SARIF 2.1.0 with GitHub-friendly metadata (security-severity,
tags, remediation help, fingerprints). Two things still need adjusting before
the upload gives clean alerts:

  hcl   cnspec reports a failing resource once for its block and once for each
        nested block (`release_channel`, `ip_allocation_policy`, ...). One
        misconfigured GKE cluster becomes a dozen alerts. This mode keeps one
        result per (check, resource block) and drops passing checks.

  plan  A Terraform plan has no file or line numbers, so cnspec reports plan
        findings against the plan asset only (a SARIF logical location).
        GitHub needs a file and a line. This mode finds the failing resources
        in each result, resolves their addresses (module.x.type.name[key]) to
        the `resource` block in the .tf source, and writes one result per
        block. With --hcl-sarif it also tags findings that the static HCL scan
        missed as `plan-only`: values that come from tfvars, variables,
        for_each or module inputs.

Only the Python standard library is used. The .tf parser assumes the code is
`terraform fmt`-formatted: top-level blocks start in column 0 and end with a
`}` in column 0.

Both modes set the run's automationDetails.id to --category (default
cnspec-terraform-hcl / cnspec-terraform-plan). cnspec derives that id from
the asset name, and upload-sarif keeps an existing id instead of applying its
own `category` input. Two scans whose asset names share a prefix would then
land in one code scanning category and replace each other's alerts.

With --summary-md the script also appends a Markdown summary (score, checks,
alerts by severity, top findings) to a file, for example $GITHUB_STEP_SUMMARY.

Usage:
  cnspec_sarif_for_github.py hcl  --in hcl.sarif  --out hcl.github.sarif --tf-root terraform/gcp
  cnspec_sarif_for_github.py plan --in plan.sarif --out plan.github.sarif \\
      --plan-json tfplan.json --tf-root terraform/gcp [--hcl-sarif hcl.github.sarif]
"""

import argparse
import hashlib
import json
import os
import re
import sys

BLOCK_START = re.compile(r'^(resource|data|module)\s+"([^"]+)"(?:\s+"([^"]+)")?\s*\{')
RESOURCE_CHANGE = re.compile(r"^(\s*)\d+: terraform\.plan\.resourceChange \{\s*$")
ADDRESS = re.compile(r'^\s*address: "((?:[^"\\]|\\.)*)"\s*$')
STRING_PAIR = re.compile(r'^\s*([A-Za-z0-9_\-]+): "((?:[^"\\]|\\.)*)"\s*$')
RULE_SUFFIX = re.compile(r"-terraform-(hcl|plan)$")
MQL_TYPES = re.compile(r"""(?:terraform\.resources\(\s*|type\s*==\s*)['"]([a-z0-9_]+)['"]""")


def warn(msg):
    print(f"::warning::{msg}" if os.environ.get("GITHUB_ACTIONS") else f"warning: {msg}", file=sys.stderr)


# ---------------------------------------------------------------------------
# .tf source index
# ---------------------------------------------------------------------------

class SourceIndex:
    """Top-level blocks of every .tf file, keyed by file."""

    def __init__(self):
        self._files = {}

    def blocks(self, path):
        path = os.path.normpath(path)
        if path not in self._files:
            self._files[path] = self._parse(path)
        return self._files[path]

    @staticmethod
    def _parse(path):
        blocks = []
        try:
            with open(path, encoding="utf-8") as f:
                lines = f.read().splitlines()
        except OSError:
            return blocks
        start = None
        for i, line in enumerate(lines, start=1):
            if start is None:
                m = BLOCK_START.match(line)
                if m:
                    start = (i, m.group(1), m.group(2), m.group(3))
                    if line.rstrip().endswith("}") and line.count("{") == line.count("}"):
                        blocks.append(_block(path, start, i))
                        start = None
            elif line.rstrip() == "}":
                blocks.append(_block(path, start, i))
                start = None
        return blocks

    def enclosing(self, path, line):
        for b in self.blocks(path):
            if b["start"] <= line <= b["end"]:
                return b
        return None

    def find_type(self, root, rtypes):
        """All resource blocks of the given types anywhere below root."""
        found = []
        for dirpath, dirnames, filenames in os.walk(root):
            dirnames[:] = sorted(d for d in dirnames if d != ".terraform" and not d.startswith("."))
            for fn in sorted(filenames):
                if fn.endswith(".tf"):
                    found += [b for b in self.blocks(os.path.join(dirpath, fn))
                              if b["kind"] == "resource" and b["type"] in rtypes]
        return found

    def find_resource(self, directory, rtype, name, mode="resource"):
        try:
            names = sorted(os.listdir(directory))
        except OSError:
            return None
        for fn in names:
            if not fn.endswith(".tf"):
                continue
            for b in self.blocks(os.path.join(directory, fn)):
                if b["kind"] == mode and b["type"] == rtype and b["name"] == name:
                    return b
        return None


def _block(path, start, end):
    line, kind, a, b = start
    return {"path": path, "start": line, "end": end, "kind": kind, "type": a, "name": b}


# ---------------------------------------------------------------------------
# helpers
# ---------------------------------------------------------------------------

def load_json(path):
    with open(path, encoding="utf-8") as f:
        return json.load(f)


def write_json(path, data):
    with open(path, "w", encoding="utf-8") as f:
        json.dump(data, f, indent=1)
        f.write("\n")


def physical(result):
    for loc in result.get("locations") or []:
        if "physicalLocation" in loc:
            return loc["physicalLocation"]
    return None


def base_rule(rule_id):
    return RULE_SUFFIX.sub("", rule_id)


def rel(path):
    return os.path.relpath(path).replace(os.sep, "/")


def fingerprint(*parts):
    return hashlib.sha256("|".join(parts).encode()).hexdigest()


def tag_rule(run, rule_index, tag):
    rules = run.get("tool", {}).get("driver", {}).get("rules", [])
    if rule_index is not None and 0 <= rule_index < len(rules):
        tags = rules[rule_index].setdefault("properties", {}).setdefault("tags", [])
        if tag not in tags:
            tags.append(tag)


def rule_types(run, result):
    """Resource types a check looks at, read from its MQL (for count-style checks)."""
    rules = run.get("tool", {}).get("driver", {}).get("rules", [])
    i = result.get("ruleIndex")
    mql = rules[i].get("properties", {}).get("mql", "") if i is not None and 0 <= i < len(rules) else ""
    return set(MQL_TYPES.findall(mql))


def failing(results):
    return [r for r in results if r.get("kind", "fail") == "fail"]


# ---------------------------------------------------------------------------
# hcl mode
# ---------------------------------------------------------------------------

def tidy_hcl(sarif, index, tf_root):
    before = after = 0
    for run in sarif.get("runs", []):
        results = run.get("results", [])
        before += len(results)
        expanded = []
        for r in failing(results):
            if physical(r):
                expanded.append(r)
                continue
            # Count-style checks ("no resource of type X may exist") carry no file
            # location. Point them at every block of the type the check names.
            blocks = index.find_type(tf_root, rule_types(run, r))
            if not blocks:
                warn(f"{r['ruleId']}: no file location; pointing at {rel(os.path.join(tf_root, 'main.tf'))}")
                blocks = [{"path": os.path.join(tf_root, "main.tf"), "start": 1, "end": 1}]
            for b in blocks:
                new = json.loads(json.dumps(r))
                new["locations"] = [{"physicalLocation": {
                    "artifactLocation": {"uri": rel(b["path"])},
                    "region": {"startLine": b["start"], "endLine": b["end"]},
                }}]
                new["partialFingerprints"] = {"cnspecTerraformHcl/v1": fingerprint(r["ruleId"], rel(b["path"]), str(b["start"]))}
                expanded.append(new)

        kept, seen = [], {}
        for r in expanded:
            loc = physical(r)
            uri = loc["artifactLocation"]["uri"]
            region = loc.get("region", {})
            block = index.enclosing(uri, region.get("startLine", 0))
            key = (r["ruleId"], uri, block["start"] if block else region.get("startLine"))
            if key in seen:
                # Prefer the result that covers the whole resource block.
                prev = seen[key]
                if block and region.get("startLine") == block["start"] and physical(prev)["region"].get("startLine") != block["start"]:
                    kept[kept.index(prev)] = r
                    seen[key] = r
                continue
            seen[key] = r
            kept.append(r)
        run["results"] = kept
        after += len(kept)
    return before, after


# ---------------------------------------------------------------------------
# plan mode
# ---------------------------------------------------------------------------

def module_dirs(plan, tf_root):
    """Map module path tuples, e.g. ('network',), to source directories."""
    dirs = {(): tf_root}

    def walk(module, path, directory):
        for name, call in (module.get("module_calls") or {}).items():
            source = call.get("source", "")
            sub = os.path.normpath(os.path.join(directory, source)) if source.startswith(".") else None
            dirs[path + (name,)] = sub
            if sub:
                walk(call.get("module") or {}, path + (name,), sub)

    walk(plan.get("configuration", {}).get("root_module", {}), (), tf_root)
    return dirs


def parse_address(address):
    """module.a.module.b.google_x.name["key"] -> (('a','b'), 'resource', 'google_x', 'name')."""
    parts, buf, depth, quote = [], "", 0, False
    for ch in address:
        if ch == '"' and depth:
            quote = not quote
        if not quote and ch == "[":
            depth += 1
        elif not quote and ch == "]":
            depth -= 1
        if ch == "." and not depth and not quote:
            parts.append(buf)
            buf = ""
        else:
            buf += ch
    parts.append(buf)
    mods = []
    while len(parts) >= 2 and parts[0] == "module":
        mods.append(re.sub(r"\[.*\]$", "", parts[1]))
        parts = parts[2:]
    mode = "resource"
    if parts and parts[0] == "data":
        mode, parts = "data", parts[1:]
    if len(parts) < 2:
        return None
    return tuple(mods), mode, parts[0], re.sub(r"\[.*\]$", "", parts[1])


def flatten_strings(value, out):
    if isinstance(value, dict):
        for k, v in value.items():
            if isinstance(v, str):
                out.add((k, v))
            else:
                flatten_strings(v, out)
    elif isinstance(value, list):
        for v in value:
            flatten_strings(v, out)
    return out


def split_resource_changes(text):
    """Split a cnspec failure message into the printed terraform.plan.resourceChange entries."""
    entries, current, indent = [], None, None
    for line in text.splitlines():
        m = RESOURCE_CHANGE.match(line)
        if m:
            if current:
                entries.append(current)
            current, indent = [line], len(m.group(1))
            continue
        if current is not None:
            stripped = len(line) - len(line.lstrip())
            if line.strip() and stripped <= indent and not line.strip().startswith("}"):
                entries.append(current)
                current = None
                continue
            current.append(line)
            if line.strip() == "}" and stripped == indent:
                entries.append(current)
                current = None
    if current:
        entries.append(current)
    return entries


def identify(entry, plan_changes):
    """Return the plan address that a printed resourceChange entry refers to."""
    for line in entry:
        m = ADDRESS.match(line)
        if m:
            return m.group(1).replace('\\"', '"')
    printed = set()
    for line in entry:
        m = STRING_PAIR.match(line)
        if m:
            printed.add((m.group(1), m.group(2).replace('\\"', '"')))
    if not printed:
        return None
    best, best_score, tie = None, 0, False
    for rc in plan_changes:
        score = len(printed & rc["_strings"])
        if score > best_score:
            best, best_score, tie = rc["address"], score, False
        elif score == best_score and score:
            tie = True
    return None if tie else best


def locate_plan(sarif, plan, tf_root, index, hcl_keys):
    dirs = module_dirs(plan, tf_root)
    changes = []
    for rc in plan.get("resource_changes", []):
        rc = dict(rc)
        rc["_strings"] = flatten_strings((rc.get("change") or {}).get("after") or {}, set())
        changes.append(rc)
    fallback = os.path.join(tf_root, "main.tf")

    stats = {"in": 0, "out": 0, "unresolved": 0, "plan_only": 0}
    for run in sarif.get("runs", []):
        out = {}
        for r in failing(run.get("results", [])):
            stats["in"] += 1
            addresses = []
            for entry in split_resource_changes(r.get("message", {}).get("text", "")):
                addr = identify(entry, changes)
                if addr and addr not in addresses:
                    addresses.append(addr)
            if not addresses:
                # Count-style checks print a number, not resources: use the types in the MQL.
                types = rule_types(run, r)
                addresses = [rc["address"] for rc in changes if rc.get("type") in types]
            if not addresses:
                stats["unresolved"] += 1
                warn(f"{r['ruleId']}: could not tell which resource failed; pointing at {rel(fallback)}")
                addresses = [None]

            for addr in addresses:
                block = None
                if addr:
                    parsed = parse_address(addr)
                    if parsed:
                        mods, mode, rtype, name = parsed
                        directory = dirs.get(mods)
                        if directory:
                            block = index.find_resource(directory, rtype, name, mode)
                    if not block:
                        warn(f"{r['ruleId']}: no source block found for {addr}")
                path = block["path"] if block else fallback
                start, end = (block["start"], block["end"]) if block else (1, 1)
                key = (r["ruleId"], rel(path), start)
                if key in out:
                    if addr and addr not in out[key]["_addresses"]:
                        out[key]["_addresses"].append(addr)
                    continue
                new = json.loads(json.dumps(r))
                new["_addresses"] = [addr] if addr else []
                new["locations"] = [{
                    "physicalLocation": {
                        "artifactLocation": {"uri": rel(path)},
                        "region": {"startLine": start, "endLine": end},
                    },
                    "logicalLocations": r.get("locations", [{}])[0].get("logicalLocations", []),
                }]
                new["_key"] = key
                out[key] = new

        results = []
        for new in out.values():
            rule_id, uri, start = new.pop("_key")
            addresses = new.pop("_addresses")
            title, _, detail = new["message"]["text"].partition("\n")
            plan_only = hcl_keys is not None and (base_rule(rule_id), uri, start) not in hcl_keys
            header = title
            if addresses:
                header += "\n\nResources in the Terraform plan:\n" + "\n".join(f"  - {a}" for a in addresses)
            if plan_only:
                stats["plan_only"] += 1
                header = (
                    "[plan-only] The static HCL scan cannot see this: the insecure value comes from "
                    "tfvars, a variable, for_each or a module input, and only the plan resolves it.\n\n" + header
                )
                new.setdefault("properties", {}).setdefault("tags", []).append("plan-only")
                tag_rule(run, new.get("ruleIndex"), "plan-only")
            new["message"] = {"text": header + "\n" + detail}
            new["partialFingerprints"] = {"cnspecTerraformPlan/v1": fingerprint(rule_id, uri, *sorted(addresses) or [str(start)])}
            results.append(new)
        run["results"] = results
        run["columnKind"] = run.get("columnKind", "utf16CodeUnits")
        stats["out"] += len(results)
    return stats


def hcl_location_keys(path, index):
    keys = set()
    for run in load_json(path).get("runs", []):
        for r in failing(run.get("results", [])):
            loc = physical(r)
            if not loc:
                continue
            uri = loc["artifactLocation"]["uri"]
            line = loc.get("region", {}).get("startLine", 0)
            block = index.enclosing(uri, line)
            keys.add((base_rule(r["ruleId"]), rel(uri), block["start"] if block else line))
    return keys


# ---------------------------------------------------------------------------
# job summary
# ---------------------------------------------------------------------------

SEVERITY_ORDER = ["CRITICAL", "HIGH", "MEDIUM", "LOW", "INFO", "NONE"]


def severity(result):
    sev = (result.get("properties") or {}).get("severity") or "NONE"
    return sev.upper() if sev.upper() in SEVERITY_ORDER else "NONE"


def summary_markdown(sarif, title, max_rows=15):
    repo, sha = os.environ.get("GITHUB_REPOSITORY"), os.environ.get("GITHUB_SHA")
    server = os.environ.get("GITHUB_SERVER_URL", "https://github.com")
    lines = [f"### {title}", ""]
    for run in sarif.get("runs", []):
        props = run.get("properties") or {}
        results = run.get("results", [])
        by_sev = {s: 0 for s in SEVERITY_ORDER}
        for r in results:
            by_sev[severity(r)] += 1
        plan_only = sum(1 for r in results if "plan-only" in (r.get("properties") or {}).get("tags", []))
        lines += [
            "| Asset | Score | Checks failed / total | GitHub alerts |",
            "|---|---|---|---|",
            f"| {props.get('asset', '?')} | {props.get('score', '?')} ({props.get('grade', '?')}) "
            f"| {props.get('checksFailed', '?')} / {props.get('checksTotal', '?')} "
            f"| {len(results)}" + (f" ({plan_only} plan-only)" if plan_only else "") + " |",
            "",
            " · ".join(f"**{s.title()}** {n}" for s, n in by_sev.items() if n),
            "",
        ]
        if not results:
            continue
        lines += ["| Severity | Check | Location |", "|---|---|---|"]
        rules = run.get("tool", {}).get("driver", {}).get("rules", [])
        ordered = sorted(results, key=lambda r: SEVERITY_ORDER.index(severity(r)))
        for r in ordered[:max_rows]:
            i = r.get("ruleIndex")
            name = rules[i].get("name", r["ruleId"]) if i is not None and i < len(rules) else r["ruleId"]
            if "plan-only" in (r.get("properties") or {}).get("tags", []):
                name += " *(plan-only)*"
            loc = physical(r)
            where = "?"
            if loc:
                uri, reg = loc["artifactLocation"]["uri"], loc.get("region", {})
                where = f"`{uri}:{reg.get('startLine', 1)}`"
                if repo and sha:
                    where = (f"[{uri}:{reg.get('startLine', 1)}]({server}/{repo}/blob/{sha}/{uri}"
                             f"#L{reg.get('startLine', 1)}-L{reg.get('endLine', reg.get('startLine', 1))})")
            lines.append(f"| {severity(r).title()} | {name} | {where} |")
        if len(results) > max_rows:
            lines.append(f"\n…and {len(results) - max_rows} more in the Security tab.")
        lines.append("")
    return "\n".join(lines) + "\n"


# ---------------------------------------------------------------------------

def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("mode", choices=["hcl", "plan"])
    ap.add_argument("--in", dest="src", required=True, help="SARIF file written by cnspec")
    ap.add_argument("--out", required=True, help="SARIF file to write")
    ap.add_argument("--plan-json", help="plan mode: output of `terraform show -json`")
    ap.add_argument("--tf-root", required=True, help="root module directory that was scanned / planned")
    ap.add_argument("--hcl-sarif", help="plan mode: processed HCL SARIF, to tag plan-only findings")
    ap.add_argument("--summary-md", help="append a Markdown summary to this file (e.g. $GITHUB_STEP_SUMMARY)")
    ap.add_argument("--category", help="code scanning category (default: cnspec-terraform-<mode>)")
    args = ap.parse_args()

    sarif = load_json(args.src)
    index = SourceIndex()

    if args.mode == "hcl":
        before, after = tidy_hcl(sarif, index, os.path.normpath(args.tf_root))
        print(f"hcl: {before} cnspec results -> {after} alerts (passing checks and nested-block duplicates removed)")
    else:
        if not args.plan_json:
            ap.error("plan mode needs --plan-json")
        hcl_keys = hcl_location_keys(args.hcl_sarif, index) if args.hcl_sarif else None
        stats = locate_plan(sarif, load_json(args.plan_json), os.path.normpath(args.tf_root), index, hcl_keys)
        print(
            f"plan: {stats['in']} failing checks -> {stats['out']} alerts on .tf source"
            f" ({stats['plan_only']} plan-only, {stats['unresolved']} unresolved)"
        )

    category = args.category or f"cnspec-terraform-{args.mode}"
    for run in sarif.get("runs", []):
        details = run.setdefault("automationDetails", {})
        details["id"] = f"{category}/"

    write_json(args.out, sarif)

    if args.summary_md:
        title = "cnspec · Terraform HCL" if args.mode == "hcl" else "cnspec · Terraform plan"
        with open(args.summary_md, "a", encoding="utf-8") as f:
            f.write(summary_markdown(sarif, title))


if __name__ == "__main__":
    main()
