// ci-log-collector downloads the logs of completed GitHub Actions runs and
// sends the lines to an OpenTelemetry Collector (OTLP over HTTP). The
// Collector sends them to Loki.
//
// It has two triggers, and both can be on at the same time:
//   - polling: it lists the completed runs of each repository on an interval;
//   - webhook: a `workflow_run` event with action `completed` on POST /webhook.
//
// It records each collected run attempt in a state file, so that a restart
// does not send a run a second time.
//
// Configuration is by environment variables. See config.go.
package main

import (
	"context"
	"crypto/hmac"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"log"
	"net/http"
	"os"
	"os/signal"
	"path/filepath"
	"strings"
	"sync"
	"syscall"
	"time"
)

type collector struct {
	cfg     config
	gh      *ghClient
	out     *otlpSender
	metrics *metrics

	mu     sync.Mutex // one collection at a time
	states map[string]*repoState

	pausedUntil time.Time // rate limit: no GitHub request before this time
}

func main() {
	once := flag.Bool("once", false, "poll one time, collect, and stop")
	flag.Parse()
	log.SetFlags(log.LstdFlags | log.LUTC)

	cfg, err := loadConfig()
	if err != nil {
		log.Fatalf("configuration error: %v", err)
	}
	m := newMetrics()
	c := &collector{
		cfg:     cfg,
		gh:      newClient(cfg.APIURL, cfg.Token, m),
		out:     newSender(cfg.OTLPEndpoint),
		metrics: m,
		states:  map[string]*repoState{},
	}

	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()

	enabled := cfg.Token != "" || cfg.APIURL != defaultAPIURL
	if enabled {
		m.setGauge("cilogs_collection_enabled", 1)
	} else {
		m.setGauge("cilogs_collection_enabled", 0)
		log.Printf("GITHUB_TOKEN is not set: log collection is off. Put a token in .env and start the services again.")
	}
	log.Printf("repositories=%v conclusions=%s poll_interval=%s lookback=%s max_run_bytes=%d state=%s otlp=%s",
		cfg.Repositories, cfg.Conclusions, cfg.PollInterval, cfg.Lookback, cfg.MaxRunBytes, cfg.StateDir, cfg.OTLPEndpoint)

	if *once {
		if !enabled {
			log.Fatalf("cannot collect without GITHUB_TOKEN")
		}
		if err := c.pollAll(ctx); err != nil {
			log.Fatalf("poll failed: %v", err)
		}
		return
	}

	mux := http.NewServeMux()
	mux.HandleFunc("/healthz", func(w http.ResponseWriter, _ *http.Request) { fmt.Fprintln(w, "ok") })
	mux.HandleFunc("/metrics", func(w http.ResponseWriter, _ *http.Request) {
		w.Header().Set("Content-Type", "text/plain; version=0.0.4")
		m.write(w)
	})
	mux.HandleFunc("/webhook", func(w http.ResponseWriter, r *http.Request) { c.handleWebhook(ctx, w, r, enabled) })
	srv := &http.Server{Addr: cfg.Listen, Handler: mux, ReadHeaderTimeout: 10 * time.Second}
	go func() {
		if err := srv.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
			log.Fatalf("cannot listen on %s: %v", cfg.Listen, err)
		}
	}()
	log.Printf("listening on %s (/metrics, /healthz, /webhook)", cfg.Listen)

	// Prometheus marks a series as stale if no sample arrives for 5 minutes.
	// So the errors counter of every repository is sent again each minute.
	go func() {
		for {
			c.resendErrorCounters(ctx)
			select {
			case <-ctx.Done():
				return
			case <-time.After(time.Minute):
			}
		}
	}()

	if enabled && cfg.PollInterval > 0 {
		go func() {
			for {
				if err := c.pollAll(ctx); err != nil && ctx.Err() == nil {
					log.Printf("poll: %v", err)
				}
				select {
				case <-ctx.Done():
					return
				case <-time.After(cfg.PollInterval):
				}
			}
		}()
	} else if enabled {
		log.Printf("polling is off (interval 0). Only webhook events start a collection.")
	}

	<-ctx.Done()
	shutdown, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	_ = srv.Shutdown(shutdown)
}

func (c *collector) state(repo string) (*repoState, error) {
	if s, ok := c.states[repo]; ok {
		return s, nil
	}
	s, err := loadState(c.cfg.StateDir, repo)
	if err != nil {
		return nil, err
	}
	c.states[repo] = s
	return s, nil
}

// pollAll does one poll of every repository.
func (c *collector) pollAll(ctx context.Context) error {
	c.mu.Lock()
	defer c.mu.Unlock()
	if wait := time.Until(c.pausedUntil); wait > 0 {
		log.Printf("rate limit: no GitHub request for %s", wait.Round(time.Second))
		return nil
	}
	since := time.Now().Add(-c.cfg.Lookback)
	for _, repo := range c.cfg.Repositories {
		runs, err := c.gh.completedRuns(ctx, repo, since)
		if err != nil {
			if c.noteRateLimit(err) {
				return nil
			}
			c.metrics.add("cilogs_errors_total", `kind="list_runs"`, 1)
			log.Printf("%s: cannot list runs: %v", repo, err)
			continue
		}
		// Oldest first, so that the log lines of a stream arrive in time order.
		for i := len(runs) - 1; i >= 0; i-- {
			if ctx.Err() != nil {
				return ctx.Err()
			}
			if stop := c.processRun(ctx, repo, runs[i]); stop {
				return nil
			}
		}
		if s, err := c.state(repo); err == nil {
			s.mu.Lock()
			s.prune(c.cfg.Lookback + 30*24*time.Hour)
			_ = s.save()
			s.mu.Unlock()
		}
	}
	c.metrics.add("cilogs_polls_total", "", 1)
	c.metrics.setGauge("cilogs_last_poll_timestamp_seconds", float64(time.Now().Unix()))
	return nil
}

// noteRateLimit records a rate limit error. It gives true if err is one.
func (c *collector) noteRateLimit(err error) bool {
	var rl *rateLimitError
	if !errors.As(err, &rl) {
		return false
	}
	c.pausedUntil = rl.until
	c.metrics.add("cilogs_rate_limited_total", "", 1)
	log.Printf("%v. Collection continues after that time.", rl)
	return true
}

// isFailure says if a run conclusion counts as "failed or cancelled".
func isFailure(conclusion string) bool {
	switch conclusion {
	case "failure", "cancelled", "timed_out", "startup_failure":
		return true
	}
	return false
}

// processRun collects one run attempt if it is new. It gives true if the
// caller must stop (rate limit).
func (c *collector) processRun(ctx context.Context, repo string, run ghRun) (stop bool) {
	if run.RunAttempt == 0 {
		run.RunAttempt = 1
	}
	st, err := c.state(repo)
	if err != nil {
		c.metrics.add("cilogs_errors_total", `kind="state"`, 1)
		log.Printf("%s: state: %v", repo, err)
		return false
	}
	st.mu.Lock()
	defer st.mu.Unlock()

	key := runKey(run.ID, run.RunAttempt)
	rec := st.Runs[key]
	if rec == nil {
		rec = &runRecord{}
	}
	wanted := c.cfg.Conclusions == "all" || isFailure(run.Conclusion)

	// The errors counter includes each failed run attempt one time.
	countChanged := false
	if isFailure(run.Conclusion) && !rec.Counted {
		st.addError(run.Name, run.Conclusion)
		rec.Counted = true
		countChanged = true
	}

	done := rec.Status == statusCollected || rec.Status == statusExpired || rec.Status == statusFailed ||
		(rec.Status == statusFiltered && !wanted)
	if done {
		if rec.Status == statusCollected {
			c.metrics.add("cilogs_runs_skipped_total", `reason="already_collected"`, 1)
			log.Printf("%s run %d attempt %d: already collected, not sent again", repo, run.ID, run.RunAttempt)
		}
		return false
	}

	finish := func(status string, lines int) {
		rec.Status, rec.At, rec.Lines = status, time.Now().UTC(), lines
		st.Runs[key] = rec
		if err := st.save(); err != nil {
			c.metrics.add("cilogs_errors_total", `kind="state"`, 1)
			log.Printf("%s: cannot write the state file: %v", repo, err)
		}
		if countChanged {
			if err := c.sendErrorCounter(ctx, repo, st); err != nil {
				log.Printf("%s: cannot send the errors counter: %v", repo, err)
			}
		}
	}

	if !wanted {
		c.metrics.add("cilogs_runs_skipped_total", `reason="filtered"`, 1)
		finish(statusFiltered, 0)
		return false
	}

	lines, truncated, err := c.collectRun(ctx, repo, run)
	switch {
	case err == nil:
		c.metrics.add("cilogs_runs_collected_total", "", 1)
		if truncated {
			c.metrics.add("cilogs_runs_truncated_total", "", 1)
		}
		log.Printf("%s run %d attempt %d (%s, %s): sent %d log lines%s", repo, run.ID, run.RunAttempt, run.Name, run.Conclusion, lines,
			map[bool]string{true: " (cut at the size limit)", false: ""}[truncated])
		finish(statusCollected, lines)
	case errors.Is(err, errExpired):
		c.metrics.add("cilogs_logs_expired_total", "", 1)
		log.Printf("%s run %d attempt %d: the logs are not available (expired or deleted)", repo, run.ID, run.RunAttempt)
		finish(statusExpired, 0)
	case c.noteRateLimit(err):
		if countChanged {
			st.Runs[key] = rec
			_ = st.save()
		}
		return true
	default:
		c.metrics.add("cilogs_errors_total", `kind="collect"`, 1)
		rec.Attempts++
		log.Printf("%s run %d attempt %d: collection failed (attempt %d of 5): %v", repo, run.ID, run.RunAttempt, rec.Attempts, err)
		if rec.Attempts >= 5 {
			finish(statusFailed, 0)
		} else {
			st.Runs[key] = rec
			_ = st.save()
		}
	}
	return false
}

// collectRun downloads and sends the logs of one run attempt. It gives the
// number of lines sent.
func (c *collector) collectRun(ctx context.Context, repo string, run ghRun) (int, bool, error) {
	jobs, err := c.gh.jobs(ctx, repo, run.ID, run.RunAttempt)
	if err != nil {
		return 0, false, err
	}
	budget := c.cfg.MaxRunBytes
	total, truncated, expired, fetched := 0, false, 0, 0
	for _, job := range jobs {
		if job.Status != "completed" || job.Conclusion == "skipped" {
			continue
		}
		if c.cfg.Conclusions != "all" && !isFailure(job.Conclusion) {
			continue // "failed" setting: only the jobs that failed
		}
		if budget <= 0 {
			truncated = true
			break
		}
		text, cut, err := c.gh.jobLog(ctx, repo, job.ID, budget)
		if errors.Is(err, errExpired) {
			expired++
			continue
		}
		if err != nil {
			return total, truncated, err
		}
		fetched++
		budget -= int64(len(text))
		truncated = truncated || cut

		lines := parseJobLog(text, job.Steps)
		records := make([]logRecord, 0, len(lines)+1)
		now := nanos(time.Now())
		for _, l := range lines {
			num, sev := severity(l.Text)
			records = append(records, logRecord{
				TimeUnixNano:         nanos(l.Time),
				ObservedTimeUnixNano: now,
				SeverityNumber:       num,
				SeverityText:         sev,
				Body:                 anyValue{StringValue: &l.Text},
				Attributes:           lineAttributes(run, job, l.Step),
				TraceID:              traceID(run.ID, run.RunAttempt),
				SpanID:               lineSpanID(job, l.Step),
			})
		}
		if cut && len(lines) > 0 {
			msg := fmt.Sprintf("[ci-log-collector] the log of this run was cut at %d bytes (setting logs.maxRunBytes)", c.cfg.MaxRunBytes)
			records = append(records, logRecord{
				TimeUnixNano: nanos(lines[len(lines)-1].Time.Add(time.Nanosecond)), ObservedTimeUnixNano: now,
				SeverityNumber: 13, SeverityText: "WARN", Body: anyValue{StringValue: &msg},
				Attributes: lineAttributes(run, job, nil), TraceID: traceID(run.ID, run.RunAttempt), SpanID: jobSpanID(job.ID),
			})
		}
		if err := c.out.sendLogs(ctx, jobResource(repo, run, job), records); err != nil {
			return total, truncated, fmt.Errorf("send to the Collector: %w", err)
		}
		total += len(records)
		c.metrics.add("cilogs_log_lines_sent_total", "", float64(len(records)))
		c.metrics.add("cilogs_log_bytes_sent_total", "", float64(len(text)))
	}
	if fetched == 0 && expired > 0 {
		return 0, false, errExpired
	}
	return total, truncated, nil
}

// sendErrorCounter sends the cicd.pipeline.run.errors counter of one repository.
func (c *collector) sendErrorCounter(ctx context.Context, repo string, st *repoState) error {
	now := time.Now()
	points := make([]numberDataPoint, 0, len(st.Errors))
	for _, e := range st.Errors {
		points = append(points, numberDataPoint{
			Attributes:        errorAttributes(e.Workflow, e.ErrorType),
			StartTimeUnixNano: nanos(st.Started),
			TimeUnixNano:      nanos(now),
			AsInt:             fmt.Sprintf("%d", e.Count),
		})
	}
	if len(points) == 0 {
		return nil
	}
	return c.out.sendMetrics(ctx, repoResource(repo), []metric{{
		Name:        "cicd.pipeline.run.errors",
		Description: "The number of errors encountered in pipeline runs (failed, cancelled and timed-out run attempts).",
		Unit:        "{error}",
		Sum:         &sum{DataPoints: points, AggregationTemporality: 2, IsMonotonic: true},
	}})
}

// resendErrorCounters sends the errors counter of every state file. It reads
// the files again each time, because a second process (a one-time run) can
// write a state file of its own repository.
func (c *collector) resendErrorCounters(ctx context.Context) {
	files, _ := filepath.Glob(filepath.Join(c.cfg.StateDir, "*.json"))
	for _, f := range files {
		data, err := os.ReadFile(f)
		if err != nil {
			continue
		}
		st := &repoState{}
		if json.Unmarshal(data, st) != nil || st.Repository == "" {
			continue
		}
		if err := c.sendErrorCounter(ctx, st.Repository, st); err != nil && ctx.Err() == nil {
			log.Printf("%s: cannot send the errors counter: %v", st.Repository, err)
		}
	}
}

// handleWebhook starts a collection for a `workflow_run` event with action `completed`.
func (c *collector) handleWebhook(ctx context.Context, w http.ResponseWriter, r *http.Request, enabled bool) {
	if r.Method != http.MethodPost {
		http.Error(w, "use POST", http.StatusMethodNotAllowed)
		return
	}
	body, err := io.ReadAll(io.LimitReader(r.Body, 25<<20))
	if err != nil {
		http.Error(w, "cannot read the body", http.StatusBadRequest)
		return
	}
	if c.cfg.WebhookSecret != "" {
		mac := hmac.New(sha256.New, []byte(c.cfg.WebhookSecret))
		mac.Write(body)
		want := "sha256=" + hex.EncodeToString(mac.Sum(nil))
		if !hmac.Equal([]byte(want), []byte(r.Header.Get("X-Hub-Signature-256"))) {
			c.metrics.add("cilogs_webhook_events_total", `result="bad_signature"`, 1)
			http.Error(w, "signature does not agree with the webhook secret", http.StatusUnauthorized)
			return
		}
	}
	if r.Header.Get("X-GitHub-Event") != "workflow_run" {
		c.metrics.add("cilogs_webhook_events_total", `result="ignored"`, 1)
		w.WriteHeader(http.StatusNoContent)
		return
	}
	var event struct {
		Action      string `json:"action"`
		WorkflowRun ghRun  `json:"workflow_run"`
		Repository  ghRepo `json:"repository"`
	}
	if err := json.Unmarshal(body, &event); err != nil {
		http.Error(w, "the body is not valid JSON", http.StatusBadRequest)
		return
	}
	repo := event.Repository.FullName
	watched := false
	for _, r := range c.cfg.Repositories {
		watched = watched || strings.EqualFold(r, repo)
	}
	if event.Action != "completed" || !enabled || (!watched && c.cfg.WebhookSecret == "") {
		c.metrics.add("cilogs_webhook_events_total", `result="ignored"`, 1)
		w.WriteHeader(http.StatusNoContent)
		return
	}
	c.metrics.add("cilogs_webhook_events_total", `result="accepted"`, 1)
	w.WriteHeader(http.StatusAccepted)
	go func() {
		c.mu.Lock()
		defer c.mu.Unlock()
		if time.Now().Before(c.pausedUntil) {
			return // the next poll collects this run
		}
		c.processRun(ctx, repo, event.WorkflowRun)
	}()
}

func init() {
	// A clear message in place of a stack trace for a missing state directory and so on.
	log.SetOutput(os.Stderr)
}
