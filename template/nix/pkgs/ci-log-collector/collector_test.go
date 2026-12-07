package main

import (
	"testing"
	"time"
)

// The expected IDs come from a run of the GitHub receiver (Collector contrib
// 0.166.0) with run 12345, attempt 1, job (check run) 777.
func TestIDsAgreeWithTheGitHubReceiver(t *testing.T) {
	cases := []struct{ name, got, want string }{
		{"trace", traceID(12345, 1), "5c89a9ce56397ace4b0fd1e7c1e458a5"},
		{"root span", rootSpanID(12345, 1), "c502e123463f2eea"},
		{"job span", jobSpanID(777), "9065691a4a717534"},
		{"step span", stepSpanID(777, "Run tests"), "a8ba9fd7627fff12"},
	}
	for _, c := range cases {
		if c.got != c.want {
			t.Errorf("%s ID: got %s, want %s", c.name, c.got, c.want)
		}
	}
}

func at(s string) *time.Time {
	v, err := time.Parse(time.RFC3339, s)
	if err != nil {
		panic(err)
	}
	return &v
}

func TestParseJobLog(t *testing.T) {
	steps := []ghStep{
		{Name: "Set up job", Number: 1, Conclusion: "success", StartedAt: at("2026-12-01T10:00:00Z"), CompletedAt: at("2026-12-01T10:00:02Z")},
		{Name: "Run tests", Number: 2, Conclusion: "failure", StartedAt: at("2026-12-01T10:00:02Z"), CompletedAt: at("2026-12-01T10:00:09Z")},
		{Name: "Upload", Number: 3, Conclusion: "skipped", StartedAt: at("2026-12-01T10:00:09Z"), CompletedAt: at("2026-12-01T10:00:09Z")},
	}
	text := "\xef\xbb\xbf2026-12-01T10:00:00.5000000Z Starting\r\n" +
		"2026-12-01T10:00:03.0000000Z go test ./...\n" +
		"2026-12-01T10:00:03.0000000Z go test ./...\n" + // same time and text: must stay two lines
		"a line without a timestamp\n" +
		"2026-12-01T10:00:09.4000000Z ##[error]Process completed with exit code 1.\n"
	lines := parseJobLog([]byte(text), steps)
	if len(lines) != 5 {
		t.Fatalf("got %d lines, want 5", len(lines))
	}
	if lines[0].Text != "Starting" || lines[0].Step.Name != "Set up job" {
		t.Errorf("line 0: %+v", lines[0])
	}
	if lines[1].Step.Name != "Run tests" {
		t.Errorf("line 1 step: %s", lines[1].Step.Name)
	}
	if !lines[2].Time.After(lines[1].Time) || !lines[3].Time.After(lines[2].Time) {
		t.Errorf("times must increase: %v %v %v", lines[1].Time, lines[2].Time, lines[3].Time)
	}
	if lines[3].Text != "a line without a timestamp" {
		t.Errorf("line 3: %q", lines[3].Text)
	}
	// The skipped step has no lines. The last line belongs to the failed step.
	if lines[4].Step.Name != "Run tests" {
		t.Errorf("line 4 step: %s", lines[4].Step.Name)
	}
	if n, s := severity(lines[4].Text); n != 17 || s != "ERROR" {
		t.Errorf("severity: %d %s", n, s)
	}
}

func TestStateSurvivesRestart(t *testing.T) {
	dir := t.TempDir()
	s, err := loadState(dir, "owner/repo")
	if err != nil {
		t.Fatal(err)
	}
	s.Runs[runKey(1, 1)] = &runRecord{Status: statusCollected, At: time.Now()}
	s.addError("CI", "failure")
	if err := s.save(); err != nil {
		t.Fatal(err)
	}
	again, err := loadState(dir, "owner/repo")
	if err != nil {
		t.Fatal(err)
	}
	if r := again.Runs[runKey(1, 1)]; r == nil || r.Status != statusCollected {
		t.Errorf("the run record was not read back: %+v", r)
	}
	if len(again.Errors) != 1 || again.Errors[0].Count != 1 {
		t.Errorf("the errors counter was not read back: %+v", again.Errors)
	}
}
