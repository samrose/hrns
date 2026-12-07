package main

import (
	"crypto/sha256"
	"encoding/hex"
	"fmt"
)

// The GitHub receiver of the OpenTelemetry Collector builds its trace and span
// IDs from GitHub identifiers. These functions build the same IDs, so that a
// log line links to the span of its run, job and step.
//
// Source: receiver/githubreceiver/trace_event_handling.go (new*ID functions)
// and the receiver README, section "Traces - Getting Started".

func hashHex(input string) string {
	sum := sha256.Sum256([]byte(input))
	return hex.EncodeToString(sum[:])
}

// traceID is the first 32 hex characters of sha256("{run_id}{run_attempt}t").
func traceID(runID int64, attempt int) string {
	return hashHex(fmt.Sprintf("%d%dt", runID, attempt))[:32]
}

// rootSpanID is hex characters 16 to 32 of sha256("{run_id}{run_attempt}s").
func rootSpanID(runID int64, attempt int) string {
	return hashHex(fmt.Sprintf("%d%ds", runID, attempt))[16:32]
}

// jobSpanID is hex characters 16 to 32 of sha256("{check_run_id}-j").
// The job ID of the GitHub API is the check run ID.
func jobSpanID(checkRunID int64) string {
	return hashHex(fmt.Sprintf("%d-j", checkRunID))[16:32]
}

// stepSpanID is hex characters 16 to 32 of sha256("{check_run_id}-{step_name}-s").
func stepSpanID(checkRunID int64, stepName string) string {
	return hashHex(fmt.Sprintf("%d-%s-s", checkRunID, stepName))[16:32]
}
