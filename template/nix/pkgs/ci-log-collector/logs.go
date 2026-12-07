package main

import (
	"bytes"
	"strings"
	"time"
)

// One line of a job log.
type logLine struct {
	Time time.Time
	Text string
	Step *ghStep // nil if no step matches the time
}

// parseJobLog splits the log text of one job into lines.
//
// Each line of a GitHub job log starts with a timestamp, for example
// "2026-12-01T10:00:05.1234567Z Run make test". A line without a timestamp
// (a continuation line) gets the time of the line before it.
//
// Loki drops a line that has the same time and the same text as another line
// of the same stream. So each line gets a time that is at least 1 ns later
// than the line before it. The result is the same on each run of this
// function, so a second send of the same log does not make duplicates.
func parseJobLog(text []byte, steps []ghStep) []logLine {
	text = bytes.TrimPrefix(text, []byte("\xef\xbb\xbf"))
	raw := strings.Split(strings.ReplaceAll(string(text), "\r\n", "\n"), "\n")
	lines := make([]logLine, 0, len(raw))
	var prev time.Time
	for _, l := range raw {
		if l == "" {
			continue
		}
		ts, rest, ok := splitTimestamp(l)
		if !ok {
			if prev.IsZero() {
				continue // no time is known yet
			}
			ts, rest = prev, l
		}
		if !ts.After(prev) {
			ts = prev.Add(time.Nanosecond)
		}
		prev = ts
		lines = append(lines, logLine{Time: ts, Text: rest, Step: stepAt(steps, ts)})
	}
	return lines
}

func splitTimestamp(l string) (time.Time, string, bool) {
	i := strings.IndexByte(l, ' ')
	stamp, rest := l, ""
	if i >= 0 {
		stamp, rest = l[:i], l[i+1:]
	}
	if len(stamp) < 20 || stamp[len(stamp)-1] != 'Z' {
		return time.Time{}, "", false
	}
	ts, err := time.Parse(time.RFC3339Nano, stamp)
	if err != nil {
		return time.Time{}, "", false
	}
	return ts, rest, true
}

// stepAt gives the step that was in progress at time t: the last step that
// started at or before t. The GitHub API gives step times in full seconds, so
// a line in the same second as a step change can go to the adjacent step.
func stepAt(steps []ghStep, t time.Time) *ghStep {
	var found *ghStep
	for i := range steps {
		s := &steps[i]
		if s.StartedAt == nil || s.Conclusion == "skipped" {
			continue
		}
		if !s.StartedAt.After(t) && (found == nil || !s.StartedAt.Before(*found.StartedAt)) {
			found = s
		}
	}
	return found
}

// severity reads the GitHub workflow commands for errors and warnings.
func severity(text string) (int, string) {
	switch {
	case strings.Contains(text, "##[error]"):
		return 17, "ERROR"
	case strings.Contains(text, "##[warning]"):
		return 13, "WARN"
	default:
		return 9, "INFO"
	}
}
