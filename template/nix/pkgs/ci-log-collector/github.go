package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strconv"
	"time"
)

// Types of the GitHub REST API. Only the fields that the collector uses.

type ghRepo struct {
	FullName string `json:"full_name"`
	Name     string `json:"name"`
	HTMLURL  string `json:"html_url"`
	Owner    struct {
		Login string `json:"login"`
	} `json:"owner"`
}

type ghRun struct {
	ID           int64     `json:"id"`
	Name         string    `json:"name"` // workflow name
	RunAttempt   int       `json:"run_attempt"`
	RunNumber    int       `json:"run_number"`
	Status       string    `json:"status"`
	Conclusion   string    `json:"conclusion"`
	HeadBranch   string    `json:"head_branch"`
	HeadSHA      string    `json:"head_sha"`
	Event        string    `json:"event"`
	Path         string    `json:"path"`
	HTMLURL      string    `json:"html_url"`
	CreatedAt    time.Time `json:"created_at"`
	UpdatedAt    time.Time `json:"updated_at"`
	RunStartedAt time.Time `json:"run_started_at"`
	Repository   ghRepo    `json:"repository"`
}

type ghStep struct {
	Name        string     `json:"name"`
	Number      int        `json:"number"`
	Status      string     `json:"status"`
	Conclusion  string     `json:"conclusion"`
	StartedAt   *time.Time `json:"started_at"`
	CompletedAt *time.Time `json:"completed_at"`
}

type ghJob struct {
	ID          int64      `json:"id"` // also the check run ID
	RunID       int64      `json:"run_id"`
	RunAttempt  int        `json:"run_attempt"`
	Name        string     `json:"name"`
	Status      string     `json:"status"`
	Conclusion  string     `json:"conclusion"`
	HTMLURL     string     `json:"html_url"`
	StartedAt   *time.Time `json:"started_at"`
	CompletedAt *time.Time `json:"completed_at"`
	RunnerName  string     `json:"runner_name"`
	Steps       []ghStep   `json:"steps"`
}

var (
	errExpired     = errors.New("the logs are not available (expired or deleted)")
	errRateLimited = errors.New("GitHub API rate limit")
)

// rateLimitError says when the next request is permitted.
type rateLimitError struct{ until time.Time }

func (e *rateLimitError) Error() string {
	return fmt.Sprintf("GitHub API rate limit, next request at %s", e.until.Format(time.RFC3339))
}
func (e *rateLimitError) Unwrap() error { return errRateLimited }

type ghClient struct {
	base    string
	token   string
	http    *http.Client
	metrics *metrics
}

func newClient(base, token string, m *metrics) *ghClient {
	return &ghClient{base: base, token: token, http: &http.Client{Timeout: 120 * time.Second}, metrics: m}
}

// get does one GET request. It follows redirects (log downloads redirect to a
// storage address). maxBytes limits the body size (0: no limit). The result
// `truncated` is true if the body was longer than the limit.
func (c *ghClient) get(ctx context.Context, path string, query url.Values, maxBytes int64) (body []byte, truncated bool, err error) {
	u := c.base + path
	if len(query) > 0 {
		u += "?" + query.Encode()
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, u, nil)
	if err != nil {
		return nil, false, err
	}
	req.Header.Set("Accept", "application/vnd.github+json")
	req.Header.Set("X-GitHub-Api-Version", "2022-11-28")
	req.Header.Set("User-Agent", "ci-log-collector")
	if c.token != "" {
		req.Header.Set("Authorization", "Bearer "+c.token)
	}
	resp, err := c.http.Do(req)
	if err != nil {
		return nil, false, err
	}
	defer resp.Body.Close()

	if v := resp.Header.Get("X-RateLimit-Remaining"); v != "" {
		if n, perr := strconv.ParseFloat(v, 64); perr == nil {
			c.metrics.setGauge("cilogs_github_rate_limit_remaining", n)
		}
	}

	switch {
	case resp.StatusCode == http.StatusGone || resp.StatusCode == http.StatusNotFound:
		return nil, false, errExpired
	case resp.StatusCode == http.StatusTooManyRequests ||
		(resp.StatusCode == http.StatusForbidden && (resp.Header.Get("X-RateLimit-Remaining") == "0" || resp.Header.Get("Retry-After") != "")):
		return nil, false, &rateLimitError{until: rateLimitReset(resp.Header)}
	case resp.StatusCode < 200 || resp.StatusCode > 299:
		msg, _ := io.ReadAll(io.LimitReader(resp.Body, 500))
		return nil, false, fmt.Errorf("GET %s: HTTP %d: %s", path, resp.StatusCode, string(msg))
	}

	var reader io.Reader = resp.Body
	if maxBytes > 0 {
		reader = io.LimitReader(resp.Body, maxBytes+1)
	}
	body, err = io.ReadAll(reader)
	if err != nil {
		return nil, false, err
	}
	if maxBytes > 0 && int64(len(body)) > maxBytes {
		return body[:maxBytes], true, nil
	}
	return body, false, nil
}

// rateLimitReset reads the wait time from the response headers. Without a
// header it waits one minute.
func rateLimitReset(h http.Header) time.Time {
	if v := h.Get("Retry-After"); v != "" {
		if secs, err := strconv.Atoi(v); err == nil {
			return time.Now().Add(time.Duration(secs) * time.Second)
		}
	}
	if v := h.Get("X-RateLimit-Reset"); v != "" {
		if unix, err := strconv.ParseInt(v, 10, 64); err == nil {
			return time.Unix(unix, 0).Add(time.Second)
		}
	}
	return time.Now().Add(time.Minute)
}

// completedRuns lists the completed runs that were created after `since`.
func (c *ghClient) completedRuns(ctx context.Context, repo string, since time.Time) ([]ghRun, error) {
	var all []ghRun
	for page := 1; page <= 10; page++ {
		q := url.Values{
			"status":   {"completed"},
			"per_page": {"100"},
			"page":     {strconv.Itoa(page)},
			"created":  {">=" + since.UTC().Format(time.RFC3339)},
		}
		body, _, err := c.get(ctx, "/repos/"+repo+"/actions/runs", q, 0)
		if err != nil {
			return all, err
		}
		var resp struct {
			Runs []ghRun `json:"workflow_runs"`
		}
		if err := json.Unmarshal(body, &resp); err != nil {
			return all, fmt.Errorf("run list of %s: %w", repo, err)
		}
		all = append(all, resp.Runs...)
		if len(resp.Runs) < 100 {
			break
		}
	}
	return all, nil
}

// jobs lists the jobs of one run attempt, with their steps.
func (c *ghClient) jobs(ctx context.Context, repo string, runID int64, attempt int) ([]ghJob, error) {
	var all []ghJob
	for page := 1; page <= 10; page++ {
		q := url.Values{"per_page": {"100"}, "page": {strconv.Itoa(page)}}
		body, _, err := c.get(ctx, fmt.Sprintf("/repos/%s/actions/runs/%d/attempts/%d/jobs", repo, runID, attempt), q, 0)
		if err != nil {
			return all, err
		}
		var resp struct {
			Jobs []ghJob `json:"jobs"`
		}
		if err := json.Unmarshal(body, &resp); err != nil {
			return all, fmt.Errorf("job list of run %d: %w", runID, err)
		}
		all = append(all, resp.Jobs...)
		if len(resp.Jobs) < 100 {
			break
		}
	}
	return all, nil
}

// jobLog downloads the log text of one job.
func (c *ghClient) jobLog(ctx context.Context, repo string, jobID int64, maxBytes int64) ([]byte, bool, error) {
	return c.get(ctx, fmt.Sprintf("/repos/%s/actions/jobs/%d/logs", repo, jobID), nil, maxBytes)
}
