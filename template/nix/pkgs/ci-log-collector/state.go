package main

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"
)

// Status of one run attempt in the state file.
const (
	statusCollected = "collected" // the log lines are in the pipeline
	statusExpired   = "expired"   // GitHub has deleted the logs
	statusFiltered  = "filtered"  // not collected because of the `conclusions` setting
	statusFailed    = "failed"    // collection failed too many times
)

type runRecord struct {
	Status   string    `json:"status"`
	At       time.Time `json:"at"`
	Lines    int       `json:"lines,omitempty"`
	Attempts int       `json:"attempts,omitempty"` // failed collection attempts
	Counted  bool      `json:"counted,omitempty"`  // included in the errors counter
}

type errorCount struct {
	Workflow  string `json:"workflow"`
	ErrorType string `json:"error_type"`
	Count     int64  `json:"count"`
}

// repoState is the content of one state file. There is one file for each
// repository, so that two processes for different repositories do not write
// the same file.
type repoState struct {
	Repository string                `json:"repository"`
	Started    time.Time             `json:"started"` // start time of the counters
	Runs       map[string]*runRecord `json:"runs"`    // key "runID/attempt"
	Errors     []*errorCount         `json:"errors"`

	path string
	mu   sync.Mutex
}

func runKey(runID int64, attempt int) string { return fmt.Sprintf("%d/%d", runID, attempt) }

func loadState(dir, repo string) (*repoState, error) {
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return nil, err
	}
	s := &repoState{
		Repository: repo,
		Started:    time.Now().UTC(),
		Runs:       map[string]*runRecord{},
		path:       filepath.Join(dir, strings.ReplaceAll(repo, "/", "__")+".json"),
	}
	data, err := os.ReadFile(s.path)
	if os.IsNotExist(err) {
		return s, nil
	}
	if err != nil {
		return nil, err
	}
	if err := json.Unmarshal(data, s); err != nil {
		return nil, fmt.Errorf("state file %s is not valid JSON: %w", s.path, err)
	}
	if s.Runs == nil {
		s.Runs = map[string]*runRecord{}
	}
	return s, nil
}

// save writes the file with a rename, so that a crash does not leave half a file.
// The caller holds s.mu.
func (s *repoState) save() error {
	data, err := json.MarshalIndent(s, "", "  ")
	if err != nil {
		return err
	}
	tmp := s.path + ".tmp"
	if err := os.WriteFile(tmp, data, 0o644); err != nil {
		return err
	}
	return os.Rename(tmp, s.path)
}

// prune removes records that are older than maxAge. A run that old is outside
// the polling window, so the record is not necessary.
func (s *repoState) prune(maxAge time.Duration) {
	cutoff := time.Now().Add(-maxAge)
	for k, r := range s.Runs {
		if r.At.Before(cutoff) {
			delete(s.Runs, k)
		}
	}
}

func (s *repoState) addError(workflow, errorType string) {
	for _, e := range s.Errors {
		if e.Workflow == workflow && e.ErrorType == errorType {
			e.Count++
			return
		}
	}
	s.Errors = append(s.Errors, &errorCount{Workflow: workflow, ErrorType: errorType, Count: 1})
}
