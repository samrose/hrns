package main

import (
	"fmt"
	"io"
	"sort"
	"sync"
)

// metrics holds the collector's own metrics and writes them in the Prometheus
// text format. The Collector scrapes them.
type metrics struct {
	mu       sync.Mutex
	counters map[string]float64
	gauges   map[string]float64
}

var metricHelp = map[string]string{
	"cilogs_runs_collected_total":         "Run attempts whose log lines were sent.",
	"cilogs_runs_skipped_total":           "Run attempts that were not collected, by reason.",
	"cilogs_log_lines_sent_total":         "Log lines sent to the Collector.",
	"cilogs_log_bytes_sent_total":         "Bytes of log text sent to the Collector.",
	"cilogs_runs_truncated_total":         "Run attempts whose logs were cut at the size limit.",
	"cilogs_logs_expired_total":           "Run attempts whose logs GitHub no longer has.",
	"cilogs_rate_limited_total":           "Times that the GitHub API refused a request because of a rate limit.",
	"cilogs_errors_total":                 "Errors of the collector, by kind.",
	"cilogs_polls_total":                  "Completed polls of the GitHub API.",
	"cilogs_webhook_events_total":         "Webhook events received, by result.",
	"cilogs_github_rate_limit_remaining":  "Requests that remain in the current GitHub API rate limit window.",
	"cilogs_last_poll_timestamp_seconds":  "Time of the last completed poll.",
	"cilogs_collection_enabled":           "1 if a GitHub token is present and log collection is on.",
}

func newMetrics() *metrics {
	m := &metrics{counters: map[string]float64{}, gauges: map[string]float64{}}
	// Start the important counters at zero, so that a dashboard shows 0 and not "no data".
	for _, k := range []string{"cilogs_runs_collected_total", "cilogs_log_lines_sent_total", "cilogs_log_bytes_sent_total",
		"cilogs_runs_truncated_total", "cilogs_logs_expired_total", "cilogs_rate_limited_total", "cilogs_polls_total"} {
		m.counters[k] = 0
	}
	return m
}

// add increases a counter. `labels` is the text between the braces, for
// example `reason="filtered"`, or "".
func (m *metrics) add(name, labels string, n float64) {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.counters[key(name, labels)] += n
}

func (m *metrics) setGauge(name string, v float64) {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.gauges[name] = v
}

func key(name, labels string) string {
	if labels == "" {
		return name
	}
	return name + "{" + labels + "}"
}

func baseName(k string) string {
	for i, c := range k {
		if c == '{' {
			return k[:i]
		}
	}
	return k
}

func (m *metrics) write(w io.Writer) {
	m.mu.Lock()
	defer m.mu.Unlock()
	dump := func(values map[string]float64, kind string) {
		keys := make([]string, 0, len(values))
		for k := range values {
			keys = append(keys, k)
		}
		sort.Strings(keys)
		seen := map[string]bool{}
		for _, k := range keys {
			b := baseName(k)
			if !seen[b] {
				seen[b] = true
				fmt.Fprintf(w, "# HELP %s %s\n# TYPE %s %s\n", b, metricHelp[b], b, kind)
			}
			fmt.Fprintf(w, "%s %g\n", k, values[k])
		}
	}
	dump(m.counters, "counter")
	dump(m.gauges, "gauge")
}
