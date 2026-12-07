#!/usr/bin/env python3
"""Writes the four Grafana dashboards of the template.

The dashboards are our own work. The reference project
vipulgupta2048/github-actions-observability gave the general idea of
"one counter and one histogram from spans" only (see DECISIONS.md).

    python3 tools/gen-dashboards.py

Output: template/observability/grafana/dashboards/*.json (committed files).
"""
import json
import pathlib

OUT = pathlib.Path(__file__).resolve().parent.parent / "template" / "observability" / "grafana" / "dashboards"
PROM = {"type": "prometheus", "uid": "prometheus"}
LOKI = {"type": "loki", "uid": "loki"}
TEMPO = {"type": "tempo", "uid": "tempo"}

CALLS = "traces_span_metrics_calls_total"
DUR = "traces_span_metrics_duration_seconds"
NO_TRACE = "No trace data. Traces come from GitHub webhooks (see README-devenv.md, \"With a public address\")."
NO_LOGS = "No log lines. Logs need GITHUB_TOKEN in .env, or run the replay test."
NO_VCS = "No version-control metrics. The scrape needs GITHUB_TOKEN in .env."

# Label filters. `F` is for span metrics.
F = 'github_repository=~"$repository", github_workflow=~"$workflow", github_branch=~"$branch"'
LOG_SEL = '{service_name="github-actions", github_repository=~"$repository", github_workflow=~"$workflow"}'
LOG_BRANCH = '| github_branch=~"$branch"'


def inc(metric, selector, by, window):
    """Increase of a counter in `window`, grouped by `by`.

    PromQL `increase()` gives 0 for a series whose first sample is already 1.
    CI series are new all the time (a new branch is a new series), so this
    expression subtracts the value one window ago, and uses 0 if there was none.
    """
    grp = f"sum by ({by})" if by else "sum"
    cur = f"{grp} ({metric}{{{selector}}})"
    old = f"{grp} ({metric}{{{selector}}} offset {window})"
    return f"clamp_min({cur} - ({old} or {cur} * 0), 0)"


def quantile(q, selector, by, window):
    by_le = f"le, {by}" if by else "le"
    return f"histogram_quantile({q}, {inc(DUR + '_bucket', selector, by_le, window)})"


def average(selector, by, window):
    return f"{inc(DUR + '_sum', selector, by, window)} / ({inc(DUR + '_count', selector, by, window)} > 0)"


_id = [0]


def panel(title, kind, x, y, w, h, targets, description="", no_value=None, unit=None, options=None, overrides=None,
          datasource=PROM, defaults=None, transformations=None, interval=None):
    _id[0] += 1
    cfg = {"defaults": dict(defaults or {}), "overrides": overrides or []}
    if no_value:
        cfg["defaults"]["noValue"] = no_value
    if unit:
        cfg["defaults"]["unit"] = unit
    p = {"id": _id[0], "title": title, "type": kind, "description": description, "datasource": datasource,
         "gridPos": {"x": x, "y": y, "w": w, "h": h}, "targets": targets, "fieldConfig": cfg, "options": options or {}}
    if transformations:
        p["transformations"] = transformations
    if interval:
        p["interval"] = interval
    return p


def row(title, y):
    _id[0] += 1
    return {"id": _id[0], "title": title, "type": "row", "collapsed": False, "gridPos": {"x": 0, "y": y, "w": 24, "h": 1}, "panels": []}


def prom(expr, legend="", ref="A", instant=False, fmt=None):
    t = {"refId": ref, "datasource": PROM, "expr": expr, "legendFormat": legend or "__auto", "editorMode": "code",
         "range": not instant, "instant": instant}
    if fmt:
        t["format"] = fmt
    return t


def loki(expr, ref="A", instant=False, max_lines=None):
    t = {"refId": ref, "datasource": LOKI, "expr": expr, "queryType": "instant" if instant else "range", "editorMode": "code"}
    if max_lines:
        t["maxLines"] = max_lines
    return t


def text(title, content, x, y, w, h):
    return panel(title, "text", x, y, w, h, [], options={"mode": "markdown", "content": content}, datasource=None)


def variables(extra=()):
    def query_var(name, label, query):
        return {"name": name, "label": label, "type": "query", "datasource": PROM,
                "query": {"qryType": 1, "query": query, "refId": "var"}, "definition": query,
                "includeAll": True, "allValue": ".*", "multi": False, "refresh": 2, "sort": 1,
                "current": {"selected": True, "text": "All", "value": "$__all"}}

    any_metric = '{__name__=~"traces_span_metrics_calls_total|cicd_pipeline_run_errors_total|vcs_change_count"}'
    return {"list": [
        query_var("repository", "Repository", f"label_values({any_metric}, github_repository)"),
        query_var("workflow", "Workflow", f'label_values({CALLS}{{github_repository=~"$repository"}}, github_workflow)'),
        query_var("branch", "Branch", f'label_values({CALLS}{{github_repository=~"$repository", github_workflow=~"$workflow"}}, github_branch)'),
        *extra,
    ]}


def textbox(name, label, value=""):
    return {"name": name, "label": label, "type": "textbox", "query": value, "current": {"text": value, "value": value},
            "options": [{"selected": True, "text": value, "value": value}]}


LINKS = [{"title": "CI dashboards", "type": "dashboards", "tags": ["ci"], "asDropdown": False, "includeVars": True, "keepTime": True}]


def dashboard(uid, title, description, panels, templating, time_from="now-24h", refresh="1m"):
    return {"uid": uid, "title": title, "description": description, "tags": ["ci"], "schemaVersion": 41, "version": 1,
            "editable": True, "graphTooltip": 1, "time": {"from": time_from, "to": "now"}, "refresh": refresh,
            "timezone": "browser", "links": LINKS, "templating": templating, "panels": panels, "annotations": {"list": []}}


STAT = {"reduceOptions": {"calcs": ["lastNotNull"], "fields": "", "values": False}, "colorMode": "value", "graphMode": "none",
        "textMode": "auto", "justifyMode": "auto", "orientation": "auto"}
BARS = {"custom": {"drawStyle": "bars", "fillOpacity": 70, "stacking": {"mode": "normal", "group": "A"}, "lineWidth": 0}, "min": 0}
LINES = {"custom": {"drawStyle": "line", "lineWidth": 2, "fillOpacity": 5, "showPoints": "auto", "spanNulls": True}, "min": 0}
LEGEND = {"legend": {"displayMode": "list", "placement": "bottom", "showLegend": True}, "tooltip": {"mode": "multi", "sort": "desc"}}
TABLE = {"showHeader": True, "cellHeight": "sm", "footer": {"show": False}}
LOGS = {"showTime": True, "wrapLogMessage": True, "enableLogDetails": True, "sortOrder": "Ascending", "dedupStrategy": "none",
        "prettifyLogMessage": False, "showLabels": False}
RUN = 'github_span_type="run", ' + F
JOB = 'github_span_type="job", ' + F
STEP = 'github_span_type="step", ' + F
STEP_ERR = 'github_span_type="step", status_code="STATUS_CODE_ERROR", ' + F
NOT_OK = 'github_conclusion!~"success|skipped|neutral"'
CONCLUSION_COLORS = [
    {"matcher": {"id": "byName", "options": name}, "properties": [{"id": "color", "value": {"mode": "fixed", "fixedColor": color}}]}
    for name, color in [("success", "green"), ("failure", "red"), ("cancelled", "orange"), ("timed_out", "purple"), ("skipped", "gray")]]


def organize(rename, exclude=(), order=()):
    return {"id": "organize", "options": {"renameByName": rename, "excludeByName": {k: True for k in exclude},
                                          "indexByName": {k: i for i, k in enumerate(order)}}}


# --------------------------------------------------------------------------- 1. Overview
def overview():
    W = "$__range"
    I = "$__interval"
    p = [
        row("Runs (from webhook traces)", 0),
        panel("Runs", "stat", 0, 1, 4, 4, [prom(inc(CALLS, RUN, "", W), instant=True)], no_value=NO_TRACE, options=STAT,
              description="Completed workflow runs in the selected period. Source: one span for each run."),
        panel("Failure rate", "stat", 4, 1, 4, 4,
              [prom(f"{inc(CALLS, RUN + ', ' + NOT_OK, '', W)} / ({inc(CALLS, RUN, '', W)} > 0)", instant=True)],
              no_value=NO_TRACE, unit="percentunit", options=STAT,
              defaults={"thresholds": {"mode": "absolute", "steps": [{"color": "green", "value": None}, {"color": "orange", "value": 0.1}, {"color": "red", "value": 0.3}]}},
              description="Runs that did not succeed (failure, cancelled, timed out), divided by all runs."),
        panel("Run duration, median", "stat", 8, 1, 4, 4, [prom(quantile(0.5, RUN, "", W), instant=True)], no_value=NO_TRACE, unit="s", options=STAT),
        panel("Run duration, 95th percentile", "stat", 12, 1, 4, 4, [prom(quantile(0.95, RUN, "", W), instant=True)], no_value=NO_TRACE, unit="s", options=STAT,
              description="95 of 100 runs were faster than this value."),
        panel("Queue time, 95th percentile", "stat", 16, 1, 4, 4,
              [prom(quantile(0.95, 'github_span_type="queue", ' + F, "", W), instant=True)], no_value=NO_TRACE, unit="s", options=STAT,
              description="Time that a job waited for a runner (from job creation to job start)."),
        panel("Pipeline errors (cicd.pipeline.run.errors)", "stat", 20, 1, 4, 4,
              [prom(inc("cicd_pipeline_run_errors_total", 'github_repository=~"$repository", cicd_pipeline_name=~"$workflow"', "", W), instant=True)],
              no_value="0", options=STAT,
              description="Failed, cancelled and timed-out run attempts that the CI log collector found by polling. This panel works without webhooks. It has no branch filter."),

        panel("Runs over time by conclusion", "timeseries", 0, 5, 12, 8,
              [prom(inc(CALLS, RUN, "github_conclusion", I), "{{github_conclusion}}")],
              no_value=NO_TRACE, defaults=BARS, options=LEGEND, overrides=CONCLUSION_COLORS, interval="5m"),
        panel("Failure rate by workflow", "timeseries", 12, 5, 12, 8,
              [prom(f"{inc(CALLS, RUN + ', ' + NOT_OK, 'github_workflow', I)} / ({inc(CALLS, RUN, 'github_workflow', I)} > 0)", "{{github_workflow}}")],
              no_value=NO_TRACE, unit="percentunit", defaults={**LINES, "max": 1}, options=LEGEND, interval="30m"),

        panel("Workflow duration: median and 95th percentile", "timeseries", 0, 13, 12, 8,
              [prom(quantile(0.5, RUN, "github_workflow", I), "{{github_workflow}} median", "A"),
               prom(quantile(0.95, RUN, "github_workflow", I), "{{github_workflow}} p95", "B")],
              no_value=NO_TRACE, unit="s", defaults=LINES, options=LEGEND, interval="30m"),
        panel("Queue time: median and 95th percentile", "timeseries", 12, 13, 12, 8,
              [prom(quantile(0.5, 'github_span_type="queue", ' + F, "", I), "median", "A"),
               prom(quantile(0.95, 'github_span_type="queue", ' + F, "", I), "p95", "B")],
              no_value=NO_TRACE, unit="s", defaults=LINES, options=LEGEND, interval="30m"),

        panel("Slowest jobs (mean duration in the period)", "table", 0, 21, 12, 9,
              [prom(f"topk(15, {average(JOB, 'github_workflow, github_job', W)})", instant=True, fmt="table")],
              no_value=NO_TRACE, options=TABLE,
              transformations=[organize({"github_workflow": "Workflow", "github_job": "Job", "Value": "Mean duration"}, ["Time"], ["github_workflow", "github_job", "Value"]),
                               {"id": "sortBy", "options": {"sort": [{"field": "Mean duration", "desc": True}]}}],
              overrides=[{"matcher": {"id": "byName", "options": "Mean duration"}, "properties": [{"id": "unit", "value": "s"}]}]),
        panel("Slowest steps (mean duration in the period)", "table", 12, 21, 12, 9,
              [prom(f"topk(15, {average(STEP, 'github_workflow, github_job, span_name', W)})", instant=True, fmt="table")],
              no_value=NO_TRACE, options=TABLE,
              transformations=[organize({"github_workflow": "Workflow", "github_job": "Job", "span_name": "Step", "Value": "Mean duration"}, ["Time"],
                                        ["github_workflow", "github_job", "span_name", "Value"]),
                               {"id": "sortBy", "options": {"sort": [{"field": "Mean duration", "desc": True}]}}],
              overrides=[{"matcher": {"id": "byName", "options": "Mean duration"}, "properties": [{"id": "unit", "value": "s"}]}]),

        row("Pipeline errors (from polling, no webhook necessary)", 30),
        panel("cicd.pipeline.run.errors by workflow and error type", "timeseries", 0, 31, 16, 8,
              [prom(inc("cicd_pipeline_run_errors_total", 'github_repository=~"$repository", cicd_pipeline_name=~"$workflow"', "cicd_pipeline_name, error_type", I),
                    "{{cicd_pipeline_name}}: {{error_type}}")],
              no_value="No errors in this period (or no GITHUB_TOKEN in .env).", defaults=BARS, options=LEGEND, interval="5m",
              description="The OpenTelemetry CI/CD convention counter. error.type is the GitHub conclusion: failure, cancelled, timed_out, startup_failure."),
        panel("CI log collector", "stat", 16, 31, 8, 8,
              [prom("sum(cilogs_runs_collected_total)", "runs collected", "A", instant=True),
               prom("sum(cilogs_logs_expired_total)", "logs expired", "B", instant=True),
               prom("sum(cilogs_rate_limited_total)", "rate limited", "C", instant=True),
               prom("min(cilogs_github_rate_limit_remaining)", "API requests left", "D", instant=True)],
              no_value="-", options={**STAT, "textMode": "value_and_name", "colorMode": "none"},
              description="The collector's own counters from its start: runs whose logs it sent, runs whose logs GitHub had deleted, and API rate limit events."),
    ]
    return dashboard("ci-overview", "CI overview", "Runs, failures, durations and queue time of GitHub Actions workflows.", p, variables())


# --------------------------------------------------------------------------- 2. Run detail
def run_detail():
    runs_logs = (f'sum by (github_run_id, github_run_attempt, github_workflow, github_branch, github_conclusion, github_sha, github_run_url, trace_id) '
                 f'(count_over_time({LOG_SEL} {LOG_BRANCH} [$__range]))')
    to_run = "/d/ci-run/ci-run-detail?${__url_time_range}&var-repository=${repository}&var-workflow=${workflow}&var-branch=${branch}"
    p = [
        text("How to use", "Select a run in one of the two tables. **Runs with logs** works in every mode. "
             "**Runs with traces** needs webhooks. The panels below then show that run: its spans with durations, "
             "and the log text of its failed steps.", 0, 0, 24, 2),
        panel("Runs with logs (select one)", "table", 0, 2, 12, 7, [loki(runs_logs, instant=True)], datasource=LOKI, no_value=NO_LOGS, options=TABLE,
              transformations=[organize({"github_run_id": "Run", "github_run_attempt": "Attempt", "github_workflow": "Workflow", "github_branch": "Branch",
                                         "github_conclusion": "Conclusion", "Value #A": "Lines", "trace_id": "Trace ID"},
                                        ["Time", "github_sha", "github_run_url"],
                                        ["github_run_id", "github_run_attempt", "github_workflow", "github_branch", "github_conclusion", "Value #A", "trace_id"])],
              overrides=[{"matcher": {"id": "byName", "options": "Run"}, "properties": [{"id": "links", "value": [
                  {"title": "Show this run", "url": to_run + "&var-trace_id=${__data.fields[\"trace_id\"]}&var-tempo_trace="}]}]}]),
        panel("Runs with traces (select one)", "table", 12, 2, 12, 7,
              [{"refId": "A", "datasource": TEMPO, "queryType": "traceql", "tableType": "traces", "limit": 50,
                "query": '{resource.service.name="github-actions" && span.github.span_type="run" && resource.github.repository=~"$repository" && resource.github.workflow=~"$workflow" && resource.github.branch=~"$branch"}'}],
              datasource=TEMPO, no_value=NO_TRACE, options=TABLE,
              overrides=[{"matcher": {"id": "byName", "options": "traceID"}, "properties": [{"id": "links", "value": [
                  {"title": "Show this run", "url": to_run + "&var-trace_id=${__value.raw}&var-tempo_trace=${__value.raw}"}]}]}]),

        panel("Span tree of the run (step durations)", "traces", 0, 9, 24, 14,
              [{"refId": "A", "datasource": TEMPO, "queryType": "traceql", "query": "$tempo_trace"}], datasource=TEMPO, no_value=NO_TRACE,
              description="The run as a tree: workflow, jobs, queue time and steps. Select a run in \"Runs with traces\". "
                          "Click a span, then \"Logs for this span\", to read its log lines."),
        panel("Spans of the run", "table", 0, 23, 24, 8,
              [{"refId": "A", "datasource": TEMPO, "queryType": "traceql", "tableType": "spans", "limit": 20, "spss": 100,
                "query": '{trace:id="$trace_id"} | select(span.github.span_type, span.github.conclusion, resource.github.job)'}],
              datasource=TEMPO, no_value=NO_TRACE, options=TABLE,
              description="The same spans as a list. This panel shows \"no trace data\" for a run that has only logs."),

        panel("Log text of the failed steps", "logs", 0, 31, 24, 12,
              [loki(f'{LOG_SEL} | trace_id="$trace_id" | github_step_conclusion="failure"', max_lines=5000)], datasource=LOKI, no_value=NO_LOGS, options=LOGS,
              description="Only the lines that a failed step wrote. A line in the same second as a step change can belong to the adjacent step."),
        panel("All collected log lines of the run", "logs", 0, 43, 24, 12,
              [loki(f'{LOG_SEL} | trace_id="$trace_id"', max_lines=5000)], datasource=LOKI, no_value=NO_LOGS, options=LOGS,
              description="With the default setting, only the failed jobs of a run are collected."),
    ]
    extra = [textbox("trace_id", "Trace ID of the run"), {**textbox("tempo_trace", "Trace in Tempo"), "hide": 2}]
    return dashboard("ci-run", "CI run detail", "One run: span tree with step durations, and the log text of its failed steps.", p, variables(extra), refresh="")


# --------------------------------------------------------------------------- 3. Failures
def failures():
    failed_sel = '{service_name="github-actions", github_conclusion!="success", github_repository=~"$repository", github_workflow=~"$workflow"}'
    table_q = (f'sum by (github_repository, github_workflow, github_branch, github_run_id, github_run_attempt, github_conclusion, github_run_url, trace_id) '
               f'(count_over_time({failed_sel} {LOG_BRANCH} [$__range]))')
    steps_q = (f'topk(15, count by (github_workflow, github_job, github_step) (sum by (github_workflow, github_job, github_step, github_run_id, github_run_attempt) '
               f'(count_over_time({failed_sel} {LOG_BRANCH} | github_step_conclusion="failure" [$__range]))))')
    to_run = ("/d/ci-run/ci-run-detail?${__url_time_range}&var-repository=${repository}&var-workflow=${workflow}&var-branch=${branch}"
              "&var-trace_id=${__data.fields[\"trace_id\"]}&var-tempo_trace=")
    p = [
        panel("Recent failed runs", "table", 0, 0, 24, 9, [loki(table_q, instant=True)], datasource=LOKI, options=TABLE,
              no_value="No failed runs with logs in this period. " + NO_LOGS,
              description="One line for each failed, cancelled or timed-out run attempt whose logs were collected. Works without webhooks.",
              transformations=[organize({"github_repository": "Repository", "github_workflow": "Workflow", "github_branch": "Branch", "github_run_id": "Run",
                                         "github_run_attempt": "Attempt", "github_conclusion": "Conclusion", "github_run_url": "GitHub", "trace_id": "Trace ID",
                                         "Value #A": "Log lines"}, ["Time"],
                                        ["github_run_id", "github_run_attempt", "github_repository", "github_workflow", "github_branch", "github_conclusion",
                                         "Value #A", "github_run_url", "trace_id"]),
                               {"id": "sortBy", "options": {"sort": [{"field": "Run", "desc": True}]}}],
              overrides=[
                  {"matcher": {"id": "byName", "options": "Run"}, "properties": [{"id": "links", "value": [{"title": "Open the run detail", "url": to_run}]}]},
                  {"matcher": {"id": "byName", "options": "GitHub"}, "properties": [{"id": "links", "value": [{"title": "Open the run in GitHub", "url": "${__value.raw}", "targetBlank": True}]}]},
              ]),
        panel("Most frequent failing steps (from logs)", "table", 0, 9, 12, 9, [loki(steps_q, instant=True)], datasource=LOKI, options=TABLE,
              no_value="No failed steps in this period. " + NO_LOGS,
              description="The number of run attempts in which the step failed. Works without webhooks.",
              transformations=[organize({"github_workflow": "Workflow", "github_job": "Job", "github_step": "Step", "Value #A": "Failed runs"}, ["Time"],
                                        ["github_workflow", "github_job", "github_step", "Value #A"]),
                               {"id": "sortBy", "options": {"sort": [{"field": "Failed runs", "desc": True}]}}]),
        panel("Most frequent failing steps (from traces)", "table", 12, 9, 12, 9,
              [prom(f"topk(15, {inc(CALLS, STEP_ERR, 'github_workflow, github_job, span_name', '$__range')} > 0)",
                    instant=True, fmt="table")],
              no_value=NO_TRACE, options=TABLE,
              transformations=[organize({"github_workflow": "Workflow", "github_job": "Job", "span_name": "Step", "Value": "Failures"}, ["Time"],
                                        ["github_workflow", "github_job", "span_name", "Value"]),
                               {"id": "sortBy", "options": {"sort": [{"field": "Failures", "desc": True}]}}]),
        panel("Log search", "logs", 0, 18, 24, 14,
              [loki(f'{LOG_SEL} {LOG_BRANCH} |~ "(?i)$search"', max_lines=2000)], datasource=LOKI, options={**LOGS, "sortOrder": "Descending"},
              no_value="No log line matches. " + NO_LOGS,
              description="Searches the collected log text. The search text is a regular expression without case. Open a line to see its run, step and trace."),
    ]
    return dashboard("ci-failures", "CI failures", "Failed runs, the steps that fail most often, and a search in the log text.", p,
                     variables([textbox("search", "Search text", "error|fail")]))


# --------------------------------------------------------------------------- 4. Version control
def vcs():
    R = 'github_repository=~"$repository"'
    RB = R + ', vcs_ref_head_name=~"$branch"'
    p = [
        text("Source", "These metrics come from the GitHub receiver scrape (GitHub API). They need `GITHUB_TOKEN` in `.env`. "
             "The workflow variable does not apply to this dashboard.", 0, 0, 24, 2),
        panel("Open pull requests", "stat", 0, 2, 4, 4, [prom(f'sum(vcs_change_count{{vcs_change_state="open", {R}}})', instant=True)], no_value=NO_VCS, options=STAT),
        panel("Merged pull requests", "stat", 4, 2, 4, 4, [prom(f'sum(vcs_change_count{{vcs_change_state="merged", {R}}})', instant=True)], no_value=NO_VCS, options=STAT,
              description="Merged in the lookback period of the receiver (30 days)."),
        panel("Time to merge, median", "stat", 8, 2, 4, 4, [prom(f"quantile(0.5, vcs_change_time_to_merge_seconds{{{RB}}})", instant=True)], no_value=NO_VCS, unit="s", options=STAT),
        panel("Time to approval, median", "stat", 12, 2, 4, 4, [prom(f"quantile(0.5, vcs_change_time_to_approval_seconds{{{RB}}})", instant=True)], no_value=NO_VCS, unit="s", options=STAT),
        panel("Branches", "stat", 16, 2, 4, 4, [prom(f'sum(vcs_ref_count{{vcs_ref_type="branch", {R}}})', instant=True)], no_value=NO_VCS, options=STAT),
        panel("Repositories", "stat", 20, 2, 4, 4, [prom("sum(vcs_repository_count)", instant=True)], no_value=NO_VCS, options=STAT,
              description="Repositories that the scrape query finds."),

        panel("Pull requests by state", "timeseries", 0, 6, 12, 8,
              [prom(f"sum by (github_repository, vcs_change_state) (vcs_change_count{{{R}}})", "{{github_repository}}: {{vcs_change_state}}")],
              no_value=NO_VCS, defaults=LINES, options=LEGEND),
        panel("Time to merge and time to approval (median)", "timeseries", 12, 6, 12, 8,
              [prom(f"quantile(0.5, vcs_change_time_to_merge_seconds{{{RB}}})", "time to merge", "A"),
               prom(f"quantile(0.5, vcs_change_time_to_approval_seconds{{{RB}}})", "time to approval", "B")],
              no_value=NO_VCS, unit="s", defaults=LINES, options=LEGEND),

        panel("Oldest open pull requests", "table", 0, 14, 12, 9,
              [prom(f'topk(15, max by (github_repository, vcs_ref_head_name) (vcs_change_duration_seconds{{vcs_change_state="open", {RB}}}))', instant=True, fmt="table")],
              no_value=NO_VCS, options=TABLE,
              transformations=[organize({"github_repository": "Repository", "vcs_ref_head_name": "Branch", "Value": "Open for"}, ["Time"],
                                        ["github_repository", "vcs_ref_head_name", "Value"]),
                               {"id": "sortBy", "options": {"sort": [{"field": "Open for", "desc": True}]}}],
              overrides=[{"matcher": {"id": "byName", "options": "Open for"}, "properties": [{"id": "unit", "value": "s"}]}]),
        panel("Oldest branches", "table", 12, 14, 12, 9,
              [prom(f"topk(15, max by (github_repository, vcs_ref_head_name) (vcs_ref_time_seconds{{{RB}}}))", instant=True, fmt="table")],
              no_value=NO_VCS, options=TABLE,
              transformations=[organize({"github_repository": "Repository", "vcs_ref_head_name": "Branch", "Value": "Age"}, ["Time"],
                                        ["github_repository", "vcs_ref_head_name", "Value"]),
                               {"id": "sortBy", "options": {"sort": [{"field": "Age", "desc": True}]}}],
              overrides=[{"matcher": {"id": "byName", "options": "Age"}, "properties": [{"id": "unit", "value": "s"}]}]),

        panel("Branch size: lines changed against the default branch", "table", 0, 23, 12, 9,
              [prom(f"topk(15, sum by (github_repository, vcs_ref_head_name) (vcs_ref_lines_delta{{{RB}}}))", instant=True, fmt="table")],
              no_value=NO_VCS, options=TABLE,
              transformations=[organize({"github_repository": "Repository", "vcs_ref_head_name": "Branch", "Value": "Lines added + removed"}, ["Time"],
                                        ["github_repository", "vcs_ref_head_name", "Value"])]),
        panel("Branch drift: commits behind the default branch", "table", 12, 23, 12, 9,
              [prom(f'topk(15, max by (github_repository, vcs_ref_head_name) (vcs_ref_revisions_delta{{vcs_revision_delta_direction="behind", {RB}}}))', instant=True, fmt="table")],
              no_value=NO_VCS, options=TABLE,
              transformations=[organize({"github_repository": "Repository", "vcs_ref_head_name": "Branch", "Value": "Commits behind"}, ["Time"],
                                        ["github_repository", "vcs_ref_head_name", "Value"])]),
    ]
    return dashboard("ci-vcs", "CI version control", "Pull request and repository metrics from the GitHub receiver scrape.", p, variables(), time_from="now-7d", refresh="5m")


OUT.mkdir(parents=True, exist_ok=True)
for name, build in [("ci-overview", overview), ("ci-run-detail", run_detail), ("ci-failures", failures), ("ci-vcs", vcs)]:
    _id[0] = 0
    (OUT / f"{name}.json").write_text(json.dumps(build(), indent=2) + "\n")
    print("wrote", OUT / f"{name}.json")
